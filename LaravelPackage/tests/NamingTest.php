<?php

declare(strict_types=1);

namespace LaravelMobileKit\Tests;

use LaravelMobileKit\Swift\Naming;
use PHPUnit\Framework\Attributes\DataProvider;
use PHPUnit\Framework\Attributes\Test;
use PHPUnit\Framework\TestCase;

final class NamingTest extends TestCase
{
    /** @return iterable<string, array{string, string}> */
    public static function foundationConversions(): iterable
    {
        $recorded = json_decode(
            (string) file_get_contents(__DIR__.'/fixtures/foundation-key-conversion.json'),
            true,
            flags: JSON_THROW_ON_ERROR,
        );

        foreach ($recorded['fromSnakeCase'] as $key => $converted) {
            yield "'{$key}'" => [(string) $key, (string) $converted];
        }
    }

    #[Test]
    #[DataProvider('foundationConversions')]
    public function it_converts_keys_exactly_as_foundation_does(string $key, string $expected): void
    {
        $this->assertSame($expected, Naming::fromSnakeCase($key));
    }

    #[Test]
    public function a_valid_name_is_kept_and_an_invalid_one_is_repaired(): void
    {
        $this->assertSame('startsAt', Naming::propertyName('startsAt'));
        $this->assertSame('URL', Naming::propertyName('URL'));
        $this->assertSame('contentType', Naming::propertyName('Content-Type'));
        $this->assertSame('_2faEnabled', Naming::propertyName('2faEnabled'));
        $this->assertSame('value', Naming::propertyName('_'));
        $this->assertSame('hashValue_', Naming::propertyName('hashValue'));
    }

    #[Test]
    public function keywords_are_escaped_where_they_are_written(): void
    {
        $this->assertSame('`default`', Naming::escape('default'));
        $this->assertSame('`init`', Naming::escape('init'));
        $this->assertSame('title', Naming::escape('title'));
    }

    #[Test]
    public function type_names_do_not_shadow_standard_types(): void
    {
        $this->assertSame('Event', Naming::typeName('event'));
        $this->assertSame('DateObject', Naming::typeName('date'));
        $this->assertSame('DataObject', Naming::typeName('data'));
        $this->assertSame('EventResource', Naming::typeName('EventResource'));
    }

    #[Test]
    public function list_names_become_element_names(): void
    {
        $this->assertSame('Event', Naming::singular('Events'));
        $this->assertSame('Category', Naming::singular('Categories'));
        $this->assertSame('Address', Naming::singular('Addresses'));
        $this->assertSame('Status', Naming::singular('Statuses'));
        $this->assertSame('DataItem', Naming::singular('Data'));
    }
}
