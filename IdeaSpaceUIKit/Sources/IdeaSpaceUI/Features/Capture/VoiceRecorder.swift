import AVFoundation
import Foundation
import SwiftUI

/// Drives one voice capture: mic permission, an `AVAudioRecorder` writing a
/// temporary `.m4a`, and a live elapsed-time + level meter. Main-actor because
/// the recorder and its meters are only ever touched from the view.
@MainActor
@Observable
final class VoiceRecorder {
    enum Phase: Equatable { case idle, recording, denied }

    private(set) var phase: Phase = .idle
    private(set) var elapsed: TimeInterval = 0
    /// Normalized 0...1 average power, for the level indicator.
    private(set) var level: CGFloat = 0

    private var recorder: AVAudioRecorder?
    private var recordingURL: URL?
    private var meterTask: Task<Void, Never>?

    var isRecording: Bool { phase == .recording }

    /// Requests permission if needed, then begins recording. Sets `.denied`
    /// (surfaced as an inline message) when the mic is off.
    func start() async {
        switch AVAudioApplication.shared.recordPermission {
        case .denied:
            phase = .denied
            return
        case .undetermined:
            let granted = await withCheckedContinuation { continuation in
                AVAudioApplication.requestRecordPermission { continuation.resume(returning: $0) }
            }
            guard granted else { phase = .denied; return }
        default:
            break
        }

        let url = FileManager.default.temporaryDirectory
            .appending(path: "capture-\(UUID().uuidString).m4a")
        // Session activation and recorder start are blocking IPC to the audio
        // server — a wedged server would freeze the whole app (and its
        // accessibility tree) if these ran on the main actor. Off-main, the
        // worst case degrades to "recording never engaged" with a live UI.
        guard let recorder = await Self.activateAndRecord(at: url) else {
            phase = .idle
            return
        }
        self.recorder = recorder
        self.recordingURL = url
        self.elapsed = 0
        self.phase = .recording
        startMetering()
    }

    /// Wrapper that carries the (non-Sendable, but internally thread-safe)
    /// recorder across the detached-task boundary.
    private struct RecorderBox: @unchecked Sendable {
        let recorder: AVAudioRecorder
    }

    private nonisolated static func activateAndRecord(at url: URL) async -> AVAudioRecorder? {
        let box = await Task.detached(priority: .userInitiated) { () -> RecorderBox? in
            do {
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.playAndRecord, mode: .default)
                try session.setActive(true)
                let settings: [String: Any] = [
                    AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
                    AVSampleRateKey: 44_100,
                    AVNumberOfChannelsKey: 1,
                    AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
                ]
                let recorder = try AVAudioRecorder(url: url, settings: settings)
                recorder.isMeteringEnabled = true
                return recorder.record() ? RecorderBox(recorder: recorder) : nil
            } catch {
                return nil
            }
        }.value
        return box?.recorder
    }

    /// Stops recording and returns the finished file URL (nil if nothing was
    /// captured). The caller hands the URL to `CaptureService`, which moves the
    /// file into the audio directory.
    func stop() -> URL? {
        meterTask?.cancel()
        meterTask = nil
        recorder?.stop()
        recorder = nil
        level = 0
        phase = .idle
        // Deactivation is the same blocking IPC — fire-and-forget off-main.
        Task.detached(priority: .utility) {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
        let url = recordingURL
        recordingURL = nil
        return url
    }

    /// Aborts an in-flight recording and deletes the temp file (e.g. the sheet
    /// is dismissed mid-record).
    func cancel() {
        if let url = stop() {
            try? FileManager.default.removeItem(at: url)
        }
        elapsed = 0
    }

    private func startMetering() {
        meterTask?.cancel()
        meterTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self, let recorder = self.recorder, recorder.isRecording else { break }
                recorder.updateMeters()
                let power = recorder.averagePower(forChannel: 0) // dBFS, roughly -60...0
                self.level = CGFloat(max(0, min(1, (power + 55) / 55)))
                self.elapsed = recorder.currentTime
                try? await Task.sleep(for: .milliseconds(70))
            }
        }
    }
}
