import Foundation
import Testing
@testable import IdeaSpaceCore

// Gemini has its own wire format (generateContent + responseSchema; JSON in
// `candidates[0].content.parts[0].text`, auth via `x-goog-api-key`). Shared
// mock/fixtures live in `MockProviderAPI.swift`.

@Suite("GeminiPlanGenerator")
struct GeminiPlanGeneratorTests {
    private func uniqueKey() -> String { ProviderTestKey.unique(prefix: "AIza-test-") }

    private func makeStubbed(_ handler: @escaping MockProviderAPI.Handler) -> (InMemoryCredentialStore, URLSession) {
        let store = InMemoryCredentialStore()
        let key = uniqueKey()
        try! store.write(key, for: .geminiAPIKey)
        return (store, MockProviderAPI.session(apiKey: key, handler: handler))
    }

    @Test("isAvailable keys on its own CredentialKey")
    func availability() throws {
        let store = InMemoryCredentialStore()
        let generator = GeminiPlanGenerator(store: store, session: .shared)
        #expect(!generator.isAvailable)

        try store.write(uniqueKey(), for: .grokAPIKey)   // wrong provider's key
        #expect(!generator.isAvailable)

        try store.write(uniqueKey(), for: .geminiAPIKey)
        #expect(generator.isAvailable)
    }

    @Test("origin and backendID identify the cloud/Gemini backend")
    func identity() {
        let generator = GeminiPlanGenerator(store: InMemoryCredentialStore(), session: .shared)
        #expect(generator.origin == .cloud)
        #expect(generator.backendID == .gemini)
        #expect(GeminiPlanGenerator.modelID == "gemini-3.5-flash")
    }

    @Test("generatePlan parses a generateContent response into a validated .cloud draft")
    func generateParsesValidDraft() async throws {
        let (store, session) = makeStubbed { request in
            #expect(request.url == GeminiAPI.generateContentURL(model: GeminiPlanGenerator.modelID))
            #expect(request.value(forHTTPHeaderField: "x-goog-api-key") != nil)
            return MockProviderAPI.json(CloudFixtures.geminiResponse(CloudFixtures.planInner), status: 200, for: request)
        }
        let generator = GeminiPlanGenerator(store: store, session: session)

        let draft = try await generator.generatePlan(for: richTestIdea, complexity: .simple)

        #expect(draft.origin == .cloud)
        #expect(draft.title == "Paint the front door")
        #expect(draft.milestones.count == 1)
        #expect(draft.milestones[0].steps.count == 3)
        #expect(draft.materials == ["primer", "exterior paint", "brush"])
        #expect(draft == DraftValidator.validate(draft))
    }

    @Test("generatePlan reports two staged progress updates")
    func generateReportsProgress() async throws {
        let (store, session) = makeStubbed { request in
            MockProviderAPI.json(CloudFixtures.geminiResponse(CloudFixtures.planInner), status: 200, for: request)
        }
        let generator = GeminiPlanGenerator(store: store, session: session)

        let recorder = ProgressRecorder()
        _ = try await generator.generatePlan(for: richTestIdea, complexity: .simple) { recorder.record($0) }
        #expect(recorder.stages.map(\.stageIndex) == [1, 2])
        #expect(recorder.stages.first?.stageDescription == "Sending your idea to Google Gemini")
    }

    @Test("A malformed response fails as generationFailed")
    func malformedResponseFails() async {
        let (store, session) = makeStubbed { request in
            // 200 but no `candidates` — the envelope can't be unwrapped.
            MockProviderAPI.json(["promptFeedback": ["blockReason": "OTHER"]], status: 200, for: request)
        }
        let generator = GeminiPlanGenerator(store: store, session: session)

        await expectGenerationFailed {
            try await generator.generatePlan(for: richTestIdea, complexity: .simple)
        }
    }

    @Test("HTTP 401 maps to modelUnavailable")
    func unauthorizedMapsToUnavailable() async {
        let (store, session) = makeStubbed { request in
            MockProviderAPI.json(["error": ["code": 401]], status: 401, for: request)
        }
        let generator = GeminiPlanGenerator(store: store, session: session)

        await #expect(throws: PlanGenerationError.modelUnavailable) {
            try await generator.generatePlan(for: richTestIdea, complexity: .simple)
        }
    }

    @Test("assessContext parses the model's clarifying questions")
    func assessParsesQuestions() async throws {
        let (store, session) = makeStubbed { request in
            MockProviderAPI.json(CloudFixtures.geminiResponse(CloudFixtures.assessmentInner), status: 200, for: request)
        }
        let generator = GeminiPlanGenerator(store: store, session: session)

        let assessment = try await generator.assessContext(for: richTestIdea)
        #expect(!assessment.isSufficient)
        #expect(assessment.questions.count == 2)
        #expect(assessment.questions.first?.prompt == "What color paint?")
    }
}
