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
    @Guide(description: "Optional example answer shown as placeholder text, in generic words that show the FORMAT of an answer (for example 'a whole room' or 'bare wood'). Never invent a specific measurement, count, or price. Omit when no example helps.")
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

// Staged pipeline (design: a complex plan is split across four fresh sessions —
// one outline call, then one call per phase). Each @Generable puts a REASONING
// field FIRST so the small model has scratch space to think before it commits
// to real fields (Apple guidance), and the schemas stay tiny to spare the 4k
// window: fixed 3 phases, and 2...6 high-level steps per phase.

@Generable
struct FMPhase {
    @Guide(description: "Short phase name, at most six words.")
    var title: String
    @Guide(description: "One sentence naming what this phase accomplishes.")
    var goal: String
}

@Generable
struct FMPhaseOutline {
    @Guide(description: "Think in one or two short sentences about what this project really involves, then stop. This is scratch space, not part of the plan.")
    var reasoning: String
    @Guide(description: "Concise project title, at most six words.")
    var title: String
    @Guide(description: "Exactly three phases in order: the beginning, the middle, and the end of the project.", .count(3))
    var phases: [FMPhase]
}

@Generable
struct FMPhaseSteps {
    @Guide(description: "Think briefly about the few big moves this phase needs, then stop. Scratch space, not part of the plan.")
    var reasoning: String
    @Guide(description: "Two to six high-level steps, each a single imperative action the user can take to complete this phase.", .count(2...6))
    var steps: [FMGeneratedStep]
}

/// On-device planner (charter §5 phase B/C). Guided generation guarantees a
/// schema-valid draft; output still passes through `DraftValidator` so the
/// shape invariants hold even if the model returns an off-spec structure.
public final class FoundationModelsPlanGenerator: PlanGenerating, Sendable {
    public let origin: PlanOrigin = .foundationModel
    public var backendID: ModelBackendID? { .onDevice }
    /// The on-device model gets the short, rigid `.compact` prompt register.
    /// Derived from `backendID` so a backend can never forget to pick a tier.
    private let tier = PromptTier(backendID: .onDevice)
    private let warmupInstructions: String

    public init() {
        self.warmupInstructions = PromptBuilder.instructions(for: ToneProfile(), tier: PromptTier(backendID: .onDevice))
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
        let session = LanguageModelSession(instructions: PromptBuilder.instructions(for: idea.profile, tier: tier))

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
                to: PromptBuilder.assessmentPrompt(for: idea, tier: tier),
                generating: FMAssessment.self
            )
            let assessment = response.content
            let questions = assessment.questions.map { question in
                ClarifyingQuestion(prompt: question.prompt, placeholder: question.placeholder)
            }
            if assessment.isSufficient || questions.isEmpty { return sufficient }
            return PlanContextGate.sanitizingInventedNumbers(
                in: PlanAssessment(isSufficient: false, questions: questions), for: idea
            )
        } catch {
            return sufficient
        }
    }

    private func forcedQuestions(for idea: IdeaContext, session: LanguageModelSession) async -> PlanAssessment {
        let modelQuestions: [ClarifyingQuestion]
        do {
            let response = try await session.respond(
                to: PromptBuilder.clarificationPrompt(for: idea, tier: tier),
                generating: FMClarificationRequest.self
            )
            modelQuestions = response.content.questions.map { question in
                ClarifyingQuestion(prompt: question.prompt, placeholder: question.placeholder)
            }
        } catch {
            modelQuestions = []
        }
        return PlanContextGate.sanitizingInventedNumbers(
            in: PlanAssessment(
                isSufficient: false,
                questions: PlanContextGate.resolvedQuestions(fromModel: modelQuestions)
            ),
            for: idea
        )
    }

    public func estimateComplexity(for idea: IdeaContext) async throws -> Complexity {
        guard isAvailable else { throw PlanGenerationError.modelUnavailable }
        let session = LanguageModelSession(instructions: PromptBuilder.instructions(for: idea.profile, tier: tier))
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

    /// Contract v3 entry point and the REAL generation path. `generatePlan(for:
    /// complexity:)` forwards here with no handler, so there is one code path.
    ///
    /// Money-path invariant: N model calls still equal ONE Basic-AI cap unit.
    /// The cap is consumed once at draft acceptance keyed on `origin`
    /// (== .foundationModel), never here — this pipeline must not, and does not,
    /// touch `EntitlementService`.
    public func generatePlan(
        for idea: IdeaContext,
        complexity: Complexity,
        onProgress: PlanGenerationProgressHandler?
    ) async throws -> PlanDraft {
        guard isAvailable else { throw PlanGenerationError.modelUnavailable }
        switch complexity {
        case .simple:
            return try await generateSimple(for: idea, onProgress: onProgress)
        case .complex:
            return try await generateStaged(for: idea, onProgress: onProgress)
        }
    }

    /// Back-compat entry point: forwards to the progress variant with no handler.
    public func generatePlan(for idea: IdeaContext, complexity: Complexity) async throws -> PlanDraft {
        try await generatePlan(for: idea, complexity: complexity, onProgress: nil)
    }

    /// Simple ideas stay a SINGLE small focused call — one already-right-sized
    /// checklist request — reported as one stage. Faithful to the pre-staged
    /// flow, so no retry: a failure surfaces exactly as it did before.
    private func generateSimple(
        for idea: IdeaContext,
        onProgress: PlanGenerationProgressHandler?
    ) async throws -> PlanDraft {
        onProgress?(PlanGenerationProgress(
            stageIndex: 1, stageCount: 1, stageDescription: "Sketching your checklist"
        ))
        let session = LanguageModelSession(instructions: PromptBuilder.instructions(for: idea.profile, tier: tier))
        do {
            let response = try await session.respond(
                to: PromptBuilder.planPrompt(for: idea, complexity: .simple, tier: tier),
                generating: FMGeneratedPlan.self
            )
            let validated = DraftValidator.validate(Self.mapToDraft(response.content, requested: .simple))
            return PlanDraftPolicy.applySparsePolicy(validated, for: idea)
        } catch is CancellationError {
            throw PlanGenerationError.cancelled
        } catch {
            throw PlanGenerationError.generationFailed(String(describing: error))
        }
    }

    /// Complex ideas are split across FOUR fresh sessions. Stage 1 names the
    /// beginning/middle/end phases; stages 2–4 draft each phase's high-level
    /// steps, every call seeing the whole arc so the phases connect. Each stage
    /// gets its own clean 4096-token window, which keeps the small model focused
    /// and cuts the hallucination the founder hit on big asks. The pipeline
    /// either returns a complete three-phase plan or throws — it never returns a
    /// plan missing a phase (a failed stage throws after one retry; guided
    /// generation guarantees each phase carries 2...6 steps, so no phase is
    /// silently dropped by the validator).
    private func generateStaged(
        for idea: IdeaContext,
        onProgress: PlanGenerationProgressHandler?
    ) async throws -> PlanDraft {
        let stageCount = 4

        // Stage 1/4 — map the arc with deterministic sampling for a stable skeleton.
        onProgress?(PlanGenerationProgress(
            stageIndex: 1, stageCount: stageCount, stageDescription: "Mapping the journey"
        ))
        let outline = try await runStage(
            named: "Mapping the journey",
            instructions: PromptBuilder.instructions(for: idea.profile, tier: tier),
            prompt: PromptBuilder.outlinePrompt(for: idea, tier: tier),
            generating: FMPhaseOutline.self,
            options: Self.outlineOptions
        )
        let phases = outline.phases.map { PlanPhaseOutline(title: $0.title, goal: $0.goal) }

        // Stages 2–4 — draft each phase's steps, carrying the whole arc.
        var phaseSteps: [[DraftStep]] = []
        for phaseIndex in phases.indices {
            try Self.checkCancellation()
            onProgress?(PlanGenerationProgress(
                stageIndex: phaseIndex + 2,
                stageCount: stageCount,
                stageDescription: Self.phaseStageDescription(phaseIndex)
            ))
            let stepsResult = try await runStage(
                named: Self.phaseStageDescription(phaseIndex),
                instructions: PromptBuilder.instructions(for: idea.profile, tier: tier),
                prompt: PromptBuilder.phasePrompt(for: idea, outline: phases, phaseIndex: phaseIndex, tier: tier),
                generating: FMPhaseSteps.self
            )
            phaseSteps.append(stepsResult.steps.map {
                DraftStep(title: $0.title, detail: $0.detail, effortMinutes: $0.effortMinutes)
            })
        }

        let validated = DraftValidator.validate(Self.assembleDraft(
            title: outline.title, phases: phases, phaseSteps: phaseSteps, requested: .complex
        ))
        return PlanDraftPolicy.applySparsePolicy(validated, for: idea)
    }

    /// Runs one staged model call in a FRESH session (a clean 4096-token window
    /// per stage) and retries ONCE on a non-cancellation failure — the retry
    /// gets its own fresh session too. A second failure throws
    /// `.generationFailed` naming the stage; cancellation is never retried and
    /// surfaces as `.cancelled`.
    private func runStage<Content: Generable>(
        named stage: String,
        instructions: String,
        prompt: String,
        generating type: Content.Type,
        options: GenerationOptions = GenerationOptions()
    ) async throws -> Content {
        var lastError: Error?
        for _ in 0..<2 {
            do {
                let session = LanguageModelSession(instructions: instructions)
                return try await session.respond(to: prompt, generating: type, options: options).content
            } catch is CancellationError {
                throw PlanGenerationError.cancelled
            } catch {
                lastError = error
            }
        }
        throw PlanGenerationError.generationFailed(
            "stage \"\(stage)\" failed after retry: \(String(describing: lastError))"
        )
    }

    /// Cancellation is checked between stages so a user cancel stops the pipeline
    /// promptly without spending another session; `respond` is itself
    /// cancellation-aware within a stage.
    private static func checkCancellation() throws {
        if Task.isCancelled { throw PlanGenerationError.cancelled }
    }

    /// Greedy (deterministic) sampling for the OUTLINE call: the phase skeleton
    /// must be stable run-to-run because every later stage builds on it, and a
    /// stable arc is the biggest lever on the "outputs too varied" complaint.
    /// Step calls keep default sampling so individual phases still read
    /// naturally; revisit on device if step variety proves a problem (see docs).
    private static let outlineOptions = GenerationOptions(sampling: .greedy)

    /// Per-stage progress copy for the three phase calls (stages 2–4). Shown
    /// verbatim in the generating overlay; index-safe against an off-spec count.
    private static let phaseStageDescriptions = [
        "Planning the beginning", "Planning the middle", "Planning the finish",
    ]

    private static func phaseStageDescription(_ index: Int) -> String {
        phaseStageDescriptions.indices.contains(index)
            ? phaseStageDescriptions[index]
            : "Planning phase \(index + 1)"
    }

    /// Assembles the staged outputs into a `PlanDraft`: one milestone per outline
    /// phase, in order, each carrying that phase's steps. Pure and model-free —
    /// it takes plain value types, so it unit-tests with hand-written outline and
    /// steps and never needs FoundationModels. The title comes from the outline
    /// call (the model already named the project), complexity is passed through,
    /// and `DraftValidator` remains the last word on structure downstream. The
    /// materials list is empty here by design: the staged phase calls fold
    /// specific materials into step details rather than a separate global list.
    static func assembleDraft(
        title: String,
        phases: [PlanPhaseOutline],
        phaseSteps: [[DraftStep]],
        requested: Complexity
    ) -> PlanDraft {
        let milestones = zip(phases, phaseSteps).map { phase, steps in
            DraftMilestone(title: phase.title, steps: steps)
        }
        return PlanDraft(
            title: title,
            complexity: requested,
            milestones: milestones,
            materials: [],
            origin: .foundationModel,
            confidence: 0.8
        )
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
    public var backendID: ModelBackendID? { .onDevice }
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
