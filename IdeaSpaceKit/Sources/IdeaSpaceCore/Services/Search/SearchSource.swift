import Foundation

/// The extension seam for universal search.
///
/// A source turns a `SearchQuery` into ranked `SearchHit`s over one body of
/// content. The two built-ins (`IdeaSearchSource`, `ProjectSearchSource`) cover
/// the shipping data — the user's own ideas and projects; **future data sources
/// — buddy shared projects, external imports, anything else — plug in by
/// conforming to this protocol and being handed to `SearchService`.** Nothing
/// else in the search stack needs to change.
///
/// Sources are `@MainActor` because they fetch SwiftData models, which are not
/// `Sendable` and must be read on the main actor. All the ranking, snippeting,
/// and tokenizing they lean on lives in the pure, store-free `SearchRanking` /
/// `SearchQuery`, so the scoring policy stays testable off the main actor and
/// without a store. A conformer's job is only: fetch, build `FieldText`s,
/// delegate to `SearchRanking.bestHit`. Sources are strictly read-only.
@MainActor
public protocol SearchSource {
    /// The kind every hit from this source is tagged with (for section grouping).
    var kind: SearchSourceKind { get }
    /// Ranked hits for `query`. Must return `[]` for an empty query.
    func hits(for query: SearchQuery) -> [SearchHit]
}
