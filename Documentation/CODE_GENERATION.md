# Generating a client

`php artisan mobile:generate` writes a Swift client for your API, built on the
kit. It reads the application's OpenAPI document — produced by
[Scramble](https://scramble.dedoc.co) from your routes, Form Requests and API
Resources, with no annotations required — and writes two files: the endpoints,
and the models they return.

Generation is optional. Everything in this repository works with hand-written
`Codable` models; the generator writes the ones you would have written, and
keeps them in step with the API.

## Quick start

In the Laravel application:

```sh
composer require --dev dedoc/scramble laravel-mobile-kit/laravel
php artisan mobile:generate --swift=../ios/App/API
```

> The Composer package lives in [`LaravelPackage/`](../LaravelPackage) and is
> not on Packagist yet. Until it is, require it through a path repository:
>
> ```sh
> composer config repositories.mobile-kit '{"type": "path", "url": "../swift-sdk/LaravelPackage"}'
> composer require --dev dedoc/scramble 'laravel-mobile-kit/laravel:@dev'
> ```

Add the two files to the app target, then:

```swift
let client = LaravelClient(baseURL: baseURL)
await client.use(.validationErrors)

let auth = AuthStack<User>(                       // `User` is generated from /api/user
    client: client,
    credentialStore: KeychainCredentialStore(service: "com.example.app")
)
let api = API(client: client)

try await auth.login(email: email, password: password)

let events = try await api.event.index(query: ["per_page": "20"])   // Page<Event>
let event = try await api.event.show(event: 7)                      // EventResource
let created = try await api.event.store(title: "Launch", startsAt: date)
try await api.event.destroy(event: created.id)
```

Methods are grouped by controller and named after the action:
`EventController@store` becomes `api.event.store(…)`. A route name sets them
when there is one — `events.store` — and a version at its start is dropped:
`v1.me` belongs to its controller's group, `api.auth.me()`.

## What it writes

The output leans on the kit for everything the kit already does, so it stays
small and reads like code you would write by hand.

| In the Laravel app | In the generated client |
| --- | --- |
| `paginate()`, `simplePaginate()`, `cursorPaginate()`, resource collections | `Page<Model>`; `client.nextPage(after:)` fetches the next |
| `new EventResource($event)` | The model itself, unwrapped from `data` |
| A response helper's `{"success": true, "message": "…", "data": …}` | The `data`, unwrapped; `data: null` returns nothing |
| An API Resource or model | A `Decodable, Hashable, Sendable` struct; `Identifiable` when it has an `id` |
| A Form Request or `validate()` | The method's parameters; `required` rules make them non-optional |
| A `file` rule in a multipart request | An `UploadFile` parameter, sent through `client.upload` with progress |
| A `422` | Nothing — `.validationErrors` turns it into `LaravelValidationError` |
| `auth:sanctum` | Nothing — `AuthStack` attaches the token; the method's doc says it needs one. A `401` the controller returns itself, such as `Invalid credentials`, does not count |
| `GET /api/user` or `GET /api/me` | `User` — or the API Resource it returns — ready for `AuthStack<User>` |
| `/api/login`, `/api/register`, `/api/logout`, refresh, password reset, resending verification — versioned or not | Not generated: `AuthStack` runs these flows, and a second way to sign in that stores no token would be a trap |
| A signed link from an email, such as `/email/verify/{id}/{hash}` | Not generated: the signature comes from the email, so the app cannot call it |

Every operation the generator leaves out is listed, with the reason, at the top
of `API.swift`.

Request bodies are encoded under the API's exact field names rather than through
the client's snake-case conversion, which does not round-trip every Laravel name
(`address_line_1` decodes as `addressLine1`, and `addressLine1` encodes back as
`address_line1`). Responses decode through the client as usual.

## Options

| Option | Effect |
| --- | --- |
| `--swift=<dir>` | Where the files go. Required. |
| `--name=ShopAPI` | The entry point's name; the files become `ShopAPI.swift` and `ShopAPIModels.swift`. |
| `--public` | Declare the client `public`, for a Swift package rather than an app target. |
| `--exclude-path='/api/v1/*'` | Leave out matching paths. Repeatable. |
| `--exclude-tag=Admin` | Leave out operations with this tag — by default, the controller name. Repeatable. |
| `--include-auth-routes` | Generate the `AuthStack` routes too. |
| `--path-prefix=/api` | Prefix every path; by default the path of the document's first server URL. |
| `--spec=openapi.json` | Read this document instead of asking Scramble. Any OpenAPI 3.0 or 3.1 document works. |
| `--check` | Write nothing; exit non-zero if the files on disk are out of date. |

## Keeping it current

Run the same command with `--check` in CI, and a change to a Form Request or an
API Resource that the app has not caught up with fails the build instead of
failing on a phone:

```yaml
- name: The iOS client matches the API
  run: php artisan mobile:generate --swift=ios/App/API --check
```

## When the description is wrong

The client is only as accurate as the document, and Scramble infers the
document from code. Where it guesses wrong, the generated type is wrong, and
decoding fails at runtime. Running the generated client against the real
application is the only way to know; this repository does exactly that, and it
found two such places in its own test fixture:

- **A column default the model does not know about.** A freshly created model
  returns `null` for a column the database fills in, while the same row fetched
  later returns the value. Scramble trusts the cast and says `boolean`. The
  usual Laravel fix makes the API consistent as well:

  ```php
  protected $attributes = ['is_published' => true];
  ```

- **A shape Scramble cannot follow**, such as `(object) $request->except(...)`,
  which it reports as a string. Describe it yourself:

  ```php
  /**
   * @response array{path: string, size: int, fields: array<string, string>}
   */
  public function avatar(Request $request): JsonResponse
  ```

  Scramble then reports a `200` even when the code answers `201`; the generator
  accepts any `2xx`, so the client is unaffected.

## Limits

- Models decode through the client's default `JSONDecoder` and its snake-case
  strategy. A client constructed with a different decoder will not match them.
- An optional request field that is `nil` is left out of the body. A field that
  must be present but `null` cannot be expressed.
- A value the document leaves untyped becomes `API.AnyJSON`. Object keys inside
  it arrive camel-cased, as the decoder delivers them.
- Enums are generated as `String`, with the allowed values in the doc comment,
  so a value added on the server does not break decoding.
- A schema that contains itself directly, rather than through an array, cannot
  be a Swift struct, and the output will not compile.
- Bodies other than JSON and `multipart/form-data` are not generated, and are
  listed as such.

The generator's own tests are in
[`LaravelPackage/tests`](../LaravelPackage/tests); the client it writes for the
fixture is checked in under `Tests/LaravelMobileKitGeneratedClientTests` and run
against the fixture in CI. See [Testing](TESTING.md).
