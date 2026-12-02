# Changelog

## 0.4.0

Client generation moves to Apple's swift-openapi-generator, and from any
OpenAPI 3.0 or 3.1 document. The PHP generator is removed. The auth stack can
keep a generated user type.

### Added

- **`AuthStack(…, loadUser:)`.** A loader that reads the signed-in user,
  replacing the decoding of `userEndpoint` to restore and reload the session and
  the user in sign-in responses. With it, the session's user can be a type
  `swift-openapi-generator` wrote, read through the generated client.
  `AuthManager` takes the same parameter. See
  [Generating a client](Documentation/CODE_GENERATION.md#authentication-routes).
- **`WrappedError`.** An error that stands for another; the generated client's
  `ClientError` conforms. `AuthSession` judges a failed user load by the error
  inside, so a rejected token signs out through the generated client too.

- **`LaravelMobileKitOpenAPI`.** `LaravelClientTransport` sends a client
  `swift-openapi-generator` wrote through a `LaravelClient`: the token `AuthStack`
  keeps, refresh and one retry on `401`, the retry policy, middleware, and the
  idempotency key apply to generated calls. Every status reaches the generated
  client, so documented errors arrive as typed cases, including a `422` the
  validation middleware claimed. `Configuration.laravel` decodes Laravel's
  microsecond timestamps, which the generator's default rejects.
  `ClientError.laravelError` unwraps a transport failure. A separate product,
  not in the umbrella. See [Generating a client](Documentation/CODE_GENERATION.md).

### Fixed

- **Restoring a revoked token without a refresh strategy settled on
  `.unverified`**, the state for a network failure, after the credential had
  already been discarded. It now settles on `.unauthenticated`.
- **`LaravelMobileKitCore.version`** reported `0.1.0`; it is the release's
  version again.
- **CI** ran the pinned generator, which needs Swift 6.2, on the runner's
  default Swift 6.1. It now selects the newest Xcode on the image.

### Documentation

- **A `401` through the generated client.** With an `AuthStack`, a token that
  cannot be renewed makes the call throw `ClientError` with
  `AuthError.sessionExpired` underneath; it does not arrive as `.unauthorized`,
  as [Generating a client](Documentation/CODE_GENERATION.md) said it would.

### Removed

- **`php artisan mobile:generate`** and the Composer package in
  `LaravelPackage/`. The document comes from Scramble's own
  `php artisan scramble:export`, or any other source; nothing from the kit is
  installed on the server. Generated code changes shape: operations return an
  `Output` enum per documented response rather than the model, paginators are
  their own types rather than `Page`, and a response wrapped in `data` keeps
  the wrapper. Regenerate, and update call sites — see
  [Generating a client](Documentation/CODE_GENERATION.md).

## 0.3.0

Token authentication in one value, queries that repeat a name, and a generator
that writes a Swift client from the Laravel app's OpenAPI document. One change
is source-breaking: `query:` parameters take `QueryParameters`.

### Added

- **Client generation.** `php artisan mobile:generate`, from the new Composer
  package in [`LaravelPackage/`](LaravelPackage), writes Swift models and
  endpoints from the OpenAPI document Scramble produces. Paginators become
  `Page`, single resources are unwrapped from `data`, `422`s and `401`s are left
  to the kit, `/api/user` becomes the `User` for `AuthStack<User>`, and
  `--check` fails CI when the client is out of date. The client generated for
  the test fixture is compiled and run against it, and the generator is also
  tested against a third-party starter kit,
  [grazulex/laravel-api-kit](https://github.com/Grazulex/laravel-api-kit), with
  versioned routes and a `{success, message, data}` response helper. See
  [Generating a client](Documentation/CODE_GENERATION.md). Not yet on Packagist.
- `AuthManager.resendEmailVerification(fields:)` and the `SanctumSPAAuth`
  equivalent send a body, for an API whose resend route asks which account —
  `["email": email]`. Without fields nothing is sent, as before.
- `AuthConfiguration.signInEndpoints`: login, registration and the
  identity-token exchange.
- **`AuthStack`.** Token authentication wired in one value: the token provider,
  `AuthMiddleware`, single-flight refresh on `401`, `AuthSession` and
  `AuthManager`, sharing one store and one configuration. Creating it is
  synchronous; `start()` registers the pipeline and restores the session.
  `TokenRefreshStrategy` says how a token is renewed — `.none`,
  `.endpoint(field:client:)`, or `.custom`. The pieces stay public for apps
  that compose them by hand. See [Authentication](Documentation/AUTHENTICATION.md).
- **`QueryParameters`.** A query string that may repeat a name, which a
  dictionary could not: `["ids[]": "1", "ids[]": "2"]`, or
  `appending("ids", values:)`.
- `RetryDecider.shouldRetry(_:request:sent:attempt:)` hands a decider the
  `URLRequest` the failed attempt sent. It defaults to the existing method, so
  current deciders are unaffected.
- **Instructions for AI coding agents** in [`Agents/`](Agents): a guide — also
  a Claude Code skill — that has an agent build on the kit rather than write
  its own networking layer, and a snippet for a project's `AGENTS.md`. Its
  examples are compiled in `Examples/Snippets`.
- A `LICENSE` file. The kit is MIT-licensed.

### Changed

- **Source-breaking:** every `query:` parameter, and `Request.query`, is now
  `QueryParameters?` rather than `[String: String]?`. A dictionary literal at
  the call site compiles unchanged; a dictionary held in a variable is wrapped —
  `query: QueryParameters(filters)`.
- `AuthRefreshRetryDecider` gained a `transport:` parameter and no longer
  refreshes for a `401` whose token has already been replaced: the request is
  retried with the newer token. `TokenRefreshCoordinator.refreshIfNeeded` takes
  the rejected token as `rejecting:` for the same purpose.
- CI runs the integration and starter-kit suites against Laravel 12 and 13,
  rather than 12 alone.
- `LaravelClient.configuration` is `nonisolated`, so it can be read without
  `await`.
- `currentUser()`, and the session's check on launch, read the user from `data`
  when the user endpoint wraps it — an API Resource, or a response helper's
  `{"success": true, "message": "…", "data": {…}}` — and from the top level
  otherwise. A custom `loadUser:` was needed for this before.

### Fixed

- **A wrong password reported as `AuthError.sessionExpired`.** An API that
  answers a failed login with `401` rather than `422` had the refresh decider
  treat it as a rejected token: the session was ended and the caller saw
  `sessionExpired`. A `401` from a sign-in route now reaches the caller as the
  `LaravelError` it is. `AuthRefreshRetryDecider` takes the routes as
  `signInPaths:`; `AuthStack` passes them.
- The test fixture's `POST /api/events` answered `is_published: null` for an
  event the same API later reports as published, because the model never saw
  the column default. Found by running the generated client against it.
- **`TokenRefreshCoordinator` could run two refreshes at once after
  `invalidate()`.** A caller whose refresh had been cancelled cleared the
  coordinator's in-flight task when it resumed — including a newer refresh
  started in the meantime, which later callers then failed to join.
- **A cancelled refresh could still store its credential.** Cancellation is
  cooperative, so a refresh call that ignored it went on to write the token of
  a user who had just signed out. The coordinator now checks before storing.
- The quick-start sample's views did not observe the session they switch on.

## 0.2.0

The first release with a version anyone can resolve: `0.1.0` was described in
the README but never tagged, so `from: "0.1.0"` could not be satisfied.

### Security

- **`LoggingMiddleware` no longer prints credentials.** `Authorization`,
  `Cookie`, `Set-Cookie` and the other credential-bearing headers are replaced
  with `<redacted>` at every level, and the set is configurable via
  `redactedHeaders:`.
- **Bodies are no longer printed by raising a log level.** `.body` reports
  `<123 bytes>`; printing content now takes a separate `bodies: .unredacted`
  argument, so the dangerous choice is visible at the call site.

### Added

- **Streaming.** `client.stream(_:_:body:query:options:)` returns the response
  body as `AsyncThrowingStream<Data, any Error>`. The status is validated and
  retries are exhausted before the first chunk, so an error body can never
  arrive looking like content. `StreamingTransport` is the capability;
  `URLSessionTransport` conforms, and a transport that cannot stream reports
  `LaravelError.streamingUnsupported` rather than quietly buffering. See
  [Streaming](Documentation/STREAMING.md).
- **Idempotency keys.** `RequestOptions.idempotencyKey` sends
  `Idempotency-Key` — the header name is configurable via
  `LaravelClientConfiguration.idempotencyKeyHeader` — and makes that one request
  retryable whatever its method, which is the trade `POST` is excluded from
  `idempotentMethods` for.
- **Sign in with Apple.** `SignInWithAppleNonce` holds the raw and hashed forms
  and names them after where each one goes.
  `AuthManager.login(identityToken:nonce:provider:extraFields:fieldNames:)`
  performs the exchange. `AuthConfiguration.identityTokenEndpoint` gives it its
  own route when the API has one. Nothing is Apple-specific but the defaults.
- **`Retry-After`.** Honoured in both wire forms, delay-seconds and HTTP-date,
  replacing the backoff schedule when present.
- **Jitter.** `RetryPolicy.jitter` defaults to `.full`, so clients that fail
  together no longer retry together.

### Changed

- `RetryPolicy` gained `jitter` and `maximumRetryAfter`; a server asking for a
  longer wait than `maximumRetryAfter` (60s) ends the retries rather than being
  ignored or obeyed without bound.
- `RetryPolicy.shouldRetry(_:request:)` is the overload the client now uses;
  `shouldRetry(_:method:)` remains.
- `LaravelError` gained `.streamingUnsupported`.

### Fixed

- **`KeychainCredentialStore` was not safe to use concurrently**, which its
  protocol promises. It shared a `JSONEncoder` and `JSONDecoder` across callers;
  coders are now created per call.
- **`KeychainCredentialStore.store()` could lose a write.** It did
  `SecItemDelete` then `SecItemAdd`, two steps that are not atomic, so two
  writers could both delete, both add, and leave one failing with
  `errSecDuplicateItem` having stored nothing. No lock could fix it — an app and
  its extensions share one access-group item, so the racing writer is usually in
  another process. It now adds first and updates on collision.

### Notes

`CredentialTokenProvider` reads the store on every call and holds no copy; that
behaviour is now covered by tests, because caching there would strand an app's
extensions on a token the server has stopped accepting.
