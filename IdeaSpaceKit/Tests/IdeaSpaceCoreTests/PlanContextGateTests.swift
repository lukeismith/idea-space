import Testing
@testable import IdeaSpaceCore

@Suite("PlanContextGate")
struct PlanContextGateTests {

    // MARK: - Truth table

    @Test("A bare title-only capture requires clarification (the founder repro)")
    func titleOnlyFires() {
        #expect(PlanContextGate.requiresClarification(IdeaContext(text: "Paint the door")))
    }

    @Test("Genuinely sparse short titles fire", arguments: [
        "fix the thing in the garage",
        "make the backyard nicer somehow",
        "do something about the hall closet",
    ])
    func sparseTitlesFire(text: String) {
        #expect(PlanContextGate.requiresClarification(IdeaContext(text: text)))
    }

    @Test("A rich single-line description does not fire")
    func richSingleLineIsSufficient() {
        let idea = IdeaContext(
            text: "Paint the 12x14 ft bedroom the dark green we picked; walls are beige and in good shape, budget about $150"
        )
        #expect(!PlanContextGate.requiresClarification(idea))
    }

    @Test("A short title with a real body does not fire")
    func richBodyIsSufficient() {
        let idea = IdeaContext(
            text: "Fix the fence\nThe back three posts are rotten after the storm, need to replace them, about 40 feet of cedar"
        )
        #expect(!PlanContextGate.requiresClarification(idea))
    }

    @Test("A transcript counts as context, so the gate stays quiet")
    func transcriptCountsAsContext() {
        let idea = IdeaContext(
            text: "Paint the door",
            transcript: "it's the solid oak front door and it needs sanding down first"
        )
        #expect(!PlanContextGate.requiresClarification(idea))
    }

    @Test("A photo caption counts as context, so the gate stays quiet")
    func photoCaptionCountsAsContext() {
        let idea = IdeaContext(
            text: "Paint the door",
            photoCaption: "a weathered exterior door with peeling paint"
        )
        #expect(!PlanContextGate.requiresClarification(idea))
    }

    @Test("A whitespace-only transcript is not real context")
    func blankTranscriptDoesNotCount() {
        let idea = IdeaContext(text: "Paint the door", transcript: "   ")
        #expect(PlanContextGate.requiresClarification(idea))
    }

    @Test("Any answered clarification stops the gate — no infinite loop, 'Just draft it' works")
    func clarificationsSilenceTheGate() {
        // Even the sparsest title is sufficient once the user has engaged.
        let idea = IdeaContext(
            text: "Paint the door",
            clarifications: [Clarification(question: "How big is the job?", answer: "one door")]
        )
        #expect(!PlanContextGate.requiresClarification(idea))
    }

    @Test("Empty and whitespace-only text fire (nothing to plan from)", arguments: ["", "   "])
    func emptyTextFires(text: String) {
        #expect(PlanContextGate.requiresClarification(IdeaContext(text: text)))
    }

    @Test("A title echoed into the body still reads as title-only")
    func titleEchoIsStillTitleOnly() {
        let idea = IdeaContext(text: "Paint the door\nPaint the door")
        #expect(PlanContextGate.requiresClarification(idea))
    }

    @Test("A short title carrying a concrete number defers to the model")
    func shortTitleWithNumberDoesNotFire() {
        #expect(!PlanContextGate.requiresClarification(IdeaContext(text: "Hang 3 floating shelves")))
    }

    @Test("A longer, descriptive title defers to the model")
    func longerTitleDefersToModel() {
        // Beyond the bare-title word ceiling: not the pathological case the gate
        // guards, so it lets the model (with the strengthened rubric) decide.
        let idea = IdeaContext(text: "build some kind of storage for the kids stuff")
        #expect(!PlanContextGate.requiresClarification(idea))
    }

    // MARK: - Fallback questions

    @Test("Fallback questions are three concrete, few-words DIY prompts")
    func fallbackQuestionsShape() {
        let questions = PlanContextGate.fallbackQuestions
        #expect(questions.count == 3)
        #expect(questions.allSatisfy { $0.prompt.hasSuffix("?") })
        #expect(questions.allSatisfy { !$0.prompt.isEmpty })
        // Distinct prompts, no generic "tell me more".
        #expect(Set(questions.map(\.prompt)).count == 3)
        let joined = questions.map(\.prompt).joined(separator: " ").lowercased()
        #expect(joined.contains("big"))       // rough size/scope
        #expect(joined.contains("material"))  // surface/materials
        #expect(joined.contains("budget"))    // constraint
        #expect(!joined.contains("tell me more"))
    }

    // MARK: - Model-vs-fallback resolution

    @Test("Resolution keeps the model's questions when it produced any")
    func resolutionKeepsModelQuestions() {
        let model = [ClarifyingQuestion(prompt: "How wide is the wall?", placeholder: "10 ft")]
        #expect(PlanContextGate.resolvedQuestions(fromModel: model) == model)
    }

    @Test("Resolution falls back to canned questions when the model returned none")
    func resolutionFallsBackWhenModelEmpty() {
        #expect(PlanContextGate.resolvedQuestions(fromModel: []) == PlanContextGate.fallbackQuestions)
    }
}
