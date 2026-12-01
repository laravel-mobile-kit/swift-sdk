import Combine
import Foundation

import LaravelMobileKit

/// The one place the kit is wired up.
///
/// This is the composition an application writes once at launch. `AuthStack`
/// is most of it:
///
/// ```
/// KeychainCredentialStore   ← where the token lives
///         ↓
/// AuthStack                 ← attaches the token, refreshes it once on a 401,
///         ↓                   retries, and runs the sign-in flows
/// AuthSession               ← what SwiftUI switches on
/// ```
///
/// Nothing below is specific to this sample: swap the configuration and the
/// user model and it is the wiring for any Laravel-backed app.
@MainActor
final class AppEnvironment: ObservableObject {
    let configuration: AppConfiguration
    let client: LaravelClient
    let auth: AuthStack<AppUser>

    /// The state the views switch on.
    var session: AuthSession<AppUser> { auth.session }

    private var hasStarted = false
    private var sessionChanges: AnyCancellable?

    init(configuration: AppConfiguration = .default) {
        self.configuration = configuration

        // Credentials belong in the Keychain, never in UserDefaults.
        #if os(macOS)
        // An unsigned macOS binary — which `swift run` produces — cannot reach
        // the data protection Keychain. A signed app keeps the default.
        let store = KeychainCredentialStore(
            service: configuration.keychainService,
            usesDataProtectionKeychain: false
        )
        #else
        let store = KeychainCredentialStore(service: configuration.keychainService)
        #endif

        let client = LaravelClient(
            configuration: LaravelClientConfiguration(
                baseURL: configuration.baseURL,
                timeoutInterval: 30,
                // Idempotent requests are retried; POSTs are not.
                retryPolicy: .default
            )
        )
        self.client = client

        // `.endpoint()` posts the refresh token to `/api/auth/refresh` on a
        // client of its own: the call must not carry the token being replaced,
        // and it must not be able to trigger a second refresh.
        self.auth = AuthStack<AppUser>(
            client: client,
            credentialStore: store,
            refresh: .endpoint()
        )

        // Views observe this object, not the session inside it, so the
        // session's changes are republished as this object's own.
        sessionChanges = auth.session.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
    }

    /// Registers the pipeline and restores whatever session is on the device.
    ///
    /// Called once from the root view's `.task`, before the first request.
    func start() async {
        guard !hasStarted else { return }
        hasStarted = true

        await client.use([
            .validationErrors,
            .apiVersion(
                configuration.apiVersion,
                // The fixture's whole `/api/auth` surface stays unversioned.
                excludedPaths: APIVersionMiddleware.defaultExcludedPaths.union(["/api/auth"])
            ),
        ])
        await auth.start()
    }

    // MARK: - Flows the views call

    func signIn(email: String, password: String) async throws {
        try await auth.login(email: email, password: password, deviceName: deviceName)
    }

    func signOut() async {
        await auth.logout()
    }

    private var deviceName: String {
        #if os(iOS)
        "ios-quickstart"
        #else
        "macos-quickstart"
        #endif
    }
}
