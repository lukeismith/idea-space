import Foundation

#if canImport(FoundationModels)
import FoundationModels
#endif

/// Turns a project's bare next action into one concrete when/where/first-move
/// sentence — the paid "Today-view intelligence" line (charter §4, research §H2:
/// implementation intentions lift follow-through, d ≈ 0.65). Voiced per the
/// user's chosen tone.
///
/// The on-device model is small, so this constrains it hard, exactly as plan
/// generation does: a FRESH session per call, a role-pinned instruction that
/// forbids inventing anything, a prompt carrying only the tiny input fields,
/// greedy sampling with a small token cap, a tight `@Generable` output, and
/// ruthless post-validation with one retry. A deterministic template
/// (`CoachingFallback`) always backs it, so the line is never model garbage.
///
/// MONEY-PATH INVARIANT: coaching is NOT a plan draft. This type must never
/// import or reference `EntitlementService`/`UsageLedger`, and must never route
/// through `EntitlementService.planConsumesAICap`. It takes no `ModelContext`,
/// so it structurally cannot mutate the ledger. Only accepting a generated plan
/// draft may consume the Basic AI cap.
public struct NextActionCoach: Sendable {

    /// App-wide instance sharing one on-disk cache. The UI reads this; tests
    /// construct their own with an injected cache.
    public static let shared = NextActionCoach()

    private let cache: CoachingCache

    public init(cache: CoachingCache = CoachingCache()) {
        self.cache = cache
    }

    /// The single entry point. ALWAYS returns a line: a cached or freshly
    /// generated model line when generation is enabled, available, and passes
    /// validation; otherwise the deterministic fallback.
    ///
    /// `generativeEnabled` is the caller's money-path decision — pass
    /// `entitlement.isPaidOrTrial && AIAssistPreference.isEnabled`. This method
    /// additionally requires the model to be available before it will generate.
    /// Even the deterministic framing is a Pro/trial surface, so Basic callers
    /// simply must not present the returned line (gated in the view).
    ///
    /// Runs off the main actor (nonisolated `async`): model work and cache I/O
    /// must never block Today's first render.
    public func coachingLine(
        for request: CoachingRequest,
        generativeEnabled: Bool
    ) async -> CoachingLine {
        guard generativeEnabled, Self.isModelAvailable else {
            return CoachingFallback.line(for: request)
        }

        let key = CoachingCache.Key(nodeID: request.nodeID, contentHash: request.contentHash)
        if let cached = await cache.value(for: key) {
            return CoachingLine(text: cached, isModelGenerated: true)
        }
        if let generated = await Self.generate(request) {
            await cache.store(generated, for: key)
            return CoachingLine(text: generated, isModelGenerated: true)
        }
        return CoachingFallback.line(for: request)
    }

    // MARK: - Post-processing (pure, tested)

    /// A single framing sentence is never longer than this; longer model output
    /// is truncated at a word boundary (the `ImageOverviewGenerator` idiom),
    /// keeping the line readable and honest rather than a runaway ramble.
    static let lineCharacterCap = 170

    /// Cleans and validates a raw model line. Returns nil to REJECT — trim +
    /// strip wrapping quotes, then reject when the result is empty, contains a
    /// URL, or merely restates the step verbatim. Otherwise the line is capped
    /// at `lineCharacterCap` characters at a word boundary and returned. Pure,
    /// so the accept/reject matrix is unit-tested without the model.
    static func postProcess(_ raw: String, stepTitle: String) -> String? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        text = stripWrappingQuotes(text).trimmingCharacters(in: .whitespacesAndNewlines)

        guard !text.isEmpty else { return nil }
        guard !containsURL(text) else { return nil }
        guard !isVerbatimRestatement(text, of: stepTitle) else { return nil }

        if text.count > lineCharacterCap {
            text = truncateAtWordBoundary(text, limit: lineCharacterCap)
        }
        return text.isEmpty ? nil : text
    }

    private static func stripWrappingQuotes(_ text: String) -> String {
        guard text.count >= 2, let first = text.first, let last = text.last else { return text }
        let openers: Set<Character> = ["\"", "\u{201C}", "\u{2018}"]
        let closers: Set<Character> = ["\"", "\u{201D}", "\u{2019}"]
        guard openers.contains(first), closers.contains(last) else { return text }
        return String(text.dropFirst().dropLast())
    }

    /// Rejects an explicit URL/link — the model must never invent one, and a
    /// framing should be a physical action, not "go to a website".
    private static func containsURL(_ text: String) -> Bool {
        let pattern = "(https?://|www\\.)|\\b[\\w-]+\\.(com|net|org|io|co|app|dev|shop|store|gov|edu)\\b"
        return text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Rejects a line that just echoed the step title back (adds no when/where
    /// framing). Compared on a normalized form: lowercased, punctuation-trimmed
    /// ends, collapsed inner whitespace.
    private static func isVerbatimRestatement(_ text: String, of stepTitle: String) -> Bool {
        let normalizedText = normalized(text)
        let normalizedStep = normalized(stepTitle)
        guard !normalizedStep.isEmpty else { return false }
        return normalizedText == normalizedStep
    }

    private static func normalized(_ value: String) -> String {
        let collapsed = value
            .lowercased()
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return collapsed.trimmingCharacters(in: CharacterSet(charactersIn: ".!?,;:\"'“”‘’ "))
    }

    private static func truncateAtWordBoundary(_ text: String, limit: Int) -> String {
        guard text.count > limit else { return text }
        let hardCut = text.prefix(limit)
        if let lastSpace = hardCut.lastIndex(where: { $0.isWhitespace }) {
            let head = hardCut[..<lastSpace].trimmingCharacters(in: .whitespacesAndNewlines)
            if !head.isEmpty { return head + "…" }
        }
        return hardCut.trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }

    // MARK: - Prompt text (role in instructions, untrusted content in prompt)

    /// Role + guardrails only — no user content in the instructions (Apple's
    /// prompting guidance). Voiced per tone so the line matches the user's
    /// coaching persona.
    static func instructions(for tone: Tone) -> String {
        """
        You rewrite ONE next action for a personal project into a single \
        concrete sentence that says WHEN and WHERE to do it and the first \
        physical move to begin, so it can be started without deciding anything. \
        Use ONLY the step and project facts provided. Never invent tools, \
        purchases, people, websites, or URLs, and never add steps. No preamble, \
        no quotation marks — reply with just the one sentence, under 30 words.
        \(voice(for: tone))
        """
    }

    private static func voice(for tone: Tone) -> String {
        switch tone {
        case .cheerleader:
            "Voice: an upbeat cheerleader — warm and high-energy, make starting feel exciting."
        case .coach:
            "Voice: an encouraging coach — supportive but focused, nudge one confident first step."
        case .drillSergeant:
            "Voice: a no-excuses drill sergeant — blunt, terse, an order to execute now."
        case .justTheFacts:
            "Voice: just the facts — neutral and plain, no pep and no adjectives."
        }
    }

    /// The untrusted step/project fields are confined to the prompt.
    static func prompt(for request: CoachingRequest) -> String {
        var lines = ["Next action: \(request.stepTitle)"]
        if let detail = request.stepDetail, !detail.isEmpty {
            lines.append("Detail: \(detail)")
        }
        lines.append("Project: \(request.projectTitle)")
        if let milestone = request.milestoneTitle, !milestone.isEmpty {
            lines.append("Part of: \(milestone)")
        }
        lines.append("")
        lines.append(
            "Rewrite the next action as one concrete sentence: when and where to "
            + "do it, and the first physical move to start. Use only the facts above."
        )
        return lines.joined(separator: "\n")
    }

    // MARK: - Generation

    #if canImport(FoundationModels)
    static var isModelAvailable: Bool {
        SystemLanguageModel.default.availability == .available
    }

    /// Generates a validated line, or nil to fall back. A fresh single-turn
    /// session per attempt (no cross-row context leakage), greedy sampling +
    /// small token cap for a stable, tight sentence. One retry on a thrown error
    /// OR a validation rejection; cancellation stops immediately.
    static func generate(_ request: CoachingRequest) async -> String? {
        let instructions = instructions(for: request.tone.tone)
        let prompt = prompt(for: request)
        let options = GenerationOptions(sampling: .greedy, maximumResponseTokens: 80)

        for _ in 0..<2 {
            if Task.isCancelled { return nil }
            let session = LanguageModelSession(instructions: instructions)
            do {
                let response = try await session.respond(
                    to: prompt,
                    generating: FMCoachingLine.self,
                    options: options
                )
                if let cleaned = postProcess(response.content.line, stepTitle: request.stepTitle) {
                    return cleaned
                }
                // Validation rejected — retry once, then fall back.
            } catch is CancellationError {
                return nil
            } catch {
                // Model error — retry once, then fall back.
            }
        }
        return nil
    }
    #else
    static var isModelAvailable: Bool { false }
    static func generate(_ request: CoachingRequest) async -> String? { nil }
    #endif
}

#if canImport(FoundationModels)
/// Guided-generation target: a single constrained field, so there is no raw
/// string parsing and the model is steered toward the one-sentence shape.
@Generable
struct FMCoachingLine {
    @Guide(description: "One concrete sentence, under 30 words, saying when and where to do the given next action and the first physical move to start. No quotation marks, labels, or preamble.")
    var line: String
}
#endif
