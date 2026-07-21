import Foundation
import SwiftData

// Version lineage (v2 plan §W4 "one-way doors"):
//   SchemaV1 (1.0.0) — the shape v1 actually shipped with: NO board fields.
//   SchemaV2 (2.0.0) — adds Idea.boardX/boardY for the Idea Space board.
//   SchemaV3 (3.0.0) — adds Attachment.enrichmentJSON (image enrichment).
// The V1/V2 models below are frozen archaeology: they exist only so the
// migration plan can name earlier schemas precisely. They must never be
// edited, never gain members, and are never used to build a container —
// materializing two same-named entity sets in one process corrupts the
// entity registry (verified: parallel test runs crash ~1 in 3).
//
// NOTE: some early v1.1 development stores were stamped 1.0.0 *with* board
// columns (the fields were briefly added in-place before this file existed).
// The lightweight stage heals both variants: Core Data's inferred mapping
// migrates store-shape → SchemaV2 regardless, and restamps 2.0.0.

public enum SchemaV1: VersionedSchema {
    public static var versionIdentifier: Schema.Version { .init(1, 0, 0) }
    public static var models: [any PersistentModel.Type] {
        [SchemaV1.Idea.self, SchemaV1.Project.self, SchemaV1.PlanNode.self,
         SchemaV1.Material.self, SchemaV1.Attachment.self,
         SchemaV1.UserProfile.self, SchemaV1.UsageLedger.self]
    }

    @Model
    public final class Idea {
        public var id: UUID = UUID()
        public var createdAt: Date = Date.now
        public var sourceRaw: String = "text"
        public var statusRaw: String = "inbox"
        public var title: String?
        public var body: Data?
        public var bodyPlainText: String = ""
        public var transcript: String?
        public var tags: [String] = []
        @Relationship(deleteRule: .cascade, inverse: \SchemaV1.Attachment.idea)
        public var attachments: [SchemaV1.Attachment]? = []
        public var project: SchemaV1.Project?
        public init() {}
    }

    @Model
    public final class Project {
        public var id: UUID = UUID()
        public var createdAt: Date = Date.now
        public var completedAt: Date?
        public var title: String = ""
        public var notes: Data?
        public var notesPlainText: String = ""
        public var statusRaw: String = "active"
        public var domainTag: String?
        @Relationship(deleteRule: .cascade, inverse: \SchemaV1.PlanNode.project)
        public var nodes: [SchemaV1.PlanNode]? = []
        @Relationship(deleteRule: .cascade, inverse: \SchemaV1.Material.project)
        public var materials: [SchemaV1.Material]? = []
        @Relationship(deleteRule: .cascade, inverse: \SchemaV1.Attachment.project)
        public var attachments: [SchemaV1.Attachment]? = []
        @Relationship(inverse: \SchemaV1.Idea.project)
        public var sourceIdea: SchemaV1.Idea?
        public init() {}
    }

    @Model
    public final class PlanNode {
        public var id: UUID = UUID()
        public var title: String = ""
        public var detail: Data?
        public var kindRaw: String = "task"
        public var orderIndex: Int = 0
        public var isComplete: Bool = false
        public var completedAt: Date?
        public var effortMinutes: Int?
        public var isPinnedNextAction: Bool = false
        public var parent: SchemaV1.PlanNode?
        @Relationship(deleteRule: .cascade, inverse: \SchemaV1.PlanNode.parent)
        public var children: [SchemaV1.PlanNode]? = []
        public var project: SchemaV1.Project?
        public init() {}
    }

    @Model
    public final class Material {
        public var id: UUID = UUID()
        public var name: String = ""
        public var quantity: String?
        public var isAcquired: Bool = false
        public var orderIndex: Int = 0
        public var project: SchemaV1.Project?
        public init() {}
    }

    @Model
    public final class Attachment {
        public var id: UUID = UUID()
        public var createdAt: Date = Date.now
        public var typeRaw: String = "photo"
        @Attribute(.externalStorage)
        public var data: Data?
        public var localFilename: String?
        public var expiresAt: Date?
        public var transcriptComplete: Bool = false
        public var caption: String?
        public var idea: SchemaV1.Idea?
        public var project: SchemaV1.Project?
        public init() {}
    }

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

    @Model
    public final class UsageLedger {
        public var monthKey: String = ""
        public var aiPlanCount: Int = 0
        public init() {}
    }
}

/// Frozen copy of the v1.1 shape: SchemaV1 plus `Idea.boardX`/`boardY`.
/// Same archaeology rules as SchemaV1 — never edit, never build a container.
public enum SchemaV2: VersionedSchema {
    public static var versionIdentifier: Schema.Version { .init(2, 0, 0) }
    public static var models: [any PersistentModel.Type] {
        [SchemaV2.Idea.self, SchemaV2.Project.self, SchemaV2.PlanNode.self,
         SchemaV2.Material.self, SchemaV2.Attachment.self,
         SchemaV2.UserProfile.self, SchemaV2.UsageLedger.self]
    }

    @Model
    public final class Idea {
        public var id: UUID = UUID()
        public var createdAt: Date = Date.now
        public var sourceRaw: String = "text"
        public var statusRaw: String = "inbox"
        public var title: String?
        public var body: Data?
        public var bodyPlainText: String = ""
        public var transcript: String?
        public var tags: [String] = []
        public var boardX: Double?
        public var boardY: Double?
        @Relationship(deleteRule: .cascade, inverse: \SchemaV2.Attachment.idea)
        public var attachments: [SchemaV2.Attachment]? = []
        public var project: SchemaV2.Project?
        public init() {}
    }

    @Model
    public final class Project {
        public var id: UUID = UUID()
        public var createdAt: Date = Date.now
        public var completedAt: Date?
        public var title: String = ""
        public var notes: Data?
        public var notesPlainText: String = ""
        public var statusRaw: String = "active"
        public var domainTag: String?
        @Relationship(deleteRule: .cascade, inverse: \SchemaV2.PlanNode.project)
        public var nodes: [SchemaV2.PlanNode]? = []
        @Relationship(deleteRule: .cascade, inverse: \SchemaV2.Material.project)
        public var materials: [SchemaV2.Material]? = []
        @Relationship(deleteRule: .cascade, inverse: \SchemaV2.Attachment.project)
        public var attachments: [SchemaV2.Attachment]? = []
        @Relationship(inverse: \SchemaV2.Idea.project)
        public var sourceIdea: SchemaV2.Idea?
        public init() {}
    }

    @Model
    public final class PlanNode {
        public var id: UUID = UUID()
        public var title: String = ""
        public var detail: Data?
        public var kindRaw: String = "task"
        public var orderIndex: Int = 0
        public var isComplete: Bool = false
        public var completedAt: Date?
        public var effortMinutes: Int?
        public var isPinnedNextAction: Bool = false
        public var parent: SchemaV2.PlanNode?
        @Relationship(deleteRule: .cascade, inverse: \SchemaV2.PlanNode.parent)
        public var children: [SchemaV2.PlanNode]? = []
        public var project: SchemaV2.Project?
        public init() {}
    }

    @Model
    public final class Material {
        public var id: UUID = UUID()
        public var name: String = ""
        public var quantity: String?
        public var isAcquired: Bool = false
        public var orderIndex: Int = 0
        public var project: SchemaV2.Project?
        public init() {}
    }

    @Model
    public final class Attachment {
        public var id: UUID = UUID()
        public var createdAt: Date = Date.now
        public var typeRaw: String = "photo"
        @Attribute(.externalStorage)
        public var data: Data?
        public var localFilename: String?
        public var expiresAt: Date?
        public var transcriptComplete: Bool = false
        public var caption: String?
        public var idea: SchemaV2.Idea?
        public var project: SchemaV2.Project?
        public init() {}
    }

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

    @Model
    public final class UsageLedger {
        public var monthKey: String = ""
        public var aiPlanCount: Int = 0
        public init() {}
    }
}

/// The current schema. Its models are the top-level classes the whole app
/// uses (`Idea`, `Project`, …) — see Models.swift.
public enum SchemaV3: VersionedSchema {
    public static var versionIdentifier: Schema.Version { .init(3, 0, 0) }
    public static var models: [any PersistentModel.Type] {
        [Idea.self, Project.self, PlanNode.self, Material.self,
         Attachment.self, UserProfile.self, UsageLedger.self]
    }
}

public enum IdeaSpaceMigrationPlan: SchemaMigrationPlan {
    public static var schemas: [any VersionedSchema.Type] {
        [SchemaV1.self, SchemaV2.self, SchemaV3.self]
    }
    public static var stages: [MigrationStage] {
        [.lightweight(fromVersion: SchemaV1.self, toVersion: SchemaV2.self),
         .lightweight(fromVersion: SchemaV2.self, toVersion: SchemaV3.self)]
    }
}
