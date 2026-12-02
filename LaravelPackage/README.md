# laravel-mobile-kit/laravel

The Laravel side of Laravel Mobile Kit: `php artisan mobile:generate` writes a
native Swift client for your API, built on the
[Swift SDK](../README.md).

```sh
composer require --dev dedoc/scramble laravel-mobile-kit/laravel
php artisan mobile:generate --swift=../ios/App/API
```

Nothing here runs in production, and nothing in your API changes: the command
reads the OpenAPI document Scramble produces from your routes, Form Requests and
API Resources, and writes Swift.

The full guide — what is generated, the options, keeping the client current in
CI, and what to do when the document is wrong — is
[Generating a client](../Documentation/CODE_GENERATION.md).

## Development

```sh
composer install
vendor/bin/phpunit
```

`tests/fixtures/testapp-openapi.json` is the document Scramble produces for the
test fixture in [`TestApp/`](../TestApp), and the client generated from it is
checked in under `Tests/LaravelMobileKitGeneratedClientTests/Generated`, where the
Swift suite compiles it and runs it against that fixture. After changing the
generator:

```sh
MOBILE_KIT_UPDATE_CLIENT=1 vendor/bin/phpunit    # rewrite the checked-in client
```

After changing the fixture, re-record the document and the client from a running
fixture with `TestApp/scripts/generate-client.sh`.

`tests/fixtures/laravel-api-kit-openapi.json` is Scramble's document for
[grazulex/laravel-api-kit](https://github.com/Grazulex/laravel-api-kit) (MIT) at
commit d8952c4 — an application the generator was not written for, with
versioned routes and a `{success, message, data}` response helper.

`tests/fixtures/foundation-key-conversion.json` records how Foundation's
`convertFromSnakeCase` renames awkward keys, which the generator has to match
exactly; regenerate it from Swift rather than editing it.
