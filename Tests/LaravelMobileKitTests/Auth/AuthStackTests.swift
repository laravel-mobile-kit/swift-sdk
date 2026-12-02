import Foundation
import Testing

import LaravelMobileKitAuth
import LaravelMobileKitCore

/// A small token API: login, current user, one protected resource, refresh,
/// logout. It accepts exactly one access token at a time and rotates it on
/// refresh, answering without a new refresh token the way a non-rotating API
/// does.
private actor FakeTokenAPI: HTTPTransport {
    private var validToken = "access-1"
    private var issued = 1
    private(set) var requests: [URLRequest] = []

    /// Makes the token the client holds stop working, as an expiry would.
    func expireToken() {
        issued += 1
        validToken = "access-\(issued)"
    }

    func execute(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        let path = request.url?.path ?? ""
        let authorized = request.value(forHTTPHeaderField: "Authorization") == "Bearer \(validToken)"

        switch (request.httpMethod ?? "GET", path) {
        case ("POST", "/api/login"):
            guard body(of: request)["password"] == "secret" else {
                return answer(request, 401, #"{"message":"Invalid credentials."}"#)
            }
            return answer(
                request,
                200,
                #"{"access_token":"\#(validToken)","refresh_token":"refresh-1","user":{"id":1,"display_name":"Ada"}}"#
            )
        case ("POST", "/api/auth/refresh"):
            guard body(of: request)["refresh_token"] == "refresh-1" else {
                return answer(request, 401, #"{"message":"Unauthenticated."}"#)
            }
            return answer(request, 200, #"{"access_token":"\#(validToken)"}"#)
        case ("GET", "/api/user"):
            return authorized
                ? answer(request, 200, #"{"id":1,"display_name":"Ada"}"#)
                : answer(request, 401, #"{"message":"Unauthenticated."}"#)
        case ("GET", "/api/events/1"):
            return authorized
                ? answer(request, 200, #"{"id":1,"title":"Launch"}"#)
                : answer(request, 401, #"{"message":"Unauthenticated."}"#)
        case ("POST", "/api/logout"):
            return answer(request, 204, "")
        default:
            return answer(request, 404, #"{"message":"Not found."}"#)
        }
    }

    func count(_ method: String, _ path: String) -> Int {
        requests.filter { $0.httpMethod == method && $0.url?.path == path }.count
    }

    private func body(of request: URLRequest) -> [String: String] {
        guard let data = request.httpBody else { return [:] }
        return (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
    }

    private func answer(_ request: URLRequest, _ status: Int, _ json: String) -> (Data, HTTPURLResponse) {
        (
            Data(json.utf8),
            HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
        )
    }
}

@Suite("Auth stack")
@MainActor
struct AuthStackTests {
    let baseURL = URL(string: "https://api.example.com")!

    private func makeStack(
        api: FakeTokenAPI,
        store: InMemoryCredentialStore = InMemoryCredentialStore(),
        refreshes: Bool = true
    ) -> AuthStack<Account> {
        let client = LaravelClient(configuration: .withoutRetries(baseURL), transport: api)
        return AuthStack<Account>(
            client: client,
            credentialStore: store,
            // The refresh call goes to the same fake API, on a client of its own.
            refresh: refreshes
                ? .endpoint(client: LaravelClient(configuration: .withoutRetries(baseURL), transport: api))
                : .none
        )
    }

    @Test("Signing in stores the credential, settles the session, and authenticates the client")
    func loginWiresEverything() async throws {
        let api = FakeTokenAPI()
        let store = InMemoryCredentialStore()
        let auth = makeStack(api: api, store: store)

        // No start(): the flows install the pipeline themselves.
        let result = try await auth.login(email: "ada@example.com", password: "secret")
        let event: Event = try await auth.client.get("/api/events/1")

        #expect(result.user == Account(id: 1, displayName: "Ada"))
        #expect(auth.session.state == .authenticated(Account(id: 1, displayName: "Ada")))
        #expect(try await store.retrieve()?.accessToken == "access-1")
        #expect(event == Event(id: 1, title: "Launch"))
    }

    @Test("A rejected token is refreshed once and the request retried")
    func refreshOnUnauthorized() async throws {
        let api = FakeTokenAPI()
        let store = InMemoryCredentialStore()
        let auth = makeStack(api: api, store: store)
        try await auth.login(email: "ada@example.com", password: "secret")

        await api.expireToken()
        let event: Event = try await auth.client.get("/api/events/1")

        #expect(event == Event(id: 1, title: "Launch"))
        #expect(await api.count("POST", "/api/auth/refresh") == 1)
        #expect(await api.count("GET", "/api/events/1") == 2)
        #expect(try await store.retrieve()?.accessToken == "access-2")
        #expect(auth.session.state.user != nil)
    }

    @Test("A refresh response without a refresh token keeps the one that worked")
    func refreshTokenSurvivesANonRotatingRefresh() async throws {
        let api = FakeTokenAPI()
        let store = InMemoryCredentialStore()
        let auth = makeStack(api: api, store: store)
        try await auth.login(email: "ada@example.com", password: "secret")

        // Two expiries in a row: the second refresh needs the token the first
        // response did not repeat.
        for _ in 0 ..< 2 {
            await api.expireToken()
            let _: Event = try await auth.client.get("/api/events/1")
        }

        #expect(await api.count("POST", "/api/auth/refresh") == 2)
        #expect(try await store.retrieve()?.refreshToken == "refresh-1")
    }

    @Test("start() restores a stored session, refreshing a credential that expired meanwhile")
    func startRestoresAnExpiredCredential() async throws {
        let api = FakeTokenAPI()
        await api.expireToken()
        let store = InMemoryCredentialStore(
            credential: AuthCredential(
                accessToken: "access-1",
                refreshToken: "refresh-1",
                expiresAt: Date().addingTimeInterval(-60)
            )
        )
        let auth = makeStack(api: api, store: store)

        await auth.start()

        #expect(auth.session.state == .authenticated(Account(id: 1, displayName: "Ada")))
        #expect(await api.count("POST", "/api/auth/refresh") == 1)
        #expect(try await store.retrieve()?.accessToken == "access-2")
    }

    @Test("start() with nothing stored settles on signed out")
    func startWithNothingStored() async throws {
        let api = FakeTokenAPI()
        let auth = makeStack(api: api)

        await auth.start()

        #expect(auth.session.state == .unauthenticated)
        #expect(await api.requests.isEmpty)
    }

    @Test("A refresh the server refuses ends the session")
    func refusedRefreshEndsTheSession() async throws {
        let api = FakeTokenAPI()
        let store = InMemoryCredentialStore(
            credential: AuthCredential(accessToken: "stale", refreshToken: "revoked")
        )
        let auth = makeStack(api: api, store: store)
        await auth.install()

        await #expect(throws: AuthError.sessionExpired) {
            let _: Event = try await auth.client.get("/api/events/1")
        }
        #expect(auth.session.state == .unauthenticated)
        #expect(auth.session.lastError != nil)
        #expect(try await store.retrieve() == nil)
    }

    @Test("Without a refresh strategy a 401 ends the session")
    func noRefreshStrategy() async throws {
        let api = FakeTokenAPI()
        let auth = makeStack(api: api, refreshes: false)
        try await auth.login(email: "ada@example.com", password: "secret")

        await api.expireToken()

        await #expect(throws: AuthError.sessionExpired) {
            let _: Event = try await auth.client.get("/api/events/1")
        }
        #expect(auth.refreshCoordinator == nil)
        #expect(await api.count("GET", "/api/events/1") == 1)
        #expect(await api.count("POST", "/api/auth/refresh") == 0)
        #expect(auth.session.state == .unauthenticated)
        #expect(auth.session.lastError != nil)
    }

    @Test("Without a refresh strategy, start() with a revoked token settles on signed out")
    func startWithARevokedToken() async throws {
        let api = FakeTokenAPI()
        let store = InMemoryCredentialStore(credential: AuthCredential(accessToken: "revoked"))
        let auth = makeStack(api: api, store: store, refreshes: false)

        await auth.start()

        // The 401 handling throws `sessionExpired` once it has ended the
        // session; restoring must not read that as a network failure.
        #expect(auth.session.state == .unauthenticated)
        #expect(try await store.retrieve() == nil)
    }

    @Test("A user loader reads the user everywhere the stack needs one")
    func userLoader() async throws {
        let api = FakeTokenAPI()
        let client = LaravelClient(configuration: .withoutRetries(baseURL), transport: api)
        let auth = AuthStack<Account>(client: client, credentialStore: InMemoryCredentialStore()) { client in
            let account: Account = try await client.get("/api/user")
            return Account(id: account.id, displayName: "Loaded \(account.displayName)")
        }
        let loaded = Account(id: 1, displayName: "Loaded Ada")

        let result = try await auth.login(email: "ada@example.com", password: "secret")
        let reloaded = try await auth.manager.currentUser()
        await auth.start()

        // The login response carries a user too; with a loader it is not read.
        #expect(result.user == loaded)
        #expect(reloaded == loaded)
        #expect(auth.session.state == .authenticated(loaded))
        #expect(await api.count("GET", "/api/user") == 3)
    }

    @Test("Installing more than once, even concurrently, leaves a working pipeline")
    func installIsIdempotent() async throws {
        let api = FakeTokenAPI()
        let auth = makeStack(api: api)

        async let first: Void = auth.install()
        async let second: Void = auth.start()
        _ = await (first, second)
        await auth.install()
        try await auth.login(email: "ada@example.com", password: "secret")

        await api.expireToken()
        let _: Event = try await auth.client.get("/api/events/1")
        #expect(await api.count("GET", "/api/events/1") == 2)
        #expect(await api.count("POST", "/api/auth/refresh") == 1)
    }

    @Test("Signing out tells the server, empties the store, and settles the session")
    func logout() async throws {
        let api = FakeTokenAPI()
        let store = InMemoryCredentialStore()
        let auth = makeStack(api: api, store: store)
        try await auth.login(email: "ada@example.com", password: "secret")

        await auth.logout()

        #expect(await api.count("POST", "/api/logout") == 1)
        #expect(try await store.retrieve() == nil)
        #expect(auth.session.state == .unauthenticated)
    }
}
