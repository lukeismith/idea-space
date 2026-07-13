import Foundation

/// Loads the bundled JSON templates once. `.process("Resources")` may or may not
/// preserve the `Templates/` subdirectory in the built bundle, so we look in the
/// subdirectory first and fall back to the bundle root. Foreign JSON (other
/// targets' resources) that fails to decode as a `PlanTemplate` is skipped.
enum TemplateLoader {
    static func loadAll() -> [PlanTemplate] {
        let decoder = JSONDecoder()
        var templates: [PlanTemplate] = []
        for url in resourceURLs() {
            guard
                let data = try? Data(contentsOf: url),
                let template = try? decoder.decode(PlanTemplate.self, from: data)
            else { continue }
            templates.append(template)
        }
        return templates.sorted { $0.title < $1.title }
    }

    private static func resourceURLs() -> [URL] {
        if let inSub = Bundle.module.urls(forResourcesWithExtension: "json", subdirectory: "Templates"),
           !inSub.isEmpty {
            return inSub
        }
        return Bundle.module.urls(forResourcesWithExtension: "json", subdirectory: nil) ?? []
    }
}

/// Read-only accessor over the template library for the Library UI and the
/// generator. Decoded once via a lazily-initialized static (thread-safe).
public struct TemplateStore: Sendable {
    public static let shared = TemplateStore()

    private static let cached: [PlanTemplate] = TemplateLoader.loadAll()

    public init() {}

    /// Every bundled template, sorted by title. Decoded once and cached.
    public func all() -> [PlanTemplate] { Self.cached }

    /// Relevance-ranked filter for the browsable Library. Empty query → everything.
    public func search(query: String) -> [PlanTemplate] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return all() }

        let queryTokens = TemplateEngine.tokens(trimmed)
        let lowered = trimmed.lowercased()

        let scored: [(template: PlanTemplate, score: Int)] = all().compactMap { template in
            var score = queryTokens.intersection(TemplateEngine.keywordTokens(template)).count
            if template.title.lowercased().contains(lowered) { score += 3 }
            if template.domainTag.lowercased() == lowered { score += 1 }
            return score > 0 ? (template, score) : nil
        }

        return scored
            .sorted { $0.score != $1.score ? $0.score > $1.score : $0.template.title < $1.template.title }
            .map(\.template)
    }
}
