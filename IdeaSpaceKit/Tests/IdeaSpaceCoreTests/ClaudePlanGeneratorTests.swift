import Foundation
import Testing
@testable import IdeaSpaceCore

// The shared parallel-safe network mock, `richTestIdea`, `ProgressRecorder`, and
// `expectGenerationFailed` live in `MockProviderAPI.swift`. Account connection
// tests (all four providers, including Claude) live in `ProviderAccountTests`.

// MARK: - Fixtures

private enum Fixture {
    static func uniqueKey() -> String { ProviderTestKey.unique(prefix: "sk-ant-test-") }

    static var validPlanResponse: [String: Any] {
        [
        "content": [
            ["type": "text", "text": "Here is your plan."],
            [
                "type": "tool_use",
                "id": "toolu_plan",
                "name": "record_plan",
                "input": [
                    "title": "  Paint the front door  ",
                    "complexity": "simple",
                    "milestones": [
                        [
                            "title": "",
                            "steps": [
                                ["title": "Sand the door", "detail": "120 grit", "effortMinutes": 30],
                                ["title": "Prime the surface", "effortMinutes": 45],
                                ["title": "Paint two coats", "effortMinutes": 90],
                            ],
                        ],
                    ],
                    "materials": ["primer", "exterior paint", "brush"],
                    "confidence": 0.9,
                ],
            ],
        ],
        "stop_reason": "tool_use",
        ]
    }

    static var assessmentResponse: [String: Any] {
        [
        "content": [
            [
                "type": "tool_use",
                "id": "toolu_assess",
                "name": "record_assessment",
                "input": [
                    "isSufficient": false,
                    "questions": [
                        ["prompt": "What color paint?", "placeholder": "navy"],
                        ["prompt": "What is the door made of?"],
                    ],
                ],
            ],
        ],
        ]
    }

    /// A 200 response that never calls a tool — a refusal or plain answer.
    static var noToolResponse: [String: Any] {
        [
        "content": [["type": "text", "text": "I can't help with that."]],
        "stop_reason": "end_turn",
        ]
    }
}

// MARK: - Credential store

@Suite("InMemoryCredentialStore")
struct InMemoryCredentialStoreTests {
    @Test("Round-trips a value and clears on delete")
    func roundTrip() throws {
        let store = InMemoryCredentialStore()
        #expect(store.read(.anthropicAPIKey) == nil)

        try store.write("secret-value", for: .anthropicAPIKey)
        #expect(store.read(.anthropicAPIKey) == "secret-value")

        try store.delete(.anthropicAPIKey)
        #expect(store.read(.anthropicAPIKey) == nil)
    }

    @Test("Keys are independent — writing one never affects another")
    func keysAreIndependent() throws {
        let store = InMemoryCredentialStore()
        try store.write("anthropic", for: .anthropicAPIKey)
        try store.write("openai", for: .openAIAPIKey)
        try store.write("gemini", for: .geminiAPIKey)
        try store.write("grok", for: .grokAPIKey)

        #expect(store.read(.anthropicAPIKey) == "anthropic")
        #expect(store.read(.openAIAPIKey) == "openai")
        #expect(store.read(.geminiAPIKey) == "gemini")
        #expect(store.read(.grokAPIKey) == "grok")

        try store.delete(.openAIAPIKey)
        #expect(store.read(.openAIAPIKey) == nil)
        #expect(store.read(.anthropicAPIKey) == "anthropic")
    }
}

// MARK: - ClaudePlanGenerator

@Suite("ClaudePlanGenerator")
struct ClaudePlanGeneratorTests {
    @Test("isAvailable is false with an empty store, true after a key is written")
    func availability() throws {
        let store = InMemoryCredentialStore()
        let generator = ClaudePlanGenerator(store: store, session: .shared)
        #expect(!generator.isAvailable)

        try store.write(Fixture.uniqueKey(), for: .anthropicAPIKey)
        #expect(generator.isAvailable)
    }

    @Test("origin and backendID identify the cloud/Claude backend")
    func identity() {
        let generator = ClaudePlanGenerator(store: InMemoryCredentialStore(), session: .shared)
        #expect(generator.origin == .cloud)
        #expect(generator.backendID == .claude)
        #expect(ClaudePlanGenerator.modelID == "claude-sonnet-5")
    }

    @Test("generatePlan parses a tool-use response into a validated .cloud draft")
    func generateParsesValidDraft() async throws {
        let (store, session) = makeStubbed { request in
            MockProviderAPI.json(Fixture.validPlanResponse, status: 200, for: request)
        }
        let generator = ClaudePlanGenerator(store: store, session: session)

        let draft = try await generator.generatePlan(for: richTestIdea, complexity: .simple)

        #expect(draft.origin == .cloud)
        #expect(draft.title == "Paint the front door")   // trimmed by the validator
        #expect(draft.milestones.count == 1)
        #expect(draft.milestones[0].steps.count == 3)
        #expect(draft.materials == ["primer", "exterior paint", "brush"])
        // The generator returns a draft the validator considers final.
        #expect(draft == DraftValidator.validate(draft))
    }

    @Test("generatePlan reports two staged progress updates")
    func generateReportsProgress() async throws {
        let (store, session) = makeStubbed { request in
            MockProviderAPI.json(Fixture.validPlanResponse, status: 200, for: request)
        }
        let generator = ClaudePlanGenerator(store: store, session: session)

        let recorder = ProgressRecorder()
        _ = try await generator.generatePlan(for: richTestIdea, complexity: .simple) { progress in
            recorder.record(progress)
        }
        let stages = recorder.stages
        #expect(stages.count == 2)
        #expect(stages.allSatisfy { $0.stageCount == 2 })
        #expect(stages.map(\.stageIndex) == [1, 2])
    }

    @Test("A response with no tool_use block fails as generationFailed")
    func malformedResponseFails() async throws {
        let (store, session) = makeStubbed { request in
            MockProviderAPI.json(Fixture.noToolResponse, status: 200, for: request)
        }
        let generator = ClaudePlanGenerator(store: store, session: session)

        await expectGenerationFailed {
            try await generator.generatePlan(for: richTestIdea, complexity: .simple)
        }
    }

    @Test("HTTP 401 maps to modelUnavailable")
    func unauthorizedMapsToUnavailable() async {
        let (store, session) = makeStubbed { request in
            MockProviderAPI.json(["type": "error"], status: 401, for: request)
        }
        let generator = ClaudePlanGenerator(store: store, session: session)

        await #expect(throws: PlanGenerationError.modelUnavailable) {
            try await generator.generatePlan(for: richTestIdea, complexity: .simple)
        }
    }

    @Test("assessContext parses the model's clarifying questions")
    func assessParsesQuestions() async throws {
        let (store, session) = makeStubbed { request in
            MockProviderAPI.json(Fixture.assessmentResponse, status: 200, for: request)
        }
        let generator = ClaudePlanGenerator(store: store, session: session)

        let assessment = try await generator.assessContext(for: richTestIdea)
        #expect(!assessment.isSufficient)
        #expect(assessment.questions.count == 2)
        #expect(assessment.questions.first?.prompt == "What color paint?")
        #expect(assessment.questions.first?.placeholder == "navy")
    }

    // MARK: Helpers

    /// Writes a unique key into a fresh store and wires a mock session under it.
    private func makeStubbed(_ handler: @escaping MockProviderAPI.Handler) -> (InMemoryCredentialStore, URLSession) {
        let store = InMemoryCredentialStore()
        let key = Fixture.uniqueKey()
        try! store.write(key, for: .anthropicAPIKey)
        return (store, MockProviderAPI.session(apiKey: key, handler: handler))
    }
}
