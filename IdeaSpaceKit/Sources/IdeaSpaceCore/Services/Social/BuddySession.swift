import Foundation
import Observation
import SwiftData

/// Main-actor facade over the relay: auth state, share lists, and the
/// owner-side snapshot push. Views observe this; the tech lead wires entry
/// points (Settings section, URL routing, APNs registration).
///
/// Every operation is a no-op (or throws `RelayError.buddyDisabled`, for
/// callers that need a value) while `BuddyConfig.isEnabled` is false — the
/// feature ships dark until the relay is deployed.
@MainActor
@Observable
public final class BuddySession {
    public static let shared = BuddySession()

    nonisolated static let tokenKey = "sessionToken"
    nonisolated static let userIDKey = "buddy.userID"

    public private(set) var isSignedIn: Bool
    public private(set) var userID: String?
    public private(set) var ownedShares: [BuddyShare] = []
    public private(set) var joinedShares: [BuddyShare] = []
    public private(set) var isRefreshing = false
    public private(set) var lastRefreshError: RelayError?

    private let client: RelayClient
    private var hasLoadedShares = false

    public init(client: RelayClient? = nil) {
        self.client = client ?? RelayClient(tokenProvider: { KeychainStore.load(Self.tokenKey) })
        self.isSignedIn = KeychainStore.load(Self.tokenKey) != nil
        self.userID = UserDefaults.standard.string(forKey: Self.userIDKey)
    }

    // MARK: - Auth

    /// Sign in with the SIWA identity token (`ASAuthorizationAppleIDCredential
    /// .identityToken`). The relay verifies it against Apple and mints the
    /// session token, which goes straight to the keychain.
    public func signIn(identityToken: Data) async throws {
        try await signIn(identityToken: String(decoding: identityToken, as: UTF8.self))
    }

    public func signIn(identityToken: String) async throws {
        guard BuddyConfig.isEnabled else { return }
        let response = try await client.authenticate(identityToken: identityToken)
        KeychainStore.save(response.sessionToken, for: Self.tokenKey)
        UserDefaults.standard.set(response.userID, forKey: Self.userIDKey)
        userID = response.userID
        isSignedIn = true
        lastRefreshError = nil
        await refreshShares()
    }

    /// Local only — the contract has no logout endpoint; the JWT ages out.
    public func signOut() {
        KeychainStore.delete(Self.tokenKey)
        UserDefaults.standard.removeObject(forKey: Self.userIDKey)
        userID = nil
        isSignedIn = false
        ownedShares = []
        joinedShares = []
        hasLoadedShares = false
        lastRefreshError = nil
    }

    // MARK: - Devices

    /// Best-effort: push registration must never surface an error to the user.
    public func registerDevice(apnsToken: Data, environment: APNSEnvironment) async {
        let hex = apnsToken.map { String(format: "%02x", $0) }.joined()
        await registerDevice(apnsToken: hex, environment: environment)
    }

    public func registerDevice(apnsToken: String, environment: APNSEnvironment) async {
        guard BuddyConfig.isEnabled, isSignedIn else { return }
        try? await client.registerDevice(apnsToken: apnsToken, environment: environment)
    }

    // MARK: - Shares

    public func refreshShares() async {
        guard BuddyConfig.isEnabled, isSignedIn else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            let list = try await client.listShares()
            ownedShares = list.owned
            joinedShares = list.joined
            hasLoadedShares = true
            lastRefreshError = nil
            pruneSnapshotHashes()
        } catch let error as RelayError {
            lastRefreshError = error
            // A 401 means the 30-day session lapsed — fall back to signed-out
            // so the UI offers Sign in with Apple again.
            if error.isUnauthorized && error.httpStatus != 0 {
                signOut()
            }
        } catch {
            lastRefreshError = RelayError(
                code: "network_error",
                message: "Couldn't reach the sharing service.",
                httpStatus: 0
            )
        }
    }

    /// Creates the share, then pushes the first snapshot (best-effort — the
    /// next `syncSnapshots` retries if it fails) so the buddy sees the plan
    /// the moment they accept.
    public func createShare(for project: Project) async throws -> CreateShareResponse {
        guard BuddyConfig.isEnabled else { throw RelayError.buddyDisabled }
        let title = SnapshotBuilder.truncatedTitle(project.title)
        let response = try await client.createShare(
            projectID: project.id.uuidString.lowercased(),
            title: title
        )
        let snapshot = SnapshotBuilder.snapshot(for: project)
        await push(snapshot, shareID: response.shareID)
        await refreshShares()
        return response
    }

    public func accept(code: String) async throws -> BuddyShare {
        guard BuddyConfig.isEnabled else { throw RelayError.buddyDisabled }
        let share = try await client.acceptInvite(code: code)
        await refreshShares()
        return share
    }

    /// Owner side of `DELETE /v1/shares/:id`.
    public func revoke(shareID: String) async throws {
        try await delete(shareID: shareID)
    }

    /// Buddy side of `DELETE /v1/shares/:id`.
    public func leave(shareID: String) async throws {
        try await delete(shareID: shareID)
    }

    public func shareDetail(shareID: String) async throws -> ShareDetailResponse {
        guard BuddyConfig.isEnabled else { throw RelayError.buddyDisabled }
        return try await client.shareDetail(shareID: shareID)
    }

    // MARK: - Reactions

    public func sendCongrats(shareID: String, milestoneID: String? = nil) async throws {
        guard BuddyConfig.isEnabled else { throw RelayError.buddyDisabled }
        try await client.sendReaction(shareID: shareID, kind: .congrats, milestoneID: milestoneID)
    }

    // MARK: - Snapshot sync

    /// For every owned share, rebuild the projection and PUT it when its
    /// content hash differs from the last pushed one. Call after plan edits
    /// or on foreground; cheap when nothing changed.
    public func syncSnapshots(context: ModelContext) async {
        guard BuddyConfig.isEnabled, isSignedIn else { return }
        if !hasLoadedShares {
            await refreshShares()
        }
        for share in ownedShares {
            guard
                let projectID = UUID(uuidString: share.projectID),
                let project = fetchProject(id: projectID, context: context)
            else { continue }
            let snapshot = SnapshotBuilder.snapshot(for: project)
            let hash = SnapshotBuilder.contentHash(of: snapshot)
            guard UserDefaults.standard.string(forKey: Self.hashKey(shareID: share.shareID)) != hash
            else { continue }
            await push(snapshot, shareID: share.shareID)
        }
    }

    nonisolated static let hashKeyPrefix = "buddy.snapshotHash."

    nonisolated static func hashKey(shareID: String) -> String {
        hashKeyPrefix + shareID
    }

    /// Shares can vanish without a local delete (revoked from another device,
    /// buddy left, sign-out); drop their hash keys so UserDefaults never leaks.
    private func pruneSnapshotHashes() {
        let valid = Set(ownedShares.map { Self.hashKey(shareID: $0.shareID) })
        let defaults = UserDefaults.standard
        for key in defaults.dictionaryRepresentation().keys
        where key.hasPrefix(Self.hashKeyPrefix) && !valid.contains(key) {
            defaults.removeObject(forKey: key)
        }
    }

    private func push(_ snapshot: ShareSnapshot, shareID: String) async {
        do {
            try await client.putSnapshot(shareID: shareID, snapshot: snapshot)
            UserDefaults.standard.set(
                SnapshotBuilder.contentHash(of: snapshot),
                forKey: Self.hashKey(shareID: shareID)
            )
        } catch {
            // Keep the stale hash: the next syncSnapshots sees a diff and retries.
        }
    }

    private func delete(shareID: String) async throws {
        guard BuddyConfig.isEnabled else { throw RelayError.buddyDisabled }
        try await client.deleteShare(shareID: shareID)
        UserDefaults.standard.removeObject(forKey: Self.hashKey(shareID: shareID))
        ownedShares.removeAll { $0.shareID == shareID }
        joinedShares.removeAll { $0.shareID == shareID }
        await refreshShares()
    }

    private func fetchProject(id: UUID, context: ModelContext) -> Project? {
        var descriptor = FetchDescriptor<Project>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return (try? context.fetch(descriptor))?.first
    }
}
