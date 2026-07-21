import Testing
@testable import IdeaSpaceCore

// The deterministic sparse-context draft policy (founder round, 2026-07-19):
// a sparse plan carries NO per-step effort, enforced in code so every backend
// behaves identically regardless of what the model returned.
@Suite("PlanDraftPolicy — sparse effort strip")
struct PlanDraftPolicyTests {
    private func draftWithEffort(origin: PlanOrigin = .foundationModel) -> PlanDraft {
        PlanDraft(
            title: "Hang an address sign",
            complexity: .complex,
            milestones: [
                DraftMilestone(title: "Decide", steps: [
                    DraftStep(title: "Choose the style", detail: "generic", effortMinutes: 20),
                    DraftStep(title: "Choose the mount", effortMinutes: 15),
                ]),
                DraftMilestone(title: "Do", steps: [
                    DraftStep(title: "Mount it", effortMinutes: 30),
                ]),
            ],
            materials: ["mounting hardware"],
            origin: origin
        )
    }

    @Test("A sparse idea strips effortMinutes from every step, keeping everything else")
    func sparseStrips() {
        let idea = IdeaContext(text: "Hang an address sign")   // gate fires, no clarifications
        #expect(PlanContextGate.isSparse(idea))
        let result = PlanDraftPolicy.applySparsePolicy(draftWithEffort(), for: idea)
        let steps = result.milestones.flatMap(\.steps)
        #expect(steps.allSatisfy { $0.effortMinutes == nil })
        // Titles, details, structure, materials all survive untouched.
        #expect(result.milestones.map(\.title) == ["Decide", "Do"])
        #expect(steps.map(\.title) == ["Choose the style", "Choose the mount", "Mount it"])
        #expect(result.milestones[0].steps[0].detail == "generic")
        #expect(result.materials == ["mounting hardware"])
    }

    @Test("A non-sparse idea (answered clarifications) preserves effort estimates")
    func richPreserves() {
        let idea = IdeaContext(
            text: "Hang an address sign",
            clarifications: [Clarification(question: "How big?", answer: "one sign by the door")]
        )
        #expect(!PlanContextGate.isSparse(idea))
        let result = PlanDraftPolicy.applySparsePolicy(draftWithEffort(), for: idea)
        #expect(result.milestones.flatMap(\.steps).compactMap(\.effortMinutes) == [20, 15, 30])
    }

    @Test("A non-sparse idea (real body) preserves effort estimates")
    func richBodyPreserves() {
        let idea = IdeaContext(text: "Hang an address sign\nBrass numbers on the brick by the front door, need a drill")
        #expect(!PlanContextGate.isSparse(idea))
        let result = PlanDraftPolicy.applySparsePolicy(draftWithEffort(), for: idea)
        #expect(result.milestones.flatMap(\.steps).compactMap(\.effortMinutes) == [20, 15, 30])
    }

    @Test("strippingEffort is a pure transform independent of the gate")
    func strippingEffortPure() {
        let stripped = PlanDraftPolicy.strippingEffort(draftWithEffort())
        #expect(stripped.milestones.flatMap(\.steps).allSatisfy { $0.effortMinutes == nil })
        // No effort anywhere, and a step with no detail stays detail-less.
        #expect(stripped.milestones[1].steps[0].detail == nil)
    }

    // MARK: - Materials sanitization (rubric §3)

    @Test("Sparse materials drop guessed specific parts and sizes, keep generic categories")
    func sparseMaterialsSanitized() {
        let idea = IdeaContext(text: "Plant a herb garden")
        var draft = draftWithEffort()
        draft.materials = ["wood", "screws", "brackets", "2x4 lumber", "mounting hardware", "the main material"]
        let result = PlanDraftPolicy.applySparsePolicy(draft, for: idea)
        // "screws"/"brackets" (specific parts) and "2x4 lumber" (a size) dropped;
        // generic categories survive.
        #expect(result.materials == ["wood", "mounting hardware", "the main material"])
    }

    @Test("A non-sparse idea keeps a specific materials list")
    func nonSparseMaterialsUntouched() {
        let idea = IdeaContext(text: "Hang an address sign\nBrass numbers on the brick, I have a drill")
        var draft = draftWithEffort()
        draft.materials = ["brackets", "2 anchors"]
        let result = PlanDraftPolicy.applySparsePolicy(draft, for: idea)
        #expect(result.materials == ["brackets", "2 anchors"])   // not sparse → untouched
    }

    // MARK: - Decision-first opening (rubric §1)

    @Test("A sparse plan with no early decision gets a generic decision step prepended")
    func decisionFirstPrepended() {
        let idea = IdeaContext(text: "Fix the squeaky door")
        // A confident procedure that assumes the method — no decision step.
        let draft = PlanDraft(
            title: "Fix the squeaky door",
            complexity: .complex,
            milestones: [
                DraftMilestone(title: "Find it", steps: [
                    DraftStep(title: "Look for the hinges"),
                    DraftStep(title: "Listen for the squeak"),
                ]),
                DraftMilestone(title: "Fix it", steps: [DraftStep(title: "Lubricate the hinges")]),
            ],
            origin: .foundationModel
        )
        let result = PlanDraftPolicy.applySparsePolicy(draft, for: idea)
        let firstStep = result.milestones.first?.steps.first
        #expect(firstStep?.title == PlanDraftPolicy.genericDecisionStep.title)
        #expect(PlanDraftPolicy.isDecisionShaped(result.milestones.flatMap(\.steps).first!))
    }

    @Test("A sparse plan that already leads with a decision is left unchanged")
    func decisionFirstNoOp() {
        let idea = IdeaContext(text: "Build a bookshelf")
        let draft = PlanDraft(
            title: "Build a bookshelf",
            complexity: .simple,
            milestones: [DraftMilestone(title: "", steps: [
                DraftStep(title: "Choose the overall style and how it mounts"),
                DraftStep(title: "Gather the main material"),
            ])],
            origin: .foundationModel
        )
        let result = PlanDraftPolicy.applySparsePolicy(draft, for: idea)
        #expect(result.milestones.flatMap(\.steps).count == 2)   // nothing prepended
        #expect(result.milestones[0].steps[0].title == "Choose the overall style and how it mounts")
    }

    @Test("A non-sparse plan is never given a decision step")
    func decisionFirstSkipsNonSparse() {
        let idea = IdeaContext(
            text: "Fix the squeaky door",
            clarifications: [Clarification(question: "Which door?", answer: "the bedroom one, oil the hinge")]
        )
        let draft = PlanDraft(
            title: "Fix it",
            complexity: .simple,
            milestones: [DraftMilestone(title: "", steps: [DraftStep(title: "Oil the hinge")])],
            origin: .foundationModel
        )
        let result = PlanDraftPolicy.applySparsePolicy(draft, for: idea)
        #expect(result.milestones.flatMap(\.steps).map(\.title) == ["Oil the hinge"])
    }

    @Test("isDecisionShaped recognises decision verbs and phrasing")
    func decisionShapedHeuristic() {
        #expect(PlanDraftPolicy.isDecisionShaped(DraftStep(title: "Choose the material")))
        #expect(PlanDraftPolicy.isDecisionShaped(DraftStep(title: "Decide the layout")))
        #expect(PlanDraftPolicy.isDecisionShaped(DraftStep(title: "Pick a finish")))
        #expect(PlanDraftPolicy.isDecisionShaped(DraftStep(title: "Work out what to choose")))
        #expect(!PlanDraftPolicy.isDecisionShaped(DraftStep(title: "Lubricate the hinges")))
        #expect(!PlanDraftPolicy.isDecisionShaped(DraftStep(title: "Cut the boards")))
    }
}

@Suite("PromptTier — backend mapping")
struct PromptTierTests {
    @Test("The on-device backend maps to the compact register")
    func onDeviceCompact() {
        #expect(PromptTier(backendID: .onDevice) == .compact)
    }

    @Test("Every capable cloud/PCC backend maps to the frontier register", arguments: [
        ModelBackendID.claude, .openAI, .gemini, .grok, .privateCloudCompute,
    ])
    func cloudFrontier(backend: ModelBackendID) {
        #expect(PromptTier(backendID: backend) == .frontier)
    }

    @Test("Every backend id resolves to exactly one tier (mapping is total)")
    func mappingTotal() {
        for backend in ModelBackendID.allCases {
            let tier = PromptTier(backendID: backend)
            #expect(tier == .compact || tier == .frontier)
        }
    }
}
