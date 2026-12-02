import Foundation
import OpenAPIRuntime
import Testing

import LaravelMobileKit
import LaravelMobileKitOpenAPI

/// The generated client against the real fixture in TestApp/.
///
/// This is the claim generation makes, checked end to end: the types written
/// from Scramble's description of the app decode what the app actually
/// returns, and the requests built from it are ones the app accepts — sent
/// through the kit, with the token the auth stack keeps.
@Suite(
    "Generated client against Laravel",
    .enabled(if: LiveFixture.baseURL != nil, "Set LARAVEL_TEST_URL to run against the fixture"),
    .serialized
)
@MainActor
struct GeneratedClientLiveTests {
    /// The app's own user model. The generated one decodes through the
    /// generated client; `AuthStack` decodes through `LaravelClient`, whose
    /// snake-case conversion the generated coding keys do not expect.
    struct AppUser: Decodable, Sendable, Equatable {
        let id: Int
        let email: String
    }

    /// A client signed in as the seeded user, with the generated client on top.
    private func signedIn() async throws -> (Client, AuthStack<AppUser>) {
        let client = LaravelClient(
            configuration: LaravelClientConfiguration(baseURL: try #require(LiveFixture.baseURL), retryPolicy: .none)
        )
        await client.use(.validationErrors)
        let auth = AuthStack<AppUser>(
            client: client,
            credentialStore: InMemoryCredentialStore(),
            refresh: .endpoint()
        )
        try await auth.login(email: LiveFixture.email, password: LiveFixture.password)
        let api = Client(
            serverURL: try Servers.Server1.url(),
            configuration: .laravel,
            transport: LaravelClientTransport(client)
        )
        return (api, auth)
    }

    @Test("The current user is fetched with the auth stack's token")
    func currentUser() async throws {
        let (api, auth) = try await signedIn()

        let user = try await api.currentUser().ok.body.json

        #expect(user.email == LiveFixture.email)
        #expect(auth.session.state.user?.id == user.id)
        #expect(user.createdAt != nil)
    }

    @Test("Without a token the documented 401 comes back as its case")
    func unauthenticated() async throws {
        let client = LaravelClient(
            configuration: LaravelClientConfiguration(baseURL: try #require(LiveFixture.baseURL), retryPolicy: .none)
        )
        let api = Client(
            serverURL: try Servers.Server1.url(),
            configuration: .laravel,
            transport: LaravelClientTransport(client)
        )

        let output = try await api.currentUser()

        #expect(try output.unauthorized.body.json.message == "Unauthenticated.")
    }

    @Test("Every paginator decodes")
    func pagination() async throws {
        let (api, _) = try await signedIn()

        let length = try await api.listEvents().ok.body.json
        let resource = try await api.listEventResources().ok.body.json
        let simple = try await api.listEventsSimple().ok.body.json
        let cursor = try await api.listEventsCursor().ok.body.json

        #expect(length.total == LiveFixture.seededEventCount)
        #expect(!length.data.isEmpty)
        #expect(resource.meta.total == LiveFixture.seededEventCount)
        #expect(!simple.data.isEmpty)
        #expect(cursor.nextCursor != nil)
    }

    @Test("Create, read and delete round-trip through the generated types")
    func crud() async throws {
        let (api, _) = try await signedIn()
        let startsAt = Date(timeIntervalSince1970: 1_800_000_000)

        let created = try await api.storeEvent(body: .json(.init(
            title: "Generated \(UUID().uuidString.prefix(6))",
            description: "From the generated client",
            startsAt: startsAt
        ))).created.body.json.data
        let fetched = try await api.showEvent(path: .init(event: created.id)).ok.body.json.data
        _ = try await api.destroyEvent(path: .init(event: created.id)).noContent
        let gone = try await api.showEvent(path: .init(event: created.id))

        #expect(fetched == created)
        #expect(fetched.description == "From the generated client")
        #expect(abs((fetched.startsAt ?? .distantPast).timeIntervalSince(startsAt)) < 1)
        #expect(throws: Never.self) { try gone.notFound }
    }

    @Test("Invalid input comes back as the documented 422, naming the field")
    func validation() async throws {
        let (api, _) = try await signedIn()

        let output = try await api.storeEvent(body: .json(.init(title: "x", startsAt: Date())))

        let errors = try output.unprocessableContent.body.json.errors.additionalProperties
        #expect(errors["title"]?.isEmpty == false)
    }

    @Test("A multipart upload is accepted and its response decodes")
    func avatar() async throws {
        let (api, _) = try await signedIn()

        let stored = try await api.uploadAvatar(body: .multipartForm([
            .file(.init(payload: .init(body: HTTPBody(LiveFixture.pixelPNG)), filename: "pixel.png")),
            .caption(.init(payload: .init(body: HTTPBody("From the generated client")))),
        ])).created.body.json

        #expect(stored.originalName == "pixel.png")
        #expect(stored.caption == "From the generated client")
    }

    @Test("A direct upload: authorize, send the bytes, record it")
    func directUpload() async throws {
        let (api, auth) = try await signedIn()
        let bytes = LiveFixture.pixelPNG

        let authorization = try await api.authorizeUpload(body: .json(.init(
            filename: "pixel.png",
            contentType: "image/png",
            size: bytes.count
        ))).ok.body.json
        try await auth.client.directUploader().send(
            bytes,
            to: PresignedUpload(
                url: try #require(URL(string: authorization.url)),
                method: authorization.method.rawValue,
                headers: ["Content-Type": authorization.headers.contentType]
            )
        )
        let record = try await api.completeUpload(body: .json(.init(
            uuid: authorization.uuid,
            key: authorization.key,
            filename: "pixel.png"
        ))).created.body.json

        #expect(record.uuid == authorization.uuid)
        #expect(record.size == bytes.count)
    }
}

enum LiveFixture {
    static let baseURL: URL? = ProcessInfo.processInfo.environment["LARAVEL_TEST_URL"]
        .flatMap(URL.init(string:))

    static let email = "test@example.com"
    static let password = "password"
    static let seededEventCount = 45

    /// A 1×1 transparent PNG.
    static let pixelPNG = Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg=="
    )!
}
