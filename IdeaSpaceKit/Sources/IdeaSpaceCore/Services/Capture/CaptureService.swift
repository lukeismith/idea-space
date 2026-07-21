import Foundation
import SwiftData

/// The single capture funnel (design §4). Every path lands an `Idea` with
/// `status == .inbox`, the right `IdeaSource`, and saves the context. Touches
/// SwiftData models, so it lives on the main actor.
@MainActor
public final class CaptureService {
    /// Placeholder body shown in the Inbox while transcription runs.
    static let voicePlaceholder = "Voice memo (transcribing…)"
    /// Body fallback when a photo capture carries no caption.
    static let photoBodyFallback = "Photo idea"
    /// Voice recordings expire (and are swept) 30 days after capture (design §2.4).
    static let audioRetentionDays = 30

    public init() {}

    @discardableResult
    public func capture(_ input: CaptureInput, in context: ModelContext) throws -> Idea {
        let idea = try makeIdea(for: input, in: context)
        idea.status = .inbox
        do {
            try context.save()
        } catch {
            // A failed save must not strand a voice recording: the file was
            // already moved into the audio directory, so put it back where the
            // caller can retry from, and withdraw the pending inserts.
            unwindFailedCapture(of: idea, input: input, in: context)
            throw error
        }
        return idea
    }

    private func unwindFailedCapture(of idea: Idea, input: CaptureInput, in context: ModelContext) {
        if case .voice(let recordingURL) = input,
           let filename = idea.attachments?.first(where: { $0.type == .audio })?.localFilename {
            let stored = Persistence.audioDirectory().appending(path: filename)
            try? FileManager.default.moveItem(at: stored, to: recordingURL)
        }
        for attachment in idea.attachments ?? [] {
            context.delete(attachment)
        }
        context.delete(idea)
    }

    private func makeIdea(for input: CaptureInput, in context: ModelContext) throws -> Idea {
        switch input {
        case .text(let text):
            return insertTextIdea(source: .text, body: Self.trimmed(text), in: context)
        case .sharedText(let text):
            return insertTextIdea(source: .share, body: Self.trimmed(text), in: context)
        case .sharedURL(let url, let text):
            // Text first (it is the content, e.g. a shared note); the URL stays
            // in the body so link enrichment and remediation can still find it.
            let body: String
            if let text = text.flatMap(Self.nonEmpty) {
                body = text + "\n" + url.absoluteString
            } else {
                body = url.absoluteString
            }
            return insertTextIdea(source: .share, body: body, in: context)
        case .photo(let imageData, let caption):
            return try insertPhotoIdea(source: .photo, imageData: imageData, caption: caption, in: context)
        case .sharedImage(let imageData):
            return try insertPhotoIdea(source: .share, imageData: imageData, caption: nil, in: context)
        case .voice(let recordingURL):
            return try insertVoiceIdea(recordingURL: recordingURL, in: context)
        }
    }

    private func insertTextIdea(source: IdeaSource, body: String, in context: ModelContext) -> Idea {
        let idea = Idea(source: source, bodyPlainText: body)
        context.insert(idea)
        return idea
    }

    private func insertPhotoIdea(
        source: IdeaSource,
        imageData: Data,
        caption: String?,
        in context: ModelContext
    ) throws -> Idea {
        let compressed = try ImageProcessor.compress(imageData)
        let trimmedCaption = caption.flatMap(Self.nonEmpty)

        let idea = Idea(source: source, bodyPlainText: trimmedCaption ?? Self.photoBodyFallback)
        context.insert(idea)

        let attachment = Attachment(type: .photo)
        attachment.data = compressed
        attachment.caption = trimmedCaption
        attachment.idea = idea
        context.insert(attachment)
        return idea
    }

    private func insertVoiceIdea(recordingURL: URL, in context: ModelContext) throws -> Idea {
        let ext = recordingURL.pathExtension
        let filename = ext.isEmpty ? UUID().uuidString : "\(UUID().uuidString).\(ext)"
        let destination = Persistence.audioDirectory().appending(path: filename)
        try FileManager.default.moveItem(at: recordingURL, to: destination)

        let idea = Idea(source: .voice, bodyPlainText: Self.voicePlaceholder)
        context.insert(idea)

        let attachment = Attachment(type: .audio)
        attachment.localFilename = filename
        attachment.expiresAt = Calendar.current.date(
            byAdding: .day, value: Self.audioRetentionDays, to: .now
        ) ?? Date.now.addingTimeInterval(Double(Self.audioRetentionDays) * 86_400)
        attachment.idea = idea
        context.insert(attachment)
        return idea
    }

    private static func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func nonEmpty(_ text: String) -> String? {
        let trimmed = trimmed(text)
        return trimmed.isEmpty ? nil : trimmed
    }
}
