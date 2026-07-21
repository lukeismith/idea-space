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
    func assessContext(for idea: IdeaContext) async throws -> PlanAssessment {
        throw PlanGenerationError.modelUnavailable
    }
    func estimateComplexity(for idea: IdeaContext) async throws -> Complexity {
        throw PlanGenerationError.modelUnavailable
    }
    func generatePlan(for idea: IdeaContext, complexity: Complexity) async throws -> PlanDraft {
        throw PlanGenerationError.modelUnavailable
    }
}

/// Questions every context — exercises the question-rendering path of the
/// assessment sheet without a live model.
private struct AlwaysAskingGenerator: PlanGenerating {
    let origin: PlanOrigin = .foundationModel
    let isAvailable = true
    func assessContext(for idea: IdeaContext) async throws -> PlanAssessment {
        PlanAssessment(isSufficient: false, questions: [
            ClarifyingQuestion(prompt: "What are the dimensions?", placeholder: "10x12 ft"),
            ClarifyingQuestion(prompt: "What is the budget?"),
        ])
    }
    func estimateComplexity(for idea: IdeaContext) async throws -> Complexity { .simple }
    func generatePlan(for idea: IdeaContext, complexity: Complexity) async throws -> PlanDraft {
        throw PlanGenerationError.modelUnavailable
    }
}

@Suite("Eval harness")
struct EvalRunnerTests {
    @Test("Fixture set holds exactly 23 non-empty ideas")
    func fixtureCount() {
        // 20 DIY fixtures + 3 founder-pain cases (big/vague/multi-month) added
        // to exercise the staged complex path.
        #expect(EvalFixtures.ideas.count == 23)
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
        #expect(sheet.components(separatedBy: "Would execute?").count - 1 == 23)
        #expect(sheet.components(separatedBy: "Edits needed:").count - 1 == 23)
        #expect(sheet.contains("- [ ] "))
        #expect(sheet.contains("Materials & tools"))
        #expect(sheet.contains("engine") || sheet.contains("Engine"))
        // Per-milestone step counts are printed so staged output is gradeable.
        #expect(sheet.contains("**Structure:**"))
        #expect(sheet.contains("steps per milestone:"))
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

    @Test("Assessment fixtures hold at least 3 sparse and 3 rich non-empty ideas")
    func assessmentFixtureCounts() {
        #expect(EvalFixtures.sparseAssessmentIdeas.count >= 3)
        #expect(EvalFixtures.richAssessmentIdeas.count >= 3)
        let all = EvalFixtures.sparseAssessmentIdeas + EvalFixtures.richAssessmentIdeas
        #expect(all.allSatisfy { !$0.trimmingCharacters(in: .whitespaces).isEmpty })
    }

    @Test("Assessment sheet renders one section per fixture with expected labels")
    func rendersAssessmentSheet() async {
        let sheet = await EvalRunner.runAssessment(generator: AlwaysAskingGenerator())
        let total = EvalFixtures.sparseAssessmentIdeas.count + EvalFixtures.richAssessmentIdeas.count

        for index in 1...total {
            #expect(sheet.contains("## \(index). "))
        }
        #expect(sheet.components(separatedBy: "expected: should ask questions").count - 1
                == EvalFixtures.sparseAssessmentIdeas.count)
        #expect(sheet.components(separatedBy: "expected: should be sufficient").count - 1
                == EvalFixtures.richAssessmentIdeas.count)
        #expect(sheet.components(separatedBy: "Verdict correct?").count - 1 == total)
        #expect(sheet.contains("- Q: What are the dimensions?"))
        #expect(sheet.contains("_(e.g. 10x12 ft)_"))
        #expect(sheet.contains("**Sufficient:** false"))
    }

    @Test("A generator whose assessor default is used renders sufficient everywhere")
    func assessmentDefaultSufficient() async {
        let sheet = await EvalRunner.runAssessment(
            generator: FakeGenerator(), sparse: ["fix the thing"], rich: ["rich idea"]
        )
        #expect(sheet.components(separatedBy: "**Sufficient:** true").count - 1 == 2)
        #expect(!sheet.contains("- Q: "))
    }

    @Test("A failing assessor is noted inline, sheet still complete")
    func assessmentFailureNoted() async {
        let sheet = await EvalRunner.runAssessment(
            generator: AlwaysFailingGenerator(), sparse: ["one"], rich: ["two"]
        )
        #expect(sheet.contains("Assessment failed"))
        #expect(sheet.components(separatedBy: "Verdict correct?").count - 1 == 2)
    }
}
