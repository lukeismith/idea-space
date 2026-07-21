import Foundation
import SwiftData

/// Everything the on-device enrichment pipeline learned about one stored
/// photo, JSON-encoded onto `Attachment.enrichmentJSON`.
///
/// Consumption contract for future features (search, board grouping,
/// similarity, AI plan context): read via `Attachment.enrichment`, treat every
/// field as optional-or-empty, and tolerate records written by OLDER pipelines
/// (`formatVersion` below `currentFormatVersion` means newer stages simply
/// have not run for that image). JSON keys are stable once shipped; decoding
/// ignores unknown keys, so newer records degrade gracefully in older code.
public struct ImageEnrichmentMetadata: Codable, Sendable, Equatable {
    /// Bump when the pipeline gains stages, so records written by older
    /// pipelines can be found (`formatVersion < currentFormatVersion`) and
    /// re-enriched by a future sweep.
    ///
    /// Version history:
    ///   1 — Vision stages (basics, triage, classification, OCR, barcodes,
    ///       specialists, feature print) plus the deterministic `summary`.
    ///   2 — adds the generative one-sentence `generatedOverview` stage, run
    ///       from the Vision-derived observations by the on-device language
    ///       model (see ImageOverviewGenerator).
    public static let currentFormatVersion = 2

    public enum Status: String, Codable, Sendable {
        /// The pipeline ran end to end; whichever stages succeeded populated
        /// their fields (an individual model failing leaves its fields nil).
        case enriched
        /// The stored bytes could not be decoded as an image, or the platform
        /// has no Vision support. Terminal — the sweep will not retry.
        case failed
    }

    /// One classification with its confidence (0...1). `identifier` is the
    /// Vision taxonomy string, e.g. "golden_retriever".
    public struct Label: Codable, Sendable, Equatable {
        public var identifier: String
        public var confidence: Double

        public init(identifier: String, confidence: Double) {
            self.identifier = identifier
            self.confidence = confidence
        }

        /// "golden_retriever" → "golden retriever" for display and summaries.
        public var displayName: String {
            identifier.replacingOccurrences(of: "_", with: " ")
        }
    }

    public struct Barcode: Codable, Sendable, Equatable {
        /// Vision symbology raw value, e.g. "VNBarcodeSymbologyQR".
        public var symbology: String
        public var payload: String?

        public init(symbology: String, payload: String?) {
            self.symbology = symbology
            self.payload = payload
        }
    }

    public var formatVersion: Int
    public var status: Status
    public var enrichedAt: Date

    // Stage 0 — ImageIO basics, no ML involved.
    public var pixelWidth: Int?
    public var pixelHeight: Int?
    /// UTI of the stored (already compressed) bytes, e.g. "public.heic".
    public var storedFormat: String?

    // Stage 1 — image triage (CalculateImageAestheticsScoresRequest).
    /// Overall aesthetics, -1 (junk) ... 1 (memorable).
    public var aestheticsScore: Double?
    /// True for screenshots, documents, receipts — "not a real photo". Drives
    /// which specialist stages run (see ImageEnrichmentService.specialistStages).
    public var isUtilityImage: Bool?

    // Stage 2 — scene taxonomy (ClassifyImageRequest), confidence-filtered.
    public var labels: [Label]

    // Stage 3 — OCR (RecognizeTextRequest); lines joined with newlines.
    public var recognizedText: String?

    // Stage 3 — barcodes (DetectBarcodesRequest).
    public var barcodes: [Barcode]

    // Stage 4 — photo-only specialists (skipped for utility images).
    public var animalLabels: [Label]
    public var faceCount: Int?
    public var humanCount: Int?

    // Stage 5 — embedding (GenerateImageFeaturePrintRequest) for future
    // "similar images" / duplicate detection; opaque Vision feature print.
    public var featurePrint: Data?

    /// Deterministic human-readable digest of the fields above — composed by
    /// ImageEnrichmentService.composeSummary, never by a generative model.
    public var summary: String?

    // Stage 7 (formatVersion 2) — one-sentence prose overview produced by the
    // on-device language model from the Vision observations above (never from
    // pixels; the model is text-only). Nil when the model was unavailable, AI
    // assist was off, there was nothing meaningful to describe, or generation
    // failed — the deterministic `summary` is always the fallback description.
    public var generatedOverview: String?

    public init(
        formatVersion: Int = ImageEnrichmentMetadata.currentFormatVersion,
        status: Status,
        enrichedAt: Date = Date.now,
        pixelWidth: Int? = nil,
        pixelHeight: Int? = nil,
        storedFormat: String? = nil,
        aestheticsScore: Double? = nil,
        isUtilityImage: Bool? = nil,
        labels: [Label] = [],
        recognizedText: String? = nil,
        barcodes: [Barcode] = [],
        animalLabels: [Label] = [],
        faceCount: Int? = nil,
        humanCount: Int? = nil,
        featurePrint: Data? = nil,
        summary: String? = nil,
        generatedOverview: String? = nil
    ) {
        self.formatVersion = formatVersion
        self.status = status
        self.enrichedAt = enrichedAt
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.storedFormat = storedFormat
        self.aestheticsScore = aestheticsScore
        self.isUtilityImage = isUtilityImage
        self.labels = labels
        self.recognizedText = recognizedText
        self.barcodes = barcodes
        self.animalLabels = animalLabels
        self.faceCount = faceCount
        self.humanCount = humanCount
        self.featurePrint = featurePrint
        self.summary = summary
        self.generatedOverview = generatedOverview
    }
}

// MARK: - Stable JSON coding

public extension ImageEnrichmentMetadata {
    /// ISO8601 dates and sorted keys: the blob stays human-readable in the
    /// in-app inspector and byte-stable for equality in tests.
    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    static func decode(_ data: Data) -> ImageEnrichmentMetadata? {
        try? decoder().decode(ImageEnrichmentMetadata.self, from: data)
    }

    func encoded() -> Data? {
        try? Self.encoder().encode(self)
    }
}

// MARK: - Typed accessor (same pattern as ModelTypes.swift raw-string views)

public extension Attachment {
    var enrichment: ImageEnrichmentMetadata? {
        get { enrichmentJSON.flatMap(ImageEnrichmentMetadata.decode) }
        set { enrichmentJSON = newValue?.encoded() }
    }
}
