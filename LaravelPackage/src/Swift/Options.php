<?php

declare(strict_types=1);

namespace LaravelMobileKit\Swift;

/**
 * What to generate, and how to spell it.
 */
final class Options
{
    /**
     * The routes `AuthStack` runs itself, as `fnmatch` patterns over the route
     * — the path without `/api` or a version segment such as `/v1`.
     *
     * Generating them would hand the app a second, quieter way to sign in — one
     * that stores no token and starts no session.
     */
    public const AUTH_PATHS = [
        '/login',
        '/logout',
        '/register',
        '/auth/refresh',
        '/forgot-password',
        '/reset-password',
        '/email/verification-notification',
        '/email/resend',
    ];

    /**
     * Signed links the API mails out, which the app cannot build: the signature
     * comes from the email, so a generated method would always be refused.
     */
    public const SIGNED_PATHS = [
        '/email/verify/*',
    ];

    /** The route that answers with the signed-in user, which `AuthStack<User>` decodes. */
    public const USER_PATHS = [
        '/user',
        '/me',
    ];

    /**
     * @param  string  $apiName  The generated entry point; the files are named after it.
     * @param  bool  $public  Declare the generated API public, for a Swift package.
     * @param  list<string>  $excludePaths  `fnmatch` patterns over full paths, such as `/api/v1/*`.
     * @param  list<string>  $excludeTags  OpenAPI tags whose operations are left out.
     * @param  bool  $includeAuthRoutes  Generate the routes in AUTH_PATHS as well.
     * @param  string|null  $pathPrefix  Put in front of every path; `null` reads it from the first server URL.
     */
    public function __construct(
        public readonly string $apiName = 'API',
        public readonly bool $public = false,
        public readonly array $excludePaths = [],
        public readonly array $excludeTags = [],
        public readonly bool $includeAuthRoutes = false,
        public readonly ?string $pathPrefix = null,
    ) {}

    /**
     * The route a path names, for matching against AUTH_PATHS and the like:
     * `/api/v1/login` and `/v2/login` are both `/login`.
     */
    public static function route(string $path): string
    {
        $path = (string) preg_replace('#^/api(?=/|$)#', '', $path);
        $path = (string) preg_replace('#^/v\d+(?:\.\d+)?(?=/|$)#i', '', $path);

        return $path === '' ? '/' : $path;
    }

    /** @param list<string> $patterns */
    public static function matches(string $path, array $patterns): bool
    {
        $route = self::route($path);
        foreach ($patterns as $pattern) {
            if (fnmatch($pattern, $route)) {
                return true;
            }
        }

        return false;
    }

    /** The access modifier for declarations an app reaches, with its trailing space. */
    public function access(): string
    {
        return $this->public ? 'public ' : '';
    }
}
