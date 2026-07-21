import Foundation
import SwiftData
import Testing
@testable import IdeaSpaceCore

// MARK: - Tokenization & folding (pure)

@Suite("Search query tokenization")
struct SearchQueryTests {

    @Test("Folding is case- and diacritic-insensitive")
    func foldingIsCaseAndDiacriticInsensitive() {
        #expect(SearchQuery.fold("Café") == "cafe")
        #expect(SearchQuery.fold("CAFÉ") == "cafe")
        #expect(SearchQuery.fold("naïve") == "naive")
    }

    @Test("Tokenizing splits on non-alphanumeric boundaries")
    func tokenizingSplitsOnBoundaries() {
        #expect(SearchQuery("brown-fox, jumps!").tokens == ["brown", "fox", "jumps"])
        #expect(SearchQuery("18V drill").tokens == ["18v", "drill"])
    }

    @Test("Tokenizing folds, de-duplicates, and preserves first-seen order")
    func tokenizingFoldsAndDeduplicates() {
        #expect(SearchQuery("The THE the").tokens == ["the"])
        // Both spellings fold to the same token; the duplicate collapses.
        #expect(SearchQuery("Café cafe CAFE").tokens == ["cafe"])
        #expect(SearchQuery("fox brown fox").tokens == ["fox", "brown"])
    }

    @Test("A query with no letters or digits is empty")
    func emptyQueriesHaveNoTokens() {
        #expect(SearchQuery("").isEmpty)
        #expect(SearchQuery("   \n\t ").isEmpty)
        #expect(SearchQuery("!!! --- …").isEmpty)
        #expect(!SearchQuery("a").isEmpty)
    }
}

// MARK: - Ranking, matching & snippeting (pure)

@Suite("Search ranking")
struct SearchRankingTests {

    @Test("Match quality orders whole-word over prefix over substring")
    func matchQualityOrdering() {
        #expect(MatchQuality.wholeWord > MatchQuality.prefix)
        #expect(MatchQuality.prefix > MatchQuality.substring)
        #expect(MatchQuality.wholeWord.weight > MatchQuality.prefix.weight)
        #expect(MatchQuality.prefix.weight > MatchQuality.substring.weight)
    }

    @Test("A whole-word occurrence scores above a prefix above a substring")
    func wholeWordBeatsPrefixBeatsSubstring() throws {
        let whole = try #require(SearchRanking.match(SearchQuery("cat"), in: "cat"))
        let prefix = try #require(SearchRanking.match(SearchQuery("cat"), in: "category"))
        let substring = try #require(SearchRanking.match(SearchQuery("cat"), in: "scatter"))

        #expect(whole.quality == .wholeWord)
        #expect(prefix.quality == .prefix)
        #expect(substring.quality == .substring)
        #expect(whole.score > prefix.score)
        #expect(prefix.score > substring.score)
    }

    @Test("Full token coverage outscores partial; no coverage returns nil")
    func coverageDrivesScore() throws {
        let full = try #require(SearchRanking.match(SearchQuery("quick fox"), in: "the quick brown fox"))
        let partial = try #require(SearchRanking.match(SearchQuery("quick zebra"), in: "the quick brown fox"))
        #expect(full.score > partial.score)
        #expect(SearchRanking.match(SearchQuery("zebra"), in: "the quick brown fox") == nil)
    }

    @Test("bestHit ranks title over body over photo text over photo overview")
    func fieldWeightOrdering() throws {
        // The same whole-word token appears in every field, so only the field's
        // weight separates them — the whole ranking policy under one query.
        func hit(_ field: SearchField) throws -> SearchHit {
            try #require(
                SearchRanking.bestHit(
                    source: .idea,
                    entityID: UUID(),
                    title: "t",
                    recency: .now,
                    fields: [FieldText(field: field, text: "widget")],
                    query: SearchQuery("widget")
                )
            )
        }
        let title = try hit(.title)
        let body = try hit(.body)
        let photoText = try hit(.photoText)
        let overview = try hit(.photoOverview)

        #expect(title.score > body.score)
        #expect(body.score > photoText.score)
        #expect(photoText.score > overview.score)

        // Given every field at once, the winner is the title and the hit is
        // captioned/attributed to it.
        let combined = try #require(
            SearchRanking.bestHit(
                source: .idea,
                entityID: UUID(),
                title: "Widget",
                recency: .now,
                fields: [
                    FieldText(field: .photoOverview, text: "widget"),
                    FieldText(field: .photoText, text: "widget"),
                    FieldText(field: .body, text: "widget"),
                    FieldText(field: .title, text: "widget"),
                ],
                query: SearchQuery("widget")
            )
        )
        #expect(combined.field == .title)
    }

    @Test("Snippet cuts a whitespace-collapsed window with ellipses")
    func snippetWindowsAroundMatch() throws {
        let text = String(repeating: "alpha ", count: 20) + "NEEDLE " + String(repeating: "omega ", count: 20)
        let match = try #require(SearchRanking.match(SearchQuery("needle"), in: text))
        let snippet = SearchRanking.snippet(text, around: match.anchorRange)

        #expect(snippet.contains("NEEDLE"))       // original casing preserved
        #expect(snippet.hasPrefix("…"))            // cut from a longer field on both sides
        #expect(snippet.hasSuffix("…"))
        #expect(!snippet.contains("  "))           // runs of whitespace collapsed
    }

    @Test("Snippet at the field start carries no leading ellipsis")
    func snippetNoLeadingEllipsisAtStart() throws {
        let text = "NEEDLE at the very start of a short line"
        let match = try #require(SearchRanking.match(SearchQuery("needle"), in: text))
        let snippet = SearchRanking.snippet(text, around: match.anchorRange)
        #expect(!snippet.hasPrefix("…"))
        #expect(snippet.hasPrefix("NEEDLE"))
    }
}

// MARK: - Sources over a live in-memory store

@MainActor
@Suite("Search sources over a store")
struct SearchSourceStoreTests {

    /// The founder-critical case: text recognized inside a photo (OCR, stored in
    /// the attachment's enrichment JSON) must make its idea findable.
    @Test("An idea is findable by OCR text stored in a photo attachment")
    func ideaFindableByPhotoOCR() throws {
        let container = try Persistence.modelContainer(inMemory: true)
        let context = ModelContext(container)

        // Title and body deliberately omit the needle so ONLY the photo OCR can
        // produce the match.
        let idea = Idea(source: .photo, title: "Pantry restock", bodyPlainText: "weekly shop")
        context.insert(idea)

        let photo = IdeaSpaceCore.Attachment(type: .photo)
        var enrichment = ImageEnrichmentMetadata(status: .enriched)
        enrichment.recognizedText = "SHOPPING LIST\nrutabaga\nmilk\neggs"
        photo.enrichment = enrichment
        photo.idea = idea
        context.insert(photo)
        try context.save()

        let hits = IdeaSearchSource(context: context).hits(for: SearchQuery("rutabaga"))
        let hit = try #require(hits.first)
        #expect(hits.count == 1)
        #expect(hit.source == .idea)
        #expect(hit.entityID == idea.id)
        #expect(hit.field == .photoText)
        #expect(hit.snippet.contains("rutabaga"))
        #expect(hit.provenanceCaption == "Matched text in a photo")

        // And end to end through the aggregator, landing in the Ideas section.
        let results = SearchService(context: context).search("rutabaga")
        #expect(results.hits.contains { $0.entityID == idea.id })
        #expect(results.sections.first?.kind == .idea)
    }

    @Test("Title, transcript, and tag fields are all searchable")
    func ideaFieldsAreSearchable() throws {
        let container = try Persistence.modelContainer(inMemory: true)
        let context = ModelContext(container)

        let idea = Idea(source: .voice, title: "Fix the fence", bodyPlainText: "")
        idea.transcript = "buy some galvanized post mix at the hardware store"
        idea.tags = ["outdoor", "weekend"]
        context.insert(idea)
        try context.save()

        let source = IdeaSearchSource(context: context)
        #expect(source.hits(for: SearchQuery("fence")).first?.field == .title)
        #expect(source.hits(for: SearchQuery("galvanized")).first?.field == .transcript)
        #expect(source.hits(for: SearchQuery("weekend")).first?.field == .tag)
        #expect(source.hits(for: SearchQuery("nonexistentword")).isEmpty)
        // Empty query never returns "everything".
        #expect(source.hits(for: SearchQuery("")).isEmpty)
    }
}

// MARK: - Sources over ideas/projects built by the REAL write paths
//
// These guard the founder bug: search must find content through the fields the
// shipping services actually write (`bodyPlainText`, `notesPlainText`,
// `RichText.encode`d node detail), not the never-populated rich `Idea.body` /
// factory-empty `Project.notes`. Every entity here is created the way the app
// creates it — via CaptureService / TranscriptionService / ProjectFactory —
// instead of hand-setting model fields, so a regression in the field mapping
// fails here even when a hand-built fixture would still pass.

@MainActor
@Suite("Search over real write paths")
struct SearchRealWritePathTests {

    /// THE founder bug: an untitled text idea captured exactly as the text
    /// capture path creates it ("Paint the barn", title nil, body only in
    /// `bodyPlainText`) must be findable, and must label itself from that body
    /// rather than "Untitled idea".
    @Test("A text idea captured via CaptureService is findable by its body")
    func capturedTextIdeaFindableByBody() throws {
        let container = try Persistence.modelContainer(inMemory: true)
        let context = ModelContext(container)

        let idea = try CaptureService().capture(.text("Paint the barn"), in: context)
        // Faithful to the real capture: no title, body lives only in the mirror.
        #expect(idea.title == nil)
        #expect(idea.body == nil)
        #expect(idea.bodyPlainText == "Paint the barn")

        let results = SearchService(context: context).search("paint")
        let hit = try #require(results.hits.first { $0.entityID == idea.id })
        #expect(hit.source == .idea)
        #expect(hit.field == .body)
        #expect(hit.title == "Paint the barn")        // labelled from the body, not "Untitled idea"
        #expect(hit.snippet.contains("Paint the barn"))
        #expect(results.sections.first?.kind == .idea)

        // The display-title fallback itself resolves to the body, never the placeholder.
        #expect(IdeaSearchSource.displayTitle(idea) == "Paint the barn")
    }

    /// The voice path: CaptureService lands a placeholder body, then
    /// TranscriptionService.applyTranscript overwrites `bodyPlainText` with the
    /// transcript. Search must find the idea by a word from the transcript and
    /// must NOT surface the "transcribing…" placeholder once it is replaced.
    @Test("A transcribed voice idea is findable by its transcript text")
    func transcribedVoiceIdeaFindableByTranscript() throws {
        let container = try Persistence.modelContainer(inMemory: true)
        let context = ModelContext(container)

        // A throwaway audio file for CaptureService to move into the audio dir.
        let recording = FileManager.default.temporaryDirectory
            .appending(path: "\(UUID().uuidString).m4a")
        try Data("fake audio".utf8).write(to: recording)

        let idea = try CaptureService().capture(.voice(recordingURL: recording), in: context)
        // Before transcription the body is only the placeholder — a real word
        // from the eventual transcript matches nothing yet.
        #expect(idea.bodyPlainText == CaptureService.voicePlaceholder)
        #expect(IdeaSearchSource(context: context).hits(for: SearchQuery("kombucha")).isEmpty)

        try TranscriptionService().applyTranscript(
            "start a kombucha brewing station in the garage",
            to: idea,
            in: context
        )
        #expect(idea.bodyPlainText == "start a kombucha brewing station in the garage")

        let results = SearchService(context: context).search("kombucha")
        let hit = try #require(results.hits.first { $0.entityID == idea.id })
        #expect(hit.source == .idea)
        // Same word lives in both transcript and body-mirror; the higher-weighted
        // transcript field wins, and either way the idea is found.
        #expect(hit.field == .transcript || hit.field == .body)
    }

    /// A project promoted via ProjectFactory carries its source idea's body into
    /// `notesPlainText` (the rich `notes` stays nil because it copies the idea's
    /// never-written `body`). Search must find the project by a word that lives
    /// only in the notes, and must still label the hit with the project title.
    @Test("A promoted project is findable by notes text its title lacks")
    func promotedProjectFindableByNotes() throws {
        let container = try Persistence.modelContainer(inMemory: true)
        let context = ModelContext(container)

        // Capture the body through the real path, give it a title the notes
        // needle does NOT appear in, then promote.
        let idea = try CaptureService().capture(
            .text("install a rainwater cistern along the north wall"),
            in: context
        )
        idea.title = "Backyard project"
        try context.save()

        let project = try ProjectFactory.promote(idea, in: context)
        #expect(project.title == "Backyard project")
        #expect(project.notes == nil)                 // rich notes never populated by promotion
        #expect(project.notesPlainText == "install a rainwater cistern along the north wall")

        let results = SearchService(context: context).search("cistern")
        let hit = try #require(results.hits.first { $0.entityID == project.id })
        #expect(hit.source == .project)
        #expect(hit.field == .notes)                  // matched the notes, not the title
        #expect(hit.title == "Backyard project")
        #expect(hit.snippet.contains("cistern"))
    }

    /// Plan-node detail has no plain mirror; every write path stores it as a
    /// `RichText.encode`d AttributedString. Applying a real draft through
    /// ProjectFactory and then searching a word that lives only in a step's
    /// detail proves `RichText.plainText(from: node.detail)` round-trips what the
    /// editor stored.
    @Test("A project is findable by plan-node detail applied via ProjectFactory")
    func projectFindableByPlanNodeDetail() throws {
        let container = try Persistence.modelContainer(inMemory: true)
        let context = ModelContext(container)

        let project = Project(title: "Garden beds")
        context.insert(project)
        let draft = PlanDraft(
            title: "Garden beds",
            complexity: .simple,
            milestones: [DraftMilestone(title: "", steps: [
                DraftStep(
                    title: "Prep the soil",
                    detail: "Mix in composted vermiculite before the first frost."
                ),
            ])],
            origin: .template
        )
        try ProjectFactory.apply(draft, to: project, in: context)

        // "vermiculite" appears only in the encoded node detail, nowhere in the
        // title or step title — so a hit proves the detail decoded back cleanly.
        let results = SearchService(context: context).search("vermiculite")
        let hit = try #require(results.hits.first { $0.entityID == project.id })
        #expect(hit.source == .project)
        #expect(hit.field == .planStep)
        #expect(hit.snippet.contains("vermiculite"))
    }
}

// MARK: - Aggregation across sources

@MainActor
@Suite("Search service aggregation")
struct SearchServiceTests {

    /// A canned source for testing the merge/rank layer without a store.
    @MainActor
    private struct StubSource: SearchSource {
        let kind: SearchSourceKind
        let canned: [SearchHit]
        func hits(for query: SearchQuery) -> [SearchHit] {
            query.isEmpty ? [] : canned
        }
    }

    private func hit(_ kind: SearchSourceKind, score: Double) -> SearchHit {
        SearchHit(
            source: kind,
            entityID: UUID(),
            title: "\(kind.rawValue)-\(score)",
            snippet: "snippet",
            field: .title,
            score: score,
            recency: .now
        )
    }

    @Test("Hits from every source merge into one score-descending order")
    func mergeOrdersGloballyByScore() {
        // A future/extension kind alongside the two built-ins, to prove the
        // merge is by score across whatever sources are wired in.
        let buddy = SearchSourceKind(rawValue: "buddy")
        let ideaHit = hit(.idea, score: 0.5)
        let projectHit = hit(.project, score: 0.9)
        let buddyHit = hit(buddy, score: 0.7)

        let service = SearchService(sources: [
            StubSource(kind: .idea, canned: [ideaHit]),
            StubSource(kind: .project, canned: [projectHit]),
            StubSource(kind: buddy, canned: [buddyHit]),
        ])

        let results = service.search("anything")
        // Global rank ignores source order — strongest score first.
        #expect(results.hits.map(\.score) == [0.9, 0.7, 0.5])
        #expect(results.hits.first?.source == .project)
    }

    @Test("Sections come out in section-rank order regardless of score")
    func sectionsFollowSectionRank() {
        // Built-in kinds order first by their fixed rank; an unknown/extension
        // kind falls to the end and titles itself from its raw value.
        let buddy = SearchSourceKind(rawValue: "buddy")
        let service = SearchService(sources: [
            StubSource(kind: buddy, canned: [hit(buddy, score: 0.99)]),
            StubSource(kind: .idea, canned: [hit(.idea, score: 0.10)]),
            StubSource(kind: .project, canned: [hit(.project, score: 0.50)]),
        ])
        let sections = service.search("anything").sections
        #expect(sections.map(\.kind) == [.idea, .project, buddy])
        #expect(sections.map(\.title) == ["Ideas", "Projects", "Buddy"])
    }

    @Test("Within a section, hits keep score-descending order")
    func withinSectionScoreOrder() {
        let low = hit(.idea, score: 0.3)
        let high = hit(.idea, score: 0.8)
        let mid = hit(.idea, score: 0.5)
        let service = SearchService(sources: [
            StubSource(kind: .idea, canned: [low, high, mid]),
        ])
        let section = service.search("x").sections.first
        #expect(section?.hits.map(\.score) == [0.8, 0.5, 0.3])
    }

    @Test("An empty query yields an empty result from every source")
    func emptyQueryYieldsEmpty() {
        let service = SearchService(sources: [
            StubSource(kind: .idea, canned: [hit(.idea, score: 1.0)]),
        ])
        let results = service.search("")
        #expect(results.isEmpty)
        #expect(results.sections.isEmpty)
    }
}
