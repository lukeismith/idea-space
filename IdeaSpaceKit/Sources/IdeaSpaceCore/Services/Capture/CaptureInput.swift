import Foundation

/// One funnel entry for every capture modality (design §4). Value type so it
/// crosses task/actor boundaries; the store-touching work happens in
/// `CaptureService` on the main actor.
public enum CaptureInput: Sendable {
    case text(String)
    case voice(recordingURL: URL)
    case photo(imageData: Data, caption: String?)
    case sharedText(String)
    /// A shared link, optionally with accompanying text (Notes' Collaborate
    /// share hands over both — the text is the note content and must survive).
    case sharedURL(URL, text: String?)
    case sharedImage(imageData: Data)
}
