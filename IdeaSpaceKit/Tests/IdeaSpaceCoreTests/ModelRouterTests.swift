import Foundation
import Testing
@testable import IdeaSpaceCore

/// Minimal `PlanGenerating` double for router tests — the router only reads
/// `origin`, `backendID`, and `isAvailable`.
private struct StubGenerator: PlanGenerating {
    let origin: PlanOrigin
    let backendID: ModelBackendID?
    let isAvailable: Bool

    func estimateComplexity(for idea: IdeaContext) async throws -> Complexity { .simple }

    func generatePlan(for idea: IdeaContext, complexity: Complexity) async throws -> PlanDraft {
        PlanDraft(
            title: "stub",
            complexity: .simple,
            milestones: [DraftMilestone(title: "", steps: [DraftStep(title: "do it")])],
            origin: origin
        )
    }
}

private func claude(available: Bool) -> StubGenerator {
    StubGenerator(origin: .cloud, backendID: .claude, isAvailable: available)
}
private func openAI(available: Bool) -> StubGenerator {
    StubGenerator(origin: .cloud, backendID: .openAI, isAvailable: available)
}
private func gemini(available: Bool) -> StubGenerator {
    StubGenerator(origin: .cloud, backendID: .gemini, isAvailable: available)
}
private func grok(available: Bool) -> StubGenerator {
    StubGenerator(origin: .cloud, backendID: .grok, isAvailable: available)
}
private func pcc(available: Bool) -> StubGenerator {
    StubGenerator(origin: .foundationModel, backendID: .privateCloudCompute, isAvailable: available)
}
private func onDevice(available: Bool) -> StubGenerator {
    StubGenerator(origin: .foundationModel, backendID: .onDevice, isAvailable: available)
}
private func template(available: Bool = true) -> StubGenerator {
    StubGenerator(origin: .template, backendID: nil, isAvailable: available)
}

/// Maps a resolved chain to its backend ids (nil == template) for concise
/// assertions.
private func ids(_ chain: [any PlanGenerating]) -> [ModelBackendID?] {
    chain.map(\.backendID)
}

@Suite("ModelRouter")
struct ModelRouterTests {
    /// The composition-root priority order.
    private var candidates: [any PlanGenerating] {
        [claude(available: true), pcc(available: false), onDevice(available: true), template()]
    }

    @Test("automatic keeps priority order and drops unavailable backends")
    func automaticPicksClaude() {
        let chain = ModelRouter.chain(from: candidates, preference: .automatic)
        #expect(ids(chain) == [.claude, .onDevice, nil])
    }

    @Test("pinned onDevice floats past a connected Claude, keeping fallback")
    func pinnedOnDeviceSkipsClaude() {
        let chain = ModelRouter.chain(from: candidates, preference: .onDevice)
        #expect(ids(chain) == [.onDevice, .claude, nil])
    }

    @Test("pinned Claude but disconnected degrades to automatic order")
    func pinnedClaudeDisconnectedDegrades() {
        let disconnected: [any PlanGenerating] = [
            claude(available: false), pcc(available: false), onDevice(available: true), template(),
        ]
        let chain = ModelRouter.chain(from: disconnected, preference: .claude)
        #expect(ids(chain) == [.onDevice, nil])
    }

    @Test("pinned Claude floats to the front when available")
    func pinnedClaudeFirst() {
        let chain = ModelRouter.chain(from: candidates, preference: .claude)
        #expect(ids(chain) == [.claude, .onDevice, nil])
    }

    @Test("Template is always last and never dropped, even if unavailable")
    func templateAlwaysLastNeverDropped() {
        let candidates: [any PlanGenerating] = [
            claude(available: true), onDevice(available: true), template(available: false),
        ]
        let chain = ModelRouter.chain(from: candidates, preference: .automatic)
        #expect(chain.last?.origin == .template)
        #expect(ids(chain) == [.claude, .onDevice, nil])
    }

    @Test("With nothing else available, the chain is just the template")
    func onlyTemplateSurvives() {
        let candidates: [any PlanGenerating] = [
            claude(available: false), pcc(available: false), onDevice(available: false), template(),
        ]
        let chain = ModelRouter.chain(from: candidates, preference: .automatic)
        #expect(chain.count == 1)
        #expect(chain.first?.origin == .template)
    }

    @Test("PCC sorts ahead of on-device when both are available")
    func pccPreferredOverOnDevice() {
        let candidates: [any PlanGenerating] = [
            claude(available: false), pcc(available: true), onDevice(available: true), template(),
        ]
        let chain = ModelRouter.chain(from: candidates, preference: .automatic)
        #expect(ids(chain) == [.privateCloudCompute, .onDevice, nil])
    }

    @Test("Template generators default backendID to nil")
    func templateBackendIDDefault() {
        #expect(template().backendID == nil)
    }

    // MARK: - Multi-cloud routing (openAI / gemini / grok)

    /// The full composition-root priority order, every backend available.
    private var allBackends: [any PlanGenerating] {
        [
            claude(available: true), openAI(available: true), gemini(available: true),
            grok(available: true), pcc(available: true), onDevice(available: true), template(),
        ]
    }

    @Test("automatic preserves the full cloud priority order")
    func automaticFullOrder() {
        let chain = ModelRouter.chain(from: allBackends, preference: .automatic)
        #expect(ids(chain) == [.claude, .openAI, .gemini, .grok, .privateCloudCompute, .onDevice, nil])
    }

    @Test("pinned OpenAI floats to the front, keeping the rest in priority order")
    func pinnedOpenAIFirst() {
        let chain = ModelRouter.chain(from: allBackends, preference: .openAI)
        #expect(ids(chain) == [.openAI, .claude, .gemini, .grok, .privateCloudCompute, .onDevice, nil])
    }

    @Test("pinned Gemini floats to the front")
    func pinnedGeminiFirst() {
        let chain = ModelRouter.chain(from: allBackends, preference: .gemini)
        #expect(ids(chain) == [.gemini, .claude, .openAI, .grok, .privateCloudCompute, .onDevice, nil])
    }

    @Test("pinned Grok floats to the front")
    func pinnedGrokFirst() {
        let chain = ModelRouter.chain(from: allBackends, preference: .grok)
        #expect(ids(chain) == [.grok, .claude, .openAI, .gemini, .privateCloudCompute, .onDevice, nil])
    }

    @Test("pinned Gemini but disconnected degrades to automatic order")
    func pinnedGeminiDisconnectedDegrades() {
        let candidates: [any PlanGenerating] = [
            claude(available: true), openAI(available: true), gemini(available: false),
            grok(available: true), template(),
        ]
        let chain = ModelRouter.chain(from: candidates, preference: .gemini)
        #expect(ids(chain) == [.claude, .openAI, .grok, nil])
    }
}
