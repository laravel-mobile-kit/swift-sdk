<?php

declare(strict_types=1);

namespace LaravelMobileKit\Swift;

/**
 * One path and method of the document, with the names it will be generated under.
 */
final class Operation
{
    /** The Swift namespace it lives in: `event` for `event.store`, `null` for none. */
    public ?string $namespace = null;

    /** The Swift method name, unique within the namespace. */
    public string $name = '';

    /**
     * @param  string  $method  Lowercase HTTP method.
     * @param  string  $path  The path as the document writes it, such as `/events/{event}`.
     * @param  string  $fullPath  The path the client requests, prefix included.
     * @param  array<string, mixed>  $spec  The operation object.
     * @param  list<array<string, mixed>>  $parameters  Path-level and operation-level parameters.
     */
    public function __construct(
        public readonly string $method,
        public readonly string $path,
        public readonly string $fullPath,
        public readonly array $spec,
        public readonly array $parameters,
    ) {}

    /** @return array{0: string|null, 1: string} The namespace and action the document suggests. */
    public function suggestedNames(): array
    {
        $operationId = $this->spec['operationId'] ?? null;

        if (is_string($operationId) && $operationId !== '') {
            // Scramble numbers operations whose names repeat (`event.index_14`);
            // the number says nothing about the endpoint, so it goes.
            $operationId = (string) preg_replace('/_\d+$/', '', $operationId);
            // A version in a route name (`v1.login`) is in the path already,
            // and would make every endpoint of that version one namespace.
            $versioned = preg_match('/^v\d+\./i', $operationId) === 1;
            $operationId = (string) preg_replace('/^(v\d+\.)+/i', '', $operationId);
            $dot = strpos($operationId, '.');

            if ($dot !== false) {
                return [Naming::camel(substr($operationId, 0, $dot)), Naming::camel(substr($operationId, $dot + 1))];
            }

            // `v1.login` alone says nothing of where it belongs; its tag — the
            // controller, by default — does.
            $tag = $this->tags()[0] ?? '';

            return [$versioned && $tag !== '' ? Naming::camel($tag) : null, Naming::camel($operationId)];
        }

        // `GET /events/{event}/photos` → `getEventsPhotos`.
        $words = [$this->method];
        foreach (explode('/', $this->path) as $segment) {
            if ($segment !== '' && ! str_starts_with($segment, '{')) {
                $words[] = $segment;
            }
        }

        return [null, Naming::camel(implode(' ', $words))];
    }

    public function summary(): ?string
    {
        $summary = trim((string) ($this->spec['summary'] ?? ''));

        return $summary === '' ? null : $summary;
    }

    public function description(): ?string
    {
        $description = trim((string) ($this->spec['description'] ?? ''));

        return $description === '' ? null : $description;
    }

    public function answers(string $status): bool
    {
        return array_key_exists($status, $this->spec['responses'] ?? []);
    }

    /**
     * Whether the route sits behind authentication: the document says so with
     * `security`, or with the `401` Scramble documents for `auth` middleware.
     * A `401` the controller writes itself — `Invalid credentials` from a
     * login route — is an answer, not a requirement.
     */
    public function requiresSignIn(): bool
    {
        if (isset($this->spec['security'])) {
            return $this->spec['security'] !== [];
        }

        $unauthenticated = $this->spec['responses']['401'] ?? null;

        return is_array($unauthenticated)
            && ($unauthenticated['$ref'] ?? null) === '#/components/responses/AuthenticationException';
    }

    /** @return list<array<string, mixed>> */
    public function parametersIn(string $location): array
    {
        return array_values(array_filter(
            $this->parameters,
            fn (array $parameter) => ($parameter['in'] ?? null) === $location,
        ));
    }

    /** @return list<string> */
    public function tags(): array
    {
        return array_map('strval', (array) ($this->spec['tags'] ?? []));
    }
}
