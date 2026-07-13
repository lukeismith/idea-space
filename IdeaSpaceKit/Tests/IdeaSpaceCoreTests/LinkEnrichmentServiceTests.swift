import Foundation
import Testing
@testable import IdeaSpaceCore

// Pure-logic coverage only: candidate detection and the extraction-text
// heuristic are factored nonisolated exactly so they test without a store,
// web view, or network. The LinkPresentation/WKWebView paths are exercised
// manually on device (they depend on live iCloud pages by nature).

@Suite("LinkEnrichmentService — candidate detection")
struct LinkEnrichmentCandidateTests {

    private let bareNoteLink = "https://www.icloud.com/notes/09fJ3xkc#Deck_project"
    private let bareNormalLink = "https://example.com/article"

    @Test("Untitled shared bare NOTE links in inbox or someday are candidates")
    func candidates() {
        #expect(LinkEnrichmentService.isEnrichmentCandidate(
            source: .share, status: .inbox, title: nil, bodyPlainText: bareNoteLink
        ))
        #expect(LinkEnrichmentService.isEnrichmentCandidate(
            source: .share, status: .someday, title: nil, bodyPlainText: bareNoteLink
        ))
    }

    @Test("Generic shared links are never auto-fetched — the privacy boundary")
    func genericLinksExcluded() {
        // Fetching a URL sends idea content off-device; only the unambiguous
        // import intent of a shared iCloud note justifies that automatically.
        #expect(!LinkEnrichmentService.isEnrichmentCandidate(
            source: .share, status: .inbox, title: nil, bodyPlainText: bareNormalLink
        ))
    }

    @Test("Non-share sources are never candidates", arguments: [
        IdeaSource.text, .voice, .photo,
    ])
    func wrongSource(source: IdeaSource) {
        #expect(!LinkEnrichmentService.isEnrichmentCandidate(
            source: source, status: .inbox, title: nil, bodyPlainText: bareNoteLink
        ))
    }

    @Test("Archived and promoted ideas are left alone", arguments: [
        IdeaStatus.archived, .promoted,
    ])
    func wrongStatus(status: IdeaStatus) {
        #expect(!LinkEnrichmentService.isEnrichmentCandidate(
            source: .share, status: status, title: nil, bodyPlainText: bareNoteLink
        ))
    }

    @Test("A title means enrichment already finished (or the user typed one)")
    func titledIdeasExcluded() {
        #expect(!LinkEnrichmentService.isEnrichmentCandidate(
            source: .share, status: .inbox, title: "Deck project", bodyPlainText: bareNoteLink
        ))
    }

    @Test("Bodies that already carry text are not candidates", arguments: [
        "Deck project\n- boards\nhttps://www.icloud.com/notes/09fJ3xkc",
        "just some shared text",
        "",
    ])
    func nonBareBodiesExcluded(body: String) {
        #expect(!LinkEnrichmentService.isEnrichmentCandidate(
            source: .share, status: .inbox, title: nil, bodyPlainText: body
        ))
    }
}

@Suite("LinkEnrichmentService — extraction heuristic")
struct LinkEnrichmentHeuristicTests {

    @Test("iCloud chrome alone is not note text")
    func chromeOnlyRejected() {
        let rendered = "iCloud\nNotes\nLoading…\nSign In\nOpen in Notes"
        #expect(LinkEnrichmentService.meaningfulNoteText(fromRenderedBody: rendered) == nil)
    }

    @Test("Empty and whitespace-only renders are rejected")
    func emptyRejected() {
        #expect(LinkEnrichmentService.meaningfulNoteText(fromRenderedBody: "") == nil)
        #expect(LinkEnrichmentService.meaningfulNoteText(fromRenderedBody: " \n  \n") == nil)
    }

    @Test("Real note text survives with chrome lines stripped")
    func realNoteExtracted() {
        let rendered = """
        iCloud
        Notes
        Deck project
        - price out composite boards
        - call the county about permits
        - measure the footprint this weekend
        Open in Notes
        """
        let text = LinkEnrichmentService.meaningfulNoteText(fromRenderedBody: rendered)
        #expect(text == """
        Deck project
        - price out composite boards
        - call the county about permits
        - measure the footprint this weekend
        """)
    }

    @Test("Short leftovers below the threshold do not count as content")
    func shortLeftoversRejected() {
        // 40 chars is the bar; a title-sized fragment must not clobber the body.
        let rendered = "iCloud\nNotes\nDeck project"
        #expect(LinkEnrichmentService.meaningfulNoteText(fromRenderedBody: rendered) == nil)
    }

    @Test("Threshold is strict: exactly the minimum is still too short")
    func thresholdBoundary() {
        let exactly = String(repeating: "a", count: LinkEnrichmentService.minimumMeaningfulCharacters)
        #expect(LinkEnrichmentService.meaningfulNoteText(fromRenderedBody: exactly) == nil)
        let oneMore = exactly + "b"
        #expect(LinkEnrichmentService.meaningfulNoteText(fromRenderedBody: oneMore) == oneMore)
    }

    @Test("Chrome matching is whole-line: prose mentioning Notes is kept")
    func chromeMatchIsWholeLine() {
        let rendered = "Move everything out of Apple Notes\ninto one place before the kitchen demo starts"
        let text = LinkEnrichmentService.meaningfulNoteText(fromRenderedBody: rendered)
        #expect(text == rendered)
    }
}
