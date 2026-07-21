import Foundation
import SwiftData
import Testing
@testable import IdeaSpaceCore

@MainActor
@Suite("Capture service")
struct CaptureServiceTests {
    private func makeContext() throws -> ModelContext {
        ModelContext(try Persistence.modelContainer(inMemory: true))
    }

    @Test("Text capture creates an inbox idea with trimmed body")
    func textCapture() throws {
        let context = try makeContext()
        let service = CaptureService()

        let idea = try service.capture(.text("  Build a bookshelf  "), in: context)

        #expect(idea.status == .inbox)
        #expect(idea.source == .text)
        #expect(idea.title == nil)
        #expect(idea.bodyPlainText == "Build a bookshelf")
        #expect(try context.fetch(FetchDescriptor<Idea>()).count == 1)
    }

    @Test("Shared URL without text stores the absolute string and share source")
    func sharedURLCapture() throws {
        let context = try makeContext()
        let service = CaptureService()
        let url = try #require(URL(string: "https://example.com/plans"))

        let idea = try service.capture(.sharedURL(url, text: nil), in: context)

        #expect(idea.source == .share)
        #expect(idea.bodyPlainText == "https://example.com/plans")
    }

    @Test("Shared URL with text puts the text first and keeps the URL in the body")
    func sharedURLWithTextCapture() throws {
        let context = try makeContext()
        let service = CaptureService()
        let url = try #require(URL(string: "https://www.icloud.com/notes/09fJ3xkc"))
        let noteText = "Deck project\n- price out composite boards"

        let idea = try service.capture(.sharedURL(url, text: noteText), in: context)

        #expect(idea.source == .share)
        #expect(idea.bodyPlainText == noteText + "\nhttps://www.icloud.com/notes/09fJ3xkc")
        #expect(idea.bodyPlainText.hasPrefix(noteText))
        #expect(idea.bodyPlainText.contains(url.absoluteString))
    }

    @Test("Shared URL with whitespace-only text behaves like no text")
    func sharedURLBlankTextCapture() throws {
        let context = try makeContext()
        let service = CaptureService()
        let url = try #require(URL(string: "https://example.com/plans"))

        let idea = try service.capture(.sharedURL(url, text: "  \n "), in: context)

        #expect(idea.bodyPlainText == "https://example.com/plans")
    }

    @Test("Photo capture stores compressed, downscaled, decodable data")
    func photoCapture() throws {
        let context = try makeContext()
        let service = CaptureService()
        let source = try CaptureTestSupport.makeLargePNG(side: 2600)

        let idea = try service.capture(.photo(imageData: source, caption: "Kitchen wall"), in: context)

        #expect(idea.source == .photo)
        #expect(idea.bodyPlainText == "Kitchen wall")

        let attachment = try #require(idea.attachments?.first)
        #expect(attachment.type == .photo)
        #expect(attachment.caption == "Kitchen wall")

        let stored = try #require(attachment.data)
        #expect(!stored.isEmpty)
        #expect(stored.count < source.count)

        let dimensions = try #require(CaptureTestSupport.pixelDimensions(of: stored))
        #expect(max(dimensions.width, dimensions.height) <= ImageProcessor.maxPixelSize)
    }

    @Test("Photo capture without a caption falls back to the placeholder body")
    func photoCaptureNoCaption() throws {
        let context = try makeContext()
        let service = CaptureService()
        let source = try CaptureTestSupport.makeLargePNG(side: 1200)

        let idea = try service.capture(.sharedImage(imageData: source), in: context)

        #expect(idea.source == .share)
        #expect(idea.bodyPlainText == "Photo idea")
        #expect(idea.attachments?.first?.caption == nil)
    }

    @Test("Voice capture moves the recording and sets a future expiry")
    func voiceCapture() throws {
        let context = try makeContext()
        let service = CaptureService()
        let recording = try CaptureTestSupport.makeTempRecording(ext: "m4a")

        let idea = try service.capture(.voice(recordingURL: recording), in: context)

        #expect(idea.source == .voice)
        #expect(idea.bodyPlainText == "Voice memo (transcribing…)")

        let attachment = try #require(idea.attachments?.first)
        #expect(attachment.type == .audio)
        #expect(attachment.data == nil)

        // Source file was moved, not copied.
        #expect(!FileManager.default.fileExists(atPath: recording.path))

        let filename = try #require(attachment.localFilename)
        #expect(filename.hasSuffix(".m4a"))
        let destination = Persistence.audioDirectory().appending(path: filename)
        #expect(FileManager.default.fileExists(atPath: destination.path))

        let expiresAt = try #require(attachment.expiresAt)
        #expect(expiresAt > .now)

        try? FileManager.default.removeItem(at: destination)
    }
}
