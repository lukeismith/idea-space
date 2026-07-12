import Foundation
import SwiftData

/// Sweeps expired voice recordings (design §2.4). Runs on app launch. Deletes
/// the on-disk audio file and clears the file pointer + expiry, but keeps the
/// Attachment row and its transcript — only the audio blob has a 30-day life,
/// the transcript is permanent. Idempotent; a missing file is not an error.
public enum AudioCleanup {
    @MainActor
    public static func sweep(context: ModelContext, now: Date = .now) throws {
        let audioTypeRaw = AttachmentType.audio.rawValue
        let descriptor = FetchDescriptor<Attachment>(
            predicate: #Predicate { $0.typeRaw == audioTypeRaw }
        )
        let audioAttachments = try context.fetch(descriptor)
        let audioDirectory = Persistence.audioDirectory()

        var didChange = false
        for attachment in audioAttachments {
            guard let expiresAt = attachment.expiresAt, expiresAt <= now else { continue }
            if let filename = attachment.localFilename {
                let fileURL = audioDirectory.appending(path: filename)
                try? FileManager.default.removeItem(at: fileURL)
            }
            attachment.localFilename = nil
            attachment.expiresAt = nil
            didChange = true
        }

        if didChange {
            try context.save()
        }
    }
}
