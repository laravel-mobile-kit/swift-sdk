<?php

declare(strict_types=1);

namespace LaravelMobileKit;

use Illuminate\Support\ServiceProvider;
use LaravelMobileKit\Console\GenerateCommand;

final class MobileKitServiceProvider extends ServiceProvider
{
    public function boot(): void
    {
        if ($this->app->runningInConsole()) {
            $this->commands([GenerateCommand::class]);
        }
    }
}
