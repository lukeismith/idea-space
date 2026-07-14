import Testing
@testable import IdeaSpaceCore

@Suite("PromptBuilder")
struct PromptBuilderTests {
    private func context(tone: Tone = .coach,
                         appetite: StructureAppetite = .balanced,
                         domainTag: String? = "diy") -> IdeaContext {
        IdeaContext(
            text: "Paint the bedroom wall",
            domainTag: domainTag,
            profile: ToneProfile(tone: tone, structureAppetite: appetite)
        )
    }

    @Test("Each tone gets a distinct voice marker in the instructions")
    func toneMarkers() {
        #expect(PromptBuilder.instructions(for: ToneProfile(tone: .cheerleader))
            .lowercased().contains("cheerleader"))
        #expect(PromptBuilder.instructions(for: ToneProfile(tone: .coach))
            .lowercased().contains("coach"))
        #expect(PromptBuilder.instructions(for: ToneProfile(tone: .drillSergeant))
            .lowercased().contains("drill sergeant"))
        #expect(PromptBuilder.instructions(for: ToneProfile(tone: .justTheFacts))
            .lowercased().contains("just the facts"))

        // Distinct: a cheerleader prompt should not read like a drill sergeant.
        let cheer = PromptBuilder.instructions(for: ToneProfile(tone: .cheerleader)).lowercased()
        #expect(!cheer.contains("drill sergeant"))
    }

    @Test("DIY domain tag adds measuring, materials, and safety guidance")
    func diyGuidance() {
        let prompt = PromptBuilder.planPrompt(for: context(domainTag: "diy"), complexity: .simple).lowercased()
        #expect(prompt.contains("measur"))
        #expect(prompt.contains("material"))
        #expect(prompt.contains("safety"))
    }

    @Test("Non-DIY prompt omits the DIY-specific safety guidance")
    func nonDiyOmitsSafety() {
        let prompt = PromptBuilder.planPrompt(for: context(domainTag: nil), complexity: .simple).lowercased()
        #expect(!prompt.contains("safety"))
        // The general materials-list rule still applies to every plan.
        #expect(prompt.contains("material"))
    }

    @Test("Effort estimates carry the planning-fallacy padding markers")
    func paddingMarkers() {
        let prompt = PromptBuilder.planPrompt(for: context(), complexity: .complex).lowercased()
        #expect(prompt.contains("pad"))
        #expect(prompt.contains("generous"))
        // Guardrail: anchor to past experience, not to more detail.
        #expect(prompt.contains("past"))
        #expect(prompt.contains("more detail"))
    }

    @Test("Next action is framed as an implementation intention")
    func implementationIntention() {
        let prompt = PromptBuilder.planPrompt(for: context(), complexity: .simple).lowercased()
        #expect(prompt.contains("when"))
        #expect(prompt.contains("where"))
        #expect(prompt.contains("first"))
    }

    @Test("Shape switches between flat checklist and milestones by complexity")
    func shapeByComplexity() {
        let simple = PromptBuilder.planPrompt(for: context(), complexity: .simple).lowercased()
        #expect(simple.contains("flat checklist"))
        #expect(simple.contains("5") && simple.contains("15"))

        let complex = PromptBuilder.planPrompt(for: context(), complexity: .complex).lowercased()
        #expect(complex.contains("milestone"))
        #expect(complex.contains("2") && complex.contains("5"))
    }

    @Test("structureAppetite adjusts step granularity")
    func granularityByAppetite() {
        let light = PromptBuilder.planPrompt(for: context(appetite: .light), complexity: .simple).lowercased()
        let detailed = PromptBuilder.planPrompt(for: context(appetite: .detailed), complexity: .simple).lowercased()
        #expect(light.contains("lean"))
        #expect(detailed.contains("fine-grained") || detailed.contains("small"))
        #expect(light != detailed)
    }

    @Test("Complexity prompt names both classes and includes the idea text")
    func complexityPrompt() {
        let prompt = PromptBuilder.complexityPrompt(for: context()).lowercased()
        #expect(prompt.contains("simple"))
        #expect(prompt.contains("complex"))
        #expect(prompt.contains("paint the bedroom wall"))
    }

    @Test("Clarifications are woven into the plan prompt as Q/A pairs")
    func clarificationsWoven() {
        let idea = IdeaContext(
            text: "Paint the bedroom wall",
            clarifications: [
                Clarification(question: "How big is the wall?", answer: "about 10x12 ft"),
                Clarification(question: "What color?", answer: "dark green"),
            ]
        )
        let prompt = PromptBuilder.planPrompt(for: idea, complexity: .simple)
        #expect(prompt.contains("The user clarified:"))
        #expect(prompt.contains("Q: How big is the wall?"))
        #expect(prompt.contains("A: about 10x12 ft"))
        #expect(prompt.contains("Q: What color?"))
        #expect(prompt.contains("A: dark green"))
    }

    @Test("Plan prompt omits the clarified block when there are no clarifications")
    func noClarificationsNoBlock() {
        let prompt = PromptBuilder.planPrompt(for: context(), complexity: .simple)
        #expect(!prompt.contains("The user clarified:"))
    }

    @Test("Assessment prompt judges sufficiency only and biases toward sufficient")
    func assessmentPrompt() {
        let prompt = PromptBuilder.assessmentPrompt(for: context())
        let lowered = prompt.lowercased()
        #expect(prompt.contains("Paint the bedroom wall"))
        #expect(lowered.contains("sufficient"))
        #expect(lowered.contains("do not write the plan"))
        #expect(lowered.contains("when in doubt"))
        #expect(lowered.contains("3"))
        // Questions must chase concrete facts, never generic follow-ups.
        #expect(lowered.contains("dimension"))
        #expect(lowered.contains("budget"))
        #expect(lowered.contains("tell me more"))
    }

    @Test("Assessment prompt carries the explicit bare-title rubric")
    func assessmentPromptRubric() {
        let lowered = PromptBuilder.assessmentPrompt(for: context()).lowercased()
        // A bare/short title with no body/measurements/materials is ALWAYS insufficient.
        #expect(lowered.contains("rubric"))
        #expect(lowered.contains("always insufficient"))
        #expect(lowered.contains("bare or short title"))
        #expect(lowered.contains("answerable in a few words") || lowered.contains("in a few words"))
    }

    @Test("Clarification prompt asks for concrete, few-words questions and never re-judges")
    func clarificationPrompt() {
        let prompt = PromptBuilder.clarificationPrompt(for: context())
        let lowered = prompt.lowercased()
        #expect(prompt.contains("Paint the bedroom wall"))
        #expect(lowered.contains("too sparse"))
        #expect(lowered.contains("1 to 3"))
        #expect(lowered.contains("size") || lowered.contains("scope"))
        #expect(lowered.contains("material"))
        #expect(lowered.contains("budget") || lowered.contains("deadline"))
        #expect(lowered.contains("in a few words"))
        #expect(lowered.contains("tell me more"))
    }

    @Test("Transcript and photo caption are folded into the prompt summary")
    func summaryIncludesAllSources() {
        let idea = IdeaContext(
            text: "Fix the fence",
            transcript: "the back posts are rotten",
            photoCaption: "leaning fence panel"
        )
        let prompt = PromptBuilder.planPrompt(for: idea, complexity: .simple)
        #expect(prompt.contains("Fix the fence"))
        #expect(prompt.contains("rotten"))
        #expect(prompt.contains("leaning fence panel"))
    }

    @Test("A very long transcript is truncated so the prompt fits the model's context window")
    func longTranscriptTruncated() {
        let rambling = Array(repeating: "and then maybe we could also redo the trim around the windows", count: 600)
            .joined(separator: " ")   // ~37k chars
        let idea = IdeaContext(text: "Fix up the sunroom", transcript: rambling, profile: ToneProfile())

        let plan = PromptBuilder.planPrompt(for: idea, complexity: .complex)
        let classify = PromptBuilder.complexityPrompt(for: idea)

        // Budget + fixed rule text; generous slack, but far below the raw 37k.
        #expect(plan.count < PromptBuilder.summaryCharacterBudget + 2000)
        #expect(classify.count < PromptBuilder.summaryCharacterBudget + 1000)
        // The idea itself (front of the summary) must survive the cut.
        #expect(plan.contains("Fix up the sunroom"))
        #expect(plan.contains("…"))
    }

    @Test("Short prompts are never truncated and word boundaries are respected")
    func truncationBehavior() {
        #expect(PromptBuilder.truncated("short text", to: 100) == "short text")

        let long = Array(repeating: "word", count: 50).joined(separator: " ")  // 249 chars
        let cut = PromptBuilder.truncated(long, to: 100)
        #expect(cut.count <= 101)
        #expect(cut.hasSuffix("…"))
        #expect(!cut.dropLast().hasSuffix("wor"))   // no mid-word cut

        // Whitespace-free input still hard-cuts rather than overflowing.
        let unbroken = String(repeating: "a", count: 300)
        #expect(PromptBuilder.truncated(unbroken, to: 100).count == 101)
    }
}
