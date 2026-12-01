import Combine
import Foundation
import SwiftUI

import LaravelMobileKit

/// Examples from `Agents/laravel-mobile-kit/SKILL.md`.
///
/// The guide is what a coding agent copies from, so an example that no longer
/// compiles would be reproduced in every app it builds.

// MARK: The composition

@MainActor
final class AgentGuideEnvironment: ObservableObject {
    let client: LaravelClient
    let auth: AuthStack<AppUser>

    var session: AuthSession<AppUser> { auth.session }

    private var hasStarted = false
    private var sessionChanges: AnyCancellable?

    init() {
        let client = LaravelClient(baseURL: URL(string: "https://api.example.com")!)
        self.client = client
        self.auth = AuthStack<AppUser>(
            client: client,
            credentialStore: KeychainCredentialStore(service: "com.example.app"),
            refresh: .none
        )
        sessionChanges = auth.session.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
    }

    func start() async {
        guard !hasStarted else { return }
        hasStarted = true
        await client.use(.validationErrors)
        await auth.start()
    }
}

struct AgentGuideRootView: View {
    @EnvironmentObject private var environment: AgentGuideEnvironment

    var body: some View {
        switch environment.session.state {
        case .unknown, .restoring: ProgressView()
        case .unauthenticated: Text("Sign in")
        case let .authenticated(user): Text(user.name)
        case .unverified: Text("Offline")
        }
    }
}

// MARK: Models

struct Resource<Value: Decodable & Sendable>: Decodable, Sendable {
    let data: Value
}

// MARK: Pagination

@MainActor
final class AgentGuideEventsModel: ObservableObject {
    @Published private(set) var events: [Event] = []
    private var latest: Page<Event>?

    func loadMore(using client: LaravelClient) async throws {
        let page: Page<Event>? = if let latest {
            try await client.nextPage(after: latest)
        } else {
            try await client.page("/api/events", query: ["per_page": "20"])
        }
        guard let page else { return }
        latest = page
        events += page.items
    }
}

// MARK: Testing

actor AgentGuideStubTransport: HTTPTransport {
    let status: Int
    let json: String

    init(status: Int = 200, json: String) {
        self.status = status
        self.json = json
    }

    func execute(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        (
            Data(json.utf8),
            HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        )
    }
}

enum AgentGuideSnippets {
    @MainActor
    static func tokenAuthentication(
        environment: AgentGuideEnvironment,
        email: String,
        password: String,
        name: String,
        pin: String
    ) async throws {
        try await environment.auth.login(email: email, password: password, deviceName: "iPhone")
        try await environment.auth.login(fields: ["username": name, "pin": pin])
        try await environment.auth.register(fields: [
            "name": name, "email": email,
            "password": password, "password_confirmation": password,
        ])
        await environment.auth.logout()
    }

    @MainActor
    static func customRoutes(client: LaravelClient, store: any CredentialStore) -> AuthStack<AppUser> {
        AuthStack<AppUser>(
            client: client,
            credentialStore: store,
            configuration: AuthConfiguration(
                loginEndpoint: "/api/auth/token",
                userEndpoint: "/api/me"
            ),
            refresh: .none
        )
    }

    @MainActor
    static func cookieSession(email: String, password: String) async throws {
        let client = await LaravelClient.sanctumSPA(baseURL: baseURL)
        await client.use(.validationErrors)

        let session = SanctumSPASession<AppUser>(client: client)
        let auth = SanctumSPAAuth<AppUser>(client: client, session: session)

        await session.restore()
        try await auth.login(email: email, password: password)
        await auth.logout()
    }

    static func requests(client: LaravelClient, id: Int, draft: EventDraft, changes: EventDraft) async throws {
        let events: [Event] = try await client.get("/api/events")
        let event: Event = try await client.post("/api/events", body: draft)
        let updated: Event = try await client.patch("/api/events/\(id)", body: changes)
        let _: EmptyResponse = try await client.delete("/api/events/\(id)")

        let filtered: [Event] = try await client.get(
            "/api/events",
            query: ["filter[status]": "open", "ids[]": "1", "ids[]": "2"]
        )
        let wrapped = try await (client.get("/api/events/1") as Resource<Event>).data

        _ = (events, event, updated, filtered, wrapped)
    }

    static func validation(client: LaravelClient, draft: EventDraft) async -> (LaravelValidationError?, String?) {
        do {
            let _: Event = try await client.post("/api/events", body: draft)
            return (nil, nil)
        } catch let error as LaravelValidationError {
            _ = error.firstError(for: "title")
            return (error, nil)
        } catch {
            return (nil, error.localizedDescription)
        }
    }

    static func upload(client: LaravelClient, jpegData: Data, caption: String) async throws {
        let response: AvatarResponse = try await client.upload(
            jpegData,
            to: "/api/avatar",
            fieldName: "avatar",
            fileName: "avatar.jpg",
            fields: ["caption": caption]
        ) { progress in
            _ = progress.fractionCompleted ?? 0
        }
        _ = response
        _ = client.directUploader()
    }

    static func errors(client: LaravelClient) async {
        do {
            let _: Event = try await client.get("/api/events/1")
        } catch let error as LaravelValidationError {
            _ = error.message
        } catch AuthError.sessionExpired {
            // The session already moved to `.unauthenticated`.
        } catch let error as LaravelError {
            _ = (error.isNotFound, error.isForbidden, error.isServerError, error.isTimeout, error.isCancelled)
            _ = (error.statusCode, error.httpError?.bodyText)
        } catch {}
    }

    static func versioning(client: LaravelClient, authConfiguration: AuthConfiguration) async throws {
        await client.use(.apiVersion(.v1))
        let _: [Event] = try await client.get("/api/events")
        await client.use(APIVersionMiddleware(version: .v1, excluding: authConfiguration))
    }

    static func testing() -> (LaravelClient, InMemoryCredentialStore) {
        let client = LaravelClient(
            baseURL: URL(string: "https://api.test")!,
            transport: AgentGuideStubTransport(json: #"[{"id":1,"title":"Launch","starts_at":null}]"#)
        )
        return (client, InMemoryCredentialStore())
    }
}
