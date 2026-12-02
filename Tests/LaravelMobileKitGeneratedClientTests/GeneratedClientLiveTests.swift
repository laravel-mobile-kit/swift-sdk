import Foundation
import Testing

import LaravelMobileKit

/// The generated client against the real fixture in TestApp/.
///
/// This is the claim the generator makes, checked end to end: the types it
/// wrote from Scramble's description of the app decode what the app actually
/// returns, and the requests it builds are ones the app accepts.
@Suite(
    "Generated client against Laravel",
    .enabled(if: LiveFixture.baseURL != nil, "Set LARAVEL_TEST_URL to run against the fixture"),
    .serialized
)
@MainActor
struct GeneratedClientLiveTests {
    /// A client signed in as the seeded user, with the generated API on top.
    private func signedIn() async throws -> (API, AuthStack<User>) {
        let client = LaravelClient(
            configuration: LaravelClientConfiguration(baseURL: try #require(LiveFixture.baseURL), retryPolicy: .none)
        )
        await client.use(.validationErrors)
        // The generated `User` is what an app hands to `AuthStack`.
        let auth = AuthStack<User>(
            client: client,
            credentialStore: InMemoryCredentialStore(),
            refresh: .endpoint()
        )
        try await auth.login(email: LiveFixture.email, password: LiveFixture.password)
        return (API(client: client), auth)
    }

    @Test("The current user decodes into the generated User")
    func currentUser() async throws {
        let (api, auth) = try await signedIn()

        let user = try await api.auth.user()

        #expect(user.email == LiveFixture.email)
        #expect(auth.session.state.user == user)
    }

    @Test("Every paginator decodes, and the next page follows")
    func pagination() async throws {
        let (api, _) = try await signedIn()

        let first = try await api.event.index(query: ["per_page": "10"])
        let second = try #require(try await api.client.nextPage(after: first))
        let resource = try await api.event.resource(query: ["per_page": "10"])
        let simple = try await api.event.simple(query: ["per_page": "10"])
        let cursor = try await api.event.cursor(query: ["per_page": "10"])

        #expect(first.items.count == 10)
        #expect(first.total == LiveFixture.seededEventCount)
        #expect(second.currentPage == 2)
        #expect(Set(first.items.map(\.id)).isDisjoint(with: second.items.map(\.id)))
        #expect(resource.items.count == 10)
        #expect(simple.items.count == 10)
        #expect(cursor.nextCursor != nil)
    }

    @Test("Create, read and delete round-trip through the generated types")
    func crud() async throws {
        let (api, _) = try await signedIn()
        let startsAt = Date(timeIntervalSince1970: 1_800_000_000)

        let created = try await api.event.store(
            title: "Generated \(UUID().uuidString.prefix(6))",
            description: "From the generated client",
            startsAt: startsAt
        )
        let fetched = try await api.event.show(event: created.id)
        try await api.event.destroy(event: created.id)

        #expect(fetched == created)
        #expect(fetched.description == "From the generated client")
        #expect(abs((fetched.startsAt ?? .distantPast).timeIntervalSince(startsAt)) < 1)
        await #expect(throws: LaravelError.self) {
            _ = try await api.event.show(event: created.id)
        }
    }

    @Test("Invalid input comes back as a validation error naming the field")
    func validation() async throws {
        let (api, _) = try await signedIn()

        do {
            _ = try await api.event.store(title: "x", startsAt: Date())
            Issue.record("The request should have failed validation")
        } catch let error as LaravelValidationError {
            #expect(error.hasError(for: "title"))
        }
    }

    @Test("A multipart upload is accepted and its response decodes")
    func avatar() async throws {
        let (api, _) = try await signedIn()

        let stored = try await api.upload.avatar(
            file: UploadFile(data: LiveFixture.pixelPNG, fileName: "pixel.png"),
            caption: "From the generated client"
        )

        #expect(stored.originalName == "pixel.png")
        #expect(stored.caption == "From the generated client")
    }

    @Test("A direct upload: authorize, send the bytes, record it")
    func directUpload() async throws {
        let (api, _) = try await signedIn()
        let bytes = LiveFixture.pixelPNG

        let authorization = try await api.upload.authorizeUpload(
            filename: "pixel.png",
            contentType: "image/png",
            size: bytes.count
        )
        try await api.client.directUploader().send(
            bytes,
            to: PresignedUpload(
                url: try #require(URL(string: authorization.url)),
                method: authorization.method,
                headers: ["Content-Type": authorization.headers.contentType]
            )
        )
        let record = try await api.upload.complete(
            uuid: authorization.uuid,
            key: authorization.key,
            filename: "pixel.png"
        )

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
