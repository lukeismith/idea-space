import Foundation
import Testing
@testable import IdeaSpaceCore

@Suite("IdeaLinkClassifier")
struct IdeaLinkClassifierTests {

    // MARK: - Shared-note link detection

    @Test("iCloud note links are detected", arguments: [
        "https://www.icloud.com/notes/09fJ3xkc#Deck_project",
        "https://icloud.com/notes/09fJ3xkc",
        "https://share.icloud.com/notes/09fJ3xkc",
        "https://beta.icloud.com/notes/09fJ3xkc",
        "http://www.icloud.com/notes/09fJ3xkc",
        "https://WWW.ICLOUD.COM/Notes/09fJ3xkc",
        "https://www.icloud.com/notes",
    ])
    func detectsNoteLinks(string: String) {
        let url = URL(string: string)!
        #expect(IdeaLinkClassifier.isSharedNoteLink(url))
    }

    @Test("Non-note and non-iCloud links are not detected", arguments: [
        "https://www.icloud.com/photos/0abc",
        "https://www.icloud.com/pages/0abc",
        "https://www.icloud.com",
        "https://icloud.com/notestuff/0abc",
        "https://example.com/notes/0abc",
        "https://myicloud.com/notes/0abc",
        "https://icloud.com.evil.com/notes/0abc",
        "https://www.icloud.com/find?q=notes",
        "ftp://www.icloud.com/notes/0abc",
        "file:///notes/0abc",
    ])
    func rejectsNonNoteLinks(string: String) {
        let url = URL(string: string)!
        #expect(!IdeaLinkClassifier.isSharedNoteLink(url))
    }

    // MARK: - extractURL(fromBody:)

    @Test("Extracts the trailing URL line from a url+text body")
    func extractsTrailingURL() {
        let body = "Deck project\n- price out boards\nhttps://www.icloud.com/notes/09fJ3xkc#Deck_project"
        let url = IdeaLinkClassifier.extractURL(fromBody: body)
        #expect(url?.absoluteString == "https://www.icloud.com/notes/09fJ3xkc#Deck_project")
    }

    @Test("Bare-link body extracts its own URL")
    func extractsBareLink() {
        let url = IdeaLinkClassifier.extractURL(fromBody: "  https://example.com/a?b=1  ")
        #expect(url?.absoluteString == "https://example.com/a?b=1")
    }

    @Test("Last parsing line wins when several lines are URLs")
    func lastURLWins() {
        let body = "https://first.example.com\nhttps://second.example.com"
        #expect(IdeaLinkClassifier.extractURL(fromBody: body)?.host() == "second.example.com")
    }

    @Test("Skips trailing non-URL lines to find the URL above them")
    func skipsTrailingProse() {
        let body = "https://example.com/plan\nremember to call Sam"
        #expect(IdeaLinkClassifier.extractURL(fromBody: body)?.absoluteString == "https://example.com/plan")
    }

    @Test("A URL embedded mid-sentence does not count", arguments: [
        "see https://example.com today",
        "check example.com later",
        "no links here at all",
        "",
        "ftp://example.com/files",
    ])
    func rejectsEmbeddedOrMissingURLs(body: String) {
        #expect(IdeaLinkClassifier.extractURL(fromBody: body) == nil)
    }

    // MARK: - isBareLink(body:)

    @Test("Bare links (with surrounding whitespace) are bare", arguments: [
        "https://www.icloud.com/notes/09fJ3xkc#Deck_project",
        "  https://example.com/path?q=1 \n",
        "http://example.com",
    ])
    func bareLinks(body: String) {
        #expect(IdeaLinkClassifier.isBareLink(body: body))
    }

    @Test("Anything beyond one URL is not bare", arguments: [
        "Deck project\nhttps://www.icloud.com/notes/09fJ3xkc",
        "https://example.com\nmore words",
        "https://first.example.com\nhttps://second.example.com",
        "https://example.com extra",
        "Deck project",
        "example.com",
        "https://",
        "",
        "   \n ",
    ])
    func nonBareBodies(body: String) {
        #expect(!IdeaLinkClassifier.isBareLink(body: body))
    }

    // MARK: - Capture-shape round trip

    @Test("The exact body CaptureService writes for url+text round-trips")
    func captureShapeRoundTrip() {
        // Wave A: for url+text captures, bodyPlainText == text + "\n" + url.
        let noteText = "Deck project\n- price out composite boards"
        let link = "https://www.icloud.com/notes/09fJ3xkc"
        let body = noteText + "\n" + link

        #expect(!IdeaLinkClassifier.isBareLink(body: body))
        let url = IdeaLinkClassifier.extractURL(fromBody: body)
        #expect(url?.absoluteString == link)
        #expect(url.map(IdeaLinkClassifier.isSharedNoteLink) == true)
    }
}
