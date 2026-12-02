<?php

declare(strict_types=1);

namespace LaravelMobileKit\Swift;

final class SwiftProperty
{
    /**
     * @param  string  $name  The Swift identifier, unescaped.
     * @param  string  $type  The Swift type, without the optional marker.
     * @param  string  $codingKey  The raw value its `CodingKeys` case needs: the JSON key for a
     *                             request body, the key after Foundation's conversion otherwise.
     * @param  string  $jsonKey  The key as the API spells it.
     */
    public function __construct(
        public readonly string $name,
        public readonly string $type,
        public readonly bool $optional,
        public readonly string $codingKey,
        public readonly string $jsonKey,
        public readonly ?string $doc = null,
    ) {}

    /** Whether the synthesized `CodingKeys` case would already carry the right raw value. */
    public function needsExplicitKey(): bool
    {
        return $this->name !== $this->codingKey;
    }
}
