import Foundation

/// One funnel entry for every capture modality (design §4). Value type so it
/// crosses task/actor boundaries; the store-touching work happens in
/// `CaptureService` on the main actor.
public enum CaptureInput: Sendable {
    case text(String)
    case voice(recordingURL: URL)
    case photo(imageData: Data, caption: String?)
    case sharedText(String)
    case sharedURL(URL)
    case sharedImage(imageData: Data)
}
