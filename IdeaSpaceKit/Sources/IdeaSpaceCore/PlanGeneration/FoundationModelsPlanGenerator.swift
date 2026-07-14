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

@Generable
struct FMClarifyingQuestion {
    @Guide(description: "One short question asking for a specific missing fact — a dimension, budget, deadline, quantity, or the current state of the thing. Never a vague prompt like 'tell me more' or 'any other details?'.")
    var prompt: String
    @Guide(description: "Optional example answer shown as placeholder text, e.g. '10x12 ft' or 'about $200'. Omit when no example helps.")
    var placeholder: String?
}

@Generable
struct FMAssessment {
    @Guide(description: "True when the idea already contains enough concrete facts to draft a plan someone could execute. When unsure, choose true.")
    var isSufficient: Bool
    @Guide(description: "Empty when sufficient. Otherwise the fewest questions (at most three) whose answers would most improve the plan.", .count(0...3))
    var questions: [FMClarifyingQuestion]
}

/// Used only on the forced path, after `PlanContextGate` has already ruled the
/// context too sparse to plan. There is no sufficiency verdict to second-guess:
/// guided generation constrains the count to 1...3 so the model must return at
/// least one concrete question.
@Generable
struct FMClarificationRequest {
    @Guide(description: "One to three short questions, each asking for a single specific missing fact needed to plan this project — rough size or scope, the surface or materials involved, or a constraint like budget or deadline. Never a vague prompt like 'tell me more'.", .count(1...3))
    var questions: [FMClarifyingQuestion]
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

    /// Never throws in practice: any model problem degrades to "sufficient" so
    /// assessment can never block the draft path (v2 plan §W2).
    public func assessContext(for idea: IdeaContext) async throws -> PlanAssessment {
        let sufficient = PlanAssessment(isSufficient: true, questions: [])
        guard isAvailable else { return sufficient }
        let session = LanguageModelSession(instructions: PromptBuilder.instructions(for: idea.profile))

        // Founder repro: a bare title ("Paint the door") drew no questions
        // because the small model trusts the prompt's "when in doubt, sufficient"
        // bias. When the gate fires we do NOT trust that verdict — we force
        // 1...3 concrete questions, and if the model still returns none (or
        // errors) we serve canned DIY questions so the user is never left with
        // an unplannable blank.
        if PlanContextGate.requiresClarification(idea) {
            return await forcedQuestions(for: idea, session: session)
        }

        do {
            let response = try await session.respond(
                to: PromptBuilder.assessmentPrompt(for: idea),
                generating: FMAssessment.self
            )
            let assessment = response.content
            let questions = assessment.questions.map { question in
                ClarifyingQuestion(prompt: question.prompt, placeholder: question.placeholder)
            }
            if assessment.isSufficient || questions.isEmpty { return sufficient }
            return PlanAssessment(isSufficient: false, questions: questions)
        } catch {
            return sufficient
        }
    }

    private func forcedQuestions(for idea: IdeaContext, session: LanguageModelSession) async -> PlanAssessment {
        let modelQuestions: [ClarifyingQuestion]
        do {
            let response = try await session.respond(
                to: PromptBuilder.clarificationPrompt(for: idea),
                generating: FMClarificationRequest.self
            )
            modelQuestions = response.content.questions.map { question in
                ClarifyingQuestion(prompt: question.prompt, placeholder: question.placeholder)
            }
        } catch {
            modelQuestions = []
        }
        return PlanAssessment(
            isSufficient: false,
            questions: PlanContextGate.resolvedQuestions(fromModel: modelQuestions)
        )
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

    public func assessContext(for idea: IdeaContext) async throws -> PlanAssessment {
        PlanAssessment(isSufficient: true, questions: [])
    }

    public func estimateComplexity(for idea: IdeaContext) async throws -> Complexity {
        throw PlanGenerationError.modelUnavailable
    }

    public func generatePlan(for idea: IdeaContext, complexity: Complexity) async throws -> PlanDraft {
        throw PlanGenerationError.modelUnavailable
    }
}

#endif
