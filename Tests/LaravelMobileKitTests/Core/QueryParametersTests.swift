import Foundation
import Testing

import LaravelMobileKitCore

@Suite("Query parameters")
struct QueryParametersTests {
    let baseURL = URL(string: "https://api.example.com")!

    private func sentQuery(_ query: QueryParameters?) async throws -> String? {
        let transport = MockTransport(json: "{}")
        let client = LaravelClient(configuration: .withoutRetries(baseURL), transport: transport)
        _ = try await client.raw(.get, "/api/events", query: query)
        return await transport.lastRequest?.url?.query(percentEncoded: false)
    }

    @Test("A literal is sorted by name, so the same parameters make the same URL")
    func literalIsSorted() async throws {
        #expect(try await sentQuery(["per_page": "50", "page": "2"]) == "page=2&per_page=50")
    }

    @Test("A name may repeat, and its values keep the order they were written in")
    func repeatedNamesKeepTheirOrder() async throws {
        let query: QueryParameters = ["ids[]": "3", "page": "1", "ids[]": "1", "ids[]": "2"]

        #expect(try await sentQuery(query) == "ids[]=3&ids[]=1&ids[]=2&page=1")
    }

    @Test("An array is sent the way PHP reads one")
    func arraysUseBrackets() async throws {
        let query = QueryParameters(["page": "1"]).appending("ids", values: ["2", "1"])

        #expect(try await sentQuery(query) == "ids[]=2&ids[]=1&page=1")
    }

    @Test("Nested keys are ordinary names")
    func nestedKeys() async throws {
        let query: QueryParameters = ["filter[status]": "open", "filter[owner]": "me"]

        #expect(try await sentQuery(query) == "filter[owner]=me&filter[status]=open")
    }

    @Test("Explicit items are sent in the order given")
    func explicitItemsAreNotSorted() async throws {
        let query = QueryParameters(items: [
            URLQueryItem(name: "sort", value: "-date"),
            URLQueryItem(name: "page", value: "1"),
        ])

        #expect(try await sentQuery(query) == "sort=-date&page=1")
    }

    @Test("A dictionary still works, through its initializer")
    func dictionaryInitializer() async throws {
        let filters = ["page": "2", "per_page": "50"]

        #expect(try await sentQuery(QueryParameters(filters)) == "page=2&per_page=50")
        #expect(QueryParameters(filters) == ["page": "2", "per_page": "50"])
    }

    @Test("Appending one value places it after the ones sharing its name")
    func appendingAValue() {
        let query = QueryParameters(["tag": "a"]).appending("tag", value: "b").appending("page", value: "1")

        #expect(query.items.map(\.name) == ["page", "tag", "tag"])
        #expect(query.items.compactMap(\.value) == ["1", "a", "b"])
    }

    @Test("No parameters leave the URL without a query")
    func emptyQuery() async throws {
        #expect(QueryParameters().isEmpty)
        #expect(try await sentQuery(QueryParameters()) == nil)
    }
}
