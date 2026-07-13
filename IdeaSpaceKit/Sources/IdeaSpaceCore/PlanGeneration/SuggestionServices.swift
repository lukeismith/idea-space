import Foundation

// Triage-time title/tag suggestions (design §5.3). Always confirm/dismiss
// chips, so both services degrade gracefully: the FM one falls back to the
// heuristic on any error, and the heuristic works on every device.

/// Pure, deterministic suggestions: a title from the first sentence/line and up
/// to three tags matched against a small DIY vocabulary.
public struct HeuristicSuggestionService: SuggestionProviding {
    public init() {}

    public func suggestions(for idea: IdeaContext) async -> IdeaSuggestions {
        Self.suggest(for: idea)
    }

    static func suggest(for idea: IdeaContext) -> IdeaSuggestions {
        let sources = [idea.text, idea.transcript, idea.photoCaption].compactMap { $0 }
        let titleSource = sources.first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? ""
        let tagSource = sources.joined(separator: " ").lowercased()
        return IdeaSuggestions(title: title(from: titleSource), tags: tags(from: tagSource))
    }

    static func title(from source: String) -> String? {
        let firstLine = source
            .split(whereSeparator: \.isNewline)
            .map(String.init)
            .first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard var line = firstLine?.trimmingCharacters(in: .whitespacesAndNewlines), !line.isEmpty else {
            return nil
        }
        if let terminator = line.firstIndex(where: { ".!?".contains($0) }) {
            let sentence = line[..<terminator].trimmingCharacters(in: .whitespaces)
            if !sentence.isEmpty { line = sentence }
        }
        return capitalizingFirst(truncate(line, to: 60))
    }

    private static func truncate(_ text: String, to max: Int) -> String {
        guard text.count > max else { return text }
        let slice = text.prefix(max)
        if let lastSpace = slice.lastIndex(of: " ") {
            let word = String(slice[..<lastSpace]).trimmingCharacters(in: .whitespaces)
            if word.count >= max / 2 { return word + "…" }
        }
        return String(slice).trimmingCharacters(in: .whitespaces) + "…"
    }

    private static func capitalizingFirst(_ text: String) -> String {
        guard let first = text.first else { return text }
        return first.uppercased() + text.dropFirst()
    }

    // Curated DIY vocabulary. Order is priority: at most three distinct tags are
    // returned, first match wins.
    static let vocabulary: [(tag: String, triggers: [String])] = [
        ("paint", ["paint", "primer", "brush", "roller", "repaint"]),
        ("garden", ["garden", "raised bed", "soil", "planter", "plant", "compost", "mulch", "seed"]),
        ("woodworking", ["wood", "lumber", "plank", "saw", "sand", "shelf", "shelves", "bench", "cabinet"]),
        ("plumbing", ["plumb", "pipe", "faucet", "sink", "leak", "drain", "toilet", "valve"]),
        ("electrical", ["electric", "wiring", "wire", "outlet", "switch", "fixture", "breaker"]),
        ("fence", ["fence", "gate", "post"]),
        ("tile", ["tile", "grout", "backsplash", "caulk"]),
        ("concrete", ["concrete", "cement", "mortar", "paver"]),
        ("repair", ["fix", "repair", "replace", "broken", "patch", "leaking"]),
        ("organize", ["organize", "declutter", "storage", "closet", "garage", "shelving"]),
        ("outdoor", ["deck", "patio", "yard", "porch", "shed", "gutter"]),
        ("bathroom", ["bathroom", "shower", "vanity", "tub"]),
        ("kitchen", ["kitchen", "countertop"]),
    ]

    static func tags(from lowercasedText: String) -> [String] {
        var result: [String] = []
        for entry in vocabulary {
            guard result.count < 3 else { break }
            if entry.triggers.contains(where: { lowercasedText.contains($0) }), !result.contains(entry.tag) {
                result.append(entry.tag)
            }
        }
        return result
    }
}

#if canImport(FoundationModels)
import FoundationModels

@Generable
struct FMGeneratedSuggestion {
    @Guide(description: "A short, specific title for this idea, at most about eight words.")
    var title: String
    @Guide(description: "Up to three short lowercase topic tags.", .maximumCount(3))
    var tags: [String]
}

/// On-device suggestions via guided generation. Falls back internally to the
/// heuristic on any error or when the model is unavailable, so callers never
/// have to branch.
public final class FMSuggestionService: SuggestionProviding, Sendable {
    private let fallback = HeuristicSuggestionService()
    public init() {}

    public var isAvailable: Bool {
        SystemLanguageModel.default.availability == .available
    }

    public func suggestions(for idea: IdeaContext) async -> IdeaSuggestions {
        guard isAvailable else { return await fallback.suggestions(for: idea) }
        let session = LanguageModelSession(
            instructions: "You label captured ideas for a DIY maker. Suggest one concise title and up to three short topic tags, specific to the idea."
        )
        do {
            let response = try await session.respond(
                to: "Idea:\n\(Self.promptText(for: idea))",
                generating: FMGeneratedSuggestion.self
            )
            let title = response.content.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let tags = Array(
                response.content.tags
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                    .filter { !$0.isEmpty }
                    .prefix(3)
            )
            if title.isEmpty, tags.isEmpty { return await fallback.suggestions(for: idea) }
            return IdeaSuggestions(title: title.isEmpty ? nil : title, tags: tags)
        } catch {
            return await fallback.suggestions(for: idea)
        }
    }

    private static func promptText(for idea: IdeaContext) -> String {
        [idea.text, idea.transcript.map { "Voice: \($0)" }, idea.photoCaption.map { "Photo: \($0)" }]
            .compactMap { $0 }
            .joined(separator: "\n")
    }
}
#endif
