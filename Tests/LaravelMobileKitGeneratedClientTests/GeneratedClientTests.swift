import Foundation
import Testing

import LaravelMobileKit

/// Answers every request with one canned response, and keeps what it was sent.
private actor RecordingTransport: HTTPTransport {
    private let status: Int
    private let body: String
    private(set) var requests: [URLRequest] = []

    init(status: Int = 200, body: String) {
        self.status = status
        self.body = body
    }

    func execute(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        return (
            Data(body.utf8),
            HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
        )
    }

    var last: URLRequest? { requests.last }
}

/// The JSON body of `request`, as Laravel will read it.
private func jsonBody(_ request: URLRequest?) -> [String: Any] {
    guard let data = request?.httpBody else { return [:] }
    return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
}

/// The generated client against canned responses: what it sends, and what it
/// makes of the answer. Payloads are copied from the fixture's real responses.
@Suite("Generated client")
struct GeneratedClientTests {
    private func api(_ transport: RecordingTransport) -> API {
        API(client: LaravelClient(
            configuration: LaravelClientConfiguration(
                baseURL: URL(string: "https://api.example.com")!,
                retryPolicy: .none
            ),
            transport: transport
        ))
    }

    @Test("A paginated endpoint returns a Page of the generated model")
    func paginated() async throws {
        let transport = RecordingTransport(body: #"""
        {"current_page":1,"data":[{"id":1,"title":"Launch","description":null,"starts_at":"2026-01-15T10:30:00.000000Z","is_published":true,"created_at":"2026-01-01T00:00:00.000000Z","updated_at":null}],"first_page_url":"https://api.example.com/api/events?page=1","from":1,"last_page":3,"last_page_url":"https://api.example.com/api/events?page=3","links":[],"next_page_url":"https://api.example.com/api/events?page=2","path":"https://api.example.com/api/events","per_page":1,"prev_page_url":null,"to":1,"total":3}
        """#)

        let page = try await api(transport).event.index(query: ["per_page": "1"])

        #expect(page.items.map(\.title) == ["Launch"])
        #expect(page.items.first?.startsAt != nil)
        #expect(page.items.first?.isPublished == true)
        #expect(page.hasNextPage)
        #expect(await transport.last?.url?.absoluteString == "https://api.example.com/api/events?per_page=1")
    }

    @Test("A single resource arrives unwrapped from data")
    func unwrapped() async throws {
        let transport = RecordingTransport(body: #"""
        {"data":{"id":7,"title":"Launch","description":"Doors at six","starts_at":null,"is_published":false,"created_at":null}}
        """#)

        let event = try await api(transport).event.show(event: 7)

        #expect(event.id == 7)
        #expect(event.description == "Doors at six")
        #expect(await transport.last?.url?.path == "/api/events/7")
    }

    @Test("A body is sent under the API's own field names")
    func bodyKeys() async throws {
        let transport = RecordingTransport(status: 201, body: #"""
        {"data":{"id":8,"title":"Launch","description":null,"starts_at":"2026-01-15T10:30:00.000000Z","is_published":false,"created_at":null}}
        """#)
        let startsAt = Date(timeIntervalSince1970: 1_768_473_000)

        let created = try await api(transport).event.store(title: "Launch", startsAt: startsAt)

        #expect(created.id == 8)
        let body = jsonBody(await transport.last)
        #expect(body["title"] as? String == "Launch")
        #expect(body["starts_at"] as? String == LaravelDateFormat.string(from: startsAt))
        // An omitted optional is left out, not sent as null.
        #expect(body.keys.sorted() == ["starts_at", "title"])
        #expect(await transport.last?.httpMethod == "POST")
    }

    @Test("A key Swift cannot spell still decodes")
    func awkwardKey() async throws {
        let transport = RecordingTransport(body: #"""
        {"url":"https://storage.example.com/x","method":"PUT","headers":{"Content-Type":"image/png"},"key":"direct/x/a.png","bucket":"local","uuid":"x"}
        """#)

        let authorization = try await api(transport).upload.authorizeUpload(
            filename: "a.png",
            contentType: "image/png"
        )

        #expect(authorization.headers.contentType == "image/png")
        #expect(jsonBody(await transport.last)["content_type"] as? String == "image/png")
    }

    @Test("A multipart endpoint sends the file under the field it validates")
    func multipart() async throws {
        let transport = RecordingTransport(status: 201, body: #"""
        {"path":"avatars/a.png","original_name":"a.png","mime":"image/png","size":4,"caption":"Hi","fields":{"caption":"Hi"}}
        """#)

        let stored = try await api(transport).upload.avatar(
            file: UploadFile(data: Data("PNG!".utf8), fileName: "a.png"),
            caption: "Hi"
        )

        #expect(stored.fields == ["caption": "Hi"])

        let request = try #require(await transport.last)
        let body = String(decoding: try #require(request.httpBody), as: UTF8.self)
        #expect(request.value(forHTTPHeaderField: "Content-Type")?.hasPrefix("multipart/form-data") == true)
        #expect(body.contains(#"name="file"; filename="a.png""#))
        #expect(body.contains(#"name="caption""#))
    }

    @Test("A 422 arrives as a validation error naming the field")
    func validation() async throws {
        let transport = RecordingTransport(status: 422, body: #"""
        {"message":"The title field is required.","errors":{"title":["The title field is required."]}}
        """#)
        let api = api(transport)
        await api.client.use(.validationErrors)

        do {
            _ = try await api.event.store(title: "", startsAt: Date())
            Issue.record("The request should have failed validation")
        } catch let error as LaravelValidationError {
            #expect(error.firstError(for: "title") == "The title field is required.")
        }
    }

    @Test("A path value cannot change the path")
    func pathEncoding() {
        #expect(API.pathComponent("a/b?c#d e") == "a%2Fb%3Fc%23d%20e")
        #expect(API.pathComponent(42) == "42")
    }
}
