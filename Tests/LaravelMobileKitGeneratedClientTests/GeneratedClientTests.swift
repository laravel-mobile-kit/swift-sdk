import Foundation
import OpenAPIRuntime
import Testing

import LaravelMobileKit
import LaravelMobileKitOpenAPI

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
            HTTPURLResponse(
                url: request.url!,
                statusCode: status,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"]
            )!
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
    private func api(_ transport: RecordingTransport, validationErrors: Bool = false) async throws -> Client {
        let client = LaravelClient(
            configuration: LaravelClientConfiguration(
                baseURL: URL(string: "https://api.example.com")!,
                retryPolicy: .none
            ),
            transport: transport
        )
        if validationErrors {
            await client.use(.validationErrors)
        }
        return Client(
            serverURL: try Servers.Server1.url(),
            configuration: .laravel,
            transport: LaravelClientTransport(client)
        )
    }

    @Test("A paginated endpoint decodes, Laravel's timestamps included")
    func paginated() async throws {
        let transport = RecordingTransport(body: #"""
        {"current_page":1,"data":[{"id":1,"title":"Launch","description":null,"starts_at":"2026-01-15T10:30:00.000000Z","is_published":true,"created_at":"2026-01-01T00:00:00.000000Z","updated_at":null}],"first_page_url":"https://api.example.com/api/events?page=1","from":1,"last_page":3,"last_page_url":"https://api.example.com/api/events?page=3","links":[],"next_page_url":"https://api.example.com/api/events?page=2","path":"https://api.example.com/api/events","per_page":1,"prev_page_url":null,"to":1,"total":3}
        """#)

        let page = try await api(transport).listEvents().ok.body.json

        #expect(page.data.map(\.title) == ["Launch"])
        #expect(page.data.first?.startsAt == Date(timeIntervalSince1970: 1_768_473_000))
        #expect(page.data.first?.isPublished == true)
        #expect(page.total == 3)
        #expect(page.nextPageUrl != nil)
        // The host comes from the LaravelClient, the /api prefix from the document.
        #expect(await transport.last?.url?.absoluteString == "https://api.example.com/api/events")
    }

    @Test("A path parameter is filled in")
    func pathParameter() async throws {
        let transport = RecordingTransport(body: #"""
        {"data":{"id":7,"title":"Launch","description":"Doors at six","starts_at":null,"is_published":false,"created_at":null}}
        """#)

        let event = try await api(transport).showEvent(path: .init(event: 7)).ok.body.json.data

        #expect(event.id == 7)
        #expect(event.description == "Doors at six")
        #expect(await transport.last?.url?.path == "/api/events/7")
    }

    @Test("A body is sent under the API's own field names, dates as Laravel writes them")
    func body() async throws {
        let transport = RecordingTransport(status: 201, body: #"""
        {"data":{"id":8,"title":"Launch","description":null,"starts_at":"2026-01-15T10:30:00.000000Z","is_published":false,"created_at":null}}
        """#)
        let startsAt = Date(timeIntervalSince1970: 1_768_473_000)

        let created = try await api(transport)
            .storeEvent(body: .json(.init(title: "Launch", startsAt: startsAt)))
            .created.body.json.data

        #expect(created.id == 8)
        let request = await transport.last
        let body = jsonBody(request)
        #expect(body["title"] as? String == "Launch")
        #expect(body["starts_at"] as? String == LaravelDateFormat.string(from: startsAt))
        // An omitted optional is left out, not sent as null.
        #expect(body.keys.sorted() == ["starts_at", "title"])
        #expect(request?.httpMethod == "POST")
        #expect(request?.value(forHTTPHeaderField: "Content-Type") == "application/json; charset=utf-8")
    }

    @Test("A documented 422 arrives as its typed case, even with .validationErrors registered")
    func validation() async throws {
        let transport = RecordingTransport(status: 422, body: #"""
        {"message":"The title field must be at least 3 characters.","errors":{"title":["The title field must be at least 3 characters."]}}
        """#)

        let output = try await api(transport, validationErrors: true)
            .storeEvent(body: .json(.init(title: "x", startsAt: Date())))

        let payload = try output.unprocessableContent.body.json
        #expect(payload.errors.additionalProperties["title"] == ["The title field must be at least 3 characters."])
    }

    @Test("A documented 404 arrives as its typed case")
    func notFound() async throws {
        let transport = RecordingTransport(status: 404, body: #"{"message":"No query results for model [App\\Models\\Event] 99"}"#)

        let output = try await api(transport).showEvent(path: .init(event: 99))

        #expect(try output.notFound.body.json.message.hasPrefix("No query results"))
    }

    @Test("A key Swift cannot spell still decodes")
    func awkwardKey() async throws {
        let transport = RecordingTransport(body: #"""
        {"url":"https://storage.example.com/x","method":"PUT","headers":{"Content-Type":"image/png"},"key":"direct/x/a.png","bucket":"local","uuid":"x"}
        """#)

        let authorization = try await api(transport)
            .authorizeUpload(body: .json(.init(filename: "a.png", contentType: "image/png")))
            .ok.body.json

        #expect(authorization.headers.contentType == "image/png")
        #expect(authorization.method == .put)
        #expect(jsonBody(await transport.last)["content_type"] as? String == "image/png")
    }

    @Test("A multipart endpoint sends each part under the field it validates")
    func multipart() async throws {
        let transport = RecordingTransport(status: 201, body: #"""
        {"path":"avatars/a.png","original_name":"a.png","mime":"image/png","size":4,"caption":"Hi","fields":{"caption":"Hi"}}
        """#)

        let stored = try await api(transport).uploadAvatar(body: .multipartForm([
            .file(.init(payload: .init(body: HTTPBody(Data("\u{89}PNG".utf8))), filename: "a.png")),
            .caption(.init(payload: .init(body: HTTPBody("Hi")))),
        ])).created.body.json

        #expect(stored.originalName == "a.png")
        #expect(stored.fields.additionalProperties == ["caption": "Hi"])

        let request = try #require(await transport.last)
        let contentType = try #require(request.value(forHTTPHeaderField: "Content-Type"))
        #expect(contentType.hasPrefix("multipart/form-data; boundary="))
        let sent = String(decoding: try #require(request.httpBody), as: UTF8.self)
        #expect(sent.contains(#"form-data; filename="a.png"; name="file""#))
        #expect(sent.contains(#"name="caption""#))
    }

    /// A response from `GET /api/user`, as the fixture writes it.
    private let user = #"{"id":1,"name":"Ada","email":"ada@example.com","email_verified_at":"2026-01-15T10:30:00.000000Z","created_at":"2026-01-01T00:00:00.000000Z","updated_at":null}"#

    private typealias GeneratedUser = Operations.currentUser.Output.Ok.Body.JsonPayload

    /// An auth stack holding a stored token, which reads the user through the
    /// generated client, and that client.
    @MainActor
    private func authStack(_ transport: RecordingTransport) throws -> (AuthStack<GeneratedUser>, Client) {
        let client = LaravelClient(
            configuration: LaravelClientConfiguration(
                baseURL: URL(string: "https://api.example.com")!,
                retryPolicy: .none
            ),
            transport: transport
        )
        let api = Client(
            serverURL: try Servers.Server1.url(),
            configuration: .laravel,
            transport: LaravelClientTransport(client)
        )
        let auth = AuthStack<GeneratedUser>(
            client: client,
            credentialStore: InMemoryCredentialStore(credential: AuthCredential(accessToken: "stored"))
        ) { _ in
            try await api.currentUser().ok.body.json
        }
        return (auth, api)
    }

    @Test("With the auth stack, a rejected token ends the session and the call throws instead of returning .unauthorized")
    @MainActor
    func unauthorizedWithAuthStack() async throws {
        let transport = RecordingTransport(status: 401, body: #"{"message":"Unauthenticated."}"#)
        let (auth, api) = try authStack(transport)
        await auth.install()

        await #expect {
            _ = try await api.currentUser()
        } throws: { error in
            ((error as? ClientError)?.underlyingError as? AuthError) == .sessionExpired
        }
        #expect(auth.session.state == .unauthenticated)
    }

    @Test("The auth stack restores the session with the generated user")
    @MainActor
    func generatedUserRestores() async throws {
        let (auth, _) = try authStack(RecordingTransport(body: user))

        await auth.start()

        // Decoded by the generated client: the snake-case keys and Laravel's
        // timestamps arrive, which the LaravelClient's decoder would drop.
        let restored = try #require(auth.session.user)
        #expect(restored.email == "ada@example.com")
        #expect(restored.emailVerifiedAt == Date(timeIntervalSince1970: 1_768_473_000))
    }

    @Test("A token rejected while restoring through the generated client signs out")
    @MainActor
    func generatedUserRejected() async throws {
        let transport = RecordingTransport(status: 401, body: #"{"message":"Unauthenticated."}"#)
        let (auth, _) = try authStack(transport)

        await auth.start()

        #expect(auth.session.state == .unauthenticated)
        #expect(try await auth.credentialStore.retrieve() == nil)
    }

    @Test("A failure without a response surfaces as the kit's error")
    func networkFailure() async throws {
        let client = LaravelClient(
            configuration: LaravelClientConfiguration(
                baseURL: URL(string: "https://api.example.com")!,
                retryPolicy: .none
            ),
            transport: FailingTransport()
        )
        let api = Client(
            serverURL: try Servers.Server1.url(),
            configuration: .laravel,
            transport: LaravelClientTransport(client)
        )

        await #expect {
            _ = try await api.listEvents()
        } throws: { error in
            (error as? ClientError)?.laravelError?.isTimeout == true
        }
    }
}

private struct FailingTransport: HTTPTransport {
    func execute(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        throw LaravelError.timeout
    }
}
