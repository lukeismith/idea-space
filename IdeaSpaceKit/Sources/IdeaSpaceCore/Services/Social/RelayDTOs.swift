import Foundation

// Wire types mirroring docs/backend-api.md exactly. Plain Sendable value
// types — SwiftData models never cross this boundary (SnapshotBuilder does
// the projection). All IDs are UUID *strings* on the wire (lowercased when
// the client mints them); dates are RFC 3339 UTC.

// MARK: - Errors

/// `{"error": {"code": "<machine_code>", "message": "<human>"}}`
public struct RelayErrorEnvelope: Codable, Sendable, Equatable {
    public struct Payload: Codable, Sendable, Equatable {
        public var code: String
        public var message: String

        public init(code: String, message: String) {
            self.code = code
            self.message = message
        }
    }

    public var error: Payload

    public init(error: Payload) {
        self.error = error
    }
}

/// Machine codes the contract defines. `RelayError.code` stays a raw String
/// so an unknown code from a newer server degrades gracefully.
public enum RelayErrorCode {
    public static let unauthorized = "unauthorized"
    public static let notFound = "not_found"
    public static let forbidden = "forbidden"
    public static let invalidInput = "invalid_input"
    public static let inviteExpired = "invite_expired"
    public static let inviteUsed = "invite_used"
    public static let shareLimit = "share_limit"
    public static let rateLimited = "rate_limited"
    /// Client-side sentinel: the buddy feature flag is off (never sent by the server).
    public static let buddyDisabled = "buddy_disabled"
}

public struct RelayError: Error, Sendable, Equatable {
    public var code: String
    public var message: String
    /// 0 for errors raised client-side (flag off, missing token).
    public var httpStatus: Int

    public init(code: String, message: String, httpStatus: Int) {
        self.code = code
        self.message = message
        self.httpStatus = httpStatus
    }

    public static let buddyDisabled = RelayError(
        code: RelayErrorCode.buddyDisabled,
        message: "Sharing with a buddy isn't enabled.",
        httpStatus: 0
    )

    public var isUnauthorized: Bool { code == RelayErrorCode.unauthorized }
    public var isInviteExpired: Bool { code == RelayErrorCode.inviteExpired }
    public var isInviteUsed: Bool { code == RelayErrorCode.inviteUsed }
    public var isShareLimit: Bool { code == RelayErrorCode.shareLimit }
    public var isRateLimited: Bool { code == RelayErrorCode.rateLimited }
}

// MARK: - Auth & devices

/// `POST /v1/auth/apple` body.
public struct AuthRequest: Codable, Sendable, Equatable {
    public var identityToken: String

    public init(identityToken: String) {
        self.identityToken = identityToken
    }
}

/// `POST /v1/auth/apple` → 200.
public struct AuthResponse: Codable, Sendable, Equatable {
    public var sessionToken: String
    public var userID: String

    public init(sessionToken: String, userID: String) {
        self.sessionToken = sessionToken
        self.userID = userID
    }
}

public enum APNSEnvironment: String, Codable, Sendable {
    case sandbox, production
}

/// `POST /v1/devices` body.
public struct DeviceRegistration: Codable, Sendable, Equatable {
    public var apnsToken: String
    public var environment: APNSEnvironment

    public init(apnsToken: String, environment: APNSEnvironment) {
        self.apnsToken = apnsToken
        self.environment = environment
    }
}

// MARK: - Shares

public enum ShareRole: String, Codable, Sendable {
    case owner, buddy
}

/// The share object (`GET /v1/shares`, `POST /v1/shares/accept`).
public struct BuddyShare: Codable, Sendable, Equatable, Identifiable {
    public var shareID: String
    public var projectID: String
    public var title: String
    public var role: ShareRole
    public var createdAt: Date
    public var buddyJoined: Bool

    public var id: String { shareID }

    public init(
        shareID: String,
        projectID: String,
        title: String,
        role: ShareRole,
        createdAt: Date,
        buddyJoined: Bool
    ) {
        self.shareID = shareID
        self.projectID = projectID
        self.title = title
        self.role = role
        self.createdAt = createdAt
        self.buddyJoined = buddyJoined
    }

    private enum CodingKeys: String, CodingKey {
        case shareID, projectID, title, role, createdAt, buddyJoined
    }
}

/// `POST /v1/shares` body.
public struct CreateShareRequest: Codable, Sendable, Equatable {
    public var projectID: String
    public var title: String

    public init(projectID: String, title: String) {
        self.projectID = projectID
        self.title = title
    }
}

/// `POST /v1/shares` → 201.
public struct CreateShareResponse: Codable, Sendable, Equatable {
    public var shareID: String
    public var inviteCode: String
    public var inviteURL: URL

    public init(shareID: String, inviteCode: String, inviteURL: URL) {
        self.shareID = shareID
        self.inviteCode = inviteCode
        self.inviteURL = inviteURL
    }
}

/// `POST /v1/shares/accept` body.
public struct AcceptInviteRequest: Codable, Sendable, Equatable {
    public var inviteCode: String

    public init(inviteCode: String) {
        self.inviteCode = inviteCode
    }
}

/// `GET /v1/shares` → 200.
public struct SharesListResponse: Codable, Sendable, Equatable {
    public var owned: [BuddyShare]
    public var joined: [BuddyShare]

    public init(owned: [BuddyShare], joined: [BuddyShare]) {
        self.owned = owned
        self.joined = joined
    }
}

/// `GET /v1/shares/:id` → 200 (`snapshot` is null until the owner pushes one).
public struct ShareDetailResponse: Codable, Sendable, Equatable {
    public var share: BuddyShare
    public var snapshot: ShareSnapshot?

    public init(share: BuddyShare, snapshot: ShareSnapshot?) {
        self.share = share
        self.snapshot = snapshot
    }
}

// MARK: - Snapshots

/// The owner→buddy projection (`PUT /v1/shares/:id/snapshot`). Never photos,
/// notes, or materials. A single milestone with an empty title = flat
/// checklist (same convention as the app).
public struct ShareSnapshot: Codable, Sendable, Equatable {
    public var projectID: String
    public var title: String
    public var updatedAt: Date
    public var milestones: [SnapshotMilestone]

    public init(projectID: String, title: String, updatedAt: Date, milestones: [SnapshotMilestone]) {
        self.projectID = projectID
        self.title = title
        self.updatedAt = updatedAt
        self.milestones = milestones
    }
}

public struct SnapshotMilestone: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var title: String
    public var steps: [SnapshotStep]

    public init(id: String, title: String, steps: [SnapshotStep]) {
        self.id = id
        self.title = title
        self.steps = steps
    }
}

public struct SnapshotStep: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var title: String
    public var isComplete: Bool
    public var completedAt: Date?

    public init(id: String, title: String, isComplete: Bool, completedAt: Date?) {
        self.id = id
        self.title = title
        self.isComplete = isComplete
        self.completedAt = completedAt
    }
}

// MARK: - Reactions

public enum ReactionKind: String, Codable, Sendable {
    case congrats
}

/// `POST /v1/shares/:id/reactions` body. `milestoneID` is encoded as an
/// explicit JSON null when absent, mirroring the contract's `"<uuid>" | null`.
public struct ReactionRequest: Codable, Sendable, Equatable {
    public var kind: ReactionKind
    public var milestoneID: String?

    public init(kind: ReactionKind, milestoneID: String?) {
        self.kind = kind
        self.milestoneID = milestoneID
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(kind, forKey: .kind)
        try container.encode(milestoneID, forKey: .milestoneID)
    }

    private enum CodingKeys: String, CodingKey {
        case kind, milestoneID
    }
}

// MARK: - JSON conventions

/// RFC 3339 UTC via ISO8601DateFormatter, tolerating fractional seconds on
/// decode. Formatters are created per call: cheap, and sidesteps shared
/// mutable state under strict concurrency.
public enum RelayDate {
    public static func string(from date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    public static func date(from string: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: string) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: string)
    }
}

/// Shared coder configuration for every relay payload. Keys are sorted so
/// encoded bodies are deterministic (golden tests string-match them).
public enum RelayJSON {
    public static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(RelayDate.string(from: date))
        }
        return encoder
    }

    public static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let raw = try container.decode(String.self)
            guard let date = RelayDate.date(from: raw) else {
                throw DecodingError.dataCorruptedError(
                    in: container,
                    debugDescription: "Expected RFC 3339 date, got \"\(raw)\""
                )
            }
            return date
        }
        return decoder
    }
}
