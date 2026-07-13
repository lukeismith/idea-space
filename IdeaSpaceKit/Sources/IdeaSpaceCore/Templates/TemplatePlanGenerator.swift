import Foundation

/// Phase-A engine and permanent fallback (design §5.2): deterministic, always
/// available, works on every device. Matches the idea against the template
/// library; on a miss it returns a generic "get started" plan so the user is
/// never left empty-handed.
public struct TemplatePlanGenerator: PlanGenerating {
    /// Below this normalized score there is no usable template match.
    public static let matchThreshold = 0.3
    /// At or above this, the match is strong enough to keep the template's own title.
    public static let strongMatchThreshold = 0.7
    /// Confidence for the generic starter plan (contract: <~0.5 means "offer templates").
    public static let genericConfidence = 0.3

    public let origin: PlanOrigin = .template
    public var isAvailable: Bool { true }

    private let templates: [PlanTemplate]

    /// Defaults to the shared bundled library; injectable for tests.
    public init(templates: [PlanTemplate]? = nil) {
        self.templates = templates ?? TemplateStore.shared.all()
    }

    public func estimateComplexity(for idea: IdeaContext) async throws -> Complexity {
        if let best = bestMatch(for: idea) {
            return best.template.complexity
        }
        return Self.heuristicComplexity(for: idea)
    }

    public func generatePlan(for idea: IdeaContext, complexity: Complexity) async throws -> PlanDraft {
        guard let best = bestMatch(for: idea) else {
            return Self.genericStarterPlan(for: idea, complexity: complexity)
        }
        let strong = best.score >= Self.strongMatchThreshold
        let title = strong ? nil : Self.derivedTitle(from: idea)
        return TemplateEngine.instantiate(best.template, title: title, confidence: best.score)
    }

    // MARK: Matching

    private func bestMatch(for idea: IdeaContext) -> (template: PlanTemplate, score: Double)? {
        guard
            let best = TemplateEngine.match(context: idea, in: templates).first,
            best.score >= Self.matchThreshold
        else { return nil }
        return best
    }

    // MARK: Heuristics

    /// Multi-room or structural language → `.complex`; otherwise `.simple`.
    static func heuristicComplexity(for idea: IdeaContext) -> Complexity {
        let text = TemplateEngine.combinedText(idea).lowercased()

        let structuralSignals = [
            "renovat", "remodel", "gut ", "whole house", "whole home", "entire house",
            "entire home", "full renovation", "multi-room", "multi room", "multiple rooms",
            "every room", "structural", "addition", "extension", "rewire", "re-wire",
            "replumb", "re-plumb", "foundation", "rebuild", "from scratch", "overhaul",
        ]
        if structuralSignals.contains(where: text.contains) { return .complex }

        let rooms = [
            "kitchen", "bathroom", "bedroom", "living room", "garage",
            "basement", "attic", "hallway", "closet", "dining room", "office",
        ]
        if rooms.filter(text.contains).count >= 2 { return .complex }

        return .simple
    }

    // MARK: Generic fallback

    static func derivedTitle(from idea: IdeaContext) -> String {
        let source = idea.text.isEmpty ? (idea.transcript ?? "") : idea.text
        let firstLine = source.split(whereSeparator: \.isNewline).first.map(String.init) ?? source
        let trimmed = firstLine.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "New Project" : String(trimmed.prefix(80))
    }

    /// A universal starting plan for ideas no template covers: clarify the
    /// outcome, capture the space, list materials, block the first session.
    static func genericStarterPlan(for idea: IdeaContext, complexity: Complexity) -> PlanDraft {
        let steps = [
            DraftStep(
                title: "Today, write one sentence describing what \u{201C}done\u{201D} looks like for this project.",
                detail: "A concrete finish line makes the first step obvious.",
                effortMinutes: 10
            ),
            DraftStep(
                title: "This week, photograph and measure the space so you have the details on hand.",
                detail: "Note dimensions, problem spots, and anything you\u{2019}ll need to match or replace.",
                effortMinutes: 30
            ),
            DraftStep(
                title: "List the materials and tools you think you\u{2019}ll need.",
                detail: "Check what you already own before buying anything.",
                effortMinutes: 20
            ),
            DraftStep(
                title: "Block your first work session on the calendar and gather what you have.",
                detail: "Even 30 focused minutes turns the idea into a started project.",
                effortMinutes: 30
            ),
        ]
        return PlanDraft(
            title: derivedTitle(from: idea),
            complexity: complexity,
            milestones: [DraftMilestone(title: "", steps: steps)],
            materials: [],
            origin: .template,
            confidence: genericConfidence
        )
    }
}
