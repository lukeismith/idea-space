import Foundation

#if canImport(FoundationModels)
import FoundationModels

// @Generable mirror of PlanDraft. Guided generation fills these directly, so
// there is no JSON parsing and counts are constrained at generation time
// (design §5.2). Kept separate from the contract's value types so the AI
// boundary stays one-directional (context in, PlanDraft out).

@Generable
enum FMGeneratedComplexity: String {
    case simple
    case complex
}

@Generable
struct FMGeneratedStep {
    @Guide(description: "One concrete physical action to perform.")
    var title: String
    @Guide(description: "Optional extra detail, measurement, or tip. Omit if the title is enough.")
    var detail: String?
    @Guide(description: "Generous, padded effort estimate in minutes for this step.", .range(1...600))
    var effortMinutes: Int?
}

@Generable
struct FMGeneratedMilestone {
    @Guide(description: "Short milestone name. Empty string when the plan is a single flat checklist.")
    var title: String
    @Guide(description: "Ordered concrete steps for this milestone.", .count(1...15))
    var steps: [FMGeneratedStep]
}

@Generable
struct FMGeneratedPlan {
    @Guide(description: "Concise project title.")
    var title: String
    var complexity: FMGeneratedComplexity
    @Guide(description: "One milestone means a flat checklist; two to five means a milestone plan.", .count(1...5))
    var milestones: [FMGeneratedMilestone]
    @Guide(description: "Materials and tools to buy or gather for this project.", .maximumCount(30))
    var materials: [String]
}

/// On-device planner (charter §5 phase B/C). Guided generation guarantees a
/// schema-valid draft; output still passes through `DraftValidator` so the
/// shape invariants hold even if the model returns an off-spec structure.
public final class FoundationModelsPlanGenerator: PlanGenerating, Sendable {
    public let origin: PlanOrigin = .foundationModel
    private let warmupInstructions: String

    public init() {
        self.warmupInstructions = PromptBuilder.instructions(for: ToneProfile())
    }

    public var isAvailable: Bool {
        SystemLanguageModel.default.availability == .available
    }

    /// Warm the shared model so the first real generation is not cold.
    public func prewarm() {
        let session = LanguageModelSession(instructions: warmupInstructions)
        session.prewarm()
    }

    public func estimateComplexity(for idea: IdeaContext) async throws -> Complexity {
        guard isAvailable else { throw PlanGenerationError.modelUnavailable }
        let session = LanguageModelSession(instructions: PromptBuilder.instructions(for: idea.profile))
        do {
            let response = try await session.respond(
                to: PromptBuilder.complexityPrompt(for: idea),
                generating: FMGeneratedComplexity.self
            )
            return response.content == .complex ? .complex : .simple
        } catch is CancellationError {
            throw PlanGenerationError.cancelled
        } catch {
            throw PlanGenerationError.generationFailed(String(describing: error))
        }
    }

    public func generatePlan(for idea: IdeaContext, complexity: Complexity) async throws -> PlanDraft {
        guard isAvailable else { throw PlanGenerationError.modelUnavailable }
        let session = LanguageModelSession(instructions: PromptBuilder.instructions(for: idea.profile))
        do {
            let response = try await session.respond(
                to: PromptBuilder.planPrompt(for: idea, complexity: complexity),
                generating: FMGeneratedPlan.self
            )
            return DraftValidator.validate(Self.mapToDraft(response.content, requested: complexity))
        } catch is CancellationError {
            throw PlanGenerationError.cancelled
        } catch {
            throw PlanGenerationError.generationFailed(String(describing: error))
        }
    }

    private static func mapToDraft(_ plan: FMGeneratedPlan, requested: Complexity) -> PlanDraft {
        let milestones = plan.milestones.map { milestone in
            DraftMilestone(
                title: milestone.title,
                steps: milestone.steps.map { step in
                    DraftStep(title: step.title, detail: step.detail, effortMinutes: step.effortMinutes)
                }
            )
        }
        return PlanDraft(
            title: plan.title,
            complexity: requested,   // authoritative: the prompt was shaped for it
            milestones: milestones,
            materials: plan.materials,
            origin: .foundationModel,
            confidence: 0.8
        )
    }
}

#else

/// Fallback when FoundationModels is unavailable at compile time. Reports
/// unavailable and throws so callers route to `TemplatePlanGenerator`.
public final class FoundationModelsPlanGenerator: PlanGenerating, Sendable {
    public let origin: PlanOrigin = .foundationModel
    public init() {}
    public var isAvailable: Bool { false }
    public func prewarm() {}

    public func estimateComplexity(for idea: IdeaContext) async throws -> Complexity {
        throw PlanGenerationError.modelUnavailable
    }

    public func generatePlan(for idea: IdeaContext, complexity: Complexity) async throws -> PlanDraft {
        throw PlanGenerationError.modelUnavailable
    }
}

#endif
