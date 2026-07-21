import SwiftData
import SwiftUI
import IdeaSpaceCore

/// Inspector for the on-device enrichment record of one photo attachment:
/// everything the Vision pipeline learned, a raw-JSON view, and a re-run
/// affordance for pipeline verification. If the attachment hasn't been
/// visited yet, the pipeline runs on appear — opening the inspector is
/// enough to see fresh metadata while testing with real imports.
public struct ImageEnrichmentDetailView: View {
    let attachment: Attachment

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var isRunning = false

    public init(attachment: Attachment) {
        self.attachment = attachment
    }

    public var body: some View {
        NavigationStack {
            List {
                previewSection
                if let metadata = attachment.enrichment {
                    summarySection(metadata)
                    classificationSection(metadata)
                    textSection(metadata)
                    detectionSection(metadata)
                    technicalSection(metadata)
                    rawJSONSection
                } else {
                    analyzingSection
                }
                rerunSection
            }
            .navigationTitle("Image details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task { await runIfNeeded() }
        }
        .accessibilityIdentifier("imageDetails.sheet")
    }

    // MARK: - Sections

    private var previewSection: some View {
        Section {
            HStack {
                Spacer()
                if let data = attachment.data, let image = UIImage(data: data) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxHeight: 180)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
                } else {
                    Image(systemName: "photo")
                        .font(.system(size: 44))
                        .foregroundStyle(Theme.secondaryText)
                }
                Spacer()
            }
            .listRowBackground(Color.clear)
        }
    }

    private var analyzingSection: some View {
        Section {
            HStack(spacing: Theme.Spacing.s) {
                if isRunning { ProgressView() }
                Text(isRunning ? "Analyzing on-device…" : "Not analyzed yet.")
                    .font(Theme.Font.subheadline)
                    .foregroundStyle(Theme.secondaryText)
            }
        }
    }

    private func summarySection(_ metadata: ImageEnrichmentMetadata) -> some View {
        Section("Summary") {
            if let overview = metadata.generatedOverview {
                // Generative overview leads; the deterministic digest is demoted
                // to a caption underneath so the Vision detail is still visible.
                VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                    Text(overview)
                        .font(Theme.Font.body)
                    Text("✨ On-device AI description")
                        .font(Theme.Font.caption)
                        .foregroundStyle(Theme.secondaryText)
                    if let summary = metadata.summary {
                        Text(summary)
                            .font(Theme.Font.caption)
                            .foregroundStyle(Theme.secondaryText)
                    }
                }
            } else {
                Text(metadata.summary ?? "No summary.")
                    .font(Theme.Font.body)
            }
            if metadata.status == .failed {
                Label("Enrichment failed for this image", systemImage: "exclamationmark.triangle")
                    .font(Theme.Font.footnote)
                    .foregroundStyle(.orange)
            }
        }
    }

    @ViewBuilder
    private func classificationSection(_ metadata: ImageEnrichmentMetadata) -> some View {
        if !metadata.labels.isEmpty {
            Section("Scene classification") {
                ForEach(metadata.labels, id: \.identifier) { label in
                    confidenceRow(name: label.displayName, confidence: label.confidence)
                }
            }
        }
    }

    @ViewBuilder
    private func textSection(_ metadata: ImageEnrichmentMetadata) -> some View {
        if let text = metadata.recognizedText {
            Section("Recognized text") {
                Text(text)
                    .font(Theme.Font.footnote)
                    .textSelection(.enabled)
            }
        }
    }

    @ViewBuilder
    private func detectionSection(_ metadata: ImageEnrichmentMetadata) -> some View {
        let hasDetections = !metadata.animalLabels.isEmpty
            || !metadata.barcodes.isEmpty
            || (metadata.faceCount ?? 0) > 0
            || (metadata.humanCount ?? 0) > 0
        if hasDetections {
            Section("Detections") {
                if let faces = metadata.faceCount, faces > 0 {
                    LabeledContent("Faces", value: "\(faces)")
                }
                if let humans = metadata.humanCount, humans > 0 {
                    LabeledContent("People", value: "\(humans)")
                }
                ForEach(metadata.animalLabels, id: \.identifier) { label in
                    confidenceRow(name: "Animal: " + label.displayName, confidence: label.confidence)
                }
                ForEach(Array(metadata.barcodes.enumerated()), id: \.offset) { _, barcode in
                    VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                        LabeledContent("Barcode", value: barcode.symbology)
                        if let payload = barcode.payload {
                            Text(payload)
                                .font(Theme.Font.footnote)
                                .foregroundStyle(Theme.secondaryText)
                                .textSelection(.enabled)
                        }
                    }
                }
            }
        }
    }

    private func technicalSection(_ metadata: ImageEnrichmentMetadata) -> some View {
        Section("Technical") {
            if let width = metadata.pixelWidth, let height = metadata.pixelHeight {
                LabeledContent("Dimensions", value: "\(width) × \(height) px")
            }
            if let format = metadata.storedFormat {
                LabeledContent("Stored format", value: format)
            }
            if let score = metadata.aestheticsScore {
                LabeledContent("Aesthetics score", value: score.formatted(.number.precision(.fractionLength(2))))
            }
            if let isUtility = metadata.isUtilityImage {
                LabeledContent("Kind", value: isUtility ? "Screenshot / document" : "Photo")
            }
            if let featurePrint = metadata.featurePrint {
                LabeledContent("Feature print", value: "\(featurePrint.count) bytes")
            }
            LabeledContent("Analyzed", value: metadata.enrichedAt.formatted(date: .abbreviated, time: .shortened))
            LabeledContent("Pipeline version", value: "\(metadata.formatVersion)")
        }
    }

    @ViewBuilder
    private var rawJSONSection: some View {
        if let json = prettyJSON {
            Section("Raw record") {
                DisclosureGroup("JSON") {
                    Text(json)
                        .font(.system(.caption2, design: .monospaced))
                        .textSelection(.enabled)
                }
            }
        }
    }

    private var rerunSection: some View {
        Section {
            Button {
                Task { await rerun() }
            } label: {
                Label("Run analysis again", systemImage: "arrow.clockwise")
            }
            .disabled(isRunning || attachment.data == nil)
            .accessibilityIdentifier("imageDetails.rerun")
        } footer: {
            Text("Analysis runs entirely on this device. Nothing about your images is sent anywhere.")
        }
    }

    private func confidenceRow(name: String, confidence: Double) -> some View {
        HStack(spacing: Theme.Spacing.s) {
            Text(name)
                .font(Theme.Font.subheadline)
            Spacer()
            ProgressView(value: max(0, min(1, confidence)))
                .frame(width: 72)
            Text(confidence.formatted(.percent.precision(.fractionLength(0))))
                .font(Theme.Font.footnote)
                .foregroundStyle(Theme.secondaryText)
                .monospacedDigit()
        }
    }

    // MARK: - Actions

    private var prettyJSON: String? {
        guard let data = attachment.enrichmentJSON,
              let object = try? JSONSerialization.jsonObject(with: data),
              let pretty = try? JSONSerialization.data(
                  withJSONObject: object, options: [.prettyPrinted, .sortedKeys]
              ) else { return nil }
        return String(data: pretty, encoding: .utf8)
    }

    private func runIfNeeded() async {
        guard attachment.enrichmentJSON == nil, !isRunning else { return }
        isRunning = true
        await ImageEnrichmentService().enrich(attachment, in: modelContext)
        isRunning = false
    }

    private func rerun() async {
        guard !isRunning else { return }
        isRunning = true
        await ImageEnrichmentService().reEnrich(attachment, in: modelContext)
        isRunning = false
    }
}
