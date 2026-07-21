import Foundation

/// How well a token sat inside the text it matched. Whole-word beats a
/// word-prefix beats a mid-word substring — the ordering the ranking relies on.
public enum MatchQuality: Int, Sendable, Comparable {
    case substring = 0
    case prefix = 1
    case wholeWord = 2

    /// Contribution to a match's aggregate score, 0...1.
    public var weight: Double {
        switch self {
        case .wholeWord: 1.0
        case .prefix: 0.66
        case .substring: 0.4
        }
    }

    public static func < (lhs: MatchQuality, rhs: MatchQuality) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// The outcome of matching a query against one piece of text. Not `Sendable` by
/// design — it carries a `String.Index` anchor into the source text and is used
/// synchronously (to score and to cut a snippet) before any hit crosses a task
/// boundary. The `SearchHit` that does cross carries only value data.
public struct TextMatch {
    /// Aggregate match score across all query tokens, 0...1. Absent tokens
    /// contribute 0, so full-coverage matches outrank partial ones.
    public let score: Double
    /// Quality of the single best occurrence (drives the snippet anchor).
    public let quality: MatchQuality
    /// Range of that best occurrence in the original text.
    public let anchorRange: Range<String.Index>
}

/// One searchable field of an entity paired with its text — the unit a source
/// hands the ranker. Sources build these from their SwiftData models; the
/// ranker never sees the store.
public struct FieldText {
    public let field: SearchField
    public let text: String
    public init(field: SearchField, text: String) {
        self.field = field
        self.text = text
    }
}

/// Pure ranking, snippeting, and hit assembly. Deliberately store-free and
/// UI-free static functions so the whole scoring policy is unit-testable on
/// macOS without a simulator. Sources (which touch SwiftData on the main actor)
/// gather `FieldText`s and delegate every scoring decision here.
public enum SearchRanking {

    /// Characters of context on each side of the match in a snippet.
    public static let snippetRadius = 48

    // MARK: - Matching

    /// Match `query` against `text`. Returns `nil` when no token appears at all.
    /// Each token contributes the weight of its best occurrence; the aggregate
    /// is averaged over the full token count so a query matching every token
    /// scores higher than one matching only some.
    public static func match(_ query: SearchQuery, in text: String) -> TextMatch? {
        guard !query.tokens.isEmpty, !text.isEmpty else { return nil }

        var qualitySum = 0.0
        var matchedAny = false
        var anchor: (range: Range<String.Index>, quality: MatchQuality)?

        for token in query.tokens {
            guard let occurrence = bestOccurrence(of: token, in: text) else { continue }
            matchedAny = true
            qualitySum += occurrence.quality.weight

            let isBetter: Bool
            if let current = anchor {
                isBetter = occurrence.quality > current.quality
                    || (occurrence.quality == current.quality
                        && occurrence.range.lowerBound < current.range.lowerBound)
            } else {
                isBetter = true
            }
            if isBetter { anchor = occurrence }
        }

        guard matchedAny, let anchor else { return nil }
        let score = qualitySum / Double(query.tokens.count)
        return TextMatch(score: score, quality: anchor.quality, anchorRange: anchor.range)
    }

    /// Best (highest-quality, then earliest) occurrence of one folded token in
    /// `text`. Searches case- and diacritic-insensitively against the original
    /// text so the returned range indexes the original for snippeting.
    static func bestOccurrence(
        of token: String,
        in text: String
    ) -> (range: Range<String.Index>, quality: MatchQuality)? {
        guard !token.isEmpty else { return nil }
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        var searchStart = text.startIndex
        var best: (range: Range<String.Index>, quality: MatchQuality)?

        while searchStart < text.endIndex,
              let range = text.range(of: token, options: options, range: searchStart..<text.endIndex) {
            let quality = classify(range: range, in: text)
            if best == nil || quality > best!.quality {
                best = (range, quality)
            }
            if quality == .wholeWord { break }  // nothing can beat a whole word
            searchStart = range.upperBound > searchStart
                ? range.upperBound
                : text.index(after: searchStart)
        }
        return best
    }

    /// Classify an occurrence by the characters flanking it: word boundaries on
    /// both sides is a whole word, only before is a prefix, otherwise substring.
    static func classify(range: Range<String.Index>, in text: String) -> MatchQuality {
        let boundaryBefore: Bool
        if range.lowerBound == text.startIndex {
            boundaryBefore = true
        } else {
            let previous = text[text.index(before: range.lowerBound)]
            boundaryBefore = !(previous.isLetter || previous.isNumber)
        }

        let boundaryAfter: Bool
        if range.upperBound == text.endIndex {
            boundaryAfter = true
        } else {
            let next = text[range.upperBound]
            boundaryAfter = !(next.isLetter || next.isNumber)
        }

        if boundaryBefore && boundaryAfter { return .wholeWord }
        if boundaryBefore { return .prefix }
        return .substring
    }

    // MARK: - Snippet

    /// A whitespace-collapsed context window around `range`, with leading /
    /// trailing ellipses when the window is cut from a longer field. Keeps the
    /// match visible so the UI can show where the hit landed.
    public static func snippet(
        _ text: String,
        around range: Range<String.Index>,
        radius: Int = snippetRadius
    ) -> String {
        let lower = text.index(range.lowerBound, offsetBy: -radius, limitedBy: text.startIndex)
            ?? text.startIndex
        let upper = text.index(range.upperBound, offsetBy: radius, limitedBy: text.endIndex)
            ?? text.endIndex

        let window = text[lower..<upper]
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")

        let leadingEllipsis = lower > text.startIndex ? "…" : ""
        let trailingEllipsis = upper < text.endIndex ? "…" : ""
        return leadingEllipsis + window + trailingEllipsis
    }

    // MARK: - Hit assembly

    /// Collapse an entity's candidate fields into at most one hit: score each
    /// field as `field.weight * match.score`, keep the best, and cut the snippet
    /// from that winning field. Returns `nil` when no field matches.
    public static func bestHit(
        source: SearchSourceKind,
        entityID: UUID,
        title: String,
        recency: Date,
        fields: [FieldText],
        query: SearchQuery
    ) -> SearchHit? {
        var best: (field: SearchField, text: String, match: TextMatch, weighted: Double)?

        for candidate in fields {
            guard !candidate.text.isEmpty,
                  let match = match(query, in: candidate.text) else { continue }
            let weighted = candidate.field.weight * match.score
            if best == nil || weighted > best!.weighted {
                best = (candidate.field, candidate.text, match, weighted)
            }
        }

        guard let best else { return nil }
        return SearchHit(
            source: source,
            entityID: entityID,
            title: title,
            snippet: snippet(best.text, around: best.match.anchorRange),
            field: best.field,
            score: best.weighted,
            recency: recency
        )
    }
}
