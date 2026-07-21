import Foundation
import Testing
@testable import IdeaSpaceCore

// Grok reuses the OpenAI-compatible wire core but against its own endpoint,
// model, and CredentialKey. Shared mock/fixtures live in `MockProviderAPI.swift`.

@Suite("GrokPlanGenerator")
struct GrokPlanGeneratorTests {
    private func uniqueKey() -> String { ProviderTestKey.unique(prefix: "xai-test-") }

    private func makeStubbed(_ handler: @escaping MockProviderAPI.Handler) -> (InMemoryCredentialStore, URLSession) {
        let store = InMemoryCredentialStore()
        let key = uniqueKey()
        try! store.write(key, for: .grokAPIKey)
        return (store, MockProviderAPI.session(apiKey: key, handler: handler))
    }

    @Test("isAvailable keys on its own CredentialKey")
    func availability() throws {
        let store = InMemoryCredentialStore()
        let generator = GrokPlanGenerator(store: store, session: .shared)
        #expect(!generator.isAvailable)

        try store.write(uniqueKey(), for: .openAIAPIKey)   // wrong provider's key
        #expect(!generator.isAvailable)

        try store.write(uniqueKey(), for: .grokAPIKey)
        #expect(generator.isAvailable)
    }

    @Test("origin and backendID identify the cloud/Grok backend")
    func identity() {
        let generator = GrokPlanGenerator(store: InMemoryCredentialStore(), session: .shared)
        #expect(generator.origin == .cloud)
        #expect(generator.backendID == .grok)
        #expect(GrokPlanGenerator.modelID == "grok-4.5")
    }

    @Test("generatePlan parses a chat-completions response into a validated .cloud draft")
    func generateParsesValidDraft() async throws {
        let (store, session) = makeStubbed { request in
            #expect(request.url == GrokAPI.chatCompletionsURL)
            return MockProviderAPI.json(CloudFixtures.openAIChatResponse(CloudFixtures.planInner), status: 200, for: request)
        }
        let generator = GrokPlanGenerator(store: store, session: session)

        let draft = try await generator.generatePlan(for: richTestIdea, complexity: .simple)

        #expect(draft.origin == .cloud)
        #expect(draft.title == "Paint the front door")
        #expect(draft.milestones[0].steps.count == 3)
        #expect(draft == DraftValidator.validate(draft))
    }

    @Test("generatePlan reports two staged progress updates")
    func generateReportsProgress() async throws {
        let (store, session) = makeStubbed { request in
            MockProviderAPI.json(CloudFixtures.openAIChatResponse(CloudFixtures.planInner), status: 200, for: request)
        }
        let generator = GrokPlanGenerator(store: store, session: session)

        let recorder = ProgressRecorder()
        _ = try await generator.generatePlan(for: richTestIdea, complexity: .simple) { recorder.record($0) }
        #expect(recorder.stages.map(\.stageIndex) == [1, 2])
        #expect(recorder.stages.first?.stageDescription == "Sending your idea to Grok")
    }

    @Test("A malformed response fails as generationFailed")
    func malformedResponseFails() async {
        let (store, session) = makeStubbed { request in
            MockProviderAPI.json(["error": "nope"], status: 200, for: request)
        }
        let generator = GrokPlanGenerator(store: store, session: session)

        await expectGenerationFailed {
            try await generator.generatePlan(for: richTestIdea, complexity: .simple)
        }
    }

    @Test("HTTP 403 maps to modelUnavailable")
    func forbiddenMapsToUnavailable() async {
        let (store, session) = makeStubbed { request in
            MockProviderAPI.json(["error": "forbidden"], status: 403, for: request)
        }
        let generator = GrokPlanGenerator(store: store, session: session)

        await #expect(throws: PlanGenerationError.modelUnavailable) {
            try await generator.generatePlan(for: richTestIdea, complexity: .simple)
        }
    }
}
