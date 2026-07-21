import Foundation

/// async/await URLSession client for the relay — one method per endpoint in
/// docs/backend-api.md. Bearer tokens come from an injected provider (the
/// session token lives in the keychain, owned by BuddySession); non-2xx
/// responses decode the error envelope into `RelayError`.
public struct RelayClient: Sendable {
    public typealias TokenProvider = @Sendable () -> String?

    private let baseURL: @Sendable () -> URL
    private let session: URLSession
    private let tokenProvider: TokenProvider

    /// - Parameters:
    ///   - baseURL: fixed override for tests; nil reads `BuddyConfig.baseURL`
    ///     at request time so a settings change takes effect immediately.
    ///   - session: injectable for URLProtocol stubs.
    public init(
        baseURL: URL? = nil,
        session: URLSession = .shared,
        tokenProvider: @escaping TokenProvider
    ) {
        self.baseURL = { baseURL ?? BuddyConfig.baseURL }
        self.session = session
        self.tokenProvider = tokenProvider
    }

    // MARK: - Auth & devices

    /// `POST /v1/auth/apple` — the only unauthenticated route.
    public func authenticate(identityToken: String) async throws -> AuthResponse {
        try await send(
            "POST", "/v1/auth/apple",
            body: AuthRequest(identityToken: identityToken),
            authorized: false
        )
    }

    /// `POST /v1/devices` → 204. Idempotent upsert per (user, token).
    public func registerDevice(apnsToken: String, environment: APNSEnvironment) async throws {
        try await sendExpectingNoContent(
            "POST", "/v1/devices",
            body: DeviceRegistration(apnsToken: apnsToken, environment: environment)
        )
    }

    // MARK: - Shares

    /// `POST /v1/shares` → 201.
    public func createShare(projectID: String, title: String) async throws -> CreateShareResponse {
        try await send(
            "POST", "/v1/shares",
            body: CreateShareRequest(projectID: projectID, title: title)
        )
    }

    /// `POST /v1/shares/accept` → 200 (bare share object).
    public func acceptInvite(code: String) async throws -> BuddyShare {
        try await send("POST", "/v1/shares/accept", body: AcceptInviteRequest(inviteCode: code))
    }

    /// `GET /v1/shares` → 200.
    public func listShares() async throws -> SharesListResponse {
        try await send("GET", "/v1/shares")
    }

    /// `GET /v1/shares/:id` → 200.
    public func shareDetail(shareID: String) async throws -> ShareDetailResponse {
        try await send("GET", "/v1/shares/\(shareID)")
    }

    /// `DELETE /v1/shares/:id` → 204. Owner revokes, or buddy leaves.
    public func deleteShare(shareID: String) async throws {
        try await sendExpectingNoContent("DELETE", "/v1/shares/\(shareID)")
    }

    // MARK: - Snapshots & reactions

    /// `PUT /v1/shares/:id/snapshot` → 204. Owner only; full replacement.
    public func putSnapshot(shareID: String, snapshot: ShareSnapshot) async throws {
        try await sendExpectingNoContent("PUT", "/v1/shares/\(shareID)/snapshot", body: snapshot)
    }

    /// `POST /v1/shares/:id/reactions` → 201. Buddy only; 20/day per share.
    public func sendReaction(
        shareID: String,
        kind: ReactionKind = .congrats,
        milestoneID: String?
    ) async throws {
        try await sendExpectingNoContent(
            "POST", "/v1/shares/\(shareID)/reactions",
            body: ReactionRequest(kind: kind, milestoneID: milestoneID)
        )
    }

    // MARK: - Transport

    private func send<Response: Decodable>(
        _ method: String,
        _ path: String,
        body: some Encodable & Sendable,
        authorized: Bool = true
    ) async throws -> Response {
        try await decode(perform(method, path, bodyData: RelayJSON.encoder().encode(body), authorized: authorized))
    }

    private func send<Response: Decodable>(
        _ method: String,
        _ path: String,
        authorized: Bool = true
    ) async throws -> Response {
        try await decode(perform(method, path, bodyData: nil, authorized: authorized))
    }

    private func sendExpectingNoContent(
        _ method: String,
        _ path: String,
        body: some Encodable & Sendable,
        authorized: Bool = true
    ) async throws {
        _ = try await perform(method, path, bodyData: RelayJSON.encoder().encode(body), authorized: authorized)
    }

    private func sendExpectingNoContent(
        _ method: String,
        _ path: String,
        authorized: Bool = true
    ) async throws {
        _ = try await perform(method, path, bodyData: nil, authorized: authorized)
    }

    private func decode<Response: Decodable>(_ data: Data) throws -> Response {
        do {
            return try RelayJSON.decoder().decode(Response.self, from: data)
        } catch {
            throw RelayError(
                code: "decoding_failed",
                message: "The server's response couldn't be read.",
                httpStatus: 0
            )
        }
    }

    private func perform(
        _ method: String,
        _ path: String,
        bodyData: Data?,
        authorized: Bool
    ) async throws -> Data {
        var request = URLRequest(url: baseURL().appending(path: path))
        request.httpMethod = method
        if let bodyData {
            request.httpBody = bodyData
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if authorized {
            guard let token = tokenProvider() else {
                throw RelayError(
                    code: RelayErrorCode.unauthorized,
                    message: "Not signed in.",
                    httpStatus: 0
                )
            }
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        guard (200..<300).contains(http.statusCode) else {
            throw Self.error(status: http.statusCode, data: data)
        }
        return data
    }

    private static func error(status: Int, data: Data) -> RelayError {
        if let envelope = try? RelayJSON.decoder().decode(RelayErrorEnvelope.self, from: data) {
            return RelayError(
                code: envelope.error.code,
                message: envelope.error.message,
                httpStatus: status
            )
        }
        return RelayError(
            code: "http_error",
            message: HTTPURLResponse.localizedString(forStatusCode: status),
            httpStatus: status
        )
    }
}
