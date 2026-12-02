<?php

declare(strict_types=1);

namespace LaravelMobileKit\Tests;

use LaravelMobileKit\Swift\Generator;
use LaravelMobileKit\Swift\Options;
use PHPUnit\Framework\Attributes\Test;
use PHPUnit\Framework\TestCase;

/**
 * The generator against an application it was not written for:
 * grazulex/laravel-api-kit, a Laravel 13 API starter kit whose routes are
 * versioned (`/api/v1/login`) and whose controllers answer through a response
 * helper (`{"success": true, "message": "…", "data": …}`).
 *
 * `fixtures/laravel-api-kit-openapi.json` is what Scramble exports for it, at
 * commit d8952c4.
 */
final class LaravelApiKitTest extends TestCase
{
    /** @return array{0: string, 1: string} The endpoints file and the models file. */
    private function generate(Options $options = new Options): array
    {
        $spec = json_decode(
            (string) file_get_contents(__DIR__.'/fixtures/laravel-api-kit-openapi.json'),
            true,
            flags: JSON_THROW_ON_ERROR,
        );
        $files = (new Generator($options))->generate($spec);

        return [$files['API.swift'], $files['APIModels.swift']];
    }

    #[Test]
    public function versioned_auth_routes_are_left_to_auth_stack(): void
    {
        [$api] = $this->generate();

        foreach (['register', 'login', 'logout', 'email/resend', 'forgot-password', 'reset-password'] as $route) {
            $this->assertStringContainsString("/api/v1/{$route}`: `AuthStack` runs this flow.", $api);
        }
        $this->assertStringNotContainsString('func login(', $api);
    }

    #[Test]
    public function a_signed_verification_link_is_not_generated(): void
    {
        [$api] = $this->generate(new Options(includeAuthRoutes: true));

        $this->assertStringContainsString(
            '`POST /api/v1/email/verify/{id}/{hash}`: a signed link from an email, which the app cannot build.',
            $api,
        );
    }

    #[Test]
    public function the_current_user_is_unwrapped_from_the_response_helper(): void
    {
        [$api, $models] = $this->generate();

        $this->assertStringContainsString('var auth: AuthEndpoints', $api);
        $this->assertStringContainsString('func me(query: QueryParameters? = nil) async throws -> UserResource {', $api);
        $this->assertStringContainsString('let envelope: API.Envelope<UserResource> = try await client.get("/api/v1/me", query: query)', $api);
        $this->assertStringContainsString('struct UserResource: Decodable, Hashable, Sendable, Identifiable {', $models);
        $this->assertStringNotContainsString('let success: Bool', $models);
    }

    #[Test]
    public function a_401_the_controller_writes_does_not_mean_signing_in_is_required(): void
    {
        [$api] = $this->generate(new Options(includeAuthRoutes: true));

        $login = substr($api, (int) strpos($api, '`POST /api/v1/login`'));
        $login = substr($login, 0, (int) strpos($login, 'func login('));
        $this->assertStringNotContainsString('Requires a signed-in user.', $login);

        $me = substr($api, (int) strpos($api, '`GET /api/v1/me`'));
        $this->assertStringContainsString('Requires a signed-in user.', substr($me, 0, (int) strpos($me, 'func me(')));
    }

    #[Test]
    public function auth_routes_when_asked_for_return_their_data(): void
    {
        [$api, $models] = $this->generate(new Options(includeAuthRoutes: true));

        $this->assertStringContainsString('func login(email: String, password: String) async throws -> AuthLoginResponse {', $api);
        $this->assertStringContainsString("struct AuthLoginResponse: Decodable, Hashable, Sendable {\n    let user: UserResource\n    let token: String\n}", $models);
        // `data: null` is nothing to return.
        $this->assertStringContainsString('func logout() async throws {', $api);
    }
}
