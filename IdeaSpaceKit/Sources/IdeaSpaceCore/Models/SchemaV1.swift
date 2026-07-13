import Foundation
import SwiftData

// CloudKit-compatibility rules (charter §7, design §2.1) — every property is
// optional or defaulted, no #Unique, every relationship optional with an
// explicit inverse declared on exactly one side, no .deny delete rules.
// CKShare-shapedness (design §2.2): everything reachable from a Project
// references only within that project's subtree.

@Model
public final class Idea {
    public var id: UUID = UUID()
    public var createdAt: Date = Date.now
    public var sourceRaw: String = "text"
    public var statusRaw: String = "inbox"
    public var title: String?
    /// Codable-encoded AttributedString (restricted formatting palette).
    public var body: Data?
    /// Plain-text mirror of `body` for search and AI context.
    public var bodyPlainText: String = ""
    public var transcript: String?
    public var tags: [String] = []
    // v2 additions: persisted card position on the Idea Space board (nil = unsorted shelf).
    public var boardX: Double?
    public var boardY: Double?
    @Relationship(deleteRule: .cascade, inverse: \Attachment.idea)
    public var attachments: [Attachment]? = []
    public var project: Project?

    public init(
        source: IdeaSource = .text,
        title: String? = nil,
        bodyPlainText: String = "",
        transcript: String? = nil
    ) {
        self.sourceRaw = source.rawValue
        self.title = title
        self.bodyPlainText = bodyPlainText
        self.transcript = transcript
    }
}

@Model
public final class Project {
    public var id: UUID = UUID()
    public var createdAt: Date = Date.now
    public var completedAt: Date?
    public var title: String = ""
    /// Codable-encoded AttributedString.
    public var notes: Data?
    public var notesPlainText: String = ""
    public var statusRaw: String = "active"
    public var domainTag: String?
    @Relationship(deleteRule: .cascade, inverse: \PlanNode.project)
    public var nodes: [PlanNode]? = []
    @Relationship(deleteRule: .cascade, inverse: \Material.project)
    public var materials: [Material]? = []
    @Relationship(deleteRule: .cascade, inverse: \Attachment.project)
    public var attachments: [Attachment]? = []
    @Relationship(inverse: \Idea.project)
    public var sourceIdea: Idea?

    public init(title: String = "", domainTag: String? = nil) {
        self.title = title
        self.domainTag = domainTag
    }
}

@Model
public final class PlanNode {
    public var id: UUID = UUID()
    public var title: String = ""
    /// Codable-encoded AttributedString.
    public var detail: Data?
    public var kindRaw: String = "task"
    public var orderIndex: Int = 0
    public var isComplete: Bool = false
    public var completedAt: Date?
    /// Padded per the planning-fallacy guardrail (charter §4).
    public var effortMinutes: Int?
    public var isPinnedNextAction: Bool = false
    public var parent: PlanNode?
    @Relationship(deleteRule: .cascade, inverse: \PlanNode.parent)
    public var children: [PlanNode]? = []
    /// Set on EVERY node (not just top-level) so project-wide queries are cheap.
    public var project: Project?

    public init(title: String = "", kind: NodeKind = .task, orderIndex: Int = 0) {
        self.title = title
        self.kindRaw = kind.rawValue
        self.orderIndex = orderIndex
    }
}

@Model
public final class Material {
    public var id: UUID = UUID()
    public var name: String = ""
    public var quantity: String?
    public var isAcquired: Bool = false
    public var orderIndex: Int = 0
    public var project: Project?

    public init(name: String = "", quantity: String? = nil, orderIndex: Int = 0) {
        self.name = name
        self.quantity = quantity
        self.orderIndex = orderIndex
    }
}

@Model
public final class Attachment {
    public var id: UUID = UUID()
    public var createdAt: Date = Date.now
    public var typeRaw: String = "photo"
    /// Photos: compressed HEIC/JPEG, synced via CloudKit when enabled.
    @Attribute(.externalStorage)
    public var data: Data?
    /// Audio: filename inside the app group's Audio directory. Never synced.
    public var localFilename: String?
    /// Audio: createdAt + 30 days; swept by AudioCleanup.
    public var expiresAt: Date?
    public var transcriptComplete: Bool = false
    public var caption: String?
    public var idea: Idea?
    public var project: Project?

    public init(type: AttachmentType = .photo) {
        self.typeRaw = type.rawValue
    }
}

/// Singleton row — created during onboarding.
@Model
public final class UserProfile {
    public var projectKinds: [String] = []
    public var structureAppetiteRaw: String = "balanced"
    public var toneRaw: String = "coach"
    public var notificationAppetiteRaw: String = "daily"
    public var notificationHour: Int = 9
    public var notificationsAuthorized: Bool = false
    public var onboardingComplete: Bool = false
    public var firstLaunchAt: Date = Date.now

    public init() {}
}

/// Basic-tier AI cap ledger: one row per month (design §8.2).
@Model
public final class UsageLedger {
    /// "2026-07"
    public var monthKey: String = ""
    public var aiPlanCount: Int = 0

    public init(monthKey: String = "") {
        self.monthKey = monthKey
    }
}

public enum SchemaV1: VersionedSchema {
    public static var versionIdentifier: Schema.Version { .init(1, 0, 0) }
    public static var models: [any PersistentModel.Type] {
        [Idea.self, Project.self, PlanNode.self, Material.self,
         Attachment.self, UserProfile.self, UsageLedger.self]
    }
}

public enum IdeaSpaceMigrationPlan: SchemaMigrationPlan {
    public static var schemas: [any VersionedSchema.Type] { [SchemaV1.self] }
    public static var stages: [MigrationStage] { [] }
}
