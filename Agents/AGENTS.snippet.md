## iOS app ↔ Laravel API

The iOS app in this repository talks to the Laravel API through
[Laravel Mobile Kit](https://github.com/laravel-mobile-kit/swift-sdk)
(`import LaravelMobileKit`).

Before writing or changing any Swift that makes a request, signs a user in,
stores a token, shows a validation error, paginates, or uploads a file, read
`laravel-mobile-kit/SKILL.md` and follow it. In short:

- Every request goes through `LaravelClient`. No `URLSession`, no hand-built
  `URLRequest`, no custom API client.
- Authentication is `AuthStack` (token APIs) or `LaravelClient.sanctumSPA`
  (cookie sessions). Tokens live only in `KeychainCredentialStore`.
- A `422` is caught as `LaravelValidationError`; pages come from `client.page`
  and `client.nextPage(after:)`.
- Endpoints and field names are read from the Laravel project — `routes/api.php`,
  Form Requests, API Resources — never guessed.
- The Laravel API is not changed to suit the app without asking first.
