import Testing
@testable import IdeaSpaceCore

// A self-contained generator so the eval tests never depend on model
// availability or on the parallel templates agent's code.
private struct FakeGenerator: PlanGenerating {
    let origin: PlanOrigin = .template
    let isAvailable = true
    var forceComplex = false

    func estimateComplexity(for idea: IdeaContext) async throws -> Complexity {
        forceComplex ? .complex : .simple
    }

    func generatePlan(for idea: IdeaContext, complexity: Complexity) async throws -> PlanDraft {
        if complexity == .complex {
            return PlanDraft(
                title: "Plan: \(idea.text.prefix(24))",
                complexity: .complex,
                milestones: [
                    DraftMilestone(title: "Prep", steps: [DraftStep(title: "Measure and gather materials", effortMinutes: 45)]),
                    DraftMilestone(title: "Build", steps: [DraftStep(title: "Assemble the pieces", detail: "Work in the garage", effortMinutes: 120)]),
                ],
                materials: ["Tape measure", "Screws"],
                origin: .template,
                confidence: 1.0
            )
        }
        return PlanDraft(
            title: "Plan: \(idea.text.prefix(24))",
            complexity: .simple,
            milestones: [DraftMilestone(title: "", steps: [
                DraftStep(title: "Do the first concrete step this Saturday", effortMinutes: 30),
                DraftStep(title: "Finish up"),
            ])],
            materials: ["Tape measure"],
            origin: .template,
            confidence: 1.0
        )
    }
}

private struct AlwaysFailingGenerator: PlanGenerating {
    let origin: PlanOrigin = .foundationModel
    let isAvailable = false
    func estimateComplexity(for idea: IdeaContext) async throws -> Complexity {
        throw PlanGenerationError.modelUnavailable
    }
    func generatePlan(for idea: IdeaContext, complexity: Complexity) async throws -> PlanDraft {
        throw PlanGenerationError.modelUnavailable
    }
}

@Suite("Eval harness")
struct EvalRunnerTests {
    @Test("Fixture set holds exactly 20 non-empty ideas")
    func fixtureCount() {
        #expect(EvalFixtures.ideas.count == 20)
        #expect(EvalFixtures.ideas.allSatisfy { !$0.trimmingCharacters(in: .whitespaces).isEmpty })
    }

    @Test("Sheet renders one section per fixture with grading lines")
    func rendersSheet() async {
        let sheet = await EvalRunner.run(generator: FakeGenerator(), fixtures: EvalFixtures.ideas)

        // One "## N." header per idea.
        for index in 1...EvalFixtures.ideas.count {
            #expect(sheet.contains("## \(index). "))
        }
        // Grading prompts and checklist markers appear once per idea.
        #expect(sheet.components(separatedBy: "Would execute?").count - 1 == 20)
        #expect(sheet.components(separatedBy: "Edits needed:").count - 1 == 20)
        #expect(sheet.contains("- [ ] "))
        #expect(sheet.contains("Materials & tools"))
        #expect(sheet.contains("engine") || sheet.contains("Engine"))
    }

    @Test("Complex drafts render milestone headings")
    func rendersMilestones() async {
        let sheet = await EvalRunner.run(generator: FakeGenerator(forceComplex: true), fixtures: ["Redo the kitchen"])
        #expect(sheet.contains("### Prep"))
        #expect(sheet.contains("### Build"))
        #expect(sheet.contains("(~120 min)"))
    }

    @Test("A failing generator still yields one section per idea")
    func handlesFailure() async {
        let fixtures = ["idea one", "idea two"]
        let sheet = await EvalRunner.run(generator: AlwaysFailingGenerator(), fixtures: fixtures)
        #expect(sheet.contains("## 1. "))
        #expect(sheet.contains("## 2. "))
        #expect(sheet.contains("Generation failed"))
        #expect(sheet.components(separatedBy: "Would execute?").count - 1 == 2)
    }
}
