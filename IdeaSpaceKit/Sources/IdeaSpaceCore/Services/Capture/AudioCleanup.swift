import Foundation
import SwiftData

/// Sweeps expired voice recordings (design §2.4). Runs on app launch. Deletes
/// the on-disk audio file and clears the file pointer + expiry, but keeps the
/// Attachment row and its transcript — only the audio blob has a 30-day life,
/// the transcript is permanent. Idempotent; a missing file is not an error.
///
/// Also removes orphaned files — audio no longer referenced by any Attachment
/// row (e.g. the row was cascade-deleted with its idea, which never touches the
/// file). Orphans are only removed once older than the retention window, so a
/// sweep can never race a capture that has written its file but not yet saved
/// its row.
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

        let referenced = Set(audioAttachments.compactMap(\.localFilename))
        removeOrphanedFiles(in: audioDirectory, referenced: referenced, now: now)
    }

    /// Deletes unreferenced files older than the retention window. Files whose
    /// age can't be determined are left alone.
    @MainActor
    private static func removeOrphanedFiles(in directory: URL, referenced: Set<String>, now: Date) {
        guard let cutoff = Calendar.current.date(
            byAdding: .day, value: -CaptureService.audioRetentionDays, to: now
        ) else { return }
        let fileManager = FileManager.default
        guard let contents = try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey]
        ) else { return }

        for fileURL in contents {
            guard !referenced.contains(fileURL.lastPathComponent) else { continue }
            guard let values = try? fileURL.resourceValues(
                forKeys: [.contentModificationDateKey, .isDirectoryKey]
            ), values.isDirectory != true, let modified = values.contentModificationDate,
                  modified < cutoff else { continue }
            try? fileManager.removeItem(at: fileURL)
        }
    }
}
