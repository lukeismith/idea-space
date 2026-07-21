import Foundation
import SwiftData

/// The aggregation layer for universal search: it owns the set of
/// `SearchSource`s, runs a query across every one, and merges their hits into a
/// single ranked result. Read-only end to end — it fetches and ranks, never
/// mutates the store, touches the network, or consults `EntitlementService` /
/// the AI cap.
///
/// `@MainActor` because it drives `SearchSource`s, which read SwiftData models
/// (not `Sendable`) on the main actor. The scoring itself is delegated wholesale
/// to the pure, store-free `SearchRanking` inside each source, so ranking policy
/// stays unit-testable off the main actor. The service's own job is only: fan
/// the query out, concatenate the hits, and impose one global order.
///
/// Scale note: each built-in source fetches-then-filters in memory (see
/// `IdeaSearchSource`), which is fine at the single-user, low-thousands scale
/// this app targets. The future scaling path — should a corpus ever outgrow a
/// linear scan — is an inverted token index maintained on write, fronted behind
/// this same `search(_:)` surface so nothing above it changes.
@MainActor
public struct SearchService {
    private let sources: [any SearchSource]

    /// Inject an explicit source list — the extension seam. Future sources
    /// (buddy shared projects, external imports) join by conforming to
    /// `SearchSource` and appearing here; nothing else changes.
    public init(sources: [any SearchSource]) {
        self.sources = sources
    }

    /// The shipping sources over one store: user-generated ideas and projects.
    /// Starter templates are deliberately excluded from universal search —
    /// search returns only the user's own content.
    public init(context: ModelContext) {
        self.init(sources: [
            IdeaSearchSource(context: context),
            ProjectSearchSource(context: context),
        ])
    }

    /// Run `query` across every source and merge the hits into one globally
    /// ranked result. An empty query short-circuits to an empty result (never
    /// "everything") — matching every source's own contract.
    public func search(_ query: SearchQuery) -> SearchResults {
        guard !query.isEmpty else { return SearchResults(query: query, hits: []) }
        var merged: [SearchHit] = []
        for source in sources {
            merged.append(contentsOf: source.hits(for: query))
        }
        merged.sort(by: SearchService.isOrderedBefore)
        return SearchResults(query: query, hits: merged)
    }

    /// Convenience overload for raw search-field text.
    public func search(_ raw: String) -> SearchResults {
        search(SearchQuery(raw))
    }

    /// Global rank: strongest score first, then most-recent, then title and id
    /// as stable tiebreakers so equal-scoring hits sort deterministically (the
    /// UI keys rows off `id`, and the tests rely on a total order).
    static func isOrderedBefore(_ lhs: SearchHit, _ rhs: SearchHit) -> Bool {
        if lhs.score != rhs.score { return lhs.score > rhs.score }
        if lhs.recency != rhs.recency { return lhs.recency > rhs.recency }
        let byTitle = lhs.title.localizedCaseInsensitiveCompare(rhs.title)
        if byTitle != .orderedSame { return byTitle == .orderedAscending }
        return lhs.id < rhs.id
    }
}

/// One search's merged output: the parsed query plus every hit in global rank
/// order, with a grouped-by-section view for the sectioned UI. A `Sendable`
/// value type — built on the main actor, but carrying only copied value data,
/// so it crosses back to a UI task freely.
public struct SearchResults: Sendable, Equatable {
    /// The query these results answer (its `raw` drives snippet/empty-state copy).
    public let query: SearchQuery
    /// Every hit, globally ranked (score desc, then recency, then title/id).
    public let hits: [SearchHit]

    public init(query: SearchQuery, hits: [SearchHit]) {
        self.query = query
        self.hits = hits
    }

    /// No hits — the caller shows its "no matches" (or, for an empty query, its
    /// "start typing") state.
    public var isEmpty: Bool { hits.isEmpty }

    /// Hits grouped into display sections. Sections come out in `sectionRank`
    /// order (Ideas, Projects, then any future kinds); within each section the
    /// hits keep their global rank order (i.e. score-descending).
    public var sections: [SearchSection] {
        var order: [SearchSourceKind] = []
        var buckets: [SearchSourceKind: [SearchHit]] = [:]
        for hit in hits {
            if buckets[hit.source] == nil { order.append(hit.source) }
            buckets[hit.source, default: []].append(hit)
        }
        return order
            .sorted { $0.sectionRank < $1.sectionRank }
            .map { SearchSection(kind: $0, hits: buckets[$0] ?? []) }
    }
}

/// One display section of the results list: a source kind and its hits, already
/// in rank order.
public struct SearchSection: Sendable, Identifiable {
    public let kind: SearchSourceKind
    public let hits: [SearchHit]

    public init(kind: SearchSourceKind, hits: [SearchHit]) {
        self.kind = kind
        self.hits = hits
    }

    public var id: String { kind.rawValue }
    public var title: String { kind.sectionTitle }
}
