import Foundation

// Pure prompt construction for the on-device planner. Kept compact: the
// FoundationModels context window is ~4k tokens (design §5.2), so tone lives in
// the session instructions and the task rules live in the prompt, with no
// redundant restatement. Requirements baked into the text (charter §4, §5):
// adaptive shape, DIY tuning, implementation-intention framing, and the
// planning-fallacy padding guardrail.
public enum PromptBuilder {
    /// System-level voice/instructions for a `LanguageModelSession`. Tone is the
    /// only thing conditioned here so a single warmed model serves every request.
    public static func instructions(for profile: ToneProfile) -> String {
        """
        You are idea-space's planning assistant for a hands-on DIY and home-improvement maker.
        \(voice(for: profile.tone))
        Produce plans the user will actually execute: concrete, specific to THIS idea, never generic filler. Prefer plain, doable actions over exhaustive theory.
        """
    }

    /// One short classification prompt feeding `estimateComplexity`.
    public static func complexityPrompt(for idea: IdeaContext) -> String {
        """
        Classify this project's complexity.
        - simple: one focused job, a flat checklist of 5-15 steps (e.g. paint one wall, hang a shelf).
        - complex: a multi-stage project needing 2-5 milestones with sub-steps (e.g. remodel a kitchen, build a deck).
        Project:
        \(summary(of: idea))
        """
    }

    /// Phase-1 assessment prompt (v2 plan §W2). Judges ONLY whether the context
    /// suffices — it must never start planning. Doubt still resolves to
    /// sufficient (the user can always just draft), but the rubric makes one
    /// case unconditional: a bare title carries nothing to plan from.
    public static func assessmentPrompt(for idea: IdeaContext) -> String {
        """
        Judge ONLY whether the project description below contains enough concrete facts to write a well-thought-out, executable plan. Do not write the plan.
        Rubric:
        - A bare or short title with no body, measurements, or materials (for example "Paint the door" or "fix the shelf") is ALWAYS insufficient — a plan would have to guess at its size, the surface, and the materials. Mark it insufficient and ask questions.
        - Otherwise, if it carries real detail — dimensions, quantities, materials, the current state of the thing, a budget, or a deadline — mark it sufficient. When in doubt, mark it sufficient; the user can always just draft.
        - When insufficient, ask 1 to 3 short questions, each requesting ONE specific missing fact (a dimension, budget, deadline, quantity, surface or material, or the current state of the thing) and answerable in a few words. Never ask a generic question like "tell me more".
        Project:
        \(summary(of: idea))
        """
    }

    /// Forced-question prompt: used ONLY after `PlanContextGate` has already
    /// ruled the idea too sparse to plan. The model does not re-judge
    /// sufficiency here — it only produces the most useful concrete questions.
    public static func clarificationPrompt(for idea: IdeaContext) -> String {
        """
        This project description is too sparse to plan from — it is little more than a title.
        Ask 1 to 3 short questions whose answers would most improve the plan. Each must request one specific missing fact: the rough size or scope, the surface or materials involved, or a constraint like budget or deadline. Each must be answerable in a few words. Never ask a generic question like "tell me more".
        Project:
        \(summary(of: idea))
        """
    }

    /// The plan-generation prompt, shaped to the already-estimated complexity.
    public static func planPrompt(for idea: IdeaContext, complexity: Complexity) -> String {
        var lines: [String] = []
        lines.append("Create an actionable plan for this project:")
        lines.append(summary(of: idea))
        if !idea.clarifications.isEmpty {
            lines.append("")
            lines.append("The user clarified:")
            for clarification in idea.clarifications {
                lines.append("Q: \(clarification.question)")
                lines.append("A: \(clarification.answer)")
            }
            lines.append("Use these answers as facts when planning.")
        }
        lines.append("")
        lines.append(shape(for: complexity))
        lines.append(granularity(for: idea.profile.structureAppetite))
        lines.append("Always include a materials-and-tools list of everything to buy or gather.")
        if idea.domainTag == "diy" {
            lines.append("This is a physical DIY job: give measurements and quantities, name specific materials and tools, and flag safety precautions (protective gear, ventilation, power-tool and electrical or water hazards).")
        }
        lines.append("Frame the first step as an implementation intention: say WHEN and WHERE to do it and the first concrete physical action, so it can be started without deciding anything.")
        lines.append("Effort estimates in minutes: be generous and pad them, because makers underestimate. Anchor each estimate to how long a similar task realistically took in the past, not to how detailed the step looks; more detail does not make the work faster.")
        return lines.joined(separator: "\n")
    }

    // MARK: - Fragments

    private static func voice(for tone: Tone) -> String {
        switch tone {
        case .cheerleader:
            "Voice: an upbeat cheerleader. Warm and high-energy, celebrate every bit of momentum and make getting started feel exciting."
        case .coach:
            "Voice: an encouraging coach. Supportive but focused, nudge steady progress with practical, confidence-building guidance."
        case .drillSergeant:
            "Voice: a no-excuses drill sergeant. Blunt, direct, terse commands. No coddling and no filler, just orders to execute."
        case .justTheFacts:
            "Voice: just the facts. Neutral and utilitarian, no pep and no adjectives, plain step-by-step instructions only."
        }
    }

    private static func shape(for complexity: Complexity) -> String {
        switch complexity {
        case .simple:
            "Shape: a SINGLE flat checklist of 5 to 15 concrete steps. Do not use milestones."
        case .complex:
            "Shape: 2 to 5 milestones, each with its own ordered sub-steps grouping related work."
        }
    }

    private static func granularity(for appetite: StructureAppetite) -> String {
        switch appetite {
        case .light:
            "Granularity: keep it lean, fewer and bigger steps covering only the essential actions."
        case .balanced:
            "Granularity: one clear step per meaningful action."
        case .detailed:
            "Granularity: fine-grained, break the work into small unambiguous steps."
        }
    }

    /// The idea summary shares the ~4k-token window with the instructions, the
    /// task rules, and the generated plan itself. Long captures (a rambling
    /// voice transcript especially) must be cut or the request overflows the
    /// window and generation fails outright. ~4 chars/token ⇒ this budget keeps
    /// the summary near 1k tokens, leaving room for rules and the response.
    static let summaryCharacterBudget = 4000

    private static func summary(of idea: IdeaContext) -> String {
        var parts: [String] = [idea.text]
        if let transcript = idea.transcript { parts.append("Voice note: \(transcript)") }
        if let caption = idea.photoCaption { parts.append("Photo: \(caption)") }
        let joined = parts
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .joined(separator: "\n")
        return truncated(joined, to: summaryCharacterBudget)
    }

    /// Head-truncate at a word boundary — captures front-load the actual idea.
    static func truncated(_ text: String, to budget: Int) -> String {
        guard text.count > budget else { return text }
        let slice = text.prefix(budget)
        if let lastBreak = slice.lastIndex(where: \.isWhitespace),
           slice.distance(from: slice.startIndex, to: lastBreak) > budget / 2 {
            return String(slice[..<lastBreak]) + "…"
        }
        return String(slice) + "…"
    }
}
