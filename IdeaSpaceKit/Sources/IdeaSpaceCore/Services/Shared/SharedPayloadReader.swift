import Foundation

/// Pure translation from a raw share-sheet payload to a `CaptureInput`. Lives in
/// Core so the share extension stays a thin shell (design §4) and the mapping is
/// unit-testable without a running extension.
///
/// Precedence when several payloads arrive together (deterministic, documented):
///   1. URL + text — both are kept: `.sharedURL(url, text:)`. Apple Notes'
///      Collaborate share sends an icloud.com link alongside the note text;
///      dropping the text was the v1 Notes-import bug (v2 plan §W3).
///   2. text only  — `.sharedText`.
///   3. URL only   — `.sharedURL(url, text: nil)`.
///   4. image      — only when neither URL nor text is present.
/// Text is trimmed; empty/whitespace text and empty image data count as absent.
/// A payload with nothing usable yields `nil` (the caller just completes the
/// share with no save).
public enum SharedPayloadReader {

    public static func captureInput(
        text: String?,
        url: URL?,
        imageData: Data?
    ) -> CaptureInput? {
        let text = normalizedText(text)
        if let url {
            return .sharedURL(url, text: text)
        }
        if let text {
            return .sharedText(text)
        }
        if let imageData, !imageData.isEmpty {
            return .sharedImage(imageData: imageData)
        }
        return nil
    }

    /// Trimmed text, or `nil` when empty after trimming.
    static func normalizedText(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }
}
