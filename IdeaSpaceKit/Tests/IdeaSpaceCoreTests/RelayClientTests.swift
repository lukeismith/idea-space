import Foundation
import Testing
@testable import IdeaSpaceCore

// MARK: - URLProtocol stub

private struct CapturedRequest: Sendable {
    var method: String
    var url: URL
    var headers: [String: String]
    var body: Data?

    func header(_ name: String) -> String? {
        headers.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value
    }

    var bodyString: String? {
        body.map { String(decoding: $0, as: UTF8.self) }
    }
}

/// Lock-guarded shared state — the suite is `.serialized`, the lock covers
/// the URLSession worker threads.
private final class RelayStubState: @unchecked Sendable {
    private let lock = NSLock()
    private var responder: @Sendable (CapturedRequest) -> (status: Int, body: Data) = { _ in (200, Data()) }
    private var captured: [CapturedRequest] = []

    func reset(responder: @escaping @Sendable (CapturedRequest) -> (status: Int, body: Data)) {
        lock.lock()
        defer { lock.unlock() }
        self.responder = responder
        self.captured = []
    }

    func record(_ request: CapturedRequest) -> (status: Int, body: Data) {
        lock.lock()
        defer { lock.unlock() }
        captured.append(request)
        return responder(request)
    }

    var requests: [CapturedRequest] {
        lock.lock()
        defer { lock.unlock() }
        return captured
    }
}

private final class RelayStubProtocol: URLProtocol {
    static let state = RelayStubState()

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let captured = CapturedRequest(
            method: request.httpMethod ?? "",
            url: request.url!,
            headers: request.allHTTPHeaderFields ?? [:],
            body: Self.bodyData(of: request)
        )
        let (status, body) = Self.state.record(captured)
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: status,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    /// URLSession hands the body to protocols as a stream, not `httpBody`.
    private static func bodyData(of request: URLRequest) -> Data? {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: buffer.count)
            guard read > 0 else { break }
            data.append(buffer, count: read)
        }
        return data
    }
}

// MARK: - Tests

@Suite("RelayClient", .serialized)
struct RelayClientTests {
    private let shareJSON = """
    {"shareID":"share-1","projectID":"aaaaaaaa-0000-0000-0000-000000000001",\
    "title":"Garden beds","role":"buddy","createdAt":"2026-07-12T22:00:00Z","buddyJoined":true}
    """

    private func makeClient(token: String? = "tok-123") -> RelayClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [RelayStubProtocol.self]
        return RelayClient(
            baseURL: URL(string: "https://relay.test")!,
            session: URLSession(configuration: config),
            tokenProvider: { token }
        )
    }

    private func stub(status: Int, json: String = "") {
        RelayStubProtocol.state.reset { _ in (status, Data(json.utf8)) }
    }

    private var lastRequest: CapturedRequest? {
        RelayStubProtocol.state.requests.last
    }

    @Test("Auth posts the identity token without a bearer header")
    func auth() async throws {
        stub(status: 200, json: #"{"sessionToken":"sess-1","userID":"user-1"}"#)

        let response = try await makeClient().authenticate(identityToken: "siwa-jwt")

        #expect(response == AuthResponse(sessionToken: "sess-1", userID: "user-1"))
        let request = try #require(lastRequest)
        #expect(request.method == "POST")
        #expect(request.url.path() == "/v1/auth/apple")
        #expect(request.header("Authorization") == nil)
        #expect(request.bodyString == #"{"identityToken":"siwa-jwt"}"#)
    }

    @Test("Device registration sends token, environment, and bearer")
    func registerDevice() async throws {
        stub(status: 204)

        try await makeClient().registerDevice(apnsToken: "deadbeef", environment: .sandbox)

        let request = try #require(lastRequest)
        #expect(request.method == "POST")
        #expect(request.url.path() == "/v1/devices")
        #expect(request.header("Authorization") == "Bearer tok-123")
        #expect(request.bodyString == #"{"apnsToken":"deadbeef","environment":"sandbox"}"#)
    }

    @Test("Create share posts projectID and title, decodes 201")
    func createShare() async throws {
        stub(status: 201, json: """
        {"shareID":"share-1","inviteCode":"AB12CD34",\
        "inviteURL":"https://idea-space.app/invite/AB12CD34"}
        """)

        let response = try await makeClient().createShare(
            projectID: "aaaaaaaa-0000-0000-0000-000000000001",
            title: "Garden beds"
        )

        #expect(response.shareID == "share-1")
        #expect(response.inviteCode == "AB12CD34")
        #expect(response.inviteURL == URL(string: "https://idea-space.app/invite/AB12CD34"))
        let request = try #require(lastRequest)
        #expect(request.method == "POST")
        #expect(request.url.path() == "/v1/shares")
        #expect(request.header("Content-Type") == "application/json")
        #expect(request.bodyString ==
            #"{"projectID":"aaaaaaaa-0000-0000-0000-000000000001","title":"Garden beds"}"#)
    }

    @Test("Accept decodes the bare share object, tolerating fractional seconds")
    func accept() async throws {
        stub(status: 200, json: """
        {"shareID":"share-1","projectID":"aaaaaaaa-0000-0000-0000-000000000001",\
        "title":"Garden beds","role":"buddy","createdAt":"2026-07-12T22:00:00.123Z","buddyJoined":false}
        """)

        let share = try await makeClient().acceptInvite(code: "AB12CD34")

        #expect(share.shareID == "share-1")
        #expect(share.role == .buddy)
        #expect(!share.buddyJoined)
        #expect(share.createdAt == RelayDate.date(from: "2026-07-12T22:00:00.123Z"))
        let request = try #require(lastRequest)
        #expect(request.method == "POST")
        #expect(request.url.path() == "/v1/shares/accept")
        #expect(request.bodyString == #"{"inviteCode":"AB12CD34"}"#)
    }

    @Test("List shares GETs and splits owned/joined")
    func listShares() async throws {
        stub(status: 200, json: #"{"owned":[\#(shareJSON)],"joined":[]}"#)

        let list = try await makeClient().listShares()

        #expect(list.owned.count == 1)
        #expect(list.joined.isEmpty)
        #expect(list.owned[0].title == "Garden beds")
        let request = try #require(lastRequest)
        #expect(request.method == "GET")
        #expect(request.url.path() == "/v1/shares")
        #expect(request.body == nil || request.body?.isEmpty == true)
    }

    @Test("Share detail decodes a null snapshot")
    func shareDetailNullSnapshot() async throws {
        stub(status: 200, json: #"{"share":\#(shareJSON),"snapshot":null}"#)

        let detail = try await makeClient().shareDetail(shareID: "share-1")

        #expect(detail.share.shareID == "share-1")
        #expect(detail.snapshot == nil)
        let request = try #require(lastRequest)
        #expect(request.method == "GET")
        #expect(request.url.path() == "/v1/shares/share-1")
    }

    @Test("Share detail decodes a present snapshot")
    func shareDetailWithSnapshot() async throws {
        stub(status: 200, json: """
        {"share":\(shareJSON),"snapshot":{"projectID":"aaaaaaaa-0000-0000-0000-000000000001",\
        "title":"Garden beds","updatedAt":"2026-07-12T22:00:00Z","milestones":[\
        {"id":"m-1","title":"","steps":[\
        {"id":"s-1","title":"Cut the boards","isComplete":true,"completedAt":"2026-07-10T09:30:00Z"}]}]}}
        """)

        let detail = try await makeClient().shareDetail(shareID: "share-1")

        let snapshot = try #require(detail.snapshot)
        #expect(snapshot.milestones.count == 1)
        #expect(snapshot.milestones[0].title.isEmpty)
        #expect(snapshot.milestones[0].steps[0].isComplete)
        #expect(snapshot.milestones[0].steps[0].completedAt == RelayDate.date(from: "2026-07-10T09:30:00Z"))
    }

    @Test("Delete share issues DELETE /v1/shares/:id")
    func deleteShare() async throws {
        stub(status: 204)

        try await makeClient().deleteShare(shareID: "share-1")

        let request = try #require(lastRequest)
        #expect(request.method == "DELETE")
        #expect(request.url.path() == "/v1/shares/share-1")
        #expect(request.header("Authorization") == "Bearer tok-123")
    }

    @Test("Snapshot PUT sends the full projection body")
    func putSnapshot() async throws {
        stub(status: 204)
        let snapshot = ShareSnapshot(
            projectID: "aaaaaaaa-0000-0000-0000-000000000001",
            title: "Garden beds",
            updatedAt: RelayDate.date(from: "2026-07-12T22:00:00Z")!,
            milestones: [SnapshotMilestone(id: "m-1", title: "", steps: [
                SnapshotStep(id: "s-1", title: "Cut the boards", isComplete: false, completedAt: nil),
            ])]
        )

        try await makeClient().putSnapshot(shareID: "share-1", snapshot: snapshot)

        let request = try #require(lastRequest)
        #expect(request.method == "PUT")
        #expect(request.url.path() == "/v1/shares/share-1/snapshot")
        #expect(request.bodyString == """
        {"milestones":[{"id":"m-1","steps":[\
        {"id":"s-1","isComplete":false,"title":"Cut the boards"}],"title":""}],\
        "projectID":"aaaaaaaa-0000-0000-0000-000000000001",\
        "title":"Garden beds","updatedAt":"2026-07-12T22:00:00Z"}
        """)
    }

    @Test("Reaction without a milestone encodes an explicit null")
    func reactionNullMilestone() async throws {
        stub(status: 201)

        try await makeClient().sendReaction(shareID: "share-1", milestoneID: nil)

        let request = try #require(lastRequest)
        #expect(request.method == "POST")
        #expect(request.url.path() == "/v1/shares/share-1/reactions")
        #expect(request.bodyString == #"{"kind":"congrats","milestoneID":null}"#)
    }

    @Test("Reaction with a milestone sends its id")
    func reactionWithMilestone() async throws {
        stub(status: 201)

        try await makeClient().sendReaction(shareID: "share-1", milestoneID: "m-1")

        let request = try #require(lastRequest)
        #expect(request.bodyString == #"{"kind":"congrats","milestoneID":"m-1"}"#)
    }

    @Test("Error envelope decodes into RelayError")
    func errorEnvelope() async throws {
        stub(status: 429, json: #"{"error":{"code":"rate_limited","message":"Enough cheering for today."}}"#)

        await #expect(throws: RelayError(
            code: "rate_limited",
            message: "Enough cheering for today.",
            httpStatus: 429
        )) {
            try await makeClient().sendReaction(shareID: "share-1", milestoneID: nil)
        }
    }

    @Test("Non-envelope failure maps to a generic RelayError with the status")
    func nonEnvelopeError() async throws {
        stub(status: 500, json: "boom")

        do {
            _ = try await makeClient().listShares()
            Issue.record("Expected a throw")
        } catch let error as RelayError {
            #expect(error.code == "http_error")
            #expect(error.httpStatus == 500)
        }
    }

    @Test("Authorized calls without a token fail fast and never hit the network")
    func missingToken() async throws {
        stub(status: 200, json: #"{"owned":[],"joined":[]}"#)

        do {
            _ = try await makeClient(token: nil).listShares()
            Issue.record("Expected a throw")
        } catch let error as RelayError {
            #expect(error.isUnauthorized)
            #expect(error.httpStatus == 0)
        }
        #expect(RelayStubProtocol.state.requests.isEmpty)
    }
}
