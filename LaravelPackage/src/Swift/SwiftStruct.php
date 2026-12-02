<?php

declare(strict_types=1);

namespace LaravelMobileKit\Swift;

/**
 * A struct to be generated: a response model, or a request body.
 */
final class SwiftStruct
{
    /** @var list<SwiftProperty> */
    public array $properties = [];

    /** @var list<SwiftStruct> */
    public array $nested = [];

    /**
     * @param  bool  $requestBody  Encoded by the generated code with exact keys, rather than
     *                             decoded through the client's snake-case strategy.
     */
    public function __construct(
        public readonly string $name,
        public readonly bool $requestBody,
        public readonly ?string $doc = null,
    ) {}

    public function hasNested(string $name): bool
    {
        foreach ($this->nested as $nested) {
            if ($nested->name === $name) {
                return true;
            }
        }

        return false;
    }
}
