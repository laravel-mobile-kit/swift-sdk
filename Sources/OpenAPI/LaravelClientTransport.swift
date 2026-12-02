import Foundation
import HTTPTypes
import OpenAPIRuntime

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

import LaravelMobileKitCore
import LaravelMobileKitLaravel

/// Sends a generated client's requests through a ``LaravelClient``.
///
/// ```swift
/// let client = LaravelClient(baseURL: URL(string: "https://api.example.com")!)
/// let auth = AuthStack<User>(client: client, credentialStore: keychain)
///
/// let api = Client(
///     serverURL: try Servers.Server1.url(),
///     configuration: .laravel,
///     transport: LaravelClientTransport(client)
/// )
/// let events = try await api.eventIndex().ok.body.json.data
/// ```
///
/// Everything registered on the client applies: the token `AuthStack`
/// attaches, a refresh and one retry on `401`, the retry policy, middleware,
/// and the idempotency key, when the operation sends the header the client
/// is configured to read it from.
///
/// ## The server URL
///
/// The client's `baseURL` decides where requests go. Of the generated server
/// URL only the path is kept, as a prefix: Scramble writes the app's `APP_URL`
/// there — `http://localhost:8000/api` — and what the app needs from it is
/// `/api`. Use one ``LaravelClient`` per API host.
///
/// ## Responses
///
/// Every response the server sends reaches the generated client, whatever its
/// status, so a documented `422` or `404` arrives as its typed case —
/// `.unprocessableContent`, `.notFound` — rather than as an error. A `422`
/// that `.validationErrors` turned into a ``LaravelValidationError`` is handed
/// back as the response it came from.
///
/// A `401` on a client with an `AuthStack` is the exception, outside its
/// sign-in routes. When the stack renews the token, the retried request's
/// response is returned. When it cannot, the session ends and the call throws
/// `ClientError` with `AuthError.sessionExpired` underneath, rather than
/// returning `.unauthorized`.
///
/// Failures without a response — the network, a timeout, cancellation —
/// are thrown as ``LaravelError`` and reach the caller wrapped in
/// `ClientError`; ``OpenAPIRuntime/ClientError/laravelError`` unwraps them.
public struct LaravelClientTransport: ClientTransport {
    /// The client requests are sent through.
    public let client: LaravelClient

    public init(_ client: LaravelClient) {
        self.client = client
    }

    public func send(
        _ request: HTTPRequest,
        body: HTTPBody?,
        baseURL: URL,
        operationID: String
    ) async throws -> (HTTPResponse, HTTPBody?) {
        guard let method = HTTPMethod(rawValue: request.method.rawValue) else {
            throw UnsupportedMethodError(method: request.method.rawValue, operationID: operationID)
        }

        let idempotencyHeader = client.configuration.idempotencyKeyHeader
        var headers: [String: String] = [:]
        var idempotencyKey: String?
        for field in request.headerFields {
            let name = field.name.rawName
            if name.caseInsensitiveCompare(idempotencyHeader) == .orderedSame {
                idempotencyKey = field.value
                continue
            }
            let key = spelling(of: name)
            headers[key] = headers[key].map { "\($0), \(field.value)" } ?? field.value
        }

        let payload: Data? = if let body {
            try await Data(collecting: body, upTo: .max)
        } else {
            nil
        }

        do {
            let response = try await client.raw(
                method,
                path(of: request, under: baseURL),
                body: payload,
                options: RequestOptions(headers: headers, idempotencyKey: idempotencyKey)
            )
            return makeResponse(response.httpResponse, data: response.rawData)
        } catch let error as LaravelError {
            guard let failure = error.httpError else { throw error }
            return makeResponse(failure.response, data: failure.data ?? Data())
        } catch let error as LaravelValidationError {
            var fields = HTTPFields()
            fields[.contentType] = "application/json"
            return (
                HTTPResponse(status: .init(code: error.statusCode), headerFields: fields),
                error.rawData.isEmpty ? nil : HTTPBody(error.rawData)
            )
        }
    }

    /// The generated server URL's path, then the operation's path and query.
    private func path(of request: HTTPRequest, under baseURL: URL) -> String {
        var prefix = URLComponents(url: baseURL, resolvingAgainstBaseURL: true)?.percentEncodedPath ?? ""
        while prefix.hasSuffix("/") { prefix.removeLast() }
        return prefix + (request.path ?? "")
    }

    /// The name a header is merged into the client's headers under.
    ///
    /// The client merges headers by exact name, and the generator writes them
    /// lowercased: a `content-type` beside the default `Content-Type` would
    /// leave which one is sent to chance — and a multipart body without its
    /// boundary. The client's own spelling is used when it has one.
    private func spelling(of name: String) -> String {
        if let existing = client.configuration.defaultHeaders.keys.first(where: {
            $0.caseInsensitiveCompare(name) == .orderedSame
        }) {
            return existing
        }
        return name.split(separator: "-", omittingEmptySubsequences: false)
            .map { $0.prefix(1).uppercased() + $0.dropFirst().lowercased() }
            .joined(separator: "-")
    }

    private func makeResponse(_ response: HTTPURLResponse, data: Data) -> (HTTPResponse, HTTPBody?) {
        var fields = HTTPFields()
        for case let (name as String, value as String) in response.allHeaderFields {
            if let name = HTTPField.Name(name) {
                fields.append(HTTPField(name: name, value: value))
            }
        }
        return (
            HTTPResponse(status: .init(code: response.statusCode), headerFields: fields),
            data.isEmpty ? nil : HTTPBody(data)
        )
    }
}

extension LaravelClientTransport {
    /// An operation uses a method ``LaravelClient`` cannot send.
    public struct UnsupportedMethodError: Error, CustomStringConvertible {
        /// The method the operation declares, such as `HEAD`.
        public let method: String
        /// The operation that declares it.
        public let operationID: String

        public var description: String {
            "\(operationID) uses \(method), which LaravelClient does not send"
        }
    }
}

/// Lets the kit see what the transport threw — an `AuthSession` loading its
/// user through the generated client, say, tells a rejected credential from a
/// network failure by the error underneath.
extension ClientError: WrappedError {}

extension ClientError {
    /// The kit's error behind this failure, when the transport threw one —
    /// a network failure, a timeout, a cancellation.
    public var laravelError: LaravelError? {
        underlyingError as? LaravelError
    }
}
