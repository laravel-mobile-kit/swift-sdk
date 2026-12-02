<?php

declare(strict_types=1);

namespace LaravelMobileKit\Tests;

use LaravelMobileKit\Swift\Options;

/**
 * How the fixture's client is generated.
 *
 * The fixture publishes its business API twice, unversioned and under `/v1`,
 * and carries diagnostics routes and a stand-in for object storage that no
 * app would call. The same options are passed to `mobile:generate --check` in
 * CI; keep the two in step.
 */
final class TestAppOptions
{
    public static function make(): Options
    {
        return new Options(
            excludePaths: ['/api/v1/*', '/api/uploads/storage/*'],
            excludeTags: ['Diagnostics'],
        );
    }
}
