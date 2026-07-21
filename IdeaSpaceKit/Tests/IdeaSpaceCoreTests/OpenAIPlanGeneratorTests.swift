import Foundation
import Testing
@testable import IdeaSpaceCore

// Shared mock, fixtures, and helpers live in `MockProviderAPI.swift`. OpenAI and
// Grok share the OpenAI-compatible wire core; each suite verifies the matrix
// independently (own CredentialKey, own endpoint/model identity).

@Suite("OpenAIPlanGenerator")
struct OpenAIPlanGeneratorTests {
    private func uniqueKey() -> String { ProviderTestKey.unique(prefix: "sk-openai-test-") }

    /// Writes a unique key into a fresh store and wires a mock session under it.
    private func makeStubbed(_ handler: @escaping MockProviderAPI.Handler) -> (InMemoryCredentialStore, URLSession) {
        let store = InMemoryCredentialStore()
        let key = uniqueKey()
        try! store.write(key, for: .openAIAPIKey)
        return (store, MockProviderAPI.session(apiKey: key, handler: handler))
    }

    @Test("isAvailable keys on its own CredentialKey")
    func availability() throws {
        let store = InMemoryCredentialStore()
        let generator = OpenAIPlanGenerator(store: store, session: .shared)
        #expect(!generator.isAvailable)

        // A Claude key must NOT make the OpenAI generator available.
        try store.write(uniqueKey(), for: .anthropicAPIKey)
        #expect(!generator.isAvailable)

        try store.write(uniqueKey(), for: .openAIAPIKey)
        #expect(generator.isAvailable)
    }

    @Test("origin and backendID identify the cloud/OpenAI backend")
    func identity() {
        let generator = OpenAIPlanGenerator(store: InMemoryCredentialStore(), session: .shared)
        #expect(generator.origin == .cloud)
        #expect(generator.backendID == .openAI)
        #expect(OpenAIPlanGenerator.modelID == "gpt-5.6-terra")
    }

    @Test("generatePlan parses a chat-completions response into a validated .cloud draft")
    func generateParsesValidDraft() async throws {
        let (store, session) = makeStubbed { request in
            #expect(request.url == OpenAIAPI.chatCompletionsURL)
            #expect(request.value(forHTTPHeaderField: "Authorization")?.hasPrefix("Bearer ") == true)
            return MockProviderAPI.json(CloudFixtures.openAIChatResponse(CloudFixtures.planInner), status: 200, for: request)
        }
        let generator = OpenAIPlanGenerator(store: store, session: session)

        let draft = try await generator.generatePlan(for: richTestIdea, complexity: .simple)

        #expect(draft.origin == .cloud)
        #expect(draft.title == "Paint the front door")   // trimmed by the validator
        #expect(draft.milestones.count == 1)
        #expect(draft.milestones[0].steps.count == 3)
        #expect(draft.milestones[0].steps[1].detail == nil)  // null decoded to nil
        #expect(draft.materials == ["primer", "exterior paint", "brush"])
        #expect(draft == DraftValidator.validate(draft))
    }

    @Test("generatePlan reports two staged progress updates")
    func generateReportsProgress() async throws {
        let (store, session) = makeStubbed { request in
            MockProviderAPI.json(CloudFixtures.openAIChatResponse(CloudFixtures.planInner), status: 200, for: request)
        }
        let generator = OpenAIPlanGenerator(store: store, session: session)

        let recorder = ProgressRecorder()
        _ = try await generator.generatePlan(for: richTestIdea, complexity: .simple) { recorder.record($0) }
        let stages = recorder.stages
        #expect(stages.count == 2)
        #expect(stages.allSatisfy { $0.stageCount == 2 })
        #expect(stages.map(\.stageIndex) == [1, 2])
        #expect(stages.first?.stageDescription == "Sending your idea to OpenAI")
    }

    @Test("A malformed response fails as generationFailed")
    func malformedResponseFails() async {
        let (store, session) = makeStubbed { request in
            // 200 but no `choices` — the envelope can't be unwrapped.
            MockProviderAPI.json(["error": "nope"], status: 200, for: request)
        }
        let generator = OpenAIPlanGenerator(store: store, session: session)

        await expectGenerationFailed {
            try await generator.generatePlan(for: richTestIdea, complexity: .simple)
        }
    }

    @Test("HTTP 401 maps to modelUnavailable")
    func unauthorizedMapsToUnavailable() async {
        let (store, session) = makeStubbed { request in
            MockProviderAPI.json(["error": "unauthorized"], status: 401, for: request)
        }
        let generator = OpenAIPlanGenerator(store: store, session: session)

        await #expect(throws: PlanGenerationError.modelUnavailable) {
            try await generator.generatePlan(for: richTestIdea, complexity: .simple)
        }
    }

    @Test("assessContext parses the model's clarifying questions")
    func assessParsesQuestions() async throws {
        let (store, session) = makeStubbed { request in
            MockProviderAPI.json(CloudFixtures.openAIChatResponse(CloudFixtures.assessmentInner), status: 200, for: request)
        }
        let generator = OpenAIPlanGenerator(store: store, session: session)

        let assessment = try await generator.assessContext(for: richTestIdea)
        #expect(!assessment.isSufficient)
        #expect(assessment.questions.count == 2)
        #expect(assessment.questions.first?.prompt == "What color paint?")
        #expect(assessment.questions.first?.placeholder == "navy")
        #expect(assessment.questions.last?.placeholder == nil)  // null decoded to nil
    }
}
