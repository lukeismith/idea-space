import Foundation

/// A parsed search query: the raw text the user typed plus its normalized
/// tokens. Normalization is case- and diacritic-insensitive so "Café" matches
/// "cafe" and "CAFE". A query with no letters/digits (empty or whitespace/
/// punctuation only) has no tokens and `isEmpty == true`; the search layer
/// treats that as "no results" rather than "everything".
///
/// Value type, `Sendable`: a query is built on the main actor (from the search
/// field) but the tokenizing/normalizing is pure and runs anywhere, so the same
/// `SearchQuery` is reused by the pure ranking code that the macOS test suite
/// exercises without a store or UI.
public struct SearchQuery: Sendable, Equatable {
    /// Exactly what the user typed (used for display / snippet context).
    public let raw: String
    /// Case- and diacritic-folded word tokens, in order, duplicates removed.
    public let tokens: [String]

    public init(_ raw: String) {
        self.raw = raw
        self.tokens = SearchQuery.tokenize(raw)
    }

    /// No searchable tokens — the caller must short-circuit to an empty result.
    public var isEmpty: Bool { tokens.isEmpty }

    // MARK: - Pure normalization (shared with SearchRanking; no store/UI)

    /// Case- and diacritic-insensitive fold. `.diacriticInsensitive` folds both
    /// sides of a later comparison too, so a folded needle still matches an
    /// accented haystack.
    public static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    /// Fold, then split on every non-alphanumeric boundary. De-duplicates while
    /// preserving first-seen order so ranking iterates each distinct token once.
    public static func tokenize(_ text: String) -> [String] {
        var seen: Set<String> = []
        var result: [String] = []
        for part in fold(text).split(whereSeparator: { !$0.isLetter && !$0.isNumber }) {
            let token = String(part)
            guard !token.isEmpty, seen.insert(token).inserted else { continue }
            result.append(token)
        }
        return result
    }
}
