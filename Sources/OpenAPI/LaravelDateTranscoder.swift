import Foundation
import OpenAPIRuntime

import LaravelMobileKitCore

/// Reads and writes `date-time` values the way Laravel serializes them.
///
/// The generator's default transcoder accepts ISO8601 without fractional
/// seconds, and Laravel writes microseconds — `2024-01-15T10:30:00.000000Z` —
/// so every timestamp in a Laravel response would fail to decode. This one
/// accepts what ``LaravelDateFormat`` accepts and writes what Laravel expects.
public struct LaravelDateTranscoder: DateTranscoder {
    public init() {}

    public func encode(_ date: Date) throws -> String {
        LaravelDateFormat.string(from: date)
    }

    public func decode(_ string: String) throws -> Date {
        guard let date = LaravelDateFormat.date(from: string) else {
            throw DecodingError.dataCorrupted(
                DecodingError.Context(
                    codingPath: [],
                    debugDescription: "Date '\(string)' is not in a supported format"
                )
            )
        }
        return date
    }
}

extension DateTranscoder where Self == LaravelDateTranscoder {
    /// Laravel's date formats; see ``LaravelDateTranscoder``.
    public static var laravel: LaravelDateTranscoder { LaravelDateTranscoder() }
}

extension Configuration {
    /// The generated client's configuration for a Laravel API.
    ///
    /// ```swift
    /// let api = Client(
    ///     serverURL: try Servers.Server1.url(),
    ///     configuration: .laravel,
    ///     transport: LaravelClientTransport(client)
    /// )
    /// ```
    public static var laravel: Configuration {
        Configuration(dateTranscoder: .laravel)
    }
}
