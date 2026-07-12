import Foundation

/// A pre-built starter plan shipped as a JSON resource (design §7). Dual duty:
/// user-browsable Library content and the corpus behind `TemplatePlanGenerator`.
/// `complexity` reuses the frozen `Complexity` from the plan-generation contract.
public struct PlanTemplate: Codable, Sendable, Equatable, Hashable, Identifiable {
    /// Stable slug, also the JSON filename (e.g. "paint-a-room").
    public var id: String
    public var title: String
    public var keywords: [String]
    /// Tunes prompts / groups the Library ("diy", "home", …).
    public var domainTag: String
    public var complexity: Complexity
    /// One milestone with an empty title renders as a flat checklist (contract rule).
    public var milestones: [TemplateMilestone]
    public var materials: [String]

    public init(
        id: String,
        title: String,
        keywords: [String],
        domainTag: String,
        complexity: Complexity,
        milestones: [TemplateMilestone],
        materials: [String]
    ) {
        self.id = id
        self.title = title
        self.keywords = keywords
        self.domainTag = domainTag
        self.complexity = complexity
        self.milestones = milestones
        self.materials = materials
    }
}

public struct TemplateMilestone: Codable, Sendable, Equatable, Hashable {
    public var title: String
    public var steps: [TemplateStep]

    public init(title: String, steps: [TemplateStep]) {
        self.title = title
        self.steps = steps
    }
}

public struct TemplateStep: Codable, Sendable, Equatable, Hashable {
    public var title: String
    public var detail: String?
    /// Padded per the planning-fallacy guardrail (charter §4).
    public var effortMinutes: Int?

    public init(title: String, detail: String? = nil, effortMinutes: Int? = nil) {
        self.title = title
        self.detail = detail
        self.effortMinutes = effortMinutes
    }
}

public extension PlanTemplate {
    /// Total leaf steps across every milestone.
    var stepCount: Int {
        milestones.reduce(0) { $0 + $1.steps.count }
    }
}
