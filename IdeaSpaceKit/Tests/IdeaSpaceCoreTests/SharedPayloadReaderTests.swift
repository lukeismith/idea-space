import Foundation
import Testing
@testable import IdeaSpaceCore

@Suite("SharedPayloadReader")
struct SharedPayloadReaderTests {

    @Test("URL wins over text and image")
    func urlWins() {
        let input = SharedPayloadReader.captureInput(
            text: "some caption",
            url: URL(string: "https://example.com")!,
            imageData: Data([0x1])
        )
        guard case .sharedURL(let url) = input else {
            Issue.record("expected .sharedURL, got \(String(describing: input))")
            return
        }
        #expect(url.absoluteString == "https://example.com")
    }

    @Test("Text wins over image when no URL")
    func textOverImage() {
        let input = SharedPayloadReader.captureInput(
            text: "  a note  ",
            url: nil,
            imageData: Data([0x1])
        )
        guard case .sharedText(let text) = input else {
            Issue.record("expected .sharedText, got \(String(describing: input))")
            return
        }
        #expect(text == "a note")  // trimmed
    }

    @Test("Image is used only when neither URL nor text present")
    func imageLast() {
        let input = SharedPayloadReader.captureInput(text: nil, url: nil, imageData: Data([0xAB]))
        guard case .sharedImage(let data) = input else {
            Issue.record("expected .sharedImage, got \(String(describing: input))")
            return
        }
        #expect(data == Data([0xAB]))
    }

    @Test("Whitespace-only text counts as absent, falls through to image")
    func blankTextFallsThrough() {
        let input = SharedPayloadReader.captureInput(text: "   \n ", url: nil, imageData: Data([0x2]))
        guard case .sharedImage = input else {
            Issue.record("expected .sharedImage, got \(String(describing: input))")
            return
        }
    }

    @Test("Empty image data counts as absent")
    func emptyImageIsAbsent() {
        let input = SharedPayloadReader.captureInput(text: nil, url: nil, imageData: Data())
        #expect(input == nil)
    }

    @Test("Nothing usable yields nil")
    func nothingYieldsNil() {
        #expect(SharedPayloadReader.captureInput(text: nil, url: nil, imageData: nil) == nil)
        #expect(SharedPayloadReader.captureInput(text: "", url: nil, imageData: nil) == nil)
    }
}
