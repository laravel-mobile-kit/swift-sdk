import Foundation
import Testing

import LaravelMobileKitAuth
import LaravelMobileKitCore

private actor Counter {
    private(set) var value = 0

    func increment() -> Int {
        value += 1
        return value
    }
}

/// Polls until `condition` holds, so a test waits on state rather than on time.
private func eventually(_ condition: @Sendable () async -> Bool) async -> Bool {
    for _ in 0 ..< 2000 {
        if await condition() { return true }
        try? await Task.sleep(nanoseconds: 1_000_000)
    }
    return false
}

/// A decider that reports what the failed attempt sent.
private actor SentRecorder: RetryDecider {
    private(set) var authorizations: [String?] = []
    private(set) var sawRequest = false

    func shouldRetry(_ error: LaravelError, request: Request, attempt: Int) async throws -> Bool {
        false
    }

    func shouldRetry(
        _ error: LaravelError,
        request: Request,
        sent: URLRequest?,
        attempt: Int
    ) async throws -> Bool {
        sawRequest = sent != nil
        authorizations.append(sent?.value(forHTTPHeaderField: "Authorization"))
        return false
    }
}

@Suite("Token refresh — stale tokens and invalidation")
struct TokenRefreshStalenessTests {
    let baseURL = URL(string: "https://api.example.com")!

    private func unauthorized() -> LaravelError {
        .httpError(
            HTTPError(
                statusCode: 401,
                data: nil,
                response: HTTPURLResponse(
                    url: baseURL,
                    statusCode: 401,
                    httpVersion: "HTTP/1.1",
                    headerFields: nil
                )!
            )
        )
    }

    private func request(bearing token: String?) -> URLRequest {
        var request = URLRequest(url: baseURL.appendingPathComponent("api/events/1"))
        if let token {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        return request
    }

    // MARK: - What the decider is told

    @Test("A decider is handed the request as it left the client, middleware applied")
    func deciderSeesTheSentRequest() async throws {
        let store = InMemoryCredentialStore(credential: AuthCredential(accessToken: "old"))
        let client = LaravelClient(
            configuration: .withoutRetries(baseURL),
            transport: MockTransport(statusCodes: [401])
        )
        let recorder = SentRecorder()
        await client.use(.auth(CredentialTokenProvider(store: store)))
        await client.use(retryDecider: recorder)

        await #expect(throws: LaravelError.self) {
            let _: Event = try await client.get("/api/events/1")
        }
        #expect(await recorder.sawRequest)
        #expect(await recorder.authorizations == ["Bearer old"])
    }

    // MARK: - A 401 that arrives after the refresh

    @Test("A 401 for a token already replaced is retried without a second refresh")
    func straggler401DoesNotRefreshAgain() async throws {
        let store = InMemoryCredentialStore(
            credential: AuthCredential(accessToken: "old", refreshToken: "refresh")
        )
        let refreshes = Counter()
        let coordinator = TokenRefreshCoordinator(credentialStore: store) { credential in
            let number = await refreshes.increment()
            return AuthCredential(accessToken: "fresh-\(number)", refreshToken: credential.refreshToken)
        }
        let decider = AuthRefreshRetryDecider(coordinator: coordinator)
        let original = Request(method: .get, path: "/api/events/1")

        // Two requests left with "old". The first 401 refreshes; the second
        // arrives only after that refresh has finished.
        let first = try await decider.shouldRetry(
            unauthorized(), request: original, sent: request(bearing: "old"), attempt: 0
        )
        let straggler = try await decider.shouldRetry(
            unauthorized(), request: original, sent: request(bearing: "old"), attempt: 0
        )

        #expect(first)
        #expect(straggler)
        #expect(await refreshes.value == 1)
        #expect(try await store.retrieve()?.accessToken == "fresh-1")
    }

    @Test("A 401 for the token still in the store refreshes it")
    func currentTokenIsRefreshed() async throws {
        let store = InMemoryCredentialStore(
            credential: AuthCredential(accessToken: "old", refreshToken: "refresh")
        )
        let refreshes = Counter()
        let coordinator = TokenRefreshCoordinator(credentialStore: store) { credential in
            let number = await refreshes.increment()
            return AuthCredential(accessToken: "fresh-\(number)", refreshToken: credential.refreshToken)
        }

        try await coordinator.refreshIfNeeded(rejecting: "old")
        try await coordinator.refreshIfNeeded(rejecting: "fresh-1")

        #expect(await refreshes.value == 2)
    }

    @Test("A replaced token that has itself expired is refreshed, not handed back")
    func expiredReplacementIsRefreshed() async throws {
        let store = InMemoryCredentialStore(
            credential: AuthCredential(
                accessToken: "newer",
                refreshToken: "refresh",
                expiresAt: Date().addingTimeInterval(-60)
            )
        )
        let refreshes = Counter()
        let coordinator = TokenRefreshCoordinator(credentialStore: store) { credential in
            _ = await refreshes.increment()
            return AuthCredential(accessToken: "fresh", refreshToken: credential.refreshToken)
        }

        let credential = try await coordinator.refreshIfNeeded(rejecting: "old")

        #expect(credential.accessToken == "fresh")
        #expect(await refreshes.value == 1)
    }

    @Test("A request that carried no token always refreshes")
    func unknownTokenRefreshes() async throws {
        let store = InMemoryCredentialStore(
            credential: AuthCredential(accessToken: "old", refreshToken: "refresh")
        )
        let refreshes = Counter()
        let coordinator = TokenRefreshCoordinator(credentialStore: store) { credential in
            _ = await refreshes.increment()
            return AuthCredential(accessToken: "fresh", refreshToken: credential.refreshToken)
        }
        let decider = AuthRefreshRetryDecider(coordinator: coordinator)

        let retried = try await decider.shouldRetry(
            unauthorized(),
            request: Request(method: .get, path: "/api/events/1"),
            sent: request(bearing: nil),
            attempt: 0
        )

        #expect(retried)
        #expect(await refreshes.value == 1)
    }

    // MARK: - Invalidation

    @Test("A refresh started after invalidate() stays the one in flight")
    func invalidatedCallerDoesNotForgetTheNewRefresh() async throws {
        let store = InMemoryCredentialStore(
            credential: AuthCredential(accessToken: "old", refreshToken: "refresh")
        )
        let refreshes = Counter()
        let (gate, open) = AsyncStream<Void>.makeStream()
        let coordinator = TokenRefreshCoordinator(credentialStore: store) { credential in
            if await refreshes.increment() == 1 {
                // The first refresh hangs until it is cancelled.
                try await Task.sleep(nanoseconds: 30_000_000_000)
            } else {
                for await _ in gate { break }
            }
            return AuthCredential(accessToken: "fresh", refreshToken: credential.refreshToken)
        }

        let cancelled = Task { try await coordinator.refreshIfNeeded() }
        #expect(await eventually { await refreshes.value == 1 })

        await coordinator.invalidate()
        let second = Task { try await coordinator.refreshIfNeeded() }
        #expect(await eventually { await refreshes.value == 2 })

        // The first caller has now resumed and cleaned up after itself. The
        // second refresh is still running, and the coordinator must know it.
        _ = await cancelled.result
        #expect(await coordinator.isRefreshing)

        let joiner = Task { try await coordinator.refreshIfNeeded() }
        try await Task.sleep(nanoseconds: 20_000_000)
        open.finish()

        #expect(try await second.value.accessToken == "fresh")
        #expect(try await joiner.value.accessToken == "fresh")
        #expect(await refreshes.value == 2)
        #expect(await coordinator.isRefreshing == false)
    }

    @Test("A refresh that ignores cancellation still cannot store its credential")
    func cancelledRefreshStoresNothing() async throws {
        let store = InMemoryCredentialStore(
            credential: AuthCredential(accessToken: "old", refreshToken: "refresh")
        )
        let refreshes = Counter()
        let (gate, open) = AsyncStream<Void>.makeStream()
        let coordinator = TokenRefreshCoordinator(credentialStore: store) { credential in
            _ = await refreshes.increment()
            // Deliberately deaf to cancellation, as a careless closure would be.
            for await _ in gate { break }
            return AuthCredential(accessToken: "fresh", refreshToken: credential.refreshToken)
        }

        let refresh = Task { try await coordinator.refreshIfNeeded() }
        #expect(await eventually { await refreshes.value == 1 })

        // Sign out: the coordinator is invalidated and the credential removed.
        await coordinator.invalidate()
        try await store.delete()
        open.finish()

        await #expect(throws: CancellationError.self) { try await refresh.value }
        #expect(try await store.retrieve() == nil)
    }
}
