<?php

declare(strict_types=1);

namespace LaravelMobileKit\Swift;

/**
 * Swift spellings for the names an OpenAPI document uses.
 */
final class Naming
{
    /** Words Swift only accepts as identifiers inside backticks. */
    private const KEYWORDS = [
        'Any', 'Self', 'Type', 'as', 'associatedtype', 'await', 'break', 'case', 'catch', 'class',
        'continue', 'default', 'defer', 'deinit', 'do', 'else', 'enum', 'extension', 'fallthrough',
        'false', 'fileprivate', 'for', 'func', 'guard', 'if', 'import', 'in', 'init', 'inout',
        'internal', 'is', 'let', 'nil', 'open', 'operator', 'precedencegroup', 'private',
        'protocol', 'public', 'repeat', 'rethrows', 'return', 'self', 'static', 'struct',
        'subscript', 'super', 'switch', 'throw', 'throws', 'true', 'try', 'typealias', 'var',
        'where', 'while',
    ];

    /** Members a generated type cannot declare without clashing with what Swift synthesizes. */
    private const RESERVED_MEMBERS = ['hashValue', 'CodingKeys'];

    /**
     * Type names a generated type must not take, because a nested type of that
     * name would shadow the standard one for every sibling that uses it.
     */
    private const RESERVED_TYPES = [
        'Any', 'AnyObject', 'Array', 'Bool', 'Character', 'Codable', 'CodingKeys', 'Data', 'Date',
        'Decimal', 'Decodable', 'Dictionary', 'Double', 'Encodable', 'Error', 'Float', 'Hashable',
        'Identifiable', 'Int', 'LaravelClient', 'Never', 'Optional', 'Page', 'QueryParameters',
        'Result', 'Self', 'Sendable', 'Set', 'String', 'Type', 'URL', 'UUID', 'UploadFile',
        'UploadProgress', 'Void',
    ];

    /**
     * What `JSONDecoder.KeyDecodingStrategy.convertFromSnakeCase` turns `$key` into.
     *
     * Reproduced rather than approximated: a decoded property only matches its
     * key if it is spelled exactly the way Foundation will spell the key.
     * tests/fixtures/foundation-key-conversion.json holds Foundation's own
     * answers for the awkward cases.
     */
    public static function fromSnakeCase(string $key): string
    {
        if (! preg_match('/^(_*)(.*?)(_*)$/su', $key, $parts) || $parts[2] === '') {
            return $key;
        }

        [, $leading, $core, $trailing] = $parts;
        $components = array_values(array_filter(explode('_', $core), fn (string $c) => $c !== ''));

        if (count($components) === 1) {
            return $key;
        }

        $joined = mb_strtolower($components[0]);
        foreach (array_slice($components, 1) as $component) {
            $joined .= self::capitalized($component);
        }

        return $leading.$joined.$trailing;
    }

    /**
     * Foundation's `String.capitalized`: a letter that follows anything other
     * than a letter is uppercased, and every other letter lowercased.
     */
    private static function capitalized(string $word): string
    {
        $result = '';
        $previousWasLetter = false;

        foreach (mb_str_split($word) as $character) {
            $isLetter = preg_match('/^\p{L}$/u', $character) === 1;
            $result .= $isLetter && ! $previousWasLetter
                ? mb_strtoupper($character)
                : mb_strtolower($character);
            $previousWasLetter = $isLetter;
        }

        return $result;
    }

    /**
     * A property name for `$name`, or the closest valid one.
     *
     * A name that had to change is lower-camel-cased, since the original
     * spelling is kept in `CodingKeys` anyway.
     */
    public static function propertyName(string $name): string
    {
        $identifier = self::identifier($name);

        if ($identifier !== $name) {
            $identifier = self::lowerFirst($identifier);
        }

        return in_array($identifier, self::RESERVED_MEMBERS, true) ? $identifier.'_' : $identifier;
    }

    /** `$name` if Swift accepts it as an identifier, otherwise the nearest one that it does. */
    public static function identifier(string $name, string $fallback = 'value'): string
    {
        if ($name !== '_' && preg_match('/^[\p{L}_][\p{L}\p{N}_]*$/u', $name) === 1) {
            return $name;
        }

        $words = preg_split('/[^\p{L}\p{N}]+/u', $name, -1, PREG_SPLIT_NO_EMPTY) ?: [];
        if ($words === []) {
            return $fallback;
        }

        $identifier = $words[0];
        foreach (array_slice($words, 1) as $word) {
            $identifier .= self::upperFirst($word);
        }

        return preg_match('/^\p{N}/u', $identifier) === 1 ? '_'.$identifier : $identifier;
    }

    /** `forgot-password`, `forgot_password` and `ForgotPassword` all become `forgotPassword`. */
    public static function camel(string $name): string
    {
        $words = preg_split('/[^\p{L}\p{N}]+/u', $name, -1, PREG_SPLIT_NO_EMPTY) ?: [];
        if ($words === []) {
            return 'value';
        }

        $camel = self::lowerFirst($words[0]);
        foreach (array_slice($words, 1) as $word) {
            $camel .= self::upperFirst($word);
        }

        return preg_match('/^\p{N}/u', $camel) === 1 ? '_'.$camel : $camel;
    }

    public static function pascal(string $name): string
    {
        return self::upperFirst(ltrim(self::camel($name), '_'));
    }

    /** A type name for `$name` that does not shadow a standard type. */
    public static function typeName(string $name): string
    {
        $type = self::pascal($name);

        return in_array($type, self::RESERVED_TYPES, true) ? $type.'Object' : $type;
    }

    /** The element name for a list: `events` → `Event`, `categories` → `Category`. */
    public static function singular(string $name): string
    {
        return match (true) {
            str_ends_with($name, 'ies') && mb_strlen($name) > 3 => mb_substr($name, 0, -3).'y',
            str_ends_with($name, 'ses'), str_ends_with($name, 'xes') => mb_substr($name, 0, -2),
            str_ends_with($name, 's') && ! str_ends_with($name, 'ss') => mb_substr($name, 0, -1),
            default => $name.'Item',
        };
    }

    /** `$identifier` as it must be written where Swift would read a keyword. */
    public static function escape(string $identifier): string
    {
        return in_array($identifier, self::KEYWORDS, true) ? "`{$identifier}`" : $identifier;
    }

    /** A Swift string literal holding `$value`. */
    public static function literal(string $value): string
    {
        return '"'.addcslashes($value, "\\\"\n\r\t").'"';
    }

    public static function upperFirst(string $value): string
    {
        return mb_strtoupper(mb_substr($value, 0, 1)).mb_substr($value, 1);
    }

    public static function lowerFirst(string $value): string
    {
        return mb_strtolower(mb_substr($value, 0, 1)).mb_substr($value, 1);
    }
}
