<?php

declare(strict_types=1);

namespace LaravelMobileKit\Console;

use Dedoc\Scramble\Generator as ScrambleGenerator;
use Dedoc\Scramble\Scramble;
use Illuminate\Console\Command;
use Illuminate\Filesystem\Filesystem;
use JsonException;
use LaravelMobileKit\Swift\Generator;
use LaravelMobileKit\Swift\Options;

/**
 * `php artisan mobile:generate --swift=../ios/App/API`
 *
 * Reads the application's OpenAPI document — from Scramble by default — and
 * writes a Swift client built on Laravel Mobile Kit. With `--check` it writes
 * nothing and fails when the client on disk no longer matches the API, which
 * is the point of running it in CI.
 */
final class GenerateCommand extends Command
{
    protected $signature = 'mobile:generate
        {--swift= : The directory the Swift client is written to, usually inside the iOS project}
        {--spec= : Read this OpenAPI document instead of asking Scramble for one}
        {--api=default : The Scramble API to document}
        {--name=API : The name of the generated entry point; the files are named after it}
        {--public : Declare the client public, for a Swift package rather than an app target}
        {--exclude-path=* : Leave out paths matching this pattern, such as /api/v1/*}
        {--exclude-tag=* : Leave out operations with this tag}
        {--include-auth-routes : Also generate the routes AuthStack runs, such as /api/login}
        {--path-prefix= : Put this in front of every path, instead of the path of the first server URL}
        {--check : Write nothing, and fail if the client on disk is out of date}';

    protected $description = 'Generate a native Swift client for this API, built on Laravel Mobile Kit';

    public function handle(Filesystem $files): int
    {
        $directory = $this->option('swift');
        if (! is_string($directory) || $directory === '') {
            $this->error('Pass --swift=<directory>: where the Swift client goes, usually inside the iOS project.');

            return self::INVALID;
        }

        $spec = $this->spec();
        if ($spec === null) {
            return self::FAILURE;
        }

        $name = (string) $this->option('name');
        if (preg_match('/^[A-Z][A-Za-z0-9_]*$/', $name) !== 1) {
            $this->error("--name must be a Swift type name, such as API or ShopAPI; got \"{$name}\".");

            return self::INVALID;
        }

        $prefix = $this->option('path-prefix');
        $generated = (new Generator(new Options(
            apiName: $name,
            public: (bool) $this->option('public'),
            excludePaths: array_values((array) $this->option('exclude-path')),
            excludeTags: array_values((array) $this->option('exclude-tag')),
            includeAuthRoutes: (bool) $this->option('include-auth-routes'),
            pathPrefix: is_string($prefix) ? $prefix : null,
        )))->generate($spec);

        $check = (bool) $this->option('check');
        $stale = [];

        foreach ($generated as $file => $contents) {
            $path = rtrim($directory, '/').'/'.$file;
            $current = $files->exists($path) ? $files->get($path) : null;

            if ($current === $contents) {
                $this->components->twoColumnDetail($path, '<fg=gray>up to date</>');
            } elseif ($check) {
                $stale[] = $path;
                $this->components->twoColumnDetail($path, '<fg=red>'.($current === null ? 'missing' : 'out of date').'</>');
            } else {
                $files->ensureDirectoryExists(dirname($path));
                $files->put($path, $contents);
                $this->components->twoColumnDetail($path, '<fg=green>written</>');
            }
        }

        if ($stale !== []) {
            $this->newLine();
            $this->error('The Swift client no longer matches the API. Run the same command without --check, then commit the result.');

            return self::FAILURE;
        }

        return self::SUCCESS;
    }

    /** @return array<string, mixed>|null */
    private function spec(): ?array
    {
        $path = $this->option('spec');

        try {
            if (is_string($path) && $path !== '') {
                if (! is_file($path)) {
                    $this->error("No OpenAPI document at {$path}.");

                    return null;
                }

                return json_decode((string) file_get_contents($path), true, flags: JSON_THROW_ON_ERROR);
            }

            if (! class_exists(ScrambleGenerator::class)) {
                $this->error('The generator reads an OpenAPI document. Install Scramble to produce one from your routes —');
                $this->line('  composer require dedoc/scramble --dev');
                $this->line('— or pass --spec=<path> to a document you already have.');

                return null;
            }

            $config = Scramble::getGeneratorConfig((string) $this->option('api'));
            $spec = app(ScrambleGenerator::class)($config);

            // Through JSON, so the array is exactly what an exported document holds.
            return json_decode(json_encode($spec, JSON_THROW_ON_ERROR), true, flags: JSON_THROW_ON_ERROR);
        } catch (JsonException $exception) {
            $this->error('The OpenAPI document is not valid JSON: '.$exception->getMessage());

            return null;
        }
    }
}
