import Foundation
import SwiftData
#if canImport(Speech)
import Speech
#endif

public enum TranscriptionError: Error, Sendable, Equatable {
    case unavailable
    case notAuthorized
    case recognitionFailed(String)
    case noSpeechDetected
}

/// On-device voice transcription (design §4). Transcription runs off the main
/// actor; only `applyTranscript` (which mutates SwiftData models) is pinned to
/// the main actor.
///
/// API-shape note: the iOS 26 `SpeechAnalyzer` / `SpeechTranscriber` surface is
/// on the week-1 ✓verify list. To keep the module compiling everywhere and
/// degrading gracefully, the SFSpeechRecognizer file-recognition path is
/// primary; `transcribeWithSpeechAnalyzer` is the clearly-marked seam where the
/// newer API plugs in once its exact shape is confirmed.
public final class TranscriptionService {
    public init() {}

    public static var isAvailable: Bool {
        #if canImport(Speech)
        return SFSpeechRecognizer()?.isAvailable ?? false
        #else
        return false
        #endif
    }

    /// Wraps the callback-based Speech authorization request.
    public static func requestAuthorization() async -> Bool {
        #if canImport(Speech)
        let status = await withCheckedContinuation { (continuation: CheckedContinuation<SFSpeechRecognizerAuthorizationStatus, Never>) in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        return status == .authorized
        #else
        return false
        #endif
    }

    public func transcribe(fileURL: URL) async throws -> String {
        #if canImport(Speech)
        // Seam for the iOS 26 SpeechAnalyzer/SpeechTranscriber path. Returns nil
        // today so we fall through to the proven SFSpeechRecognizer path below.
        if let transcript = try await transcribeWithSpeechAnalyzer(fileURL: fileURL) {
            return transcript
        }
        return try await transcribeWithSpeechRecognizer(fileURL: fileURL)
        #else
        throw TranscriptionError.unavailable
        #endif
    }

    /// Persists a finished transcript: fills `transcript`, replaces the
    /// "transcribing…" placeholder body, and marks the audio attachment done.
    @MainActor
    public func applyTranscript(
        _ transcript: String,
        to idea: Idea,
        in context: ModelContext
    ) throws {
        idea.transcript = transcript
        idea.bodyPlainText = transcript
        if let audio = idea.attachments?.first(where: { $0.type == .audio }) {
            audio.transcriptComplete = true
        }
        try context.save()
    }

    #if canImport(Speech)
    /// Placeholder for the iOS 26 SpeechAnalyzer/SpeechTranscriber path. Kept as
    /// an explicit seam (returns nil) until the API surface is verified — see
    /// the type-level note. Wiring it here requires no change to callers.
    private func transcribeWithSpeechAnalyzer(fileURL: URL) async throws -> String? {
        return nil
    }

    private func transcribeWithSpeechRecognizer(fileURL: URL) async throws -> String {
        guard let recognizer = SFSpeechRecognizer(), recognizer.isAvailable else {
            throw TranscriptionError.unavailable
        }
        let request = SFSpeechURLRecognitionRequest(url: fileURL)
        request.shouldReportPartialResults = false
        if recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        }

        return try await withCheckedThrowingContinuation { continuation in
            let box = ContinuationBox(continuation)
            recognizer.recognitionTask(with: request) { result, error in
                // The handler must retain the recognizer: ARC may otherwise
                // release it right after `recognitionTask` returns (last use),
                // which cancels the in-flight recognition.
                _ = recognizer
                if let error {
                    box.resume(throwing: TranscriptionError.recognitionFailed(error.localizedDescription))
                    return
                }
                guard let result, result.isFinal else { return }
                let transcript = result.bestTranscription.formattedString
                if transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    box.resume(throwing: TranscriptionError.noSpeechDetected)
                } else {
                    box.resume(returning: transcript)
                }
            }
        }
    }

    /// Guards a checked continuation against the multi-callback nature of
    /// `recognitionTask` — a second resume would trap.
    private final class ContinuationBox<T: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var isResumed = false
        private let continuation: CheckedContinuation<T, Error>

        init(_ continuation: CheckedContinuation<T, Error>) {
            self.continuation = continuation
        }

        func resume(returning value: T) {
            lock.lock(); defer { lock.unlock() }
            guard !isResumed else { return }
            isResumed = true
            continuation.resume(returning: value)
        }

        func resume(throwing error: Error) {
            lock.lock(); defer { lock.unlock() }
            guard !isResumed else { return }
            isResumed = true
            continuation.resume(throwing: error)
        }
    }
    #endif
}
