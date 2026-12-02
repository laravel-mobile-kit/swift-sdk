<?php

declare(strict_types=1);

namespace LaravelMobileKit\Tests;

use LaravelMobileKit\Swift\Generator;
use PHPUnit\Framework\Attributes\Test;
use PHPUnit\Framework\TestCase;

/**
 * The client generated from the compatibility fixture is checked in, and
 * compiled and run against the fixture by the Swift suite. This test keeps the
 * two in step: a change to the generator shows up as a change to that client.
 *
 * Run with MOBILE_KIT_UPDATE_CLIENT=1 to rewrite the checked-in files.
 */
final class TestAppClientTest extends TestCase
{
    private const CLIENT = __DIR__.'/../../Tests/LaravelMobileKitGeneratedClientTests/Generated';

    #[Test]
    public function the_checked_in_client_is_what_the_generator_writes(): void
    {
        $spec = json_decode(
            (string) file_get_contents(__DIR__.'/fixtures/testapp-openapi.json'),
            true,
            flags: JSON_THROW_ON_ERROR,
        );
        $files = (new Generator(TestAppOptions::make()))->generate($spec);

        foreach ($files as $name => $contents) {
            $path = self::CLIENT.'/'.$name;

            if (getenv('MOBILE_KIT_UPDATE_CLIENT') === '1') {
                @mkdir(self::CLIENT, recursive: true);
                file_put_contents($path, $contents);
            }

            $this->assertFileExists($path, 'Run with MOBILE_KIT_UPDATE_CLIENT=1 to write the client.');
            $this->assertSame(file_get_contents($path), $contents, "{$name} is stale; run with MOBILE_KIT_UPDATE_CLIENT=1.");
        }
    }
}
