import AVFoundation
import PhotosUI
import SwiftData
import SwiftUI
import IdeaSpaceCore

/// The zero-friction capture surface (charter §4, design §4). One sheet, three
/// modalities behind a segmented control; every path funnels through
/// `CaptureService`. Presented by the app shell — the public name and `init()`
/// are frozen; the body is not.
public struct CaptureSheetView: View {
    public init() {}

    @Environment(AppEnvironment.self) private var env
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    private enum Modality: String, CaseIterable, Identifiable {
        case text, voice, photo
        var id: String { rawValue }
        var label: String {
            switch self {
            case .text: "Text"
            case .voice: "Voice"
            case .photo: "Photo"
            }
        }
    }

    @State private var modality: Modality = .text

    // Text
    @State private var text = ""
    @FocusState private var textFocused: Bool

    // Voice
    @State private var recorder = VoiceRecorder()

    // Photo
    @State private var pickerItem: PhotosPickerItem?
    @State private var imageData: Data?
    @State private var caption = ""
    @State private var showCamera = false

    private let capture = CaptureService()

    private var trimmedText: String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Capture mode", selection: $modality) {
                    ForEach(Modality.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .padding(Theme.Spacing.m)

                Divider()

                Group {
                    switch modality {
                    case .text: textCapture
                    case .voice: voiceCapture
                    case .photo: photoCapture
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(Theme.background)
            .navigationTitle("Capture")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .onChange(of: modality) { _, newValue in
                if newValue != .voice, recorder.isRecording { recorder.cancel() }
                textFocused = (newValue == .text)
            }
            .onDisappear {
                if recorder.isRecording { recorder.cancel() }
            }
        }
    }

    // MARK: - Text

    private var textCapture: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
                if trimmedText.isEmpty {
                    Text("What's the idea?")
                        .font(Theme.Font.body)
                        .foregroundStyle(Theme.tertiaryText)
                        .padding(.horizontal, Theme.Spacing.m + 5)
                        .padding(.vertical, Theme.Spacing.m + 8)
                        .allowsHitTesting(false)
                }
                TextEditor(text: $text)
                    .font(Theme.Font.body)
                    .focused($textFocused)
                    .scrollContentBackground(.hidden)
                    .padding(.horizontal, Theme.Spacing.s)
                    .padding(.vertical, Theme.Spacing.s)
            }

            HStack(spacing: Theme.Spacing.m) {
                Button("Save & add another") { saveText(addAnother: true) }
                    .font(Theme.Font.callout)
                    .disabled(trimmedText.isEmpty)

                Spacer()

                Button("Save") { saveText(addAnother: false) }
                    .font(Theme.Font.headline)
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
                    .disabled(trimmedText.isEmpty)
            }
            .padding(Theme.Spacing.m)
        }
        .onAppear { textFocused = true }
    }

    private func saveText(addAnother: Bool) {
        guard !trimmedText.isEmpty else { return }
        guard save(.text(trimmedText), source: .text) else { return }
        if addAnother {
            text = ""
            textFocused = true
        } else {
            dismiss()
        }
    }

    // MARK: - Voice

    private var voiceCapture: some View {
        VStack(spacing: Theme.Spacing.l) {
            Spacer()

            if recorder.phase == .denied {
                micDenied
            } else {
                VoiceLevelMeter(level: recorder.level, active: recorder.isRecording)
                    .frame(height: 56)

                Text(Self.timeString(recorder.elapsed))
                    .font(Theme.Font.numeric)
                    .monospacedDigit()
                    .foregroundStyle(recorder.isRecording ? Theme.primaryText : Theme.secondaryText)

                Button(action: toggleRecording) {
                    ZStack {
                        Circle()
                            .fill(recorder.isRecording ? Theme.warning : Theme.accent)
                            .frame(width: 84, height: 84)
                            .themeShadow(Theme.Shadows.floating)
                        Image(systemName: recorder.isRecording ? "stop.fill" : "mic.fill")
                            .font(.system(size: 30, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(recorder.isRecording ? "Stop recording" : "Start recording")

                Text(recorder.isRecording ? "Tap to stop and save" : "Tap to record a voice idea")
                    .font(Theme.Font.footnote)
                    .foregroundStyle(Theme.secondaryText)
            }

            Spacer()
        }
        .frame(maxWidth: .infinity)
        .padding(Theme.Spacing.l)
    }

    private var micDenied: some View {
        VStack(spacing: Theme.Spacing.m) {
            Image(systemName: "mic.slash")
                .font(.system(size: 40))
                .foregroundStyle(Theme.warning)
            Text("Microphone access is off")
                .font(Theme.Font.headline)
                .foregroundStyle(Theme.primaryText)
            Text("Turn on the microphone in Settings to record voice ideas. Your text and photo captures still work.")
                .font(Theme.Font.callout)
                .foregroundStyle(Theme.secondaryText)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
            .font(Theme.Font.headline)
            .buttonStyle(.borderedProminent)
            .tint(Theme.accent)
        }
    }

    private func toggleRecording() {
        if recorder.isRecording {
            guard let url = recorder.stop() else { return }
            guard save(.voice(recordingURL: url), source: .voice, then: { idea in
                VoiceTranscription.run(for: idea, container: modelContext.container)
            }) else { return }
            dismiss()
        } else {
            Task { await recorder.start() }
        }
    }

    private static func timeString(_ interval: TimeInterval) -> String {
        let total = Int(interval)
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    // MARK: - Photo

    private var photoCapture: some View {
        VStack(spacing: Theme.Spacing.l) {
            if let imageData, let image = UIImage(data: imageData) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 260)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))

                TextField("Add a caption (optional)", text: $caption, axis: .vertical)
                    .font(Theme.Font.body)
                    .lineLimit(1...3)
                    .padding(Theme.Spacing.m)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))

                Button("Choose a different photo") { clearPhoto() }
                    .font(Theme.Font.callout)
                    .foregroundStyle(Theme.accent)

                Spacer()

                Button("Save") { savePhoto() }
                    .font(Theme.Font.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Theme.Spacing.xs)
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
            } else {
                Spacer()
                Image(systemName: "photo.on.rectangle.angled")
                    .font(.system(size: 44))
                    .foregroundStyle(Theme.accent.opacity(0.7))
                Text("Capture the broken thing, the paint chip, the inspiration.")
                    .font(Theme.Font.callout)
                    .foregroundStyle(Theme.secondaryText)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 300)

                PhotosPicker(selection: $pickerItem, matching: .images, photoLibrary: .shared()) {
                    Label("Choose from library", systemImage: "photo.stack")
                        .font(Theme.Font.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, Theme.Spacing.xs)
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)

                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    Button { showCamera = true } label: {
                        Label("Take a photo", systemImage: "camera")
                            .font(Theme.Font.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, Theme.Spacing.xs)
                    }
                    .buttonStyle(.bordered)
                    .tint(Theme.accent)
                }
                Spacer()
            }
        }
        .padding(Theme.Spacing.l)
        .onChange(of: pickerItem) { _, newItem in
            guard let newItem else { return }
            Task { @MainActor in
                if let data = try? await newItem.loadTransferable(type: Data.self) {
                    imageData = data
                }
            }
        }
        .fullScreenCover(isPresented: $showCamera) {
            CameraPicker(imageData: $imageData)
                .ignoresSafeArea()
        }
    }

    private func savePhoto() {
        guard let imageData else { return }
        let trimmedCaption = caption.trimmingCharacters(in: .whitespacesAndNewlines)
        guard save(.photo(imageData: imageData, caption: trimmedCaption.isEmpty ? nil : trimmedCaption), source: .photo) else { return }
        // Enrich the new photo right away — share-extension captures are
        // covered by the scene-active sweep instead (Vision inside the
        // extension's memory budget is not worth the risk).
        ImageEnrichmentService.sweep(context: modelContext)
        dismiss()
    }

    private func clearPhoto() {
        imageData = nil
        pickerItem = nil
        caption = ""
    }

    // MARK: - Shared save path

    /// Runs one capture through `CaptureService`, fires the analytics event and
    /// the success haptic, and (optionally) a follow-up on the new idea. Returns
    /// false and buzzes a warning if the write throws so callers don't dismiss.
    @discardableResult
    private func save(_ input: CaptureInput, source: IdeaSource, then: ((Idea) -> Void)? = nil) -> Bool {
        do {
            let idea = try capture.capture(input, in: modelContext)
            env.analytics.track(.captureCreated(modality: source))
            Haptics.success()
            then?(idea)
            return true
        } catch {
            Haptics.warning()
            return false
        }
    }
}

/// Fires transcription after a voice capture without blocking the funnel
/// (design §4). Failure never loses the idea — the audio file and inbox entry
/// stay; only the "transcribing…" state resolves to a plain voice memo.
private enum VoiceTranscription {
    @MainActor
    static func run(for idea: Idea, container: ModelContainer) {
        let ideaID = idea.persistentModelID
        Task { @MainActor in
            let context = container.mainContext
            guard let idea = context.model(for: ideaID) as? Idea else { return }

            guard await TranscriptionService.requestAuthorization() else {
                finishUntranscribed(idea, in: context)
                return
            }
            guard let audio = idea.attachments?.first(where: { $0.type == .audio }),
                  let filename = audio.localFilename else { return }
            let fileURL = Persistence.audioDirectory().appending(path: filename)

            do {
                let transcript = try await TranscriptionService().transcribe(fileURL: fileURL)
                try TranscriptionService().applyTranscript(transcript, to: idea, in: context)
            } catch {
                finishUntranscribed(idea, in: context)
            }
        }
    }

    /// Resolves the "transcribing…" placeholder to a plain voice memo and stops
    /// the inbox shimmer, keeping the idea. `transcriptComplete` here means
    /// "no longer transcribing", not "succeeded".
    @MainActor
    private static func finishUntranscribed(_ idea: Idea, in context: ModelContext) {
        idea.bodyPlainText = "Voice memo"
        idea.attachments?.first(where: { $0.type == .audio })?.transcriptComplete = true
        try? context.save()
    }
}

/// A calm, symmetric bar meter driven by the recorder's average power.
private struct VoiceLevelMeter: View {
    let level: CGFloat
    let active: Bool

    private let weights: [CGFloat] = [0.35, 0.6, 0.85, 1.0, 0.85, 0.6, 0.35]

    var body: some View {
        HStack(spacing: Theme.Spacing.xs) {
            ForEach(weights.indices, id: \.self) { index in
                Capsule()
                    .fill(active ? Theme.accent : Theme.fill)
                    .frame(width: 5, height: barHeight(weights[index]))
            }
        }
        .animation(.easeOut(duration: 0.12), value: level)
        .accessibilityHidden(true)
    }

    private func barHeight(_ weight: CGFloat) -> CGFloat {
        let base: CGFloat = 6
        guard active else { return base }
        return base + level * 46 * weight
    }
}

#if DEBUG
#Preview("Capture") {
    let env = AppEnvironment.preview()
    CaptureSheetView()
        .environment(env)
        .modelContainer(env.modelContainer)
}
#endif
