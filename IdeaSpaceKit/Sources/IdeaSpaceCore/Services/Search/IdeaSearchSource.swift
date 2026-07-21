import Foundation
import SwiftData

/// Searches captured ideas: title, plain-text body, voice transcript, tags, and
/// per-photo enrichment text (OCR, Vision labels, and the distrusted generative
/// overview — see the weights on `SearchField`). Read-only: it fetches and
/// ranks, never writes.
///
/// Body search reads `Idea.bodyPlainText`, NOT the rich `Idea.body`: every
/// capture path (`CaptureService`, `TranscriptionService`, link enrichment)
/// writes only the plain mirror, and no code path in the app ever populates the
/// Codable `body`. Reading `body` here would search a permanently-empty field —
/// the bug that let untitled text ideas (e.g. "Paint the barn") match nothing.
@MainActor
public struct IdeaSearchSource: SearchSource {
    public let kind: SearchSourceKind = .idea
    private let context: ModelContext

    public init(context: ModelContext) {
        self.context = context
    }

    public func hits(for query: SearchQuery) -> [SearchHit] {
        guard !query.isEmpty else { return [] }
        // In-memory fetch-then-filter — acceptable at current scale; the future
        // index path is named in SearchService.
        let descriptor = FetchDescriptor<Idea>(
            sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
        )
        guard let ideas = try? context.fetch(descriptor) else { return [] }
        return ideas.compactMap { hit(for: $0, query: query) }
    }

    private func hit(for idea: Idea, query: SearchQuery) -> SearchHit? {
        let displayTitle = Self.displayTitle(idea)
        // Only a real, user-set title is a searchable `.title` field. For an
        // untitled idea `displayTitle` synthesizes a row label from the body (or
        // transcript); feeding THAT back as a title-weighted field would both
        // mis-attribute the hit to the title and let the "Untitled idea"
        // placeholder match the word "untitled". The body/transcript fields
        // below already make an untitled idea fully findable.
        var fields: [FieldText] = []
        if let title = idea.title,
           !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            fields.append(FieldText(field: .title, text: title))
        }
        fields.append(FieldText(field: .body, text: idea.bodyPlainText))
        if let transcript = idea.transcript {
            fields.append(FieldText(field: .transcript, text: transcript))
        }
        for tag in idea.tags {
            fields.append(FieldText(field: .tag, text: tag))
        }
        for attachment in idea.attachments ?? [] {
            guard attachment.type == .photo, let enrichment = attachment.enrichment else { continue }
            if let ocr = enrichment.recognizedText, !ocr.isEmpty {
                fields.append(FieldText(field: .photoText, text: ocr))
            }
            let labels = enrichment.labels.map(\.displayName).joined(separator: ", ")
            if !labels.isEmpty {
                fields.append(FieldText(field: .photoLabel, text: labels))
            }
            if let overview = enrichment.generatedOverview, !overview.isEmpty {
                fields.append(FieldText(field: .photoOverview, text: overview))
            }
        }

        return SearchRanking.bestHit(
            source: kind,
            entityID: idea.id,
            title: displayTitle,
            recency: idea.createdAt,
            fields: fields,
            query: query
        )
    }

    /// Best available label for a hit row: title, else the start of the body,
    /// else the start of the transcript, else a placeholder. Reads the plain
    /// mirror `bodyPlainText` for the same reason `hit(for:)` does — the rich
    /// `body` is never written, so falling back to it labelled every untitled
    /// text idea "Untitled idea".
    static func displayTitle(_ idea: Idea) -> String {
        if let title = idea.title,
           !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return title
        }
        let body = idea.bodyPlainText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !body.isEmpty { return String(body.prefix(80)) }
        if let transcript = idea.transcript?.trimmingCharacters(in: .whitespacesAndNewlines),
           !transcript.isEmpty {
            return String(transcript.prefix(80))
        }
        return "Untitled idea"
    }
}
