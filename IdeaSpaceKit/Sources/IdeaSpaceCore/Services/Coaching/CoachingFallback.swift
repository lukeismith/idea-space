import Foundation

/// The deterministic framing library — the coach's permanent floor. It renders
/// whenever the on-device model is unavailable, AI assist is off, or a model
/// output fails validation, so a next action is ALWAYS reframed as a
/// when/where/first-move prompt and the feature never shows raw model garbage.
///
/// Pure and model-free (like `TemplatePlanGenerator` is to plan generation):
/// four natural variants per tone, the variant chosen deterministically from the
/// node id so different rows read differently while a single row is stable
/// across renders and launches. Voiced per tone to match the user's chosen
/// coaching persona.
enum CoachingFallback {

    static func line(for request: CoachingRequest) -> CoachingLine {
        let step = condensedStep(request.stepTitle)
        let variants = templates(for: request.tone.tone)
        let index = variantIndex(for: request.nodeID, count: variants.count)
        let text = variants[index].replacingOccurrences(of: "{step}", with: step)
        return CoachingLine(text: text, isModelGenerated: false)
    }

    /// The bare step title is already shown above the framing in the hero, and a
    /// very long title would bloat the line, so trim it to a short lead-in at a
    /// word boundary before interpolating.
    private static let stepLeadInLimit = 60

    private static func condensedStep(_ title: String) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > stepLeadInLimit else { return trimmed }
        let head = trimmed.prefix(stepLeadInLimit)
        if let lastSpace = head.lastIndex(where: { $0.isWhitespace }) {
            let clipped = head[..<lastSpace].trimmingCharacters(in: .whitespacesAndNewlines)
            if !clipped.isEmpty { return clipped + "…" }
        }
        return head.trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }

    /// Deterministic, stable variant pick from the node id. FNV-1a over the
    /// UUID string (not `hashValue`, which is per-process seeded) keeps a given
    /// row on the same variant every launch.
    private static func variantIndex(for nodeID: UUID, count: Int) -> Int {
        guard count > 0 else { return 0 }
        let digest = FNV1a.hex(of: nodeID.uuidString)
        // Fold the hex digest into a small non-negative integer.
        let bucket = digest.utf8.reduce(0) { ($0 &* 31 &+ Int($1)) & 0x0FFF_FFFF }
        return bucket % count
    }

    private static func templates(for tone: Tone) -> [String] {
        switch tone {
        case .justTheFacts:
            return [
                "First move: {step}. Decide when today and where it happens.",
                "{step}. Pick a time today and the spot for it, then start.",
                "Start here: {step}. Name the moment and the place, then begin.",
                "Next: {step}. Set when and where, and take the first small step.",
            ]
        case .coach:
            return [
                "Line up {step} — choose when today and where you'll do it, then take the first step.",
                "Ready when you are: {step}. Pick your moment and your spot, and ease into the first move.",
                "Let's set up {step}. Decide the time and place, then start with one small action.",
                "Give {step} a home today — a when and a where — and begin with the first step.",
            ]
        case .cheerleader:
            return [
                "You've got this: {step}! Pick when and where today, then dive into the first step.",
                "Let's make {step} happen — lock in a time and place, then jump in!",
                "Time to shine on {step}! Choose your moment and spot, and go for the first move.",
                "Fun one next: {step}. Set a when and a where, and kick it off!",
            ]
        case .drillSergeant:
            return [
                "{step}. Name the time. Name the place. Move on the first step now.",
                "Next order: {step}. Pick when and where, then execute the first move.",
                "{step}. Set your time and your spot. No stalling — start the first step.",
                "Lock it in: {step}. When, where, go. First move now.",
            ]
        }
    }
}
