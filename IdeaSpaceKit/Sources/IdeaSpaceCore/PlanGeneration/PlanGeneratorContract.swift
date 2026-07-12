import Foundation

// The AI boundary (design §5.1): SwiftData models never flow into prompts;
// generated drafts never flow directly into the store. IdeaContext in,
// PlanDraft out; explicit user acceptance converts a draft into PlanNodes.

public enum Complexity: String, Codable, Sendable, CaseIterable {
    case simple      // flat checklist of 5–15 steps
    case complex     // 2–5 milestones with sub-tasks
}

public struct ToneProfile: Codable, Sendable, Equatable {
    public var tone: Tone
    public var structureAppetite: StructureAppetite
    public var projectKinds: [String]

    public init(
        tone: Tone = .coach,
        structureAppetite: StructureAppetite = .balanced,
        projectKinds: [String] = []
    ) {
        self.tone = tone
        self.structureAppetite = structureAppetite
        self.projectKinds = projectKinds
    }
}

/// Value snapshot of an Idea, built by the caller — never the model itself.
public struct IdeaContext: Sendable, Equatable {
    public var text: String
    public var transcript: String?
    public var photoCaption: String?
    public var domainTag: String?
    public var profile: ToneProfile

    public init(
        text: String,
        transcript: String? = nil,
        photoCaption: String? = nil,
        domainTag: String? = nil,
        profile: ToneProfile = ToneProfile()
    ) {
        self.text = text
        self.transcript = transcript
        self.photoCaption = photoCaption
        self.domainTag = domainTag
        self.profile = profile
    }
}

public struct DraftStep: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var title: String
    public var detail: String?
    /// When/where/first-concrete-step framing (implementation intentions).
    public var effortMinutes: Int?

    public init(title: String, detail: String? = nil, effortMinutes: Int? = nil) {
        self.id = UUID()
        self.title = title
        self.detail = detail
        self.effortMinutes = effortMinutes
    }
}

public struct DraftMilestone: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var title: String
    public var steps: [DraftStep]

    public init(title: String, steps: [DraftStep]) {
        self.id = UUID()
        self.title = title
        self.steps = steps
    }
}

public enum PlanOrigin: String, Codable, Sendable {
    case template, foundationModel, cloud, manual
}

public struct PlanDraft: Codable, Sendable, Equatable {
    public var title: String
    public var complexity: Complexity
    /// A single milestone whose title is empty renders as a flat checklist.
    public var milestones: [DraftMilestone]
    public var materials: [String]
    public var origin: PlanOrigin
    /// 0...1; generators below ~0.5 should be treated as "offer templates instead".
    public var confidence: Double

    public init(
        title: String,
        complexity: Complexity,
        milestones: [DraftMilestone],
        materials: [String] = [],
        origin: PlanOrigin,
        confidence: Double = 1.0
    ) {
        self.title = title
        self.complexity = complexity
        self.milestones = milestones
        self.materials = materials
        self.origin = origin
        self.confidence = confidence
    }
}

public enum PlanGenerationError: Error, Sendable, Equatable {
    case modelUnavailable
    case generationFailed(String)
    case cancelled
}

public protocol PlanGenerating: Sendable {
    /// Human-readable name for the eval harness and analytics ("template", "foundationModel"...).
    var origin: PlanOrigin { get }
    var isAvailable: Bool { get }
    func estimateComplexity(for idea: IdeaContext) async throws -> Complexity
    func generatePlan(for idea: IdeaContext, complexity: Complexity) async throws -> PlanDraft
}

/// Triage-time title/tag suggestions — always confirm/dismiss chips, never silent.
public struct IdeaSuggestions: Sendable, Equatable {
    public var title: String?
    public var tags: [String]

    public init(title: String? = nil, tags: [String] = []) {
        self.title = title
        self.tags = tags
    }
}

public protocol SuggestionProviding: Sendable {
    func suggestions(for idea: IdeaContext) async -> IdeaSuggestions
}
