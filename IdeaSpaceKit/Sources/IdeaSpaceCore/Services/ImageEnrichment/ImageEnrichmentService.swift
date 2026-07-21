import Foundation
import ImageIO
import SwiftData
#if canImport(Vision)
import Vision
#endif

/// On-device enrichment of stored photo attachments (same funnel philosophy
/// as LinkEnrichmentService: failures are silent, and every visited
/// attachment ends with a non-nil `enrichmentJSON` — even a decode failure
/// writes a terminal `.failed` record — so it leaves the sweep queue).
///
/// Privacy: every stage is an Apple Vision request or ImageIO call running
/// entirely on-device. Nothing here touches the network, so this sits inside
/// the "your ideas never leave your devices" boundary with no Settings-copy
/// implications.
///
/// Pipeline sequence (buildMetadata):
///   0. ImageIO basics — decode once, dimensions + stored format. Undecodable
///      bytes short-circuit to `.failed`.
///   1. Aesthetics triage — overall score plus `isUtility` (screenshot/
///      document vs real photo), which selects the specialist stages.
///   2. Scene classification — taxonomy labels, confidence-filtered.
///   3. Text + barcodes — OCR always (screenshots and whiteboards are prime
///      capture material); barcodes always (cheap, high precision).
///   4. Photo-only specialists — animals, faces, humans. Skipped for utility
///      images where they are mostly noise.
///   5. Feature print — embedding for future similarity queries.
///   6. Deterministic summary composed from whatever succeeded.
@MainActor
public final class ImageEnrichmentService {

    /// Classification labels below this confidence are noise, not metadata.
    nonisolated static let minimumLabelConfidence = 0.3
    /// Cap stored labels so one busy image can't bloat its record.
    nonisolated static let maximumLabelCount = 12

    public init() {}

    // MARK: - Enrichment

    /// Enriches one photo attachment in place and saves. Audio attachments
    /// and already-enriched photos are left untouched.
    public func enrich(_ attachment: Attachment, in context: ModelContext) async {
        guard attachment.type == .photo, attachment.enrichmentJSON == nil else { return }
        let metadata: ImageEnrichmentMetadata
        if let data = attachment.data {
            metadata = await Self.buildMetadata(from: data)
        } else {
            metadata = Self.failureMetadata()
        }
        attachment.enrichment = metadata
        try? context.save()
    }

    /// Inspector affordance: throw away the record and run the current
    /// pipeline again (e.g. after a pipeline change, or just to watch it work).
    public func reEnrich(_ attachment: Attachment, in context: ModelContext) async {
        guard attachment.type == .photo else { return }
        attachment.enrichmentJSON = nil
        await enrich(attachment, in: context)
    }

    // MARK: - Sweep

    /// Finds every photo attachment the current pipeline should visit and
    /// enriches them serially. Two kinds of candidate: photos no pipeline has
    /// touched yet (`enrichmentJSON == nil`), and photos whose stored record
    /// predates the current pipeline (`formatVersion < currentFormatVersion`),
    /// which get re-enriched so they gain the newer stages. Safe to call on
    /// every launch/foreground and after captures: visited attachments always
    /// end with a non-nil, current-version record, so the queue drains whether
    /// or not the pipeline succeeded. Guarded against overlapping sweeps,
    /// mirroring LinkEnrichmentService.
    private static var sweepInFlight = false

    public static func sweep(context: ModelContext) {
        guard !sweepInFlight else { return }
        let photoRaw = AttachmentType.photo.rawValue

        // Un-visited photos: cheap #Predicate on the nil blob.
        let unvisitedDescriptor = FetchDescriptor<Attachment>(
            predicate: #Predicate {
                $0.typeRaw == photoRaw && $0.enrichmentJSON == nil
            },
            sortBy: [SortDescriptor(\.createdAt)]
        )
        // Stale photos: a record exists but may be an older version. SwiftData
        // #Predicate can't see inside the JSON blob, so fetch every enriched
        // photo and filter by decoded formatVersion in memory.
        let visitedDescriptor = FetchDescriptor<Attachment>(
            predicate: #Predicate {
                $0.typeRaw == photoRaw && $0.enrichmentJSON != nil
            },
            sortBy: [SortDescriptor(\.createdAt)]
        )

        let unvisited = (try? context.fetch(unvisitedDescriptor)) ?? []
        let stale = ((try? context.fetch(visitedDescriptor)) ?? []).filter {
            isEnrichmentCandidate(type: $0.type, enrichmentJSON: $0.enrichmentJSON)
        }
        guard !unvisited.isEmpty || !stale.isEmpty else { return }

        let service = ImageEnrichmentService()
        sweepInFlight = true
        Task { @MainActor in
            defer { sweepInFlight = false }
            for attachment in unvisited {
                await service.enrich(attachment, in: context)
            }
            // reEnrich nils the record first, so the `enrich` guard still holds
            // and the stale record is overwritten with a current-version one.
            for attachment in stale {
                await service.reEnrich(attachment, in: context)
            }
        }
    }

    /// The sweep's candidate rule, factored pure so it is testable without a
    /// store. A photo attachment is a candidate when it is either un-visited
    /// (`enrichmentJSON == nil`) or its stored record predates the current
    /// pipeline (`formatVersion < currentFormatVersion`), so re-enriching would
    /// add the newer stages. Non-photos, current-version records, and records
    /// too corrupt to decode are not candidates (an undecodable blob is left
    /// terminal rather than re-run forever).
    nonisolated static func isEnrichmentCandidate(
        type: AttachmentType,
        enrichmentJSON: Data?
    ) -> Bool {
        guard type == .photo else { return false }
        guard let data = enrichmentJSON else { return true }
        guard let metadata = ImageEnrichmentMetadata.decode(data) else { return false }
        return metadata.formatVersion < ImageEnrichmentMetadata.currentFormatVersion
    }

    // MARK: - Stage plan (pure logic)

    /// The always-on stages plus the specialists the triage verdict selects.
    /// Utility images (screenshots, receipts, documents): face/animal
    /// detection is mostly noise, so those stay off. Real photos — and images
    /// the aesthetics model couldn't judge (nil) — get the full set. Text and
    /// barcodes always run: screenshots and whiteboards are prime capture
    /// material, and QR posters are real photos too.
    nonisolated static func stages(isUtilityImage: Bool?) -> [Stage] {
        var stages: [Stage] = [.classification, .text, .barcodes, .featurePrint]
        if isUtilityImage != true {
            stages.append(contentsOf: [.animals, .people])
        }
        return stages
    }

    public enum Stage: String, CaseIterable, Sendable {
        case classification, text, barcodes, animals, people, featurePrint
    }

    // MARK: - Pipeline

    /// Runs off the main actor (nonisolated async): Vision work must never
    /// block the UI. Pure over its inputs — no store access.
    ///
    /// `generativeOverviewEnabled` gates the optional stage-7 language-model
    /// overview. It is an explicit parameter (not a global read inside the
    /// body) so tests exercise the pipeline deterministically without flipping
    /// UserDefaults; the default reads `AIAssistPreference` at the call site,
    /// which for production is `enrich`.
    nonisolated static func buildMetadata(
        from data: Data,
        generativeOverviewEnabled: Bool = AIAssistPreference.isEnabled
    ) async -> ImageEnrichmentMetadata {
        // Stage 0 — decode ONCE via ImageIO; every Vision request reuses the
        // decoded CGImage instead of re-decoding the bytes per request.
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return failureMetadata()
        }
        var metadata = ImageEnrichmentMetadata(status: .enriched)
        metadata.pixelWidth = image.width
        metadata.pixelHeight = image.height
        metadata.storedFormat = CGImageSourceGetType(source) as String?

        #if canImport(Vision)
        // Stage 1 — triage. A failure leaves isUtilityImage nil, which the
        // stage plan treats as "assume real photo, run everything".
        if let aesthetics = try? await CalculateImageAestheticsScoresRequest().perform(on: image) {
            metadata.aestheticsScore = Double(aesthetics.overallScore)
            metadata.isUtilityImage = aesthetics.isUtility
        }
        let plan = stages(isUtilityImage: metadata.isUtilityImage)

        // Stage 2 — scene taxonomy.
        if plan.contains(.classification),
           let observations = try? await ClassifyImageRequest().perform(on: image) {
            metadata.labels = topLabels(from: observations.map {
                ImageEnrichmentMetadata.Label(
                    identifier: $0.identifier,
                    confidence: Double($0.confidence)
                )
            })
        }

        // Stage 3 — OCR + barcodes.
        if plan.contains(.text) {
            var request = RecognizeTextRequest()
            request.automaticallyDetectsLanguage = true
            if let observations = try? await request.perform(on: image) {
                let lines = observations.compactMap { $0.topCandidates(1).first?.string }
                metadata.recognizedText = lines.isEmpty ? nil : lines.joined(separator: "\n")
            }
        }
        if plan.contains(.barcodes),
           let observations = try? await DetectBarcodesRequest().perform(on: image) {
            metadata.barcodes = observations.map {
                ImageEnrichmentMetadata.Barcode(
                    symbology: String(describing: $0.symbology),
                    payload: $0.payloadString
                )
            }
        }

        // Stage 4 — photo-only specialists.
        if plan.contains(.animals),
           let observations = try? await RecognizeAnimalsRequest().perform(on: image) {
            metadata.animalLabels = topLabels(from: observations.flatMap { object in
                object.labels.map {
                    ImageEnrichmentMetadata.Label(
                        identifier: $0.identifier,
                        confidence: Double($0.confidence)
                    )
                }
            })
        }
        if plan.contains(.people) {
            if let faces = try? await DetectFaceRectanglesRequest().perform(on: image) {
                metadata.faceCount = faces.count
            }
            if let humans = try? await DetectHumanRectanglesRequest().perform(on: image) {
                metadata.humanCount = humans.count
            }
        }

        // Stage 5 — embedding for future similarity queries.
        if plan.contains(.featurePrint),
           let print = try? await GenerateImageFeaturePrintRequest().perform(on: image) {
            metadata.featurePrint = print.data
        }
        #endif

        // Stage 6 — deterministic digest.
        metadata.summary = composeSummary(from: metadata)

        // Stage 7 (formatVersion 2) — optional generative one-sentence overview
        // from the observations above. Runs only when the pipeline enriched
        // successfully and AI assist is on; ImageOverviewGenerator itself no-ops
        // (returns nil) when the digest is empty or the model is unavailable, so
        // a nil result simply leaves `summary` as the only description. This
        // stage NEVER consumes the Basic AI cap — it must not touch
        // EntitlementService/UsageLedger (money-path invariant).
        if metadata.status == .enriched, generativeOverviewEnabled {
            metadata.generatedOverview = await ImageOverviewGenerator.generateOverview(from: metadata)
        }
        return metadata
    }

    nonisolated static func failureMetadata() -> ImageEnrichmentMetadata {
        ImageEnrichmentMetadata(
            status: .failed,
            summary: "The stored bytes could not be decoded as an image."
        )
    }

    /// Confidence-filter, sort, and cap a label set — pure and testable.
    nonisolated static func topLabels(
        from labels: [ImageEnrichmentMetadata.Label]
    ) -> [ImageEnrichmentMetadata.Label] {
        labels
            .filter { $0.confidence >= minimumLabelConfidence }
            .sorted { $0.confidence > $1.confidence }
            .prefix(maximumLabelCount)
            .map { $0 }
    }

    // MARK: - Summary (pure, deterministic — no generative model)

    /// Digest for card/inspector display, composed only from fields that
    /// actually populated. Future work may hand these same fields to the
    /// on-device language model for prose; this stays the deterministic
    /// fallback and MUST NOT touch the Basic AI cap either way.
    nonisolated static func composeSummary(from metadata: ImageEnrichmentMetadata) -> String {
        var parts: [String] = []
        if metadata.isUtilityImage == true {
            parts.append("Screenshot or document")
        }
        if !metadata.labels.isEmpty {
            let shown = metadata.labels.prefix(3).map(\.displayName)
            let more = metadata.labels.count - shown.count
            parts.append(
                "Looks like: " + shown.joined(separator: ", ")
                    + (more > 0 ? " (+\(more) more)" : "")
            )
        }
        if !metadata.animalLabels.isEmpty {
            parts.append("Animals: " + metadata.animalLabels.prefix(3).map(\.displayName).joined(separator: ", "))
        }
        if let faces = metadata.faceCount, faces > 0 {
            parts.append(faces == 1 ? "1 face" : "\(faces) faces")
        } else if let humans = metadata.humanCount, humans > 0 {
            parts.append(humans == 1 ? "1 person" : "\(humans) people")
        }
        if let text = metadata.recognizedText {
            let words = text.split(whereSeparator: \.isWhitespace).count
            parts.append(words == 1 ? "Text: 1 word" : "Text: \(words) words")
        }
        if !metadata.barcodes.isEmpty {
            let count = metadata.barcodes.count
            parts.append(count == 1 ? "1 barcode" : "\(count) barcodes")
        }
        guard !parts.isEmpty else { return "No notable content detected." }
        return parts.joined(separator: " · ")
    }
}
