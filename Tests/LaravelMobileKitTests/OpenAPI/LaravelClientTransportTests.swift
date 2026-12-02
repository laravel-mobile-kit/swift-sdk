import Foundation
import HTTPTypes
import OpenAPIRuntime
import Testing

@testable import LaravelMobileKit
import LaravelMobileKitOpenAPI

@Suite("OpenAPI transport")
struct LaravelClientTransportTests {
    private let serverURL = URL(string: "http://localhost:8000/api")!

    private func transport(
        _ mock: MockTransport,
        retryPolicy: RetryPolicy = .none
    ) -> LaravelClientTransport {
        LaravelClientTransport(LaravelClient(
            configuration: LaravelClientConfiguration(
                baseURL: URL(string: "https://api.example.com")!,
                retryPolicy: retryPolicy
            ),
            transport: mock
        ))
    }

    private func send(
        _ transport: LaravelClientTransport,
        _ path: String,
        method: HTTPRequest.Method = .get,
        headers: HTTPFields = [:],
        body: String? = nil
    ) async throws -> (HTTPResponse, String?) {
        let (response, responseBody) = try await transport.send(
            HTTPRequest(method: method, scheme: nil, authority: nil, path: path, headerFields: headers),
            body: body.map { HTTPBody($0) },
            baseURL: serverURL,
            operationID: "test"
        )
        let text: String? = if let responseBody {
            try await String(collecting: responseBody, upTo: .max)
        } else {
            nil
        }
        return (response, text)
    }

    @Test("The client's base URL is used, with the server URL's path as a prefix")
    func serverPath() async throws {
        let mock = MockTransport(json: "{}")

        _ = try await send(transport(mock), "/events/7?include=tags")

        #expect(await mock.lastRequest?.url?.absoluteString == "https://api.example.com/api/events/7?include=tags")
    }

    @Test("A generated header replaces the client's default rather than joining it")
    func headerSpelling() async throws {
        let mock = MockTransport(json: "{}")

        _ = try await send(
            transport(mock), "/avatar", method: .post,
            headers: [.contentType: "multipart/form-data; boundary=abc"],
            body: "--abc--"
        )

        let request = try #require(await mock.lastRequest)
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "multipart/form-data; boundary=abc")
        #expect(request.allHTTPHeaderFields?.keys.filter { $0.lowercased() == "content-type" }.count == 1)
        #expect(request.httpMethod == "POST")
        #expect(request.httpBody == Data("--abc--".utf8))
    }

    @Test("An Idempotency-Key header makes a POST safe to retry")
    func idempotencyKey() async throws {
        let mock = MockTransport(statusCodes: [503, 201])
        let policy = RetryPolicy(maxRetries: 1, backoffStrategy: .none, jitter: .none)

        let (response, _) = try await send(
            transport(mock, retryPolicy: policy), "/events", method: .post,
            headers: [HTTPField.Name("idempotency-key")!: "key-1"]
        )

        #expect(response.status.code == 201)
        #expect(await mock.attemptCount == 2)
        #expect(await mock.lastRequest?.value(forHTTPHeaderField: "Idempotency-Key") == "key-1")
    }

    @Test("A non-2xx response is returned for the generated client to match, not thrown")
    func errorStatus() async throws {
        let mock = MockTransport(statusCode: 404, body: Data(#"{"message":"Not found."}"#.utf8), headers: ["Content-Type": "application/json"])

        let (response, body) = try await send(transport(mock), "/events/99")

        #expect(response.status.code == 404)
        #expect(response.headerFields[.contentType] == "application/json")
        #expect(body == #"{"message":"Not found."}"#)
    }

    @Test("A 422 the validation middleware claimed is handed back as the response")
    func validationResponse() async throws {
        let payload = #"{"message":"The title field is required.","errors":{"title":["The title field is required."]}}"#
        let mock = MockTransport(statusCode: 422, json: payload)
        let transport = transport(mock)
        await transport.client.use(.validationErrors)

        let (response, body) = try await send(transport, "/events", method: .post, body: "{}")

        #expect(response.status.code == 422)
        #expect(response.headerFields[.contentType] == "application/json")
        #expect(body == payload)
    }

    @Test("A 401 is recovered by the client before the generated client sees it")
    func unauthorizedRecovery() async throws {
        let mock = MockTransport(statusCodes: [401, 200], json: #"{"id":1}"#)
        let transport = transport(mock)
        await transport.client.use(retryDecider: RecoverOnce())

        let (response, _) = try await send(transport, "/user")

        #expect(response.status.code == 200)
        #expect(await mock.attemptCount == 2)
    }

    @Test("A failure without a response is thrown as LaravelError")
    func networkFailure() async throws {
        let mock = MockTransport.alwaysFailing(with: LaravelError.timeout)

        await #expect {
            _ = try await send(transport(mock), "/events")
        } throws: { error in
            (error as? LaravelError)?.isTimeout == true
        }
    }

    @Test("A method LaravelClient cannot send is reported, not sent")
    func unsupportedMethod() async throws {
        let mock = MockTransport(json: "{}")

        await #expect(throws: LaravelClientTransport.UnsupportedMethodError.self) {
            _ = try await send(transport(mock), "/events", method: .head)
        }
        #expect(await mock.attemptCount == 0)
    }

    @Test("Laravel's microsecond timestamps round-trip through the transcoder")
    func dates() throws {
        let transcoder = LaravelDateTranscoder()

        let date = try transcoder.decode("2026-01-15T10:30:00.123456Z")

        #expect(abs(date.timeIntervalSince1970 - 1_768_473_000.123) < 0.001)
        #expect(try transcoder.decode("2026-01-15 10:30:00") == Date(timeIntervalSince1970: 1_768_473_000))
        #expect(try transcoder.encode(Date(timeIntervalSince1970: 1_768_473_000)) == "2026-01-15T10:30:00.000Z")
        #expect(throws: DecodingError.self) { try transcoder.decode("yesterday") }
    }
}

/// Says yes to the first 401 it sees, the way the auth stack does after a refresh.
private actor RecoverOnce: RetryDecider {
    private var used = false

    func shouldRetry(_ error: LaravelError, request: Request, attempt: Int) async throws -> Bool {
        guard error.isUnauthorized, !used else { return false }
        used = true
        return true
    }
}
