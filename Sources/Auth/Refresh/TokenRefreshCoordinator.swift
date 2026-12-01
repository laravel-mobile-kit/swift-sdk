import Foundation

/// Runs one token refresh at a time.
///
/// Several requests failing with `401` at once must produce a single refresh,
/// not one per request. Callers that arrive while a refresh is running join it
/// and receive its result — the actor is what makes that deterministic.
///
/// The refresh call itself is supplied by the app, because there is no single
/// Laravel refresh contract: Sanctum commonly issues no refresh token at all,
/// Passport uses an OAuth token endpoint, and custom APIs do their own thing.
///
/// ```swift
/// let coordinator = TokenRefreshCoordinator(credentialStore: keychain) { credential in
///     // Use a client WITHOUT the 401 decider, so a failing refresh cannot loop.
///     let response: TokenResponse = try await refreshClient.post(
///         "/api/auth/refresh",
///         body: ["refresh_token": credential.refreshToken]
///     )
///     return response.credential
/// }
/// ```
///
/// ## Behaviour
///
/// - **Eligible requests**: whichever the ``RetryDecider`` retries — the kit's
///   decider retries a request that failed with `401`, once.
/// - **One refresh**: concurrent callers share the in-flight refresh. A `401`
///   that arrives *after* a refresh finished — a slow request that left with
///   the old token — does not start another, provided the caller says which
///   token was rejected: the store already holds a newer one, and that is
///   returned as it is.
/// - **Loop protection**: the refresh closure must not use a client carrying
///   the 401 decider, and Core caps decider-driven retries per request.
/// - **Failure**: the error is rethrown to every waiter, and the caller decides
///   what it means for the session.
/// - **Logout during refresh**: ``invalidate()`` cancels the in-flight refresh;
///   waiters see cancellation rather than a credential the user just discarded,
///   and a refresh started afterwards is tracked on its own.
public actor TokenRefreshCoordinator {
    /// Exchanges the current credential for a fresh one.
    public typealias Refresh = @Sendable (AuthCredential) async throws -> AuthCredential

    private let credentialStore: any CredentialStore
    private let performRefresh: Refresh
    private var refreshTask: Task<AuthCredential, any Error>?
    /// Identifies the refresh `refreshTask` belongs to.
    ///
    /// A caller clears the task only if it is still the one it started: after
    /// ``invalidate()`` a newer refresh may be in flight, and forgetting that
    /// one would let a second refresh start alongside it.
    private var generation = 0

    public init(
        credentialStore: any CredentialStore,
        refresh: @escaping Refresh
    ) {
        self.credentialStore = credentialStore
        self.performRefresh = refresh
    }

    /// Whether a refresh is currently running.
    public var isRefreshing: Bool { refreshTask != nil }

    /// Refreshes the stored credential, joining a refresh already in progress.
    ///
    /// - Parameter rejectedToken: The access token the server just refused,
    ///   when the caller knows it. If the store already holds a different,
    ///   unexpired token, that one is returned and nothing is refreshed: the
    ///   rejection was for a token that has been replaced since. Pass `nil` to
    ///   refresh unconditionally.
    /// - Returns: The credential to use from now on.
    /// - Throws: ``AuthError/notAuthenticated`` when nothing is stored,
    ///   ``AuthError/noRefreshToken`` when the credential cannot be renewed, or
    ///   whatever the refresh call threw.
    @discardableResult
    public func refreshIfNeeded(rejecting rejectedToken: String? = nil) async throws -> AuthCredential {
        if let refreshTask {
            return try await refreshTask.value
        }

        // The stale-token check runs inside the task, not before it: reading
        // the store suspends, and a second caller arriving during that read has
        // to find a task to join.
        let task = Task { [credentialStore, performRefresh] in
            guard let current = try await credentialStore.retrieve() else {
                throw AuthError.notAuthenticated
            }
            if let rejectedToken, current.accessToken != rejectedToken, !current.isExpired {
                return current
            }
            guard current.refreshToken != nil else {
                throw AuthError.noRefreshToken
            }

            let refreshed = try await performRefresh(current)
            // Cancellation is a request, and the refresh call may not have
            // honoured it: a signed-out user's credential must not come back.
            try Task.checkCancellation()
            try await credentialStore.store(refreshed)
            return refreshed
        }
        generation += 1
        let started = generation
        refreshTask = task

        defer {
            if generation == started { refreshTask = nil }
        }
        return try await task.value
    }

    /// Cancels an in-flight refresh and forgets it.
    ///
    /// Call this when the user signs out: a refresh finishing afterwards would
    /// otherwise re-store a credential the user just discarded.
    public func invalidate() {
        refreshTask?.cancel()
        refreshTask = nil
        generation += 1
    }
}
