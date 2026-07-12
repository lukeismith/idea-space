import Testing
@testable import IdeaSpaceCore

@Suite("DraftValidator")
struct DraftValidatorTests {
    private func steps(_ count: Int, prefix: String = "Step") -> [DraftStep] {
        (0..<count).map { DraftStep(title: "\(prefix) \($0)") }
    }

    @Test("Clamps oversized drafts to <= 5 milestones and <= 15 steps each")
    func clampsOversized() {
        let milestones = (0..<8).map { DraftMilestone(title: "M\($0)", steps: steps(20)) }
        let draft = PlanDraft(title: "Big", complexity: .complex, milestones: milestones, origin: .foundationModel)

        let result = DraftValidator.validate(draft)
        #expect(result.milestones.count == 5)
        #expect(result.milestones.allSatisfy { $0.steps.count == 15 })
        #expect(result.complexity == .complex)
    }

    @Test("Rescues an all-empty draft with a placeholder step")
    func rescuesEmpty() {
        let draft = PlanDraft(
            title: "  ",
            complexity: .simple,
            milestones: [DraftMilestone(title: "  ", steps: [DraftStep(title: "   "), DraftStep(title: "")])],
            origin: .foundationModel
        )
        let result = DraftValidator.validate(draft)
        #expect(result.milestones.count == 1)
        #expect(result.milestones[0].steps.count == 1)
        #expect(result.milestones[0].steps[0].title == "Define the first concrete step")
        #expect(result.complexity == .simple)
    }

    @Test("Flattens a single-milestone complex draft to an empty milestone title")
    func flattensSingleMilestone() {
        let draft = PlanDraft(
            title: "Paint wall",
            complexity: .complex,
            milestones: [DraftMilestone(title: "Everything", steps: steps(6))],
            origin: .template
        )
        let result = DraftValidator.validate(draft)
        #expect(result.milestones.count == 1)
        #expect(result.milestones[0].title.isEmpty)
        #expect(result.complexity == .simple)   // coerced to match flat structure
        #expect(result.milestones[0].steps.count == 6)
    }

    @Test("Coerces a multi-milestone draft that falsely claims simple")
    func coercesToComplex() {
        let draft = PlanDraft(
            title: "Kitchen",
            complexity: .simple,
            milestones: [
                DraftMilestone(title: "Demo", steps: steps(3)),
                DraftMilestone(title: "Install", steps: steps(3)),
            ],
            origin: .foundationModel
        )
        let result = DraftValidator.validate(draft)
        #expect(result.milestones.count == 2)
        #expect(result.complexity == .complex)
    }

    @Test("Trims titles and drops empty steps, materials, and milestones")
    func trimsAndDrops() {
        let draft = PlanDraft(
            title: "  Fix fence  ",
            complexity: .complex,
            milestones: [
                DraftMilestone(title: "  Prep  ", steps: [
                    DraftStep(title: "  Buy posts  ", detail: "  "),
                    DraftStep(title: "   "),
                ]),
                DraftMilestone(title: "Empty", steps: [DraftStep(title: "  ")]),  // dropped
            ],
            materials: ["  cement  ", "   ", "posts"],
            origin: .foundationModel
        )
        let result = DraftValidator.validate(draft)
        #expect(result.title == "Fix fence")
        #expect(result.milestones.count == 1)                    // empty milestone dropped
        #expect(result.milestones[0].title.isEmpty)              // single milestone flattened
        #expect(result.milestones[0].steps.count == 1)
        #expect(result.milestones[0].steps[0].title == "Buy posts")
        #expect(result.milestones[0].steps[0].detail == nil)     // whitespace detail cleared
        #expect(result.materials == ["cement", "posts"])
    }

    @Test("Preserves step identity and effort while cleaning")
    func preservesStepFields() {
        let step = DraftStep(title: "Sand the frame", detail: "80 grit", effortMinutes: 45)
        let draft = PlanDraft(
            title: "Refinish",
            complexity: .simple,
            milestones: [DraftMilestone(title: "", steps: [step])],
            origin: .foundationModel
        )
        let result = DraftValidator.validate(draft)
        #expect(result.milestones[0].steps[0].id == step.id)
        #expect(result.milestones[0].steps[0].effortMinutes == 45)
        #expect(result.milestones[0].steps[0].detail == "80 grit")
    }
}
