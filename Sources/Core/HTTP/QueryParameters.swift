import Foundation

/// The query string of a request.
///
/// A dictionary literal covers the common case, and reads the same as it did
/// when this was a `[String: String]`:
///
/// ```swift
/// try await client.get("/api/events", query: ["page": "2", "per_page": "50"])
/// ```
///
/// Unlike a dictionary, a name may appear more than once — which is how PHP,
/// and so Laravel, receives an array:
///
/// ```swift
/// // ?ids[]=1&ids[]=2
/// let query: QueryParameters = ["ids[]": "1", "ids[]": "2"]
/// let same = QueryParameters().appending("ids", values: ["1", "2"])
///
/// // ?filter[status]=open — nested keys are just names
/// let filtered: QueryParameters = ["filter[status]": "open"]
/// ```
///
/// ## Ordering
///
/// Parameters built from a literal or a dictionary are sorted by name, so the
/// same parameters always produce the same URL. Values sharing a name keep the
/// order they were written in, because for an array that order is data.
/// ``init(items:)`` sorts nothing, for an API that reads its query positionally.
public struct QueryParameters: Sendable, Hashable {
    /// The parameters, in the order they are written to the URL.
    public private(set) var items: [URLQueryItem]

    /// No parameters.
    public init() {
        self.items = []
    }

    /// Parameters sent exactly as given, in the order given.
    public init(items: [URLQueryItem]) {
        self.items = items
    }

    /// One parameter per entry, sorted by name.
    public init(_ dictionary: [String: String]) {
        self.items = Self.sorted(dictionary.map { URLQueryItem(name: $0.key, value: $0.value) })
    }

    /// Whether there is nothing to append to the URL.
    public var isEmpty: Bool { items.isEmpty }

    /// Adds one parameter, after any that already share its name.
    public func appending(_ name: String, value: String) -> QueryParameters {
        var copy = self
        copy.items = Self.sorted(items + [URLQueryItem(name: name, value: value)])
        return copy
    }

    /// Adds an array the way PHP reads one: `name[]=a&name[]=b`.
    ///
    /// The brackets are added here, so pass the bare name.
    public func appending(_ name: String, values: [String]) -> QueryParameters {
        var copy = self
        copy.items = Self.sorted(items + values.map { URLQueryItem(name: "\(name)[]", value: $0) })
        return copy
    }

    /// Sorts by name, keeping same-named items in their original order.
    ///
    /// The offset is the tie-break because `sort` does not promise stability.
    private static func sorted(_ items: [URLQueryItem]) -> [URLQueryItem] {
        items.enumerated()
            .sorted { ($0.element.name, $0.offset) < ($1.element.name, $1.offset) }
            .map(\.element)
    }
}

extension QueryParameters: ExpressibleByDictionaryLiteral {
    /// Unlike a dictionary's literal, this one may repeat a name.
    public init(dictionaryLiteral elements: (String, String)...) {
        self.items = Self.sorted(elements.map { URLQueryItem(name: $0.0, value: $0.1) })
    }
}
