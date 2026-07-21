import Foundation

/// One phase of the staged pipeline's outline, as plain values so `PromptBuilder`
/// (which stays FoundationModels-free) can fold the whole arc into each phase
/// prompt. `FoundationModelsPlanGenerator` maps its `@Generable` outline into
/// these before building phase prompts and assembling the draft.
public struct PlanPhaseOutline: Sendable, Equatable {
    public var title: String
    public var goal: String
    public init(title: String, goal: String) {
        self.title = title
        self.goal = goal
    }
}

/// The prompt register a backend gets (frozen design, 2026-07-19). The small
/// on-device model and the frontier cloud models must be prompted differently —
/// the SHARED assumption-free rubric is byte-identical across tiers, but a
/// `.compact` prompt stays short and rigid (small models obey fewer, simpler
/// rules) while a `.frontier` prompt adds permission and guidance for richer
/// value WITHIN the rubric. Derived from `ModelBackendID` so a new backend can
/// never forget to pick a register.
public enum PromptTier: Sendable, Equatable {
    /// The on-device Apple Intelligence model.
    case compact
    /// Capable cloud/PCC models (Claude, OpenAI, Gemini, Grok, Private Cloud
    /// Compute).
    case frontier

    public init(backendID: ModelBackendID) {
        switch backendID {
        case .onDevice:
            self = .compact
        case .privateCloudCompute, .claude, .openAI, .gemini, .grok:
            self = .frontier
        }
    }
}

// Pure prompt construction for both the on-device planner and the cloud
// backends. Kept compact for the small model: its context window is ~4k tokens
// (design §5.2), so tone lives in the session instructions and the task rules
// live in the prompt, with no redundant restatement. Requirements baked into
// the text (charter §4, §5): adaptive shape, DIY tuning, implementation-intention
// framing, and the planning-fallacy padding guardrail.
//
// Assumption-free rubric (founder round, 2026-07-19): the AI offers a rough
// template the user modifies — as few assumptions as possible. The SHARED hard
// core below (the anti-invention rule, and on sparse context the decision-first
// scaffold, generic materials, and no-effort rules) is emitted BYTE-IDENTICALLY
// for every tier so backend choice can never soften it. `.frontier` only adds
// extra guidance on top; it never relaxes a rule.
public enum PromptBuilder {
    /// System-level voice/instructions for a `LanguageModelSession` (or a cloud
    /// system message). Tone is conditioned so a single warmed model serves every
    /// request; `.frontier` adds a short permission line so the more capable
    /// models spend their headroom on genuinely useful specificity — always
    /// within the assumption-free rubric carried by the task prompt.
    public static func instructions(for profile: ToneProfile, tier: PromptTier = .compact) -> String {
        var text = """
        You are idea-space's planning assistant for a hands-on DIY and home-improvement maker.
        \(voice(for: profile.tone))
        Produce plans the user will actually execute: concrete, specific to THIS idea, never generic filler. Prefer plain, doable actions over exhaustive theory.
        """
        if tier == .frontier {
            text += "\n" + frontierInstructionLine
        }
        return text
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
    public static func assessmentPrompt(for idea: IdeaContext, tier: PromptTier = .compact) -> String {
        var lines: [String] = [
            "Judge ONLY whether the project description below contains enough concrete facts to write a well-thought-out, executable plan. Do not write the plan.",
            "Rubric:",
            "- A bare or short title with no body, measurements, or materials (for example \"Paint the door\" or \"fix the shelf\") is ALWAYS insufficient — a plan would have to guess at its size, the surface, and the materials. Mark it insufficient and ask questions.",
            "- Otherwise, if it carries real detail — dimensions, quantities, materials, the current state of the thing, a budget, or a deadline — mark it sufficient. When in doubt, mark it sufficient; the user can always just draft.",
            "- When insufficient, ask 1 to 3 short questions, each requesting ONE specific missing fact (a dimension, budget, deadline, quantity, surface or material, or the current state of the thing) and answerable in a few words. Never ask a generic question like \"tell me more\".",
            "- " + questionPlaceholderRubricLine,
        ]
        if tier == .frontier {
            lines.append("- " + frontierQuestionGuidanceLine)
        }
        lines.append("Project:")
        lines.append(summary(of: idea, budget: summaryBudget(for: tier)))
        return lines.joined(separator: "\n")
    }

    /// Forced-question prompt: used ONLY after `PlanContextGate` has already
    /// ruled the idea too sparse to plan. The model does not re-judge
    /// sufficiency here — it only produces the most useful concrete questions.
    public static func clarificationPrompt(for idea: IdeaContext, tier: PromptTier = .compact) -> String {
        var lines: [String] = [
            "This project description is too sparse to plan from — it is little more than a title.",
            "Ask 1 to 3 short questions whose answers would most improve the plan. Each must request one specific missing fact: the rough size or scope, the surface or materials involved, or a constraint like budget or deadline. Each must be answerable in a few words. Never ask a generic question like \"tell me more\".",
            "- " + questionPlaceholderRubricLine,
        ]
        if tier == .frontier {
            lines.append("- " + frontierQuestionGuidanceLine)
        }
        lines.append("Project:")
        lines.append(summary(of: idea, budget: summaryBudget(for: tier)))
        return lines.joined(separator: "\n")
    }

    /// The plan-generation prompt, shaped to the already-estimated complexity and
    /// the backend's prompt tier. Sparse context (gate fired, nothing answered)
    /// swaps the specificity-seeking rules for a decision-first scaffold; both
    /// paths carry the byte-identical anti-invention rule. All backends route
    /// through here, so the rubric is inherited with zero call-site logic.
    public static func planPrompt(for idea: IdeaContext, complexity: Complexity, tier: PromptTier = .compact) -> String {
        var lines: [String] = []
        lines.append("Create an actionable plan for this project:")
        lines.append(summary(of: idea, budget: summaryBudget(for: tier)))
        appendClarifications(idea, into: &lines)
        lines.append("")
        lines.append(shape(for: complexity))
        lines.append(granularity(for: idea.profile.structureAppetite))

        let sparse = PlanContextGate.isSparse(idea)
        appendPlanRubric(into: &lines, idea: idea, sparse: sparse)   // SHARED hard core
        if tier == .frontier {
            appendFrontierPlanGuidance(into: &lines, sparse: sparse)
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - Staged (complex) pipeline prompts

    /// Stage 1 of the staged pipeline (design: a complex plan is split across
    /// four fresh sessions). This call names the project's arc and NOTHING more,
    /// so the whole 4k window is spent mapping shape. Same voice/summary
    /// machinery as `planPrompt`; only the task differs — no steps here.
    public static func outlinePrompt(for idea: IdeaContext, tier: PromptTier = .compact) -> String {
        var lines: [String] = []
        lines.append("Map the overall shape of this project. Name its three phases — the beginning, the middle, and the end — and nothing else. Do NOT write any steps yet.")
        lines.append("")
        lines.append("Project:")
        lines.append(summary(of: idea, budget: summaryBudget(for: tier)))
        appendClarifications(idea, into: &lines)
        lines.append("")
        lines.append("Give a short project title, then the three phases in order. Each phase gets a title of at most six words and a one-sentence goal. Keep this a HIGH-LEVEL outline of the arc from start to finish — the big moves a person would make, never a task list or fine detail.")
        // NOTE: the staged pipeline runs against the on-device model's tight
        // ~4096-token window, and a complex idea's phase calls already sit near
        // that edge. The full anti-invention line is therefore NOT appended here
        // (it stays in the single-call `planPrompt` used by cloud backends and the
        // simple on-device path): a sparse staged idea already forbids invention
        // through its explicit decision-first rules below, and a rich staged idea
        // legitimately carries the specifics the user supplied. A terse reminder
        // keeps the guardrail without the token cost.
        lines.append("Stay grounded in the idea above; do not invent details it does not give.")
        return lines.joined(separator: "\n")
    }

    /// Stages 2–4 of the staged pipeline: draft one phase's steps. A fresh
    /// session sees the FULL three-phase outline (so its steps fit the arc) but
    /// only a tighter idea summary, since the outline already spends window.
    /// `phaseIndex` is 0 = beginning, 1 = middle, 2 = end.
    public static func phasePrompt(for idea: IdeaContext, outline: [PlanPhaseOutline], phaseIndex: Int, tier: PromptTier = .compact) -> String {
        var lines: [String] = []
        lines.append("You are planning one phase of this project. Here is its full arc, with the phase to plan marked by an arrow:")
        for (index, phase) in outline.enumerated() {
            let marker = index == phaseIndex ? "→" : "·"
            lines.append("\(marker) \(phaseLabel(index)) — \(phase.title): \(phase.goal)")
        }
        lines.append("")
        lines.append("Project:")
        lines.append(summary(of: idea, budget: stagedSummaryCharacterBudget))
        appendClarifications(idea, into: &lines)
        lines.append("")
        lines.append("Write 2 to 6 HIGH-LEVEL steps that carry out the \(phasePosition(phaseIndex)) phase. Each step is one imperative action the user can start; add a one-sentence detail only when it genuinely helps. This is an outline, not minutiae — never split the work into tiny sub-tasks.")

        let sparse = PlanContextGate.isSparse(idea)
        if sparse {
            // A sparse idea forces a decision-first scaffold even in the staged
            // path: the phase steps must teach the user what to decide, never
            // guess specifics or effort.
            if phaseIndex == 0 {
                lines.append("Because this project is only a title, begin with explicit DECISIONS: make the first one or two steps start with the word \"Choose\" or \"Decide\" and name the decision, never picking the answer or assuming a specific product, material, size, or method.")
            }
            lines.append("Keep every step generic enough to stay correct whatever the user decides; name no specific parts, brands, methods, sizes, quantities, or prices, and put no effort estimate on any step.")
        } else {
            if phaseIndex == 0 {
                lines.append("Frame the first step as an implementation intention: say WHEN and WHERE to do it and the first concrete physical action, so it can be started without deciding anything.")
            }
            if idea.domainTag == "diy" {
                lines.append("This is a physical DIY job: name specific materials and tools, give measurements and quantities, and flag safety precautions (protective gear, ventilation, power-tool, electrical, or water hazards) where they apply.")
            }
            lines.append("Effort estimates in minutes: be generous and pad them; anchor each to how long a similar task realistically took, not to how detailed the step looks.")
        }
        // The full anti-invention line is intentionally omitted on the token-tight
        // staged phase call (see `outlinePrompt`): sparse staged forbids invention
        // through its rules above, rich staged carries the user's own specifics,
        // and a complex idea's phase call already sits near the 4096-token window.
        if tier == .frontier {
            appendFrontierPlanGuidance(into: &lines, sparse: sparse)
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - Shared rubric (byte-identical across tiers)

    /// The SHARED hard core of the plan prompt. Emitted identically for every
    /// tier: sparse context gets the decision-first scaffold, non-sparse keeps
    /// the specificity-seeking rules, and BOTH carry the anti-invention rule.
    private static func appendPlanRubric(into lines: inout [String], idea: IdeaContext, sparse: Bool) {
        if sparse {
            lines.append(contentsOf: sparseScaffoldLines)
        } else {
            lines.append("Always include a materials-and-tools list of everything to buy or gather.")
            if idea.domainTag == "diy" {
                lines.append("This is a physical DIY job: give measurements and quantities, name specific materials and tools, and flag safety precautions (protective gear, ventilation, power-tool and electrical or water hazards).")
            }
            lines.append("Frame the first step as an implementation intention: say WHEN and WHERE to do it and the first concrete physical action, so it can be started without deciding anything.")
            lines.append("Effort estimates in minutes: be generous and pad them, because makers underestimate. Anchor each estimate to how long a similar task realistically took in the past, not to how detailed the step looks; more detail does not make the work faster.")
        }
        lines.append(universalAntiInventionLine)
    }

    /// The decision-first scaffold a sparse idea gets in place of the
    /// specificity-seeking rules. Phrased with abstract (not concrete-named)
    /// negatives so the small model cannot echo a blocklisted part into its output.
    private static let sparseScaffoldLines: [String] = [
        "This idea is only a title, so you have almost nothing concrete to plan from — do NOT fill the gaps with guesses. Write a rough, decision-first template the user will adapt:",
        "- The VERY FIRST step MUST be an explicit decision: it has to start with the word \"Choose\" or \"Decide\" and name a decision that fits THIS project (for example \"Choose the overall approach — repair, replace, or build new\"). Make the next step another such decision. This holds even when you think you know the usual method — offer the decision, never assume the answer.",
        "- Never pick the answer for the user or name a specific product, material, size, or method as if it were decided.",
        "- Every later step must be a generic action that stays correct no matter what the user decides.",
        "- Write NO digits anywhere in the plan — not in a step, a detail, or the materials. Where an amount would matter, say it in words (\"a few\", \"the recommended amount\") or make it a decision; never write a number, measurement, quantity, or price.",
        "- Materials: name only the broad CATEGORY for each thing to get — write \"mounting hardware\" or \"fasteners\", never \"screws\", \"nails\", \"brackets\", or \"anchors\"; write \"the main material\", never a specific part, size, grade, or brand. Never copy the specific options you list inside a decision step into the materials — if a step says to choose between screws, nails, or brackets, the materials say only \"fasteners\".",
        "- Do not put an effort estimate in minutes on any step.",
    ]

    /// The universal anti-invention rule (founder rubric §6): it holds for ANY
    /// plan and is byte-identical across tiers. Rich context earns more
    /// specificity only because the user supplied it.
    static let universalAntiInventionLine =
        "Ground every step in what the user actually told you. Never invent a product attribute, a specific part, a brand, a method, a measurement, a quantity, or a price the user did not give; when a detail is unknown, keep the step generic or make choosing it its own step rather than guessing a specific value."

    /// The shared question rule (founder rubric §5): placeholders must not carry
    /// invented numbers. Digit-free by design so it cannot prime the small model
    /// to echo a made-up measurement.
    static let questionPlaceholderRubricLine =
        "For any example answer you show as a placeholder, use only the FORMAT of an answer in generic words (for example \"a whole room\" or \"bare wood\"); never invent a specific measurement, count, or price."

    // MARK: - Frontier-only additions

    /// Permission line added to `.frontier` system instructions.
    private static let frontierInstructionLine =
        "You are a highly capable model: use that headroom to make plans more genuinely useful — clearer sequencing, generic pitfall awareness, sharper decisions — but stay strictly within the task's rules and never invent specifics the user did not give."

    /// Frontier-only clarifying-question guidance.
    private static let frontierQuestionGuidanceLine =
        "Target the one or two decisions the plan most hinges on, and phrase each so a short answer would visibly change the plan."

    /// Frontier-only plan guidance, added AFTER the shared hard core so it can
    /// only enrich, never relax, the rubric.
    private static func appendFrontierPlanGuidance(into lines: inout [String], sparse: Bool) {
        lines.append("You are a highly capable model — spend that headroom WITHIN the rules above, never to invent specifics:")
        if sparse {
            lines.append("- On each decision step, add one generic line on what that choice affects, without naming any specific option as the answer.")
            lines.append("- Order the generic action steps so they hold in dependency order whatever the user decides.")
        } else {
            lines.append("- Add a brief one-line rationale to the steps that carry a real choice, saying generically what the choice affects.")
            lines.append("- Order steps in dependency order so each relies only on earlier ones, and note where a step unblocks another.")
            lines.append("- Flag generic pitfalls to watch for (for example choosing fasteners appropriate to the wall surface), but never prescribe a specific named part or size.")
        }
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

    /// Weaves answered clarifying questions into a prompt as Q/A fact pairs.
    /// Shared by every generation prompt so the wording stays identical whether
    /// the single-call or the staged path builds the request.
    private static func appendClarifications(_ idea: IdeaContext, into lines: inout [String]) {
        guard !idea.clarifications.isEmpty else { return }
        lines.append("")
        lines.append("The user clarified:")
        for clarification in idea.clarifications {
            lines.append("Q: \(clarification.question)")
            lines.append("A: \(clarification.answer)")
        }
        lines.append("Use these answers as facts when planning.")
    }

    /// Human labels for the three staged phases, used in the arc list a phase
    /// call sees.
    private static let phaseLabels = ["Beginning", "Middle", "End"]

    private static func phaseLabel(_ index: Int) -> String {
        phaseLabels.indices.contains(index) ? phaseLabels[index] : "Phase \(index + 1)"
    }

    private static func phasePosition(_ index: Int) -> String {
        switch index {
        case 0: "beginning"
        case 1: "middle"
        default: "final"
        }
    }

    /// The idea summary shares the window with the instructions, the task rules,
    /// and the generated plan itself. Long captures (a rambling voice transcript
    /// especially) must be cut or the request overflows the window and generation
    /// fails outright. Budget is PER TIER (frozen design, 2026-07-19):
    /// - `.compact` keeps the original 4000-char budget (~1k tokens), sized for
    ///   the on-device model's ~4k-token window with room for rules and response.
    /// - `.frontier` gets 12000 chars: the cloud models have far larger windows,
    ///   so they can use fuller transcript/photo context.
    /// Staged per-phase calls keep their own tighter budget below.
    static let summaryCharacterBudget = 4000
    static let frontierSummaryCharacterBudget = 12000

    static func summaryBudget(for tier: PromptTier) -> Int {
        switch tier {
        case .compact: summaryCharacterBudget
        case .frontier: frontierSummaryCharacterBudget
        }
    }

    /// Per-phase calls in the staged pipeline (design: staged pipeline) also
    /// carry the full three-phase outline, so their idea summary gets a tighter
    /// budget than the single-call path — leaving the fresh window room for the
    /// outline and the response. The staged pipeline is on-device only, so this
    /// stays a compact-sized budget.
    static let stagedSummaryCharacterBudget = 2000

    private static func summary(of idea: IdeaContext, budget: Int = summaryCharacterBudget) -> String {
        var parts: [String] = [idea.text]
        if let transcript = idea.transcript { parts.append("Voice note: \(transcript)") }
        if let caption = idea.photoCaption { parts.append("Photo: \(caption)") }
        let joined = parts
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .joined(separator: "\n")
        return truncated(joined, to: budget)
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
