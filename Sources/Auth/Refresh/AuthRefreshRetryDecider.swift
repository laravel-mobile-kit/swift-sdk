import Foundation

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

import LaravelMobileKitCore

/// Retries a request once after refreshing a rejected token.
///
/// ```swift
/// await client.use(retryDecider: AuthRefreshRetryDecider(coordinator: coordinator) { _ in
///     await session.logout()
/// })
/// ```
///
/// The retried request is rebuilt by the client, so the ``AuthMiddleware``
/// attaches the freshly refreshed token — the decider itself never touches
/// headers.
///
/// ## Retry rules
///
/// - Only `401` responses are eligible, and not those from `signInPaths`: a
///   login route that answers a wrong password with `401` is judging the
///   credentials sent, not a stored token, so its error reaches the caller.
/// - A `401` for a token the store has already replaced — a slow request that
///   left before another request's refresh landed — is retried with the newer
///   token and refreshes nothing.
/// - One refresh-driven retry per request (`maxAttempts`).
/// - A second `401` means the new token was rejected too: the session is over,
///   `onAuthFailure` runs, and the request fails with ``AuthError/sessionExpired``.
/// - A failed refresh does the same, and the underlying error is handed to
///   `onAuthFailure` so the app can tell "expired" from "server down".
public struct AuthRefreshRetryDecider: RetryDecider {
    private let coordinator: TokenRefreshCoordinator
    private let maxAttempts: Int
    private let transport: AuthTransport
    private let signInPaths: Set<String>
    private let onAuthFailure: (@Sendable (any Error) async -> Void)?

    /// - Parameters:
    ///   - coordinator: Performs the single-flight refresh.
    ///   - maxAttempts: How many times one request may be retried after a
    ///     refresh. One is almost always right.
    ///   - transport: How the ``AuthMiddleware`` attaches the token, so the
    ///     decider can tell which token a failed request carried. Match the
    ///     middleware's; with a custom transport every `401` refreshes.
    ///   - signInPaths: Routes that exchange credentials for a token, such as
    ///     `/api/login`, whose `401` is passed through untouched.
    ///   - onAuthFailure: Runs when the session cannot be renewed — wire it to
    ///     `AuthSession.logout()` to move the UI to a signed-out state.
    public init(
        coordinator: TokenRefreshCoordinator,
        maxAttempts: Int = 1,
        transport: AuthTransport = .bearer,
        signInPaths: Set<String> = [],
        onAuthFailure: (@Sendable (any Error) async -> Void)? = nil
    ) {
        self.coordinator = coordinator
        self.maxAttempts = max(1, maxAttempts)
        self.transport = transport
        self.signInPaths = signInPaths
        self.onAuthFailure = onAuthFailure
    }

    public func shouldRetry(
        _ error: LaravelError,
        request: Request,
        attempt: Int
    ) async throws -> Bool {
        try await shouldRetry(error, request: request, sent: nil, attempt: attempt)
    }

    public func shouldRetry(
        _ error: LaravelError,
        request: Request,
        sent: URLRequest?,
        attempt: Int
    ) async throws -> Bool {
        guard error.isUnauthorized, !signInPaths.contains(request.path) else { return false }

        guard attempt < maxAttempts else {
            // The token was refreshed and the server still says no.
            await onAuthFailure?(AuthError.sessionExpired)
            throw AuthError.sessionExpired
        }

        do {
            _ = try await coordinator.refreshIfNeeded(
                rejecting: sent.flatMap { transport.token(in: $0) }
            )
            return true
        } catch is CancellationError {
            // Logout cancelled the refresh; the session is gone by request.
            throw AuthError.sessionExpired
        } catch {
            await onAuthFailure?(error)
            throw AuthError.sessionExpired
        }
    }
}
