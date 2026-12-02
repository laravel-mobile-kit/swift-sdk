<?php

declare(strict_types=1);

namespace LaravelMobileKit\Tests;

use LaravelMobileKit\Swift\Generator;
use LaravelMobileKit\Swift\Options;
use PHPUnit\Framework\Attributes\Test;
use PHPUnit\Framework\TestCase;

final class GeneratorTest extends TestCase
{
    /**
     * @param  array<string, mixed>  $paths
     * @param  array<string, mixed>  $schemas
     * @return array{0: string, 1: string} The endpoints file and the models file.
     */
    private function generate(array $paths, array $schemas = [], Options $options = new Options): array
    {
        $files = (new Generator($options))->generate([
            'openapi' => '3.1.0',
            'servers' => [['url' => 'https://api.example.com/api']],
            'paths' => $paths,
            'components' => ['schemas' => $schemas],
        ]);

        return [$files[$options->apiName.'.swift'], $files[$options->apiName.'Models.swift']];
    }

    /** @param array<string, mixed> $schema */
    private static function json(array $schema, string $status = '200'): array
    {
        return [$status => ['content' => ['application/json' => ['schema' => $schema]]]];
    }

    #[Test]
    public function a_paginator_becomes_a_page_of_its_items(): void
    {
        [$api] = $this->generate([
            '/events' => ['get' => [
                'operationId' => 'event.index',
                'responses' => self::json([
                    'type' => 'object',
                    'properties' => [
                        'current_page' => ['type' => 'integer'],
                        'data' => ['type' => 'array', 'items' => ['$ref' => '#/components/schemas/Event']],
                    ],
                ]),
            ]],
        ], ['Event' => ['type' => 'object', 'properties' => ['id' => ['type' => 'integer']], 'required' => ['id']]]);

        $this->assertStringContainsString('func index(query: QueryParameters? = nil) async throws -> Page<Event> {', $api);
        $this->assertStringContainsString('try await client.page("/api/events", query: query)', $api);
    }

    #[Test]
    public function a_single_resource_is_unwrapped_from_data(): void
    {
        [$api] = $this->generate([
            '/events/{event}' => ['get' => [
                'operationId' => 'event.show',
                'parameters' => [['name' => 'event', 'in' => 'path', 'required' => true, 'schema' => ['type' => 'integer']]],
                'responses' => self::json([
                    'type' => 'object',
                    'properties' => ['data' => ['$ref' => '#/components/schemas/EventResource']],
                    'required' => ['data'],
                ]),
            ]],
        ], ['EventResource' => ['type' => 'object', 'properties' => ['id' => ['type' => 'integer']]]]);

        $this->assertStringContainsString('func show(event: Int, query: QueryParameters? = nil) async throws -> EventResource {', $api);
        $this->assertStringContainsString('let envelope: API.Envelope<EventResource> = try await client.get("/api/events/\(API.pathComponent(event))", query: query)', $api);
        $this->assertStringContainsString('return envelope.data', $api);
    }

    #[Test]
    public function the_routes_auth_stack_runs_are_left_out_and_listed(): void
    {
        [$api] = $this->generate([
            '/login' => ['post' => ['operationId' => 'auth.login', 'responses' => ['200' => ['description' => 'ok']]]],
            '/user' => ['get' => ['operationId' => 'auth.user', 'responses' => self::json([
                'type' => 'object',
                'properties' => ['id' => ['type' => 'integer'], 'name' => ['type' => 'string']],
                'required' => ['id', 'name'],
            ])]],
        ]);

        $this->assertStringContainsString('// - `POST /api/login`: `AuthStack` runs this flow.', $api);
        $this->assertStringNotContainsString('func login', $api);
        // The current user keeps a name an app can hand to `AuthStack<User>`.
        $this->assertStringContainsString('func user(query: QueryParameters? = nil) async throws -> User {', $api);
    }

    #[Test]
    public function auth_routes_are_generated_when_asked_for(): void
    {
        [$api] = $this->generate(
            ['/login' => ['post' => ['operationId' => 'auth.login', 'responses' => ['204' => ['description' => 'ok']]]]],
            options: new Options(includeAuthRoutes: true),
        );

        $this->assertStringContainsString('func login() async throws {', $api);
    }

    #[Test]
    public function excluded_paths_and_tags_are_left_out(): void
    {
        [$api] = $this->generate(
            [
                '/v1/events' => ['get' => ['operationId' => 'event.index', 'responses' => ['204' => ['description' => '']]]],
                '/debug' => ['get' => ['operationId' => 'debug.show', 'tags' => ['Debug'], 'responses' => ['204' => ['description' => '']]]],
            ],
            options: new Options(excludePaths: ['/api/v1/*'], excludeTags: ['Debug']),
        );

        $this->assertStringContainsString('`GET /api/v1/events`: path matches `/api/v1/*`.', $api);
        $this->assertStringContainsString('`GET /api/debug`: tag `Debug` is excluded.', $api);
        $this->assertStringNotContainsString('struct EventEndpoints', $api);
    }

    #[Test]
    public function a_json_body_becomes_parameters_and_is_sent_with_exact_keys(): void
    {
        [$api, $models] = $this->generate([
            '/addresses' => ['post' => [
                'operationId' => 'address.store',
                'requestBody' => ['content' => ['application/json' => ['schema' => [
                    'type' => 'object',
                    'properties' => [
                        'address_line_1' => ['type' => 'string'],
                        'starts_at' => ['type' => 'string', 'format' => 'date-time'],
                        'default' => ['type' => 'boolean'],
                    ],
                    'required' => ['address_line_1'],
                ]]]],
                'responses' => ['201' => ['description' => '']],
            ]],
        ]);

        $this->assertStringContainsString('addressLine1: String,', $api);
        $this->assertStringContainsString('startsAt: Date? = nil,', $api);
        $this->assertStringContainsString('`default`: Bool? = nil', $api);
        $this->assertStringContainsString('let body = AddressStoreRequest(addressLine1: addressLine1, startsAt: startsAt, `default`: `default`)', $api);
        $this->assertStringContainsString('client.response(.post, "/api/addresses", body: API.encodeBody(body)).value', $api);
        // Foundation would write `addressLine1` back as `address_line1`, so the key is spelled out.
        $this->assertStringContainsString('case addressLine1 = "address_line_1"', $models);
        $this->assertStringContainsString('case startsAt = "starts_at"', $models);
        $this->assertStringContainsString('struct AddressStoreRequest: Encodable, Sendable {', $models);
    }

    #[Test]
    public function a_model_spells_properties_the_way_the_decoder_delivers_keys(): void
    {
        [, $models] = $this->generate([
            '/things' => ['get' => [
                'operationId' => 'thing.show',
                'responses' => self::json([
                    'type' => 'object',
                    'properties' => [
                        'user_id' => ['type' => 'integer'],
                        'address_line_1' => ['type' => 'string'],
                        'Content-Type' => ['type' => 'string'],
                    ],
                    'required' => ['user_id', 'address_line_1', 'Content-Type'],
                ]),
            ]],
        ]);

        $this->assertStringContainsString('let userId: Int', $models);
        $this->assertStringContainsString('let addressLine1: String', $models);
        $this->assertStringContainsString('let contentType: String', $models);
        // Only the key Swift cannot spell needs a raw value.
        $this->assertStringContainsString("        case userId\n        case addressLine1\n        case contentType = \"Content-Type\"", $models);
    }

    #[Test]
    public function a_model_without_awkward_keys_relies_on_the_synthesized_coding_keys(): void
    {
        [, $models] = $this->generate([], ['Event' => [
            'type' => 'object',
            'properties' => ['id' => ['type' => 'integer'], 'starts_at' => ['type' => ['string', 'null'], 'format' => 'date-time']],
            'required' => ['id', 'starts_at'],
        ]]);

        // Unreferenced schemas are not generated.
        $this->assertStringNotContainsString('struct Event', $models);

        [, $models] = $this->generate(
            ['/events' => ['get' => ['operationId' => 'event.index', 'responses' => self::json([
                'type' => 'array', 'items' => ['$ref' => '#/components/schemas/Event'],
            ])]]],
            ['Event' => [
                'type' => 'object',
                'properties' => ['id' => ['type' => 'integer'], 'starts_at' => ['type' => ['string', 'null'], 'format' => 'date-time']],
                'required' => ['id', 'starts_at'],
            ]],
        );

        $this->assertStringContainsString("struct Event: Decodable, Hashable, Sendable, Identifiable {\n    let id: Int\n    let startsAt: Date?\n}", $models);
        $this->assertStringNotContainsString('CodingKeys', $models);
    }

    #[Test]
    public function nested_objects_become_nested_structs_without_shadowing_foundation(): void
    {
        [, $models] = $this->generate([
            '/orders/{order}' => ['get' => [
                'operationId' => 'order.show',
                'responses' => self::json([
                    'type' => 'object',
                    'properties' => [
                        'date' => ['type' => 'object', 'properties' => ['timezone' => ['type' => 'string']]],
                        'placed_at' => ['type' => 'string', 'format' => 'date-time'],
                        'lines' => ['type' => 'array', 'items' => ['type' => 'object', 'properties' => ['sku' => ['type' => 'string']]]],
                    ],
                    'required' => ['date', 'placed_at', 'lines'],
                ]),
            ]],
        ]);

        $this->assertStringContainsString('let date: DateObject', $models);
        $this->assertStringContainsString('let placedAt: Date', $models);
        $this->assertStringContainsString('let lines: [Line]', $models);
        $this->assertStringContainsString('    struct DateObject: Decodable, Hashable, Sendable {', $models);
        $this->assertStringContainsString('    struct Line: Decodable, Hashable, Sendable {', $models);
    }

    #[Test]
    public function untyped_values_fall_back_to_any_json(): void
    {
        [$api, $models] = $this->generate([
            '/settings' => ['get' => [
                'operationId' => 'settings.show',
                'responses' => self::json([
                    'type' => 'object',
                    'properties' => [
                        'anything' => new \stdClass,
                        'either' => ['type' => ['string', 'integer']],
                        'flags' => ['type' => 'object', 'additionalProperties' => ['type' => 'boolean']],
                    ],
                    'required' => ['anything', 'either', 'flags'],
                ]),
            ]],
        ]);

        $this->assertStringContainsString('let anything: API.AnyJSON', $models);
        $this->assertStringContainsString('let either: API.AnyJSON', $models);
        $this->assertStringContainsString('let flags: [String: Bool]', $models);
        $this->assertStringContainsString('enum AnyJSON: Codable, Hashable, Sendable {', $api);
    }

    #[Test]
    public function a_multipart_body_goes_through_upload(): void
    {
        [$api] = $this->generate([
            '/photos' => ['post' => [
                'operationId' => 'photo.store',
                'requestBody' => ['content' => ['multipart/form-data' => ['schema' => [
                    'type' => 'object',
                    'properties' => [
                        'photo' => ['type' => 'string', 'format' => 'binary'],
                        'extras' => ['type' => 'array', 'items' => ['type' => 'string', 'format' => 'binary']],
                        'album_id' => ['type' => 'integer'],
                        'is_public' => ['type' => 'boolean'],
                    ],
                    'required' => ['photo', 'album_id'],
                ]]]],
                'responses' => ['201' => ['description' => '']],
            ]],
        ]);

        $this->assertStringContainsString('photo: UploadFile,', $api);
        $this->assertStringContainsString('extras: [UploadFile] = [],', $api);
        $this->assertStringContainsString('albumId: Int,', $api);
        $this->assertStringContainsString('onProgress: (@Sendable (UploadProgress) -> Void)? = nil', $api);
        $this->assertStringContainsString('files.append(API.file(photo, named: "photo"))', $api);
        $this->assertStringContainsString('files += extras.map { API.file($0, named: "extras[]") }', $api);
        $this->assertStringContainsString('fields["album_id"] = String(albumId)', $api);
        // Laravel's `boolean` rule reads "1" and "0".
        $this->assertStringContainsString('if let isPublic { fields["is_public"] = (isPublic ? "1" : "0") }', $api);
        $this->assertStringContainsString('let _: EmptyResponse = try await client.upload(files, to: "/api/photos", fields: fields, method: .post, onProgress: onProgress)', $api);
    }

    #[Test]
    public function declared_query_parameters_are_typed(): void
    {
        [$api] = $this->generate([
            '/events' => ['get' => [
                'operationId' => 'event.search',
                'parameters' => [
                    ['name' => 'per_page', 'in' => 'query', 'schema' => ['type' => 'integer']],
                    ['name' => 'ids[]', 'in' => 'query', 'required' => true, 'schema' => ['type' => 'array', 'items' => ['type' => 'integer']]],
                ],
                'responses' => ['204' => ['description' => '']],
            ]],
        ]);

        $this->assertStringContainsString('perPage: Int? = nil,', $api);
        $this->assertStringContainsString('ids: [Int],', $api);
        $this->assertStringContainsString('var parameters = query ?? QueryParameters()', $api);
        $this->assertStringContainsString('if let perPage { parameters = parameters.appending("per_page", value: String(perPage)) }', $api);
        $this->assertStringContainsString('parameters = parameters.appending("ids", values: ids.map { String($0) })', $api);
        $this->assertStringContainsString('client.get("/api/events", query: parameters)', $api);
    }

    #[Test]
    public function a_path_value_is_percent_encoded(): void
    {
        [$api] = $this->generate([
            '/files/{path}' => ['delete' => [
                'operationId' => 'file.destroy',
                'parameters' => [['name' => 'path', 'in' => 'path', 'required' => true, 'schema' => ['type' => 'string']]],
                'responses' => ['204' => ['description' => '']],
            ]],
        ]);

        $this->assertStringContainsString('func destroy(path: String) async throws {', $api);
        $this->assertStringContainsString('client.delete("/api/files/\(API.pathComponent(path))")', $api);
        $this->assertStringContainsString('allowed.remove(charactersIn: "/?#")', $api);
    }

    #[Test]
    public function scrambles_numbering_and_missing_operation_ids_still_give_names(): void
    {
        [$api] = $this->generate([
            '/events' => ['get' => ['operationId' => 'event.index_14', 'responses' => ['204' => ['description' => '']]]],
            '/health/checks' => ['get' => ['responses' => self::json(['type' => 'object', 'properties' => ['ok' => ['type' => 'boolean']]])]],
        ]);

        $this->assertStringContainsString('func index(query: QueryParameters? = nil) async throws {', $api);
        $this->assertStringContainsString('func getHealthChecks(query: QueryParameters? = nil) async throws -> GetHealthChecksResponse {', $api);
    }

    #[Test]
    public function a_body_the_generator_cannot_write_is_reported_not_guessed(): void
    {
        [$api] = $this->generate([
            '/import' => ['post' => [
                'operationId' => 'import.store',
                'requestBody' => ['content' => ['text/csv' => ['schema' => ['type' => 'string']]]],
                'responses' => ['204' => ['description' => '']],
            ]],
        ]);

        $this->assertStringContainsString('`POST /api/import`: its body is `text/csv`, which the generator does not write.', $api);
        $this->assertStringNotContainsString('ImportEndpoints', $api);
    }

    #[Test]
    public function public_access_reaches_everything_an_app_touches(): void
    {
        [$api, $models] = $this->generate(
            ['/events' => ['get' => ['operationId' => 'event.index', 'responses' => self::json([
                'type' => 'object', 'properties' => ['count' => ['type' => 'integer']], 'required' => ['count'],
            ])]]],
            options: new Options(apiName: 'ShopAPI', public: true),
        );

        $this->assertStringContainsString('public struct ShopAPI: Sendable {', $api);
        $this->assertStringContainsString('public var event: EventEndpoints', $api);
        $this->assertStringContainsString('public func index(query: QueryParameters? = nil) async throws -> EventIndexResponse {', $api);
        $this->assertStringContainsString('public struct EventIndexResponse: Decodable, Hashable, Sendable {', $models);
        $this->assertStringContainsString('    public let count: Int', $models);
    }

    #[Test]
    public function data_next_to_more_than_status_fields_stays_wrapped(): void
    {
        [$api] = $this->generate([
            '/events/{event}' => ['get' => [
                'operationId' => 'event.show',
                'parameters' => [['name' => 'event', 'in' => 'path', 'required' => true, 'schema' => ['type' => 'integer']]],
                'responses' => self::json([
                    'type' => 'object',
                    'properties' => [
                        'data' => ['type' => 'object', 'properties' => ['id' => ['type' => 'integer']]],
                        'meta' => ['type' => 'object', 'properties' => ['version' => ['type' => 'string']]],
                    ],
                ]),
            ]],
        ]);

        $this->assertStringContainsString('-> EventShowResponse {', $api);
        $this->assertStringNotContainsString('Envelope', $api);
    }

    #[Test]
    public function answers_that_differ_only_in_their_messages_are_one_type(): void
    {
        $answer = fn (string $message) => [
            'type' => 'object',
            'properties' => [
                'message' => ['type' => 'string', 'const' => $message],
                'verified_at' => ['type' => 'string'],
            ],
            'required' => ['message', 'verified_at'],
        ];

        [$api, $models] = $this->generate([
            '/account/verify' => ['post' => [
                'operationId' => 'account.verify',
                'responses' => self::json(['anyOf' => [$answer('Verified'), $answer('Already verified')]]),
            ]],
        ]);

        $this->assertStringContainsString('func verify() async throws -> AccountVerifyResponse {', $api);
        $this->assertStringContainsString("    let message: String\n    let verifiedAt: String\n", $models);
    }

    #[Test]
    public function a_version_in_a_route_name_does_not_become_a_namespace(): void
    {
        [$api] = $this->generate([
            '/v1/me' => ['get' => [
                'operationId' => 'v1.me',
                'tags' => ['Profile'],
                'responses' => self::json(['type' => 'object', 'properties' => ['id' => ['type' => 'integer']]]),
            ]],
            '/v2/events' => ['get' => [
                'operationId' => 'v2.events.index',
                'responses' => self::json(['type' => 'object', 'properties' => ['id' => ['type' => 'integer']]]),
            ]],
        ]);

        $this->assertStringContainsString('var profile: ProfileEndpoints', $api);
        $this->assertStringContainsString('var events: EventsEndpoints', $api);
        $this->assertStringNotContainsString('V1Endpoints', $api);
    }

    #[Test]
    public function the_output_is_stable(): void
    {
        $spec = json_decode((string) file_get_contents(__DIR__.'/fixtures/testapp-openapi.json'), true);

        $this->assertSame((new Generator)->generate($spec), (new Generator)->generate($spec));
    }
}
