import Foundation

// Typed views over the raw-string storage used by the SwiftData models.
// Raw strings keep the schema CloudKit-compatible and migration-stable.

public enum IdeaSource: String, Codable, Sendable, CaseIterable {
    case text, voice, photo, share
}

public enum IdeaStatus: String, Codable, Sendable, CaseIterable {
    // .archived is retired (founder, 2026-07-13): the UI merged it into
    // Someday and IdeaReconciliation flips legacy rows on launch. The case
    // stays so old raw strings keep decoding; nothing may WRITE it.
    case inbox, someday, archived, promoted, priority
}

public enum ProjectStatus: String, Codable, Sendable, CaseIterable {
    case active, done, archived
}

public enum NodeKind: String, Codable, Sendable, CaseIterable {
    case milestone, task
}

public enum AttachmentType: String, Codable, Sendable, CaseIterable {
    case photo, audio
}

public enum Tone: String, Codable, Sendable, CaseIterable {
    case cheerleader, coach, drillSergeant, justTheFacts

    public var displayName: String {
        switch self {
        case .cheerleader: "Cheerleader"
        case .coach: "Encouraging coach"
        case .drillSergeant: "Drill sergeant"
        case .justTheFacts: "Just the facts"
        }
    }
}

public enum StructureAppetite: String, Codable, Sendable, CaseIterable {
    case light, balanced, detailed
}

/// Canonical project-kind vocabulary — onboarding and settings must offer the
/// SAME strings or selections silently stop round-tripping.
public enum ProjectKinds {
    public static let all = ["Home & DIY", "Creative", "Business", "Personal", "Software"]
}

public enum NotificationAppetite: String, Codable, Sendable, CaseIterable {
    case none, daily
}

public extension Idea {
    var source: IdeaSource {
        get { IdeaSource(rawValue: sourceRaw) ?? .text }
        set { sourceRaw = newValue.rawValue }
    }
    var status: IdeaStatus {
        get { IdeaStatus(rawValue: statusRaw) ?? .inbox }
        set { statusRaw = newValue.rawValue }
    }
}

public extension Project {
    var status: ProjectStatus {
        get { ProjectStatus(rawValue: statusRaw) ?? .active }
        set { statusRaw = newValue.rawValue }
    }
    /// Top-level plan nodes in display order.
    var topLevelNodes: [PlanNode] {
        (nodes ?? []).filter { $0.parent == nil }.sorted { $0.orderIndex < $1.orderIndex }
    }
}

public extension PlanNode {
    var kind: NodeKind {
        get { NodeKind(rawValue: kindRaw) ?? .task }
        set { kindRaw = newValue.rawValue }
    }
    /// Children in display order.
    var orderedChildren: [PlanNode] {
        (children ?? []).sorted { $0.orderIndex < $1.orderIndex }
    }
    var isLeaf: Bool { (children ?? []).isEmpty }
}

public extension Attachment {
    var type: AttachmentType {
        get { AttachmentType(rawValue: typeRaw) ?? .photo }
        set { typeRaw = newValue.rawValue }
    }
}

public extension UserProfile {
    var tone: Tone {
        get { Tone(rawValue: toneRaw) ?? .coach }
        set { toneRaw = newValue.rawValue }
    }
    var structureAppetite: StructureAppetite {
        get { StructureAppetite(rawValue: structureAppetiteRaw) ?? .balanced }
        set { structureAppetiteRaw = newValue.rawValue }
    }
    var notificationAppetite: NotificationAppetite {
        get { NotificationAppetite(rawValue: notificationAppetiteRaw) ?? .daily }
        set { notificationAppetiteRaw = newValue.rawValue }
    }
}
