---
name: laravel-mobile-kit
description: Build or change an iOS/Swift app that talks to a Laravel API. Use whenever the task involves Swift networking against a Laravel backend — sign-in, tokens, sessions, 401s, validation errors, pagination, file uploads, API versioning — or when a Laravel project needs a native iOS client. Read before writing any URLSession, Keychain, or JSON-decoding code for such an app.
---

# Laravel Mobile Kit — rules for agents

You are building a native iOS app for an existing Laravel API. The person you
are working for most likely knows Laravel well and Swift barely or not at all.
They cannot review your Swift for subtle mistakes, so the networking layer must
come from a library that has already been verified against real Laravel
applications: **Laravel Mobile Kit** (`import LaravelMobileKit`).

Your job is the app. The kit's job is HTTP, authentication, token storage,
refresh, Laravel's validation errors, pagination, and uploads.

## Hard rules

1. **Do not write a networking layer.** No `URLSession` calls, no hand-built
   `URLRequest`s, no custom API-client class wrapping them. Every request goes
   through `LaravelClient`.
2. **Do not store credentials yourself.** No `UserDefaults`, no files, no
   `@AppStorage` for tokens. `KeychainCredentialStore` is the only place a
   token lives.
3. **Do not handle `401` or refresh tokens yourself.** `AuthStack` does it,
   once, for any number of concurrent requests.
4. **Do not parse a `422` body by hand.** Register `.validationErrors` and catch
   `LaravelValidationError`.
5. **Do not build `?page=` or `?cursor=` URLs.** Use `client.page`,
   `client.nextPage(after:)`, or `client.pages(of:at:)`.
6. **Do not change the Laravel API to suit the app, and do not add a server
   package for the kit.** There is none. If the API is genuinely missing
   something the app needs (see "When the API is missing something"), say so
   and propose an ordinary Laravel change; do not make it silently.
7. **Do not invent endpoints or field names.** Read them from the Laravel
   project (next section). If you cannot see the Laravel project, ask.

If a task seems to require breaking one of these, stop and explain why before
doing it.

## Step 0 — read the Laravel project first

Before writing Swift, find out what the API actually is. In the Laravel
repository:

| Look at | To learn |
| --- | --- |
| `routes/api.php` (and `php artisan route:list --path=api`) | Every endpoint, its method, its middleware, whether paths are versioned (`/api/v1/…`) |
| The login controller / `routes/auth.php` | **Which kind of authentication** — see the table below |
| `app/Http/Requests/*` | Request field names and validation rules — these are the names you send and the keys of validation errors |
| `app/Http/Resources/*` | The exact JSON shape of each response, including whether it is wrapped in `data` |
| Controllers: `paginate()`, `simplePaginate()`, `cursorPaginate()` | Which endpoints return pages |
| `config/sanctum.php`, `config/auth.php`, `composer.json` | Sanctum, Passport, Breeze |

Decide the authentication path from what you find:

| The API does this | Use |
| --- | --- |
| Login returns a token (`token`, `access_token`, `plain_text_token`); requests send `Authorization: Bearer …`. Sanctum personal access tokens, Passport, or a hand-written controller. | `AuthStack` — "Token authentication" below |
| Login returns `204`/no token and sets a session cookie; there is a `/sanctum/csrf-cookie` route. This is what `breeze:install api` generates. | `LaravelClient.sanctumSPA` — "Cookie sessions" below |
| A fixed API key, no user sign-in | `StaticTokenProvider` + `.auth(provider)` |

Write down the endpoints and shapes you found in your plan before you write
code. Field names in Laravel are `snake_case`; in Swift models they are
`camelCase`, and the kit converts between them for you.

## Installation

Swift Package Manager, product `LaravelMobileKit`:

```swift
.package(url: "https://github.com/laravel-mobile-kit/swift-sdk.git", from: "0.3.0")
// target dependency:
.product(name: "LaravelMobileKit", package: "swift-sdk")
```

Requires iOS 15+, Swift 6. `AuthStack` and `QueryParameters` need 0.3.0 or
later. In an Xcode project, the human adds the package through **File → Add
Package Dependencies…**; tell them the URL and the product name rather than
editing `project.pbxproj` by hand.

## The composition — write this once

One place in the app owns the client and the auth stack. Everything else
receives them.

```swift
import Combine
import LaravelMobileKit

@MainActor
final class AppEnvironment: ObservableObject {
    let client: LaravelClient
    let auth: AuthStack<AppUser>

    var session: AuthSession<AppUser> { auth.session }

    private var hasStarted = false
    private var sessionChanges: AnyCancellable?

    init() {
        let client = LaravelClient(baseURL: URL(string: "https://api.example.com")!)
        self.client = client
        self.auth = AuthStack<AppUser>(
            client: client,
            credentialStore: KeychainCredentialStore(service: "com.example.app"),
            refresh: .none      // .endpoint() when the API issues refresh tokens
        )
        // Views observe this object; republish the session's changes as its own.
        sessionChanges = auth.session.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
    }

    /// Call once, from the root view's `.task`, before any request.
    func start() async {
        guard !hasStarted else { return }
        hasStarted = true
        await client.use(.validationErrors)
        await auth.start()
    }
}
```

```swift
@main
struct ExampleApp: App {
    @StateObject private var environment = AppEnvironment()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(environment)
                .task { await environment.start() }
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var environment: AppEnvironment

    var body: some View {
        switch environment.session.state {
        case .unknown, .restoring: ProgressView()
        case .unauthenticated: LoginView()
        case let .authenticated(user): HomeView(user: user)
        case .unverified: OfflineRetryView()   // credential kept; offer "Try again" → session.restore()
        }
    }
}
```

Handle all four states. `.unverified` means a credential exists but the server
could not be reached; do **not** treat it as signed out.

`KeychainCredentialStore(service:)` takes the app's bundle identifier.

## Token authentication

```swift
// Sign in. Sanctum's documented token route requires `device_name`.
try await environment.auth.login(email: email, password: password, deviceName: "iPhone")

// Any other shape the login route expects:
try await environment.auth.login(fields: ["username": name, "pin": pin])

try await environment.auth.register(fields: [
    "name": name, "email": email,
    "password": password, "password_confirmation": password,
])

await environment.auth.logout()     // tells the server, clears the Keychain, updates the session
```

Fields are sent exactly as written — use the Laravel names (`device_name`,
`password_confirmation`).

Routes that differ from Laravel's defaults (`/api/login`, `/api/register`,
`/api/logout`, `/api/user`, `/api/auth/refresh`) go in the configuration:

```swift
AuthStack<AppUser>(
    client: client,
    credentialStore: store,
    configuration: AuthConfiguration(
        loginEndpoint: "/api/auth/token",
        userEndpoint: "/api/me"
    ),
    refresh: .none
)
```

`refresh:` —

- `.none`: the API issues no refresh token (plain Sanctum). A `401` ends the
  session.
- `.endpoint()`: the API exchanges `refresh_token` at
  `configuration.refreshEndpoint`.
- `.custom { credential in … }`: anything else.

The login response is read by `AuthResponseMapper.laravel`, which understands
`token` / `access_token` / `plain_text_token`, optional `refresh_token`,
`expires_at` / `expires_in`, a `user` object, and a `data` wrapper around any of
it. Only write a custom mapper if the response uses other names.

## Cookie sessions (Breeze API / Sanctum SPA)

No Keychain, no `AuthStack` — the session cookie is the credential.

```swift
let client = await LaravelClient.sanctumSPA(baseURL: baseURL)
await client.use(.validationErrors)

let session = SanctumSPASession<AppUser>(client: client)
let auth = SanctumSPAAuth<AppUser>(client: client, session: session)

await session.restore()
try await auth.login(email: email, password: password)
await auth.logout()
```

`session.state` is the same `AuthState` as above. The Laravel side must list the
API's own host in `SANCTUM_STATEFUL_DOMAINS`; if login succeeds but the next
request is `401`, that is the cause — tell the human, do not work around it.

## If the project has a generated client

Look for an `openapi.json` (or `.yaml`) next to an
`openapi-generator-config.yaml`, and the `OpenAPIGenerator` plugin on the
target — or checked-in files starting with
`// Generated by swift-openapi-generator`. If they exist:

- Build the client on the kit:
  `Client(serverURL: try Servers.Server1.url(), configuration: .laravel, transport: LaravelClientTransport(client))`.
  Never pass a `URLSessionTransport`: it bypasses the auth stack.
- Call endpoints through it — `try await api.listEvents().ok.body.json` — and
  use its types. Do not write a model or a request by hand for an endpoint it
  covers. Handle documented error cases — `.unprocessableContent`,
  `.notFound` — by switching on the output.
- **Never edit generated files.** When the API changes, export the document
  again (`php artisan scramble:export`) and rebuild; the exact invocation is in
  the project's CI or README.
- Sign-in, registration, refresh and logout go through `AuthStack`, not the
  generated client. Use a hand-written user type for `AuthStack<User>`.
- If a generated type fails to decode a real response, or a success arrives as
  `.undocumented`, the OpenAPI document is wrong, not the Swift. Fix it on the
  Laravel side — usually `@status` and `@body` PHPDoc tags on the `return`, or
  a model `$attributes` default — and regenerate. See
  `Documentation/CODE_GENERATION.md` in the kit.

If the project does not have one and the API has many endpoints, suggest it to
the human before writing dozens of models by hand.

## Models

Plain `Codable` structs. No `CodingKeys` for `snake_case`, no date strategies:
`starts_at` decodes into `startsAt`, and Laravel's date formats decode into
`Date`.

```swift
struct Event: Codable, Hashable, Sendable, Identifiable {
    let id: Int
    let title: String
    let startsAt: Date?
}
```

Mirror the API Resource exactly. Make a property optional only if the resource
can omit it or return `null`.

A single API Resource is wrapped in `data` (`{"data": {…}}`) unless the Laravel
app calls `JsonResource::withoutWrapping()`. Decode the wrapper explicitly:

```swift
struct Resource<Value: Decodable & Sendable>: Decodable, Sendable {
    let data: Value
}

let event = try await (client.get("/api/events/1") as Resource<Event>).data
```

Paginated endpoints need no wrapper — `Page` reads both shapes.

## Requests

```swift
let events: [Event] = try await client.get("/api/events")
let event: Event = try await client.post("/api/events", body: draft)
let updated: Event = try await client.patch("/api/events/\(id)", body: changes)
let _: EmptyResponse = try await client.delete("/api/events/\(id)")   // 204

// Query strings. A name may repeat; Laravel reads `ids[]` as an array.
let filtered: [Event] = try await client.get(
    "/api/events",
    query: ["filter[status]": "open", "ids[]": "1", "ids[]": "2"]
)
```

The result type is inferred from the annotation; always write it. Bodies are any
`Encodable`; property names are sent as `snake_case`.

## Validation errors → form fields

With `.validationErrors` registered, a `422` throws `LaravelValidationError`.
Its keys are the Laravel field names from the Form Request.

```swift
@State private var validation: LaravelValidationError?

func save() async {
    do {
        validation = nil
        let _: Event = try await client.post("/api/events", body: draft)
    } catch let error as LaravelValidationError {
        validation = error
    } catch {
        message = error.localizedDescription
    }
}

// In the form:
TextField("Title", text: $title)
if let message = validation?.firstError(for: "title") {
    Text(message).font(.caption).foregroundStyle(.red)
}
```

Show the server's messages; do not re-implement the validation rules in Swift.
Catch `LaravelValidationError` **before** the generic `catch`.

## Pagination

```swift
@MainActor
final class EventsModel: ObservableObject {
    @Published private(set) var events: [Event] = []
    private var latest: Page<Event>?

    func loadMore(using client: LaravelClient) async throws {
        let page: Page<Event>? = if let latest {
            try await client.nextPage(after: latest)
        } else {
            try await client.page("/api/events", query: ["per_page": "20"])
        }
        guard let page else { return }
        latest = page
        events += page.items
    }
}
```

Works for `paginate()`, `simplePaginate()`, `cursorPaginate()`, and resource
collections alike. `page.hasNextPage` says whether to show a "load more" row.

If page two ignores `per_page` or a filter, the Laravel controller is missing
`->withQueryString()` on the paginator. That is a server fix; report it.

## Uploads

```swift
let response: AvatarResponse = try await client.upload(
    jpegData,
    to: "/api/avatar",
    fieldName: "avatar",            // the name the Form Request validates
    fileName: "avatar.jpg",
    fields: ["caption": caption]
) { progress in
    Task { @MainActor in fraction = progress.fractionCompleted ?? 0 }
}
```

The progress callback runs off the main actor; hop before touching UI state.
For large files uploaded straight to S3 through a presigned URL, use
`client.directUploader()`.

## Errors

Everything the kit throws from a request is one of:

| Catch | When |
| --- | --- |
| `LaravelValidationError` | `422` with Laravel's `message` + `errors` |
| `AuthError.sessionExpired` | A `401` that could not be recovered. The session has already moved to `.unauthenticated`; the root view shows sign-in. Do not present another alert. |
| `LaravelError` | Everything else: `.isNotFound`, `.isForbidden`, `.isServerError`, `.isTimeout`, `.isCancelled`, `.statusCode`, `.httpError?.bodyText` |

Ignore `.isCancelled` — it means a view went away, not that something failed.
Never retry in a loop yourself: idempotent requests are already retried with
backoff, and `POST` deliberately is not.

## API versioning

If business routes live under `/api/v1/…` while auth stays at `/api/login`,
register the middleware and keep call sites unversioned:

```swift
await client.use(.apiVersion(.v1))
try await client.get("/api/events")     // → /api/v1/events; /api/login is left alone
```

If the auth routes are non-default, pass the same `AuthConfiguration`:
`APIVersionMiddleware(version: .v1, excluding: authConfiguration)`.

## Running against a local Laravel

- **Simulator:** `http://127.0.0.1:8000` reaches `php artisan serve` on the Mac.
- **Real device:** the Mac's LAN address, and Laravel started with
  `php artisan serve --host 0.0.0.0`.
- iOS blocks plain `http://` by default. For local development only, the app's
  `Info.plist` needs `NSAppTransportSecurity` → `NSAllowsLocalNetworking = YES`.
  Never add `NSAllowsArbitraryLoads`, and never ship an `http://` production
  URL.
- Keep the base URL in one place, switched by build configuration.

## Testing what you wrote

Do not hit the network in unit tests. `LaravelClient` takes a transport, and the
credential store has an in-memory twin:

```swift
actor StubTransport: HTTPTransport {
    let status: Int
    let json: String

    init(status: Int = 200, json: String) {
        self.status = status
        self.json = json
    }

    func execute(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        (
            Data(json.utf8),
            HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        )
    }
}

let client = LaravelClient(
    baseURL: URL(string: "https://api.test")!,
    transport: StubTransport(json: #"[{"id":1,"title":"Launch","starts_at":null}]"#)
)
let store = InMemoryCredentialStore()
```

Use JSON copied from the real API (`curl` it, or read the Resource) as the stub
body, so a model that does not match the API fails in a test rather than on a
phone.

## When the API is missing something

These are the usual gaps. Each is an ordinary Laravel change; propose it to the
human, and make it only with their agreement.

| Symptom | Laravel-side cause |
| --- | --- |
| No route returns a token | The app needs a token endpoint — Sanctum's `createToken($request->device_name)->plainTextToken` in a login controller |
| Validation failures arrive as HTML or a redirect | The request did not send `Accept: application/json`. The kit sends it by default — check nobody replaced `defaultHeaders` |
| Page two loses filters | `->withQueryString()` missing on the paginator |
| Cookie login works, next request is `401` | Host missing from `SANCTUM_STATEFUL_DOMAINS` |
| `401` on every request with a valid token | Route is not behind `auth:sanctum`, or the guard is wrong |

## Before you say you are done

- [ ] The app builds with no warnings from your code.
- [ ] No `URLSession`, `URLRequest`, `UserDefaults`-stored token, or hand-parsed
      error body anywhere in what you wrote.
- [ ] Every endpoint and field name you used exists in the Laravel project.
- [ ] If there is a generated client, you used it through
      `LaravelClientTransport`, did not edit it, and its OpenAPI document is
      current.
- [ ] All four `AuthState` cases are handled in the root view.
- [ ] Forms show `LaravelValidationError` messages per field.
- [ ] Models are tested against JSON taken from the real API.
- [ ] You told the human, in Laravel terms, about anything the API needs
      changed and anything they must do in Xcode themselves (adding the package,
      signing, `Info.plist`).

## Going further

The kit's `Documentation/` folder has a guide per topic — `AUTHENTICATION.md`,
`PAGINATION.md`, `UPLOADS.md`, `ERROR_HANDLING.md`, `VERSIONING.md`,
`MIDDLEWARE.md`, `STREAMING.md` — and `API_REFERENCE.md` lists every public
type. Read the relevant one before reaching for anything not shown here.
