import Foundation
import SwiftData
import Testing
@testable import IdeaSpaceCore

@Suite("Image enrichment metadata")
struct ImageEnrichmentMetadataTests {

    @Test("Round-trips through the Attachment typed accessor")
    func roundTripsThroughAccessor() throws {
        var metadata = ImageEnrichmentMetadata(status: .enriched)
        metadata.pixelWidth = 640
        metadata.pixelHeight = 480
        metadata.storedFormat = "public.jpeg"
        metadata.aestheticsScore = 0.42
        metadata.isUtilityImage = false
        metadata.labels = [.init(identifier: "golden_retriever", confidence: 0.91)]
        metadata.recognizedText = "BUY POST MIX"
        metadata.barcodes = [.init(symbology: "qr", payload: "https://example.com")]
        metadata.animalLabels = [.init(identifier: "dog", confidence: 0.88)]
        metadata.faceCount = 2
        metadata.humanCount = 3
        metadata.featurePrint = Data([1, 2, 3])
        metadata.summary = "Looks like: golden retriever"
        metadata.generatedOverview = "A golden retriever poses near a QR code."

        let attachment = IdeaSpaceCore.Attachment(type: .photo)
        attachment.enrichment = metadata
        #expect(attachment.enrichmentJSON != nil)

        let decoded = try #require(attachment.enrichment)
        // enrichedAt survives ISO8601 only to second precision; compare the
        // rest exactly.
        #expect(abs(decoded.enrichedAt.timeIntervalSince(metadata.enrichedAt)) < 1.0)
        var normalized = decoded
        normalized.enrichedAt = metadata.enrichedAt
        #expect(normalized == metadata)
    }

    @Test("Decoding tolerates unknown keys from a future pipeline")
    func decodingToleratesUnknownKeys() throws {
        let record = ImageEnrichmentMetadata(status: .enriched, summary: "x")
        let data = try #require(record.encoded())
        var json = try #require(String(data: data, encoding: .utf8))
        json = json.replacingOccurrences(
            of: "\"formatVersion\":\(ImageEnrichmentMetadata.currentFormatVersion)",
            with: "\"formatVersion\":99,\"futureField\":{\"nested\":true}"
        )
        let decoded = try #require(ImageEnrichmentMetadata.decode(Data(json.utf8)))
        #expect(decoded.formatVersion == 99)
        #expect(decoded.summary == "x")
    }

    @Test("Label display name humanizes taxonomy identifiers")
    func labelDisplayName() {
        let label = ImageEnrichmentMetadata.Label(identifier: "golden_retriever", confidence: 1)
        #expect(label.displayName == "golden retriever")
    }

    @Test("A v1 record with no generatedOverview key still decodes")
    func decodesLegacyV1RecordWithoutOverviewField() throws {
        // Literal shape a formatVersion-1 pipeline wrote — no generatedOverview
        // key at all. The additive field must decode to nil, not fail.
        let v1JSON = """
        {"barcodes":[],"animalLabels":[],"enrichedAt":"2026-01-01T00:00:00Z",\
        "formatVersion":1,"labels":[{"confidence":0.9,"identifier":"dog"}],\
        "status":"enriched","summary":"Looks like: dog"}
        """
        let decoded = try #require(ImageEnrichmentMetadata.decode(Data(v1JSON.utf8)))
        #expect(decoded.formatVersion == 1)
        #expect(decoded.summary == "Looks like: dog")
        #expect(decoded.generatedOverview == nil)
        #expect(decoded.labels.first?.identifier == "dog")
    }
}

@Suite("Image enrichment pure logic")
struct ImageEnrichmentLogicTests {

    @Test("Utility images skip the photo-only specialists")
    func utilityStagePlan() {
        let plan = ImageEnrichmentService.stages(isUtilityImage: true)
        #expect(plan.contains(.classification))
        #expect(plan.contains(.text))
        #expect(plan.contains(.barcodes))
        #expect(plan.contains(.featurePrint))
        #expect(!plan.contains(.animals))
        #expect(!plan.contains(.people))
    }

    @Test("Real photos — and an unavailable triage verdict — run everything")
    func photoStagePlan() {
        for verdict in [false, nil] as [Bool?] {
            let plan = ImageEnrichmentService.stages(isUtilityImage: verdict)
            #expect(Set(plan) == Set(ImageEnrichmentService.Stage.allCases))
        }
    }

    @Test("topLabels filters noise, sorts by confidence, and caps the count")
    func topLabelsFilterSortCap() {
        var labels = (0..<20).map {
            ImageEnrichmentMetadata.Label(identifier: "label\($0)", confidence: 0.31 + Double($0) * 0.01)
        }
        labels.append(.init(identifier: "noise", confidence: 0.05))
        let top = ImageEnrichmentService.topLabels(from: labels)
        #expect(top.count == ImageEnrichmentService.maximumLabelCount)
        #expect(top.first?.identifier == "label19")
        #expect(!top.contains { $0.identifier == "noise" })
        #expect(top == top.sorted { $0.confidence > $1.confidence })
    }

    @Test("Candidate rule: unvisited and version-stale photos, not current ones")
    func candidateRule() throws {
        // Un-visited photo → candidate; non-photo and undecodable blob → not.
        #expect(ImageEnrichmentService.isEnrichmentCandidate(type: .photo, enrichmentJSON: nil))
        #expect(!ImageEnrichmentService.isEnrichmentCandidate(type: .audio, enrichmentJSON: nil))
        #expect(!ImageEnrichmentService.isEnrichmentCandidate(type: .photo, enrichmentJSON: Data()))

        // A v1 record predates currentFormatVersion (2) → re-enrich candidate.
        var v1 = ImageEnrichmentMetadata(status: .enriched, summary: "x")
        v1.formatVersion = 1
        let v1Data = try #require(v1.encoded())
        #expect(ImageEnrichmentService.isEnrichmentCandidate(type: .photo, enrichmentJSON: v1Data))

        // A current-version record is done → not a candidate.
        let current = ImageEnrichmentMetadata(status: .enriched, summary: "x")
        let currentData = try #require(current.encoded())
        #expect(current.formatVersion == ImageEnrichmentMetadata.currentFormatVersion)
        #expect(!ImageEnrichmentService.isEnrichmentCandidate(type: .photo, enrichmentJSON: currentData))

        // Version-stale but non-photo is still not a candidate.
        #expect(!ImageEnrichmentService.isEnrichmentCandidate(type: .audio, enrichmentJSON: v1Data))
    }

    @Test("Summary composition covers each populated field")
    func summaryComposition() {
        var metadata = ImageEnrichmentMetadata(status: .enriched)
        #expect(ImageEnrichmentService.composeSummary(from: metadata) == "No notable content detected.")

        metadata.labels = [
            .init(identifier: "dog", confidence: 0.9),
            .init(identifier: "park", confidence: 0.8),
            .init(identifier: "outdoor", confidence: 0.7),
            .init(identifier: "grass", confidence: 0.6),
        ]
        metadata.animalLabels = [.init(identifier: "dog", confidence: 0.9)]
        metadata.faceCount = 2
        metadata.recognizedText = "adopt me today"
        metadata.barcodes = [.init(symbology: "qr", payload: nil)]
        let summary = ImageEnrichmentService.composeSummary(from: metadata)
        #expect(summary == "Looks like: dog, park, outdoor (+1 more) · Animals: dog · 2 faces · Text: 3 words · 1 barcode")
    }

    @Test("Summary prefers faces over humans and flags utility images")
    func summaryUtilityAndPeoplePreference() {
        var metadata = ImageEnrichmentMetadata(status: .enriched)
        metadata.isUtilityImage = true
        metadata.faceCount = 0
        metadata.humanCount = 1
        metadata.recognizedText = "hello"
        let summary = ImageEnrichmentService.composeSummary(from: metadata)
        #expect(summary == "Screenshot or document · 1 person · Text: 1 word")
    }
}

@Suite("Image overview generator")
struct ImageOverviewGeneratorTests {

    @Test("Observation digest lists the substantive fields and strips confidence")
    func digestListsFields() throws {
        var metadata = ImageEnrichmentMetadata(status: .enriched)
        metadata.isUtilityImage = false
        metadata.labels = [
            .init(identifier: "golden_retriever", confidence: 0.91),
            .init(identifier: "park", confidence: 0.7),
        ]
        metadata.animalLabels = [.init(identifier: "dog", confidence: 0.88)]
        metadata.faceCount = 2
        metadata.recognizedText = "ADOPT ME"
        metadata.barcodes = [.init(symbology: "qr", payload: nil)]

        let digest = try #require(ImageOverviewGenerator.observationDigest(from: metadata))
        #expect(digest.contains("Kind: photo"))
        // Display names, no underscores, no confidence numbers.
        #expect(digest.contains("golden retriever"))
        #expect(!digest.contains("0.91"))
        #expect(!digest.contains("golden_retriever"))
        #expect(digest.contains("Animals: dog"))
        #expect(digest.contains("People: 2 faces"))
        #expect(digest.contains("Barcode: 1"))
        #expect(digest.contains("Text: ADOPT ME"))
    }

    @Test("Digest caps labels and hard-truncates the OCR excerpt")
    func digestRespectsCaps() throws {
        var metadata = ImageEnrichmentMetadata(status: .enriched)
        metadata.labels = (0..<10).map {
            .init(identifier: "label\($0)", confidence: 0.9 - Double($0) * 0.01)
        }
        // A long OCR block that must be truncated to ~200 chars.
        metadata.recognizedText = String(repeating: "word ", count: 200)

        let digest = try #require(ImageOverviewGenerator.observationDigest(from: metadata))
        // Only the first `maximumDigestLabels` labels appear.
        #expect(digest.contains("label0"))
        #expect(!digest.contains("label\(ImageOverviewGenerator.maximumDigestLabels)"))
        // Extract the "Text: " line and check its excerpt length is capped.
        let textLine = try #require(
            digest.split(separator: "\n").first { $0.hasPrefix("Text: ") }
        )
        let excerpt = textLine.dropFirst("Text: ".count)
        // Excerpt is the cap plus the ellipsis; never the full 1000-char block.
        #expect(excerpt.count <= ImageOverviewGenerator.ocrExcerptCharacterLimit + 1)
        #expect(excerpt.hasSuffix("…"))
    }

    @Test("Digest is nil when there is nothing substantive to describe")
    func digestNilWhenEmpty() {
        // Wholly empty metadata → nil.
        let empty = ImageEnrichmentMetadata(status: .enriched)
        #expect(ImageOverviewGenerator.observationDigest(from: empty) == nil)

        // Kind alone (no labels/animals/people/text/barcodes) is not substance.
        var kindOnly = ImageEnrichmentMetadata(status: .enriched)
        kindOnly.isUtilityImage = true
        kindOnly.faceCount = 0
        kindOnly.humanCount = 0
        #expect(ImageOverviewGenerator.observationDigest(from: kindOnly) == nil)

        // Whitespace-only OCR does not count as text.
        var blankText = ImageEnrichmentMetadata(status: .enriched)
        blankText.recognizedText = "   \n  "
        #expect(ImageOverviewGenerator.observationDigest(from: blankText) == nil)
    }

    @Test("Post-processing trims, strips wrapping quotes, and rejects empties")
    func postProcessCleansOutput() {
        #expect(ImageOverviewGenerator.postProcess("  A dog in a park.  ") == "A dog in a park.")
        #expect(ImageOverviewGenerator.postProcess("\"A dog in a park.\"") == "A dog in a park.")
        #expect(ImageOverviewGenerator.postProcess("\u{201C}A dog.\u{201D}") == "A dog.")
        // Empty / whitespace-only → nil.
        #expect(ImageOverviewGenerator.postProcess("") == nil)
        #expect(ImageOverviewGenerator.postProcess("   \n ") == nil)
        #expect(ImageOverviewGenerator.postProcess("\"\"") == nil)
    }

    @Test("Post-processing caps length at a word boundary with an ellipsis")
    func postProcessTruncatesAtWordBoundary() throws {
        let long = String(repeating: "alpha ", count: 60)  // ~360 chars
        let result = try #require(ImageOverviewGenerator.postProcess(long))
        #expect(result.count <= ImageOverviewGenerator.overviewCharacterCap + 1)
        #expect(result.hasSuffix("…"))
        // No half-words: everything before the ellipsis is whole "alpha" tokens.
        let body = result.dropLast()  // remove the ellipsis
        for token in body.split(separator: " ") {
            #expect(token == "alpha")
        }
    }
}

@Suite("Image enrichment pipeline")
@MainActor
struct ImageEnrichmentPipelineTests {

    @Test("A real encoded image enriches with basics populated")
    func pipelinePopulatesBasics() async throws {
        let png = try CaptureTestSupport.makeLargePNG(side: 96)
        // Pass the generative gate explicitly so the pipeline is deterministic
        // and never depends on (or mutates) the global AIAssistPreference.
        let metadata = await ImageEnrichmentService.buildMetadata(
            from: png, generativeOverviewEnabled: false
        )
        #expect(metadata.status == .enriched)
        #expect(metadata.pixelWidth == 96)
        #expect(metadata.pixelHeight == 96)
        #expect(metadata.storedFormat == "public.png")
        #expect(metadata.formatVersion == ImageEnrichmentMetadata.currentFormatVersion)
        #expect(metadata.summary != nil)
        // With the generative stage gated off, there is no overview.
        #expect(metadata.generatedOverview == nil)
        // Vision verdicts on synthetic noise are model-dependent — no
        // assertions on labels/text beyond "the record stays well-formed".
    }

    @Test("The generative stage never blocks enrichment, model available or not")
    func generativeStageIsNonBlocking() async throws {
        let png = try CaptureTestSupport.makeLargePNG(side: 96)
        // Enabled path: on a host without Apple Intelligence the overview is
        // nil; on one with it, it may be a sentence. Either way the record must
        // be a well-formed, current-version enriched record. Never gate the
        // suite on the model being available.
        let metadata = await ImageEnrichmentService.buildMetadata(
            from: png, generativeOverviewEnabled: true
        )
        #expect(metadata.status == .enriched)
        #expect(metadata.formatVersion == ImageEnrichmentMetadata.currentFormatVersion)
        #expect(metadata.summary != nil)
        if let overview = metadata.generatedOverview {
            #expect(!overview.isEmpty)
            #expect(overview.count <= ImageOverviewGenerator.overviewCharacterCap + 1)
        }
    }

    @Test("Undecodable bytes end terminal-failed, never retried")
    func pipelineFailsTerminallyOnGarbage() async {
        let metadata = await ImageEnrichmentService.buildMetadata(from: Data("not an image".utf8))
        #expect(metadata.status == .failed)
        #expect(metadata.summary != nil)
    }

    @Test("enrich writes a terminal record once and only for photos")
    func enrichWritesTerminalRecordOnce() async throws {
        let container = try Persistence.modelContainer(inMemory: true)
        let context = ModelContext(container)
        let service = ImageEnrichmentService()

        let photo = IdeaSpaceCore.Attachment(type: .photo)
        photo.data = try CaptureTestSupport.makeLargePNG(side: 64)
        context.insert(photo)

        let audio = IdeaSpaceCore.Attachment(type: .audio)
        audio.localFilename = "memo.m4a"
        context.insert(audio)

        let empty = IdeaSpaceCore.Attachment(type: .photo)
        context.insert(empty)
        try context.save()

        await service.enrich(photo, in: context)
        let record = try #require(photo.enrichment)
        #expect(record.status == .enriched)

        // Audio is never touched; a data-less photo fails terminally.
        await service.enrich(audio, in: context)
        #expect(audio.enrichmentJSON == nil)
        await service.enrich(empty, in: context)
        #expect(empty.enrichment?.status == .failed)

        // A second visit must not overwrite the existing record.
        let sentinel = photo.enrichmentJSON
        await service.enrich(photo, in: context)
        #expect(photo.enrichmentJSON == sentinel)

        // reEnrich is the explicit escape hatch.
        await service.reEnrich(photo, in: context)
        let fresh = try #require(photo.enrichment)
        #expect(fresh.status == .enriched)
        #expect(fresh.pixelWidth == 64)
    }
}
