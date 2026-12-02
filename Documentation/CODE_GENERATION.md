# Generating a client

Apple's [swift-openapi-generator](https://github.com/apple/swift-openapi-generator)
writes a typed Swift client from any OpenAPI 3.0 or 3.1 document. The kit's
`LaravelMobileKitOpenAPI` module runs that client through a `LaravelClient`, so
generated calls get everything hand-written ones do: the token `AuthStack`
keeps, a refresh and one retry on `401`, the retry policy, middleware, and
idempotency keys.

Generation is optional. Everything in this repository works with hand-written
`Codable` models; the generator writes them from the API's description, and
keeps them in step with it.

## Where the document comes from

Any OpenAPI 3.0 or 3.1 document works — one the backend team publishes, one
written by hand, or one from a framework that is not Laravel.

For a Laravel app, [Scramble](https://scramble.dedoc.co) produces it from your
routes, Form Requests and API Resources, with no annotations required. Nothing
from this kit is installed on the server:

```sh
composer require --dev dedoc/scramble
php artisan scramble:export --path=../ios/App/openapi.json
```

## Setting up the app

Add the generator's plugin and the kit's OpenAPI module to the target that will
hold the client:

```swift
dependencies: [
    .package(url: "https://github.com/laravel-mobile-kit/swift-sdk.git", from: "0.4.0"),
    .package(url: "https://github.com/apple/swift-openapi-generator", from: "1.14.0"),
],
targets: [
    .target(
        name: "App",
        dependencies: [
            .product(name: "LaravelMobileKit", package: "swift-sdk"),
            .product(name: "LaravelMobileKitOpenAPI", package: "swift-sdk"),
        ],
        plugins: [
            .plugin(name: "OpenAPIGenerator", package: "swift-openapi-generator"),
        ]
    )
]
```

In Xcode, add both packages, the two products to the app target, and
`OpenAPIGenerator` under **Build Phases → Run Build Tool Plug-ins**.

Put `openapi.json` in the target, next to `openapi-generator-config.yaml`:

```yaml
generate:
  - types
  - client
namingStrategy: idiomatic
```

The plugin regenerates the client on every build. To check the generated code
in instead, run the generator's CLI with the same configuration — see
[Keeping it current](#keeping-it-current).

## Using it

```swift
import LaravelMobileKit
import LaravelMobileKitOpenAPI

let client = LaravelClient(baseURL: URL(string: "https://api.example.com")!)
await client.use(.validationErrors)

let auth = AuthStack<AppUser>(
    client: client,
    credentialStore: KeychainCredentialStore(service: "com.example.app")
)
await auth.start()

let api = Client(
    serverURL: try Servers.Server1.url(),
    configuration: .laravel,
    transport: LaravelClientTransport(client)
)

try await auth.login(email: email, password: password)

let events = try await api.listEvents().ok.body.json.data
let event = try await api.showEvent(path: .init(event: 7)).ok.body.json.data
```

Every operation returns an `Output` enum with a case for each documented
response, so the API's own error responses are values to switch on:

```swift
switch try await api.storeEvent(body: .json(.init(title: title, startsAt: date))) {
case .created(let response):
    let event = try response.body.json.data
case .unprocessableContent(let response):
    let errors = try response.body.json.errors.additionalProperties   // ["title": ["…"]]
case .unauthorized:
    // Only on a client without AuthStack — see "Statuses" below.
case .undocumented(let status, _):
    // A status the document does not describe.
}
```

`.ok`, `.created` and the other properties throw when the response is a
different case, for code that only handles the success path.

## What the kit adds

| | Without the kit | With `LaravelClientTransport` |
| --- | --- | --- |
| Authentication | A `ClientMiddleware` you write | The token `AuthStack` attaches |
| An expired token | A `401` case at every call site | Refreshed once, the request retried; the call returns the retried response |
| Transient failures | Not retried | The client's `RetryPolicy` |
| `Idempotency-Key` | Sent | Sent, and makes a `POST` safe to retry |
| Laravel's timestamps (`2026-01-15T10:30:00.000000Z`) | Fail to decode | Decoded by `configuration: .laravel` |
| Logging, versioning, other middleware | Separate | The client's |

Pass `configuration: .laravel` whenever the API is Laravel: the generator's
default date transcoder rejects the microseconds Laravel writes.

## How the transport behaves

**The server URL.** The `LaravelClient`'s `baseURL` decides where requests go.
Of the generated server URL only the path is kept, as a prefix: Scramble writes
the app's `APP_URL` there — `http://localhost:8000/api` — and what the app needs
from it is `/api`. So `baseURL` is the API's origin, `https://api.example.com`,
and one `LaravelClient` serves one host.

**Statuses.** Every response reaches the generated client, whatever its status,
so documented errors arrive as their typed cases. A `422` that
`.validationErrors` turned into a `LaravelValidationError` is handed back as the
response it came from.

The exception is a `401` on a client with an `AuthStack`. The stack handles it
before the generated client sees it: it refreshes the token and retries, and
the call returns the retried response; when the token cannot be renewed — and
without a refresh strategy it never can — the session ends and the call
**throws** `ClientError` with `AuthError.sessionExpired` underneath, instead of
returning `.unauthorized`:

```swift
do {
    let user = try await api.me().ok.body.json.data
} catch let error as ClientError where (error.underlyingError as? AuthError) == .sessionExpired {
    // Signed out already: auth.session.state is .unauthenticated.
}
```

So `.unauthorized` only arrives for the sign-in routes in the stack's
`AuthConfiguration`, whose `401` means a wrong password, and on a client with
no `AuthStack`.

**Failures without a response** — no network, a timeout, cancellation — are
thrown. The generated client wraps them in `ClientError`; `laravelError` unwraps
them:

```swift
catch let error as ClientError {
    if error.laravelError?.isTimeout == true { … }
}
```

**Methods.** `HEAD`, `OPTIONS` and `TRACE` operations throw
`LaravelClientTransport.UnsupportedMethodError` without sending anything.

## Authentication routes

Leave login, registration, refresh and logout to `AuthStack`, or store the
token yourself as shown below: a generated operation alone signs in without
storing it, and the next request would go out unauthenticated. The generator's
`filter` lists the operations to generate:

```yaml
filter:
  tags:
    - Event
    - Upload
  operations:
    - auth.user
```

`AuthStack` decodes its user through the `LaravelClient`, whose snake-case
conversion the generated `CodingKeys` do not expect: multi-word fields of a
generated type — `email_verified_at` — would come back `nil`. To keep the
session's user a generated type, hand the stack a loader that reads it through
the generated client:

```swift
let api = Client(serverURL: try Servers.Server1.url(), configuration: .laravel, transport: LaravelClientTransport(client))

let auth = AuthStack<Components.Schemas.UserResource>(
    client: client,
    credentialStore: KeychainCredentialStore(service: "com.example.app")
) { _ in
    try await api.me().ok.body.json.data
}
```

The loader restores and reloads the session, and runs after `login` and
`register` in place of reading the user out of their response — one more
request per sign-in, and one definition of the user. A `401` it runs into ends
the session like any other: the session looks through `ClientError` to the
error underneath.

To sign in through a generated operation instead — for its typed `422` and
`429` cases — store the token it returns and hand the session the user:

```swift
switch try await api.login(body: .json(credentials)) {
case let .ok(response):
    let issued = try response.body.json.data
    try await auth.credentialStore.store(AuthCredential(accessToken: issued.token))
    auth.session.adopt(user: issued.user)
case let .unprocessableContent(response):
    // …
}
```

## Names

`namingStrategy: idiomatic` turns `event.index` into `eventIndex`. Scramble
numbers an action two routes share — the same controller under `/api` and
`/api/v1` gives `event.index_14` and `event.index_30` — and `nameOverrides`
gives those a name:

```yaml
nameOverrides:
  event.index_14: listEvents
  event.store_19: storeEvent
```

## Keeping it current

The client is only as current as `openapi.json`. Export it again when the API
changes, and fail CI when the copy in the app has fallen behind:

```yaml
- name: The iOS client's OpenAPI document is current
  run: |
    php artisan scramble:export --path=openapi.json
    diff -u ios/App/openapi.json openapi.json
```

`TestApp/scripts/generate-client.sh` in this repository does the same for the
test fixture, and also checks in the generated code it writes with the CLI:

```sh
swift run swift-openapi-generator generate openapi.json \
    --config openapi-generator-config.yaml \
    --output-directory Generated
```

## When the description is wrong

The client is only as accurate as the document, and Scramble infers the
document from code. Where it guesses wrong, the generated type is wrong, and
decoding fails at runtime. Running the generated client against the real
application is the only way to know; this repository does exactly that, and it
found three such places in its own test fixture:

- **A column default the model does not know about.** A freshly created model
  returns `null` for a column the database fills in, while the same row fetched
  later returns the value. Scramble trusts the cast and says `boolean`. The
  usual Laravel fix makes the API consistent as well:

  ```php
  protected $attributes = ['is_published' => true];
  ```

- **A shape Scramble cannot follow**, such as `(object) $request->except(...)`,
  which it reports as a string.
- **A status it does not see.** A body described by hand is documented as `200`,
  whatever the code sends, and the generated client only accepts the documented
  status: a `201` arrives as `.undocumented`.

  Both are described on the `return`:

  ```php
  /**
   * @status 201
   * @body array{path: string, size: int, fields: array<string, string>}
   */
  return response()->json([...], 201);
  ```

## Limits

- Requests are buffered: a streamed request or response body
  (`text/event-stream`, for instance) is collected in full before it is sent or
  returned. Use `client.stream` for those — see [Streaming](STREAMING.md).
- Upload progress is not reported for generated multipart operations. Use
  `client.upload` where a progress bar matters — see [Uploads](UPLOADS.md).
- `Page` and `client.nextPage(after:)` work on hand-written requests; a
  generated paginator is its own type, with the fields the document lists.

The client generated for the fixture is checked in under
`Tests/LaravelMobileKitGeneratedClientTests` and run against the fixture in CI.
See [Testing](TESTING.md).
