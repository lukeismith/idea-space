import Foundation
import Testing
@testable import IdeaSpaceCore

// Staged (four-call) pipeline coverage. No live model runs here: `assembleDraft`
// and the staged prompt builders are pure, so they are exercised with
// hand-written outlines and steps. The FoundationModels branch of
// `FoundationModelsPlanGenerator` compiles on macOS (see IdeaSpaceKit/CLAUDE.md),
// so `assembleDraft` is reachable from `swift test`.

/// Thread-safe collector for `PlanGenerationProgress` reported through the
/// contract-v3 progress handler. The handler is `@Sendable` and may fire off the
/// caller's task, so recording takes a lock. Shared with `ContractV2Tests`.
final class StageRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var stages: [PlanGenerationProgress] = []

    func record(_ progress: PlanGenerationProgress) {
        lock.lock(); defer { lock.unlock() }
        stages.append(progress)
    }

    var handler: PlanGenerationProgressHandler {
        { progress in self.record(progress) }
    }

    func snapshot() -> [PlanGenerationProgress] {
        lock.lock(); defer { lock.unlock() }
        return stages
    }
}

@Suite("Staged plan assembly")
struct StagedAssemblyTests {
    private func phase(_ title: String, _ goal: String) -> PlanPhaseOutline {
        PlanPhaseOutline(title: title, goal: goal)
    }
    private func steps(_ titles: String...) -> [DraftStep] {
        titles.map { DraftStep(title: $0) }
    }

    @Test("assembleDraft maps three phases to ordered milestones carrying their steps")
    func mapsPhasesInOrder() {
        let phases = [
            phase("Plan and prep", "Get ready to build"),
            phase("Build the beds", "Assemble the raised beds"),
            phase("Plant and finish", "Fill and plant the beds"),
        ]
        let phaseSteps = [
            steps("Measure the fence line", "Order cedar boards"),
            steps("Cut the boards", "Screw the frames together", "Level the beds"),
            steps("Add soil", "Plant seedlings"),
        ]
        let draft = FoundationModelsPlanGenerator.assembleDraft(
            title: "Raised garden beds", phases: phases, phaseSteps: phaseSteps, requested: .complex
        )
        #expect(draft.title == "Raised garden beds")
        #expect(draft.origin == .foundationModel)
        #expect(draft.confidence == 0.8)
        #expect(draft.complexity == .complex)
        #expect(draft.milestones.count == 3)
        #expect(draft.milestones.map(\.title) == ["Plan and prep", "Build the beds", "Plant and finish"])
        #expect(draft.milestones[0].steps.map(\.title) == ["Measure the fence line", "Order cedar boards"])
        #expect(draft.milestones[1].steps.count == 3)
        #expect(draft.milestones[2].steps.map(\.title) == ["Add soil", "Plant seedlings"])
    }

    @Test("An assembled three-phase draft survives DraftValidator as a complex plan")
    func survivesValidatorAsComplex() {
        let phases = [phase("Beginning", "Start"), phase("Middle", "Do the work"), phase("End", "Wrap up")]
        let phaseSteps = [steps("a", "b"), steps("c", "d"), steps("e", "f")]
        let assembled = FoundationModelsPlanGenerator.assembleDraft(
            title: "  Trimmed  title  ", phases: phases, phaseSteps: phaseSteps, requested: .complex
        )
        let validated = DraftValidator.validate(assembled)
        #expect(validated.complexity == .complex)      // 3 milestones ⇒ complex
        #expect(validated.milestones.count == 3)
        #expect(validated.milestones.map(\.title) == ["Beginning", "Middle", "End"])
        #expect(validated.title == "Trimmed  title")   // ends trimmed, interior kept
    }

    @Test("assembleDraft carries the passed title and origin, with an empty materials list")
    func passthroughFields() {
        let phases = [phase("P1", "g1"), phase("P2", "g2"), phase("P3", "g3")]
        let rich = [DraftStep(title: "Sand the frame", detail: "80 grit", effortMinutes: 45)]
        let draft = FoundationModelsPlanGenerator.assembleDraft(
            title: "Refinish", phases: phases,
            phaseSteps: [rich, [DraftStep(title: "x")], [DraftStep(title: "y")]],
            requested: .complex
        )
        #expect(draft.materials.isEmpty)   // staged path folds materials into step detail
        #expect(draft.milestones[0].steps[0].detail == "80 grit")
        #expect(draft.milestones[0].steps[0].effortMinutes == 45)
    }
}

@Suite("Staged prompt builders")
struct StagedPromptTests {
    private func idea(
        text: String = "Build three cedar raised garden beds along the south fence",
        domainTag: String? = "diy",
        clarifications: [Clarification] = []
    ) -> IdeaContext {
        IdeaContext(text: text, domainTag: domainTag, clarifications: clarifications)
    }

    private let outline = [
        PlanPhaseOutline(title: "Plan and prep", goal: "Measure and gather materials"),
        PlanPhaseOutline(title: "Build the frames", goal: "Cut and assemble the beds"),
        PlanPhaseOutline(title: "Fill and plant", goal: "Add soil and plant seedlings"),
    ]

    @Test("Outline prompt asks for the three named phases, no steps, kept high-level")
    func outlinePromptShape() {
        let prompt = PromptBuilder.outlinePrompt(for: idea())
        let lowered = prompt.lowercased()
        #expect(prompt.contains("Build three cedar raised garden beds"))
        #expect(lowered.contains("beginning"))
        #expect(lowered.contains("middle"))
        #expect(lowered.contains("end"))
        #expect(lowered.contains("do not write any steps"))
        #expect(lowered.contains("high-level"))
        #expect(lowered.contains("title"))
    }

    @Test("Outline prompt folds clarifications in as facts")
    func outlinePromptClarifications() {
        let prompt = PromptBuilder.outlinePrompt(for: idea(clarifications: [
            Clarification(question: "How many beds?", answer: "three"),
        ]))
        #expect(prompt.contains("The user clarified:"))
        #expect(prompt.contains("Q: How many beds?"))
        #expect(prompt.contains("A: three"))
    }

    @Test("Phase prompt carries the whole arc, marks the target, and asks for 2-6 high-level steps")
    func phasePromptShape() {
        let prompt = PromptBuilder.phasePrompt(for: idea(), outline: outline, phaseIndex: 1)
        let lowered = prompt.lowercased()
        // Whole arc present: every phase title and goal.
        #expect(prompt.contains("Plan and prep"))
        #expect(prompt.contains("Build the frames"))
        #expect(prompt.contains("Fill and plant"))
        #expect(prompt.contains("Cut and assemble the beds"))
        // Phase labels and the target arrow marker.
        #expect(prompt.contains("Beginning"))
        #expect(prompt.contains("Middle"))
        #expect(prompt.contains("End"))
        #expect(prompt.contains("→"))
        // Target phase named in the instruction, plus the altitude guardrails.
        #expect(lowered.contains("middle phase"))
        #expect(lowered.contains("2 to 6"))
        #expect(lowered.contains("high-level"))
        #expect(lowered.contains("minutiae"))
    }

    @Test("Only the first phase gets the implementation-intention framing")
    func implementationIntentionFirstPhaseOnly() {
        let first = PromptBuilder.phasePrompt(for: idea(), outline: outline, phaseIndex: 0).lowercased()
        let middle = PromptBuilder.phasePrompt(for: idea(), outline: outline, phaseIndex: 1).lowercased()
        #expect(first.contains("implementation intention"))
        #expect(first.contains("when") && first.contains("where"))
        #expect(!middle.contains("implementation intention"))
    }

    @Test("DIY phase prompt adds materials and safety; a non-DIY phase omits safety")
    func phasePromptDIY() {
        let diy = PromptBuilder.phasePrompt(for: idea(domainTag: "diy"), outline: outline, phaseIndex: 0).lowercased()
        #expect(diy.contains("material"))
        #expect(diy.contains("safety"))
        let plain = PromptBuilder.phasePrompt(for: idea(domainTag: nil), outline: outline, phaseIndex: 0).lowercased()
        #expect(!plain.contains("safety"))
    }

    @Test("Phase prompt uses the tighter staged budget; the outline call keeps the full budget")
    func stagedBudgetTruncation() {
        let rambling = Array(repeating: "and then maybe redo the trim around every window too", count: 800)
            .joined(separator: " ")   // ~42k chars
        let bigIdea = IdeaContext(text: "Redo the sunroom", transcript: rambling, domainTag: "diy")
        let phase = PromptBuilder.phasePrompt(for: bigIdea, outline: outline, phaseIndex: 2)
        let outlinePrompt = PromptBuilder.outlinePrompt(for: bigIdea)

        // Phase summary capped near the smaller staged budget (+ slack for arc/rules).
        #expect(phase.count < PromptBuilder.stagedSummaryCharacterBudget + 1500)
        // The outline call keeps the full 4000-char budget and is genuinely larger.
        #expect(outlinePrompt.count < PromptBuilder.summaryCharacterBudget + 1500)
        #expect(outlinePrompt.count > PromptBuilder.stagedSummaryCharacterBudget)
        // The idea itself (front of the summary) survives both cuts.
        #expect(phase.contains("Redo the sunroom"))
        #expect(phase.contains("…"))
        #expect(outlinePrompt.contains("Redo the sunroom"))
    }
}
