import Foundation

#if canImport(FoundationModels)
import FoundationModels
#endif

/// Stage 7 of the image-enrichment pipeline (formatVersion 2): hands the
/// Vision-derived observations to the on-device language model and asks for a
/// single plain-prose overview sentence, stored in `generatedOverview`.
///
/// The on-device model is TEXT-ONLY — it never sees the pixels. Its entire
/// input is the deterministic observation digest below, so it can only restate
/// what the Vision stages already found (no hallucinated scenes). The digest is
/// untrusted content (OCR text, taxonomy labels the user's photos produced), so
/// it goes in the Prompt, never in the Instructions.
///
/// Same funnel philosophy as the rest of enrichment: every failure — model
/// unavailable, empty digest, generation error, empty output — degrades
/// silently to nil, leaving `composeSummary`'s deterministic summary as the
/// only description. Nothing here blocks or fails enrichment.
///
/// MONEY-PATH INVARIANT: image overviews are free. This file must never import
/// or reference EntitlementService/UsageLedger — only accepting a plan draft
/// may consume the Basic AI cap (EntitlementService.planConsumesAICap).
enum ImageOverviewGenerator {

    /// Keep the observation digest well under the 4096-token session context
    /// (Apple's "managing-the-context-window" guidance): short prompts save
    /// tokens and produce better single-sentence results.
    static let maximumDigestLabels = 6
    /// OCR can be arbitrarily long (a whole document page); hard-cap the
    /// excerpt so one screenshot can't blow the prompt budget.
    static let ocrExcerptCharacterLimit = 200
    /// Final overview cap — one short sentence, truncated at a word boundary.
    static let overviewCharacterCap = 140

    // MARK: - Observation digest (pure, testable)

    /// Assembles the compact, deterministic observation list handed to the
    /// model. Confidence scores are stripped (display names only) — the model
    /// gets a plain list, not probabilities to reason about.
    ///
    /// Returns nil when there is nothing meaningful to describe (no labels, no
    /// animals, no people, no text, no barcodes). The `isUtilityImage` kind
    /// alone is context, not substance — the model must not be asked to
    /// describe a void.
    static func observationDigest(from metadata: ImageEnrichmentMetadata) -> String? {
        // Flatten OCR to single-spaced text once; used for both the substance
        // check and the excerpt so an all-whitespace value counts as "no text".
        let flattenedText = metadata.recognizedText
            .map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
            .flatMap { $0.isEmpty ? nil : $0 }

        let hasPeople = (metadata.faceCount ?? 0) > 0 || (metadata.humanCount ?? 0) > 0
        let hasSubstance = !metadata.labels.isEmpty
            || !metadata.animalLabels.isEmpty
            || hasPeople
            || flattenedText != nil
            || !metadata.barcodes.isEmpty
        guard hasSubstance else { return nil }

        var lines: [String] = []

        if let isUtility = metadata.isUtilityImage {
            lines.append("Kind: " + (isUtility ? "screenshot or document" : "photo"))
        }
        if !metadata.labels.isEmpty {
            let names = metadata.labels.prefix(maximumDigestLabels).map(\.displayName)
            lines.append("Scene: " + names.joined(separator: ", "))
        }
        if !metadata.animalLabels.isEmpty {
            let names = metadata.animalLabels.prefix(maximumDigestLabels).map(\.displayName)
            lines.append("Animals: " + names.joined(separator: ", "))
        }
        if let faces = metadata.faceCount, faces > 0 {
            lines.append(faces == 1 ? "People: 1 face" : "People: \(faces) faces")
        } else if let humans = metadata.humanCount, humans > 0 {
            lines.append(humans == 1 ? "People: 1 person" : "People: \(humans) people")
        }
        if !metadata.barcodes.isEmpty {
            lines.append(metadata.barcodes.count == 1
                ? "Barcode: 1"
                : "Barcodes: \(metadata.barcodes.count)")
        }
        if let text = flattenedText {
            let excerpt = text.count > ocrExcerptCharacterLimit
                ? String(text.prefix(ocrExcerptCharacterLimit)) + "…"
                : text
            lines.append("Text: " + excerpt)
        }

        return lines.joined(separator: "\n")
    }

    // MARK: - Output post-processing (pure, testable)

    /// Cleans a raw model response: trims whitespace, strips a single pair of
    /// wrapping quotes, and enforces the hard character cap at a word boundary.
    /// Empty/whitespace-only input (or output) yields nil.
    static func postProcess(_ raw: String) -> String? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        text = stripWrappingQuotes(text).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if text.count > overviewCharacterCap {
            text = truncateAtWordBoundary(text, limit: overviewCharacterCap)
        }
        return text.isEmpty ? nil : text
    }

    /// Drops one matched pair of wrapping quotes (straight or curly). A model
    /// occasionally returns `"a dog in a park"` despite the guardrails.
    private static func stripWrappingQuotes(_ text: String) -> String {
        guard text.count >= 2, let first = text.first, let last = text.last else { return text }
        let openers: Set<Character> = ["\"", "\u{201C}", "\u{2018}"]
        let closers: Set<Character> = ["\"", "\u{201D}", "\u{2019}"]
        guard openers.contains(first), closers.contains(last) else { return text }
        return String(text.dropFirst().dropLast())
    }

    /// Truncates to at most `limit` characters, backing up to the last
    /// whitespace so no word is cut in half, then appends an ellipsis.
    private static func truncateAtWordBoundary(_ text: String, limit: Int) -> String {
        guard text.count > limit else { return text }
        let hardCut = text.prefix(limit)
        if let lastSpace = hardCut.lastIndex(where: { $0.isWhitespace }) {
            let head = hardCut[..<lastSpace].trimmingCharacters(in: .whitespacesAndNewlines)
            if !head.isEmpty { return head + "…" }
        }
        return hardCut.trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }

    // MARK: - Prompt text

    /// Role + guardrails only — no untrusted content (Apple's
    /// "prompting-an-on-device-foundation-model" guidance keeps user data out
    /// of Instructions).
    static let instructions = """
        You are an expert photo cataloguer for a personal idea-capture app. \
        Given a list of observations that automated on-device vision produced \
        for one image, write a single plain sentence overview of that image. \
        Use only the observations provided; never guess, invent, or add \
        details that are not listed. No preamble, no labels, no quotation \
        marks — reply with just the one sentence, under 20 words.
        """

    /// The untrusted observation digest is confined to the Prompt.
    static func prompt(for digest: String) -> String {
        """
        Observations for one image:
        \(digest)

        Write the one-sentence overview.
        """
    }

    // MARK: - Generation

    /// Produces the overview from the observations, or nil if the model is
    /// unavailable / the digest is empty / anything goes wrong. Runs off the
    /// main actor (nonisolated static): model work must never block the UI.
    static func generateOverview(from metadata: ImageEnrichmentMetadata) async -> String? {
        guard let digest = observationDigest(from: metadata) else { return nil }

        #if canImport(FoundationModels)
        guard SystemLanguageModel.default.availability == .available else { return nil }

        // Fresh single-turn session per image (no cross-image context leakage).
        let session = LanguageModelSession(instructions: instructions)
        // Deterministic-leaning: greedy sampling gives the same digest the same
        // overview across runs. Cap the response so a runaway generation can't
        // eat the budget.
        let options = GenerationOptions(sampling: .greedy, maximumResponseTokens: 64)
        do {
            let response = try await session.respond(
                to: prompt(for: digest),
                generating: FMImageOverview.self,
                options: options
            )
            return postProcess(response.content.overview)
        } catch {
            return nil
        }
        #else
        return nil
        #endif
    }
}

#if canImport(FoundationModels)
/// Guided-generation target: a single constrained field, so there is no raw
/// string parsing and the model is steered toward the one-sentence shape.
@Generable
struct FMImageOverview {
    @Guide(description: "One plain sentence, under 20 words, describing the image using only the given observations. No quotation marks, labels, or preamble.")
    var overview: String
}
#endif
