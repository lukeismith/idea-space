import Foundation
import SwiftData
import Testing
@testable import IdeaSpaceCore

@MainActor
@Suite("Audio cleanup")
struct AudioCleanupTests {
    private func makeContext() throws -> ModelContext {
        ModelContext(try Persistence.modelContainer(inMemory: true))
    }

    /// Writes a placeholder audio file and returns its filename.
    private func writeAudioFile() throws -> String {
        let filename = "\(UUID().uuidString).m4a"
        let url = Persistence.audioDirectory().appending(path: filename)
        try Data(repeating: 0xCD, count: 512).write(to: url)
        return filename
    }

    @Test("Sweep removes expired file, clears pointers, preserves transcript")
    func sweepExpired() throws {
        let context = try makeContext()
        let now = Date.now

        let idea = Idea(source: .voice, bodyPlainText: "Fix the gate", transcript: "Fix the gate")
        context.insert(idea)
        let filename = try writeAudioFile()
        let attachment = Attachment(type: .audio)
        attachment.localFilename = filename
        attachment.expiresAt = now.addingTimeInterval(-60)
        attachment.transcriptComplete = true
        attachment.idea = idea
        context.insert(attachment)
        try context.save()

        let fileURL = Persistence.audioDirectory().appending(path: filename)
        #expect(FileManager.default.fileExists(atPath: fileURL.path))

        try AudioCleanup.sweep(context: context, now: now)

        #expect(!FileManager.default.fileExists(atPath: fileURL.path))
        #expect(attachment.localFilename == nil)
        #expect(attachment.expiresAt == nil)
        // Attachment row + transcript survive.
        #expect(attachment.transcriptComplete == true)
        #expect(idea.transcript == "Fix the gate")
        #expect(try context.fetch(FetchDescriptor<IdeaSpaceCore.Attachment>()).count == 1)
    }

    @Test("Sweep leaves unexpired recordings untouched")
    func sweepUnexpired() throws {
        let context = try makeContext()
        let now = Date.now

        let idea = Idea(source: .voice, bodyPlainText: "Voice memo (transcribing…)")
        context.insert(idea)
        let filename = try writeAudioFile()
        let attachment = Attachment(type: .audio)
        attachment.localFilename = filename
        attachment.expiresAt = now.addingTimeInterval(60)
        attachment.idea = idea
        context.insert(attachment)
        try context.save()

        try AudioCleanup.sweep(context: context, now: now)

        let fileURL = Persistence.audioDirectory().appending(path: filename)
        #expect(FileManager.default.fileExists(atPath: fileURL.path))
        #expect(attachment.localFilename == filename)
        #expect(attachment.expiresAt != nil)

        try? FileManager.default.removeItem(at: fileURL)
    }

    @Test("Sweep is idempotent and safe when the file is already gone")
    func sweepIsIdempotent() throws {
        let context = try makeContext()
        let now = Date.now

        let idea = Idea(source: .voice, bodyPlainText: "Note", transcript: "Note")
        context.insert(idea)
        let filename = try writeAudioFile()
        let attachment = Attachment(type: .audio)
        attachment.localFilename = filename
        attachment.expiresAt = now.addingTimeInterval(-60)
        attachment.idea = idea
        context.insert(attachment)
        try context.save()

        // Delete the file out from under the sweep — must not throw.
        try FileManager.default.removeItem(
            at: Persistence.audioDirectory().appending(path: filename)
        )

        try AudioCleanup.sweep(context: context, now: now)
        try AudioCleanup.sweep(context: context, now: now)

        #expect(attachment.localFilename == nil)
        #expect(attachment.expiresAt == nil)
        #expect(idea.transcript == "Note")
    }
}
