import Foundation

/// Deterministic guard in front of the two-phase planner's phase-1 assessment
/// (founder repro, 2026-07-13): a title-only idea like "Paint the door" drew
/// NO clarifying questions on device. Root cause is the assessment prompt's
/// deliberate "when in doubt, mark sufficient" bias — the small on-device model
/// applies it to a bare title and asks nothing. This gate is a pure, model-free
/// safety net: when a context carries nothing beyond a short title, the caller
/// overrides the model's "sufficient" verdict and forces real questions.
///
/// Pure and nonisolated by construction (an enum of static funcs over a value
/// snapshot) so it unit-tests without a model, store, or main actor.
public enum PlanContextGate {

    /// A title-only capture is a short phrase; past this many words it reads as
    /// a real description carrying enough to plan from, so the gate stays quiet.
    static let bareTitleWordCeiling = 6
    /// Body text beyond the title line counts as real context only past this
    /// many characters (a stray fragment must not suppress a needed question).
    static let meaningfulBodyCharacterFloor = 12

    /// True when the context beyond a short title is effectively empty: no
    /// meaningful body, transcript, or photo caption, and no numbers hinting at
    /// dimensions/budget/quantity. Such a context cannot be planned without
    /// guessing, so the model's sufficiency verdict must not be trusted.
    ///
    /// CRITICAL: once `clarifications` is non-empty the user has already
    /// answered (or skipped via "Just draft it"), so the gate goes quiet — this
    /// is what prevents an infinite question loop and keeps "Just draft it"
    /// working.
    /// Sparse context (founder rubric, 2026-07-19): the clarification gate fired
    /// AND the user answered nothing ("Just draft it"). Such a plan must read as
    /// a rough, decision-first template — no invented specifics, no per-step
    /// effort — because there is nothing concrete to plan from. Defined here so
    /// every prompt surface (`PromptBuilder`) and the deterministic draft policy
    /// (`PlanDraftPolicy`) agree on one meaning of "sparse", and so all backends
    /// inherit it. (`requiresClarification` already implies empty clarifications;
    /// the second clause restates the frozen definition verbatim.)
    public static func isSparse(_ idea: IdeaContext) -> Bool {
        requiresClarification(idea) && idea.clarifications.isEmpty
    }

    public static func requiresClarification(_ context: IdeaContext) -> Bool {
        // The user already answered or skipped — never ask again.
        guard context.clarifications.isEmpty else { return false }

        // Spoken or photographed context is real signal beyond a title.
        if hasMeaningfulText(context.transcript) { return false }
        if hasMeaningfulText(context.photoCaption) { return false }

        let lines = context.text
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        // Nothing at all to plan from.
        guard let title = lines.first else { return true }

        // Body = everything after the first line that is not a mere echo of the
        // title (the UI joins project title + notes, so a repeated title adds
        // nothing). Real body text means the model can be trusted.
        let body = lines.dropFirst()
            .filter { !isEcho($0, of: title) }
            .joined(separator: " ")
        if body.count >= meaningfulBodyCharacterFloor { return false }

        // Only a bare title remains: too sparse to plan iff it is short and
        // carries no concrete number (a dimension, quantity, or budget).
        return isSparseTitle(title)
    }

    /// The three canned questions used when the gate fires but the model errors
    /// or returns none anyway. DIY-flavored and answerable in a few words:
    /// rough size/scope, surface/materials, and a budget/deadline constraint.
    public static let fallbackQuestions: [ClarifyingQuestion] = [
        ClarifyingQuestion(
            prompt: "Roughly how big is this job?",
            placeholder: "one door / a whole room"
        ),
        ClarifyingQuestion(
            prompt: "What surface or materials are involved?",
            placeholder: "bare wood, drywall, metal…"
        ),
        ClarifyingQuestion(
            prompt: "Any budget or deadline to work around?",
            placeholder: "a rough budget, or a target date"
        ),
    ]

    /// Resolves the forced-question set: the model's questions when it produced
    /// any, otherwise the canned fallback. Factored out so the "model returned
    /// zero → fall back" rule is unit-testable without a live model.
    static func resolvedQuestions(fromModel modelQuestions: [ClarifyingQuestion]) -> [ClarifyingQuestion] {
        modelQuestions.isEmpty ? fallbackQuestions : modelQuestions
    }

    /// Deterministic placeholder hygiene (founder rubric §5, 2026-07-19): a
    /// clarifying-question placeholder must never present an INVENTED number as if
    /// it were a fact about THIS project (the founder repro produced placeholders
    /// like "10x12 ft" and "$100"). Enforced in code, not merely prompted,
    /// because the small on-device model still slips: any placeholder carrying a
    /// digit-run that does not appear in the user's own words is dropped, and the
    /// question keeps its prompt. Pure and model-free, so every backend applies it
    /// identically. A no-op for placeholders whose numbers came from the user.
    public static func sanitizingInventedNumbers(in assessment: PlanAssessment, for idea: IdeaContext) -> PlanAssessment {
        let allowed = numberRuns(in: surfaceText(of: idea))
        let cleaned = assessment.questions.map { question -> ClarifyingQuestion in
            guard let placeholder = question.placeholder,
                  !numberRuns(in: placeholder).subtracting(allowed).isEmpty
            else { return question }
            var stripped = question
            stripped.placeholder = nil
            return stripped
        }
        return PlanAssessment(isSufficient: assessment.isSufficient, questions: cleaned)
    }

    /// Everything the user actually supplied, joined — the ONLY source of numbers
    /// a plan or question may legitimately echo.
    static func surfaceText(of idea: IdeaContext) -> String {
        var parts = [idea.text]
        if let transcript = idea.transcript { parts.append(transcript) }
        if let caption = idea.photoCaption { parts.append(caption) }
        for clarification in idea.clarifications {
            parts.append(clarification.question)
            parts.append(clarification.answer)
        }
        return parts.joined(separator: " ")
    }

    /// Maximal runs of digits in `text`, e.g. "12x14 ft, $150" → {"12","14","150"}.
    static func numberRuns(in text: String) -> Set<String> {
        var runs: Set<String> = []
        var current = ""
        for character in text {
            if character.isNumber {
                current.append(character)
            } else if !current.isEmpty {
                runs.insert(current)
                current = ""
            }
        }
        if !current.isEmpty { runs.insert(current) }
        return runs
    }

    // MARK: - Helpers

    private static func hasMeaningfulText(_ value: String?) -> Bool {
        guard let value else { return false }
        return !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private static func isSparseTitle(_ title: String) -> Bool {
        let words = title.split(whereSeparator: \.isWhitespace)
        if words.count > bareTitleWordCeiling { return false }
        // A number is a concrete fact (10x12 ft, 3 shelves, $150) — enough of a
        // hook that the gate defers to the model rather than forcing questions.
        if title.contains(where: \.isNumber) { return false }
        return true
    }

    private static func isEcho(_ line: String, of title: String) -> Bool {
        let a = normalized(line)
        let b = normalized(title)
        // An echo is the title repeated, or a fragment of it — never a LONGER
        // line that merely starts with the title, which carries new detail.
        return a == b || b.contains(a)
    }

    private static func normalized(_ text: String) -> String {
        text.lowercased()
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
            .trimmingCharacters(in: .punctuationCharacters)
    }
}
