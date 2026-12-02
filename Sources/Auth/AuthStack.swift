import Foundation

import LaravelMobileKitCore

/// How an ``AuthStack`` renews an access token the server stopped accepting.
public enum TokenRefreshStrategy: Sendable {
    /// The API issues no refresh tokens — Sanctum's personal access tokens, for
    /// instance. A `401` then ends the session: the credential is removed,
    /// the state becomes ``AuthState/unauthenticated``, and the request fails
    /// with ``AuthError/sessionExpired``.
    case none
    /// Posts the refresh token to ``AuthConfiguration/refreshEndpoint`` and
    /// reads the new credential with the stack's ``AuthResponseMapper``.
    ///
    /// - Parameters:
    ///   - field: The name the refresh token is sent under.
    ///   - client: The client that makes the call. By default the stack builds
    ///     one from the main client's configuration with retries off; it never
    ///     carries the token being replaced or the `401` decider, so a failing
    ///     refresh cannot loop. Pass one when the call needs its own transport.
    case endpoint(field: String = "refresh_token", client: LaravelClient? = nil)
    /// Anything else: the closure exchanges the current credential for a new one.
    case custom(TokenRefreshCoordinator.Refresh)
}

/// Token authentication, wired.
///
/// The pieces in this module are usable on their own, and an app with unusual
/// needs composes them by hand. Most apps want the same composition, and this
/// is it: a token provider reading the store, the middleware that attaches the
/// token, single-flight refresh on `401`, a session SwiftUI can observe, and
/// the login flows — sharing one credential store and one configuration.
///
/// ```swift
/// let client = LaravelClient(baseURL: baseURL)
/// let auth = AuthStack<AppUser>(
///     client: client,
///     credentialStore: KeychainCredentialStore(service: "com.example.app"),
///     refresh: .endpoint()
/// )
///
/// await auth.start()                                   // once, at launch
/// try await auth.login(email: email, password: password)
/// let events: [Event] = try await client.get("/api/events")
/// await auth.logout()
/// ```
///
/// Creating the stack is synchronous, so it can live in a `@StateObject` or an
/// app's environment; ``start()`` is where the client's pipeline is registered
/// and the stored session restored. The flows on this type install the
/// pipeline themselves, so only requests made directly on the client before
/// ``start()`` or ``install()`` go out unauthenticated.
///
/// For a cookie session — Laravel's API starter kit — use the Sanctum SPA
/// types instead; there is no token to store.
@MainActor
public final class AuthStack<User: Decodable & Sendable> {
    /// The client the stack authenticates.
    public let client: LaravelClient
    /// Where the credential is persisted.
    public let credentialStore: any CredentialStore
    /// The state SwiftUI switches on.
    public let session: AuthSession<User>
    /// The flows, for the ones this type does not forward.
    public let manager: AuthManager<User>
    /// The refresh coordinator, when the strategy renews tokens; `nil` for
    /// ``TokenRefreshStrategy/none``.
    public let refreshCoordinator: TokenRefreshCoordinator?

    private let middleware: AuthMiddleware
    private let retryDecider: AuthRefreshRetryDecider
    private var installation: Task<Void, Never>?

    /// - Parameters:
    ///   - client: The client to authenticate. Other middleware — validation
    ///     errors, API versioning — is still registered on it by the app.
    ///   - credentialStore: Where the credential lives; the Keychain in
    ///     production.
    ///   - configuration: The API's authentication routes.
    ///   - refresh: How a rejected token is renewed, if it can be.
    ///   - transport: How the token is attached to a request.
    ///   - mapper: Reads the credential and user out of a login response.
    ///   - expiryLeeway: How long before its stated expiry a token is already
    ///     treated as expired.
    public init(
        client: LaravelClient,
        credentialStore: any CredentialStore,
        configuration: AuthConfiguration = .laravel,
        refresh: TokenRefreshStrategy = .none,
        transport: AuthTransport = .bearer,
        mapper: AuthResponseMapper<User> = .laravel,
        expiryLeeway: TimeInterval = 0
    ) {
        self.client = client
        self.credentialStore = credentialStore

        let coordinator = Self.makeCoordinator(
            refresh,
            client: client,
            credentialStore: credentialStore,
            configuration: configuration,
            mapper: mapper
        )
        self.refreshCoordinator = coordinator

        let provider = CredentialTokenProvider(store: credentialStore, expiryLeeway: expiryLeeway)
        self.middleware = AuthMiddleware(tokenProvider: provider, transport: transport)

        let sessionProvider: any TokenProvider = coordinator.map {
            RefreshingTokenProvider(base: provider, coordinator: $0)
        } ?? provider
        let session = AuthSession<User>(
            client: client,
            credentialStore: credentialStore,
            tokenProvider: sessionProvider,
            userEndpoint: configuration.userEndpoint
        )
        self.session = session

        // Without a refresh strategy a `401` still has to mean something to
        // the session, or every call site would end it by hand. A coordinator
        // that can renew nothing gives the decider its one outcome: the
        // session is over.
        self.retryDecider = AuthRefreshRetryDecider(
            coordinator: coordinator ?? TokenRefreshCoordinator(credentialStore: credentialStore) { _ in
                throw AuthError.refreshNotSupported
            },
            transport: transport,
            signInPaths: configuration.signInEndpoints,
            onAuthFailure: session.authFailureHandler()
        )
        self.manager = AuthManager<User>(
            client: client,
            configuration: configuration,
            credentialStore: credentialStore,
            session: session,
            refreshCoordinator: coordinator,
            mapper: mapper
        )
    }

    // MARK: - Lifecycle

    /// Registers the pipeline and restores whatever session is on the device.
    ///
    /// Call once at launch — from the root view's `.task`, say. Calling it
    /// again restores again but registers nothing twice.
    public func start() async {
        await install()
        await session.restore()
    }

    /// Registers the auth middleware and the `401` decider on the client.
    ///
    /// Safe to call more than once, and from several tasks: the pipeline is
    /// registered exactly once.
    public func install() async {
        if installation == nil {
            installation = Task { [client, middleware, retryDecider] in
                await client.use(middleware)
                await client.use(retryDecider: retryDecider)
            }
        }
        await installation?.value
    }

    // MARK: - Flows

    /// Signs in with an email and password. See ``AuthManager/login(email:password:deviceName:extraFields:)``.
    @discardableResult
    public func login(
        email: String,
        password: String,
        deviceName: String? = nil,
        extraFields: [String: String] = [:]
    ) async throws -> AuthResult<User> {
        await install()
        return try await manager.login(
            email: email,
            password: password,
            deviceName: deviceName,
            extraFields: extraFields
        )
    }

    /// Signs in with whatever fields the endpoint expects.
    @discardableResult
    public func login(fields: [String: String]) async throws -> AuthResult<User> {
        await install()
        return try await manager.login(fields: fields)
    }

    /// Registers an account and adopts the credential the API issues.
    @discardableResult
    public func register(fields: [String: String]) async throws -> AuthResult<User> {
        await install()
        return try await manager.register(fields: fields)
    }

    /// Signs out, on the server when it can be reached and locally regardless.
    public func logout() async {
        await install()
        await manager.logout()
    }

    // MARK: - Wiring

    private static func makeCoordinator(
        _ strategy: TokenRefreshStrategy,
        client: LaravelClient,
        credentialStore: any CredentialStore,
        configuration: AuthConfiguration,
        mapper: AuthResponseMapper<User>
    ) -> TokenRefreshCoordinator? {
        switch strategy {
        case .none:
            return nil

        case let .custom(refresh):
            return TokenRefreshCoordinator(credentialStore: credentialStore, refresh: refresh)

        case let .endpoint(field, refreshClient):
            var refreshConfiguration = client.configuration
            refreshConfiguration.retryPolicy = .none
            let refreshClient = refreshClient ?? LaravelClient(configuration: refreshConfiguration)
            let endpoint = configuration.refreshEndpoint

            return TokenRefreshCoordinator(credentialStore: credentialStore) { credential in
                guard let refreshToken = credential.refreshToken else {
                    throw AuthError.noRefreshToken
                }
                let response = try await refreshClient.raw(
                    .post,
                    endpoint,
                    body: try JSONEncoder().encode([field: refreshToken])
                )
                let renewed = try mapper.makeCredential(response.rawData)
                guard renewed.refreshToken == nil else { return renewed }

                // An API that does not rotate refresh tokens answers without
                // one; the token that just worked is still the one to use.
                return AuthCredential(
                    accessToken: renewed.accessToken,
                    refreshToken: refreshToken,
                    tokenType: renewed.tokenType,
                    expiresAt: renewed.expiresAt
                )
            }
        }
    }
}

/// A store-backed provider that renews through the refresh coordinator.
///
/// ``AuthSession`` asks its provider to refresh a credential that is already
/// expired at launch. Routing that through the coordinator keeps it the same
/// single-flight refresh a `401` would have caused.
private struct RefreshingTokenProvider: TokenProvider {
    let base: CredentialTokenProvider
    let coordinator: TokenRefreshCoordinator

    func currentToken() async throws -> String? {
        try await base.currentToken()
    }

    func refreshToken() async throws -> String {
        do {
            return try await coordinator.refreshIfNeeded().accessToken
        } catch AuthError.noRefreshToken {
            // To the session this is a credential nothing can renew.
            throw AuthError.refreshNotSupported
        }
    }

    func clearToken() async throws {
        try await base.clearToken()
    }
}
