import Foundation

/// Which kind of thing a hit came from.
///
/// Modeled as a `String`-backed extensible struct (not a closed `enum`) so a
/// future `SearchSource` — buddy shared projects, external imports — can mint a
/// new kind without a source-breaking change to this type. Built-in kinds are
/// the static constants below; unknown kinds still round-trip their raw string
/// and fall to the end of the section order.
public struct SearchSourceKind: RawRepresentable, Hashable, Sendable, Codable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }

    public static let idea = SearchSourceKind(rawValue: "idea")
    public static let project = SearchSourceKind(rawValue: "project")

    /// Section header for the results list.
    public var sectionTitle: String {
        switch self {
        case .idea: "Ideas"
        case .project: "Projects"
        default: rawValue.capitalized
        }
    }

    /// Section order in the results list; built-ins first, unknown kinds last.
    public var sectionRank: Int {
        switch self {
        case .idea: 0
        case .project: 1
        default: 99
        }
    }
}

/// The field a hit matched in, for the UI's provenance caption ("Matched text
/// in a photo"). Extensible for the same reason as `SearchSourceKind`: a new
/// source can surface a new field. Each field also carries its ranking
/// `weight` — the single knob the pure scorer turns to make a title match
/// outrank a body match outrank a distrusted photo-overview match.
public struct SearchField: RawRepresentable, Hashable, Sendable, Codable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }

    public static let title = SearchField(rawValue: "title")
    /// Idea body / free-text note.
    public static let body = SearchField(rawValue: "body")
    /// Project notes.
    public static let notes = SearchField(rawValue: "notes")
    public static let transcript = SearchField(rawValue: "transcript")
    public static let tag = SearchField(rawValue: "tag")
    /// Plan node (milestone/step) title or detail.
    public static let planStep = SearchField(rawValue: "planStep")
    public static let material = SearchField(rawValue: "material")
    /// OCR text recognized in a photo attachment.
    public static let photoText = SearchField(rawValue: "photoText")
    /// Vision scene/label display names for a photo attachment.
    public static let photoLabel = SearchField(rawValue: "photoLabel")
    /// The generative one-sentence photo overview. Weighted LOWEST on purpose —
    /// its quality is distrusted (see ImageEnrichmentMetadata.generatedOverview).
    public static let photoOverview = SearchField(rawValue: "photoOverview")

    /// Relative importance, 0...1. Title dominates; enrichment text is quietest;
    /// the generated overview is quieter still. The pure scorer multiplies this
    /// by match quality, so these constants are the whole ranking policy.
    public var weight: Double {
        switch self {
        case .title: 1.0
        case .transcript: 0.62
        case .planStep: 0.60
        case .body, .notes: 0.55
        case .tag: 0.50
        case .material: 0.45
        case .photoText: 0.40
        case .photoLabel: 0.30
        case .photoOverview: 0.12
        default: 0.30
        }
    }

    /// One-line provenance shown under a result row.
    public var provenanceCaption: String {
        switch self {
        case .title: "Matched in the title"
        case .body: "Matched in the note"
        case .notes: "Matched in the project notes"
        case .transcript: "Matched in the voice transcript"
        case .tag: "Matched a tag"
        case .planStep: "Matched in a plan step"
        case .material: "Matched a material"
        case .photoText: "Matched text in a photo"
        case .photoLabel: "Matched something seen in a photo"
        case .photoOverview: "Matched a photo description"
        default: "Matched"
        }
    }
}

/// One ranked search result. A `Sendable` value type: sources build hits on the
/// main actor from SwiftData models, but a hit carries only copied value data
/// (never a model reference), so it crosses back to the UI task freely. One hit
/// per entity — the best-scoring field wins and supplies `snippet`/`field`.
///
/// `entityID` is the matched entity's model `id`. `snippet` is a
/// whitespace-collapsed window of the matched text with the match inside it.
public struct SearchHit: Sendable, Hashable, Identifiable {
    public let source: SearchSourceKind
    public let entityID: UUID
    public let title: String
    public let snippet: String
    public let field: SearchField
    public let score: Double
    /// Sort/tiebreak date (an entity's created date).
    public let recency: Date

    public init(
        source: SearchSourceKind,
        entityID: UUID,
        title: String,
        snippet: String,
        field: SearchField,
        score: Double,
        recency: Date
    ) {
        self.source = source
        self.entityID = entityID
        self.title = title
        self.snippet = snippet
        self.field = field
        self.score = score
        self.recency = recency
    }

    /// Stable across the source + entity + matched field so SwiftUI can key rows.
    public var id: String { "\(source.rawValue):\(entityID.uuidString):\(field.rawValue)" }

    /// Convenience passthrough for the UI caption.
    public var provenanceCaption: String { field.provenanceCaption }
}
