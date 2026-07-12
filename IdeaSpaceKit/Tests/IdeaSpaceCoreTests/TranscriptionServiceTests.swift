import Foundation
import SwiftData
import Testing
@testable import IdeaSpaceCore

// Logic-only: never requires speech authorization or a live recognizer.
@MainActor
@Suite("Transcription service")
struct TranscriptionServiceTests {
    private func makeContext() throws -> ModelContext {
        ModelContext(try Persistence.modelContainer(inMemory: true))
    }

    @Test("applyTranscript fills transcript, replaces placeholder, marks audio done")
    func applyTranscript() throws {
        let context = try makeContext()

        let idea = Idea(source: .voice, bodyPlainText: CaptureService.voicePlaceholder)
        context.insert(idea)
        let attachment = Attachment(type: .audio)
        attachment.localFilename = "recording.m4a"
        attachment.idea = idea
        context.insert(attachment)
        try context.save()

        try TranscriptionService().applyTranscript(
            "Move the compost bin behind the shed", to: idea, in: context
        )

        #expect(idea.transcript == "Move the compost bin behind the shed")
        #expect(idea.bodyPlainText == "Move the compost bin behind the shed")
        #expect(attachment.transcriptComplete == true)
    }

    @Test("applyTranscript succeeds even without an audio attachment")
    func applyTranscriptNoAttachment() throws {
        let context = try makeContext()
        let idea = Idea(source: .voice, bodyPlainText: CaptureService.voicePlaceholder)
        context.insert(idea)
        try context.save()

        try TranscriptionService().applyTranscript("Just text", to: idea, in: context)

        #expect(idea.transcript == "Just text")
        #expect(idea.bodyPlainText == "Just text")
    }
}
