import Foundation

/// Pure matching + instantiation over the template library (design §7). No UI or
/// store state of its own; `instantiate` produces the same `PlanDraft` value the
/// AI generators emit, so the plan editor never learns where a draft came from.
public enum TemplateEngine {

    // MARK: Matching

    /// Keyword / token-overlap ranking of `templates` against the idea's
    /// text + transcript + caption. Only positive-scoring templates are returned,
    /// best first. Scores are normalized to 0...1 (usable directly as confidence).
    public static func match(
        context: IdeaContext,
        in templates: [PlanTemplate]
    ) -> [(template: PlanTemplate, score: Double)] {
        let combined = combinedText(context)
        let lowered = combined.lowercased()
        let queryTokens = tokens(combined)

        return templates
            .map { (template: $0, score: score($0, queryTokens: queryTokens, loweredQuery: lowered)) }
            .filter { $0.score > 0 }
            .sorted { lhs, rhs in
                lhs.score != rhs.score ? lhs.score > rhs.score : lhs.template.id < rhs.template.id
            }
    }

    /// Convenience over the shared library.
    public static func match(context: IdeaContext) -> [(template: PlanTemplate, score: Double)] {
        match(context: context, in: TemplateStore.shared.all())
    }

    // MARK: Instantiation

    /// Fill a template into a `PlanDraft`. `title == nil` keeps the template's own
    /// title; pass the idea's title for a loose match. Milestones, steps
    /// (title/detail/effort), and materials are mapped faithfully.
    public static func instantiate(
        _ template: PlanTemplate,
        title: String? = nil,
        confidence: Double = 1.0
    ) -> PlanDraft {
        let milestones = template.milestones.map { milestone in
            DraftMilestone(
                title: milestone.title,
                steps: milestone.steps.map {
                    DraftStep(title: $0.title, detail: $0.detail, effortMinutes: $0.effortMinutes)
                }
            )
        }
        return PlanDraft(
            title: title ?? template.title,
            complexity: template.complexity,
            milestones: milestones,
            materials: template.materials,
            origin: .template,
            confidence: confidence
        )
    }

    // MARK: Scoring internals (shared with TemplateStore.search)

    static let stopwords: Set<String> = [
        "the", "and", "for", "with", "this", "that", "these", "those", "new",
        "some", "need", "want", "get", "got", "make", "made", "its", "are",
        "you", "your", "our", "out", "into", "about", "from", "have", "has",
        "how", "can", "will", "just", "very", "them", "then", "than", "all",
    ]

    /// Lowercased, punctuation-split, stopword-filtered, lightly de-pluralized tokens.
    static func tokens(_ text: String) -> Set<String> {
        var result: Set<String> = []
        for part in text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }) {
            let raw = String(part)
            let stem = normalize(raw)
            guard stem.count >= 3, !stopwords.contains(raw), !stopwords.contains(stem) else { continue }
            result.insert(stem)
        }
        return result
    }

    /// Trim a common trailing plural "s" so beds/bed and walls/wall match.
    static func normalize(_ token: String) -> String {
        (token.count >= 4 && token.hasSuffix("s")) ? String(token.dropLast()) : token
    }

    static func keywordTokens(_ template: PlanTemplate) -> Set<String> {
        var set = tokens(template.keywords.joined(separator: " "))
        set.formUnion(tokens(template.title))
        return set
    }

    static func combinedText(_ context: IdeaContext) -> String {
        [context.text, context.transcript ?? "", context.photoCaption ?? ""]
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    private static func score(
        _ template: PlanTemplate,
        queryTokens: Set<String>,
        loweredQuery: String
    ) -> Double {
        let tokenHits = queryTokens.intersection(keywordTokens(template)).count
        let phraseHits = template.keywords
            .filter { $0.contains(" ") }
            .reduce(0) { loweredQuery.contains($1.lowercased()) ? $0 + 1 : $0 }
        let raw = Double(tokenHits) + 2.0 * Double(phraseHits)
        return min(1.0, raw / 4.0)
    }
}
