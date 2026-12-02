<?php

declare(strict_types=1);

namespace LaravelMobileKit\Swift;

/**
 * Turns OpenAPI schemas into Swift types, and remembers every struct that took.
 *
 * Response models are decoded through the client's decoder, whose snake-case
 * strategy renames keys before a model sees them, so their properties are
 * spelled the way Foundation spells the key. Request bodies are encoded by the
 * generated code with exact keys instead: Foundation's conversion does not
 * round-trip (`address_line_1` decodes as `addressLine1`, which would encode
 * back as `address_line1`), so a body cannot rely on it.
 */
final class TypeRegistry
{
    private const COMPONENT_PREFIX = '#/components/schemas/';

    /** @var array<string, SwiftStruct> */
    private array $structs = [];

    /** @var array<string, string> */
    private array $typeAliases = [];

    /** @var array<string, true> */
    private array $usedNames = [];

    /** @var array<string, string> component key => Swift name */
    private array $componentNames = [];

    /** @var array<string, string> component key => Swift name, for components already emitted */
    private array $emitted = [];

    /** @var array<string, string> component key => Swift name of its request-body copy */
    private array $emittedBodies = [];

    private bool $usesAnyJSON = false;

    /**
     * @param  array<string, array<string, mixed>>  $components  `components.schemas`
     * @param  list<string>  $reservedNames  Top-level names already taken, such as the API's own types.
     */
    public function __construct(
        private readonly array $components,
        private readonly string $apiName,
        array $reservedNames = [],
    ) {
        foreach ($reservedNames as $name) {
            $this->usedNames[$name] = true;
        }

        // Every component is named up front, so a component keeps its name no
        // matter which operation happens to reference it first.
        foreach (array_keys($components) as $key) {
            $this->componentNames[(string) $key] = $this->claim(Naming::typeName((string) $key));
        }
    }

    /**
     * The Swift type for `$schema`, and whether a value may be absent.
     *
     * @param  mixed  $schema  Anything but a non-empty array is a value the document leaves untyped.
     * @param  string  $hint  The name to give a struct, should the schema need one.
     * @param  SwiftStruct|null  $parent  Where a new struct nests; `null` makes it top-level.
     * @return array{0: string, 1: bool}
     */
    public function resolve(mixed $schema, string $hint, ?SwiftStruct $parent, bool $requestBody): array
    {
        if (! is_array($schema) || $schema === []) {
            return [$this->anyJSON(), false];
        }

        if (isset($schema['$ref'])) {
            $name = $requestBody
                ? $this->componentBody($schema['$ref'])
                : $this->component($schema['$ref']);

            return [$name, ($schema['nullable'] ?? false) === true];
        }

        foreach (['anyOf', 'oneOf'] as $keyword) {
            if (isset($schema[$keyword]) && is_array($schema[$keyword])) {
                $branches = array_values(array_filter($schema[$keyword], fn ($b) => ! self::isNull($b)));
                $nullable = count($branches) < count($schema[$keyword]);

                if (count($branches) > 1 && ($variants = self::variantsOfOneObject($branches)) !== null) {
                    $branches = [$variants];
                }

                if (count($branches) !== 1) {
                    return [$this->anyJSON(), $nullable];
                }

                [$type, $branchNullable] = $this->resolve($branches[0], $hint, $parent, $requestBody);

                return [$type, $nullable || $branchNullable];
            }
        }

        if (isset($schema['allOf']) && is_array($schema['allOf'])) {
            $allOf = $schema['allOf'];
            unset($schema['allOf']);

            return count($allOf) === 1 && $schema === []
                ? $this->resolve($allOf[0], $hint, $parent, $requestBody)
                : $this->resolve($this->merge([$schema, ...$allOf]), $hint, $parent, $requestBody);
        }

        $types = (array) ($schema['type'] ?? []);
        $nullable = in_array('null', $types, true) || ($schema['nullable'] ?? false) === true;
        $types = array_values(array_diff($types, ['null']));

        if ($types === [] && isset($schema['properties'])) {
            $types = ['object'];
        } elseif ($types === [] && isset($schema['items'])) {
            $types = ['array'];
        }

        if (count($types) !== 1) {
            return [$this->anyJSON(), $nullable];
        }

        $type = match ($types[0]) {
            'integer' => 'Int',
            'number' => 'Double',
            'boolean' => 'Bool',
            'string' => in_array($schema['format'] ?? null, ['date-time', 'date'], true) ? 'Date' : 'String',
            'array' => $this->array($schema, $hint, $parent, $requestBody),
            'object' => $this->object($schema, $hint, $parent, $requestBody),
            default => $this->anyJSON(),
        };

        return [$type, $nullable];
    }

    /**
     * Defines a request body struct called `$name` from an object schema.
     *
     * @param  array<string, mixed>  $schema
     */
    public function requestBody(string $name, array $schema): SwiftStruct
    {
        return $this->define($this->claim($name), $this->dereference($schema), null, true);
    }

    /**
     * `$schema` with references and `allOf` resolved, for reading its shape.
     *
     * @return array<string, mixed>
     */
    public function dereference(mixed $schema): array
    {
        if (! is_array($schema)) {
            return [];
        }

        if (isset($schema['$ref']) && is_string($schema['$ref'])) {
            return $this->dereference($this->components[$this->componentKey($schema['$ref'])] ?? []);
        }

        if (isset($schema['allOf']) && is_array($schema['allOf'])) {
            $allOf = $schema['allOf'];
            unset($schema['allOf']);

            return $this->merge([$schema, ...$allOf]);
        }

        foreach (['anyOf', 'oneOf'] as $keyword) {
            if (isset($schema[$keyword]) && is_array($schema[$keyword])) {
                $branches = array_values(array_filter($schema[$keyword], fn ($b) => ! self::isNull($b)));
                $variants = count($branches) > 1 ? self::variantsOfOneObject($branches) : null;

                return $variants ?? $schema;
            }
        }

        return $schema;
    }

    /**
     * One object for branches that differ only in their values, such as the
     * two answers of `return $verified ? $this->success('Verified') :
     * $this->success('Already verified')`, which Scramble describes apart
     * because each message is a constant. `null` when the shapes differ.
     *
     * @param  list<mixed>  $branches
     * @return array<string, mixed>|null
     */
    private static function variantsOfOneObject(array $branches): ?array
    {
        $keys = null;
        $required = null;
        foreach ($branches as $branch) {
            if (! is_array($branch) || isset($branch['$ref']) || ! is_array($branch['properties'] ?? null)) {
                return null;
            }
            $branchKeys = array_keys($branch['properties']);
            sort($branchKeys);
            if ($keys !== null && $branchKeys !== $keys) {
                return null;
            }
            $keys = $branchKeys;
            $branchRequired = array_map('strval', (array) ($branch['required'] ?? []));
            $required = $required === null ? $branchRequired : array_values(array_intersect($required, $branchRequired));
        }

        $merged = $branches[0];
        foreach ($merged['properties'] as $name => $property) {
            if (is_array($property)) {
                unset($property['const'], $property['enum']);
                $merged['properties'][$name] = $property;
            }
        }
        $merged['required'] = $required ?? [];

        return $merged;
    }

    /**
     * Every top-level struct: the document's own schemas first, in its order,
     * then the ones operations needed, in the order they were met.
     *
     * @return list<SwiftStruct>
     */
    public function structs(): array
    {
        $components = [];
        foreach ($this->componentNames as $name) {
            if (isset($this->structs[$name])) {
                $components[$name] = $this->structs[$name];
            }
        }

        return array_values($components + $this->structs);
    }

    /** @return array<string, string> */
    public function typeAliases(): array
    {
        return $this->typeAliases;
    }

    public function usesAnyJSON(): bool
    {
        return $this->usesAnyJSON;
    }

    /** Takes `$name` for a top-level type, or the first free `$name2`, `$name3`… */
    public function claim(string $name): string
    {
        $candidate = $name;
        for ($suffix = 2; isset($this->usedNames[$candidate]); $suffix++) {
            $candidate = $name.$suffix;
        }
        $this->usedNames[$candidate] = true;

        return $candidate;
    }

    private function component(string $ref): string
    {
        $key = $this->componentKey($ref);

        if (isset($this->emitted[$key])) {
            return $this->emitted[$key];
        }

        $name = $this->componentNames[$key] ?? $this->claim(Naming::typeName($key));
        // Recorded before the schema is read, so a schema that refers to itself
        // finds its own name instead of recursing.
        $this->emitted[$key] = $name;
        $this->defineNamed($name, $this->components[$key] ?? [], false, $key);

        return $name;
    }

    /**
     * A component used inside a request body gets a copy of its own: it is
     * encoded with exact keys, which the decoded model cannot also offer.
     */
    private function componentBody(string $ref): string
    {
        $key = $this->componentKey($ref);

        if (isset($this->emittedBodies[$key])) {
            return $this->emittedBodies[$key];
        }

        $name = $this->claim(($this->componentNames[$key] ?? Naming::typeName($key)).'Body');
        $this->emittedBodies[$key] = $name;
        $this->defineNamed($name, $this->components[$key] ?? [], true, $key);

        return $name;
    }

    /** @param array<string, mixed> $schema */
    private function defineNamed(string $name, array $schema, bool $requestBody, string $key): void
    {
        $shape = $this->dereference($schema);

        if (self::hasProperties($shape)) {
            $this->define($name, $shape, null, $requestBody);

            return;
        }

        // Not an object — an enum of strings, say. It still gets the name the
        // document gave it.
        [$type, $nullable] = $this->resolve($shape, $name.'Value', null, $requestBody);
        $this->typeAliases[$name] = $nullable ? $type.'?' : $type;
    }

    /** @param array<string, mixed> $schema */
    private function array(array $schema, string $hint, ?SwiftStruct $parent, bool $requestBody): string
    {
        if (! isset($schema['items'])) {
            return '['.$this->anyJSON().']';
        }

        [$item, $nullable] = $this->resolve($schema['items'], Naming::singular($hint), $parent, $requestBody);

        return '['.$item.($nullable ? '?' : '').']';
    }

    /** @param array<string, mixed> $schema */
    private function object(array $schema, string $hint, ?SwiftStruct $parent, bool $requestBody): string
    {
        if (self::hasProperties($schema)) {
            $name = $parent === null
                ? $this->claim(Naming::typeName($hint))
                : $this->nestedName($parent, Naming::typeName($hint));

            return $this->define($name, $schema, $parent, $requestBody)->name;
        }

        $additional = $schema['additionalProperties'] ?? null;
        if (is_array($additional) && $additional !== []) {
            [$value, $nullable] = $this->resolve($additional, Naming::singular($hint), $parent, $requestBody);

            return '[String: '.$value.($nullable ? '?' : '').']';
        }

        return $additional === true || $additional === []
            ? '[String: '.$this->anyJSON().']'
            : $this->anyJSON();
    }

    /** @param array<string, mixed> $schema */
    private function define(string $name, array $schema, ?SwiftStruct $parent, bool $requestBody): SwiftStruct
    {
        $struct = new SwiftStruct($name, $requestBody, self::description($schema));

        if ($parent === null) {
            $this->structs[$name] = $struct;
        } else {
            $parent->nested[] = $struct;
        }

        $required = array_map('strval', (array) ($schema['required'] ?? []));
        $taken = [];

        foreach ($schema['properties'] ?? [] as $jsonKey => $propertySchema) {
            $jsonKey = (string) $jsonKey;
            $converted = Naming::fromSnakeCase($jsonKey);

            $propertyName = Naming::propertyName($converted);
            for ($suffix = 2; isset($taken[$propertyName]); $suffix++) {
                $propertyName = Naming::propertyName($converted).$suffix;
            }
            $taken[$propertyName] = true;

            [$type, $nullable] = $this->resolve(
                $propertySchema,
                Naming::pascal($propertyName),
                $struct,
                $requestBody,
            );

            $struct->properties[] = new SwiftProperty(
                name: $propertyName,
                type: $type,
                optional: $nullable || ! in_array($jsonKey, $required, true),
                codingKey: $requestBody ? $jsonKey : $converted,
                jsonKey: $jsonKey,
                doc: self::description(is_array($propertySchema) ? $propertySchema : []),
            );
        }

        return $struct;
    }

    private function nestedName(SwiftStruct $parent, string $name): string
    {
        if ($name === $parent->name) {
            $name .= 'Object';
        }

        $candidate = $name;
        for ($suffix = 2; $parent->hasNested($candidate); $suffix++) {
            $candidate = $name.$suffix;
        }

        return $candidate;
    }

    private function anyJSON(): string
    {
        $this->usesAnyJSON = true;

        return $this->apiName.'.AnyJSON';
    }

    private function componentKey(string $ref): string
    {
        return str_starts_with($ref, self::COMPONENT_PREFIX)
            ? substr($ref, strlen(self::COMPONENT_PREFIX))
            : $ref;
    }

    /**
     * Merges the members of an `allOf` into one object schema.
     *
     * @param  list<mixed>  $schemas
     * @return array<string, mixed>
     */
    private function merge(array $schemas): array
    {
        $merged = ['type' => 'object', 'properties' => [], 'required' => []];

        foreach ($schemas as $schema) {
            $schema = $this->dereference($schema);
            $merged['properties'] = array_merge($merged['properties'], $schema['properties'] ?? []);
            $merged['required'] = array_values(array_unique(
                array_merge($merged['required'], (array) ($schema['required'] ?? []))
            ));
            $merged['description'] ??= $schema['description'] ?? null;
        }

        return array_filter($merged, fn ($value) => $value !== null);
    }

    /** @param array<string, mixed> $schema */
    private static function hasProperties(array $schema): bool
    {
        return isset($schema['properties']) && is_array($schema['properties']) && $schema['properties'] !== [];
    }

    private static function isNull(mixed $schema): bool
    {
        return is_array($schema) && ($schema['type'] ?? null) === 'null';
    }

    /**
     * The doc comment a schema earns: its description, and the values an enum allows.
     *
     * @param  array<string, mixed>  $schema
     */
    public static function description(array $schema): ?string
    {
        $lines = [];

        if (isset($schema['description']) && is_string($schema['description']) && trim($schema['description']) !== '') {
            $lines[] = trim($schema['description']);
        }

        if (isset($schema['enum']) && is_array($schema['enum'])) {
            $values = array_map(fn ($v) => '`'.json_encode($v, JSON_UNESCAPED_SLASHES | JSON_UNESCAPED_UNICODE).'`', $schema['enum']);
            $lines[] = 'One of '.implode(', ', $values).'.';
        }

        return $lines === [] ? null : implode("\n\n", $lines);
    }
}
