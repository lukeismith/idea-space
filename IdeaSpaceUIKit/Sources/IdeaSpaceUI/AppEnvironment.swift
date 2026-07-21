import SwiftData
import SwiftUI
import IdeaSpaceCore

/// The app's composition root. Views reach it via @Environment(AppEnvironment.self).
@MainActor
@Observable
public final class AppEnvironment {
    public let modelContainer: ModelContainer
    public let analytics: any Analytics
    public var entitlements: any EntitlementProviding
    /// The full candidate list of plan generators in priority order. This is NOT
    /// the per-request order: `ModelRouter.chain(from:preference:)` resolves the
    /// actual chain for each generation from the user's model preference (and
    /// which backends are available/connected). Template generation is always the
    /// last candidate and always available.
    public var planGenerators: [any PlanGenerating]
    public var adProvider: any AdProviding

    public init(
        modelContainer: ModelContainer,
        analytics: any Analytics,
        entitlements: any EntitlementProviding,
        planGenerators: [any PlanGenerating],
        adProvider: any AdProviding
    ) {
        self.modelContainer = modelContainer
        self.analytics = analytics
        self.entitlements = entitlements
        self.planGenerators = planGenerators
        self.adProvider = adProvider
    }

    public var preferredPlanGenerator: (any PlanGenerating)? {
        planGenerators.first(where: \.isAvailable)
    }

    /// Production wiring. `planGenerators` is the priority-ordered candidate list —
    /// the user-connected external providers first (Claude, OpenAI, Google Gemini,
    /// xAI Grok), then Apple Private Cloud Compute (coming soon), on-device
    /// Foundation Models, and finally the always-available template floor.
    /// `ModelRouter` resolves the effective chain per request from the model
    /// preference; only available/connected backends survive, and templates always
    /// anchor the end (design §5.2). Ads default to the house banner until an AdMob
    /// account exists (design §8.3).
    public static func live() throws -> AppEnvironment {
        let container = try Persistence.modelContainer()
        return AppEnvironment(
            modelContainer: container,
            analytics: ConsoleAnalytics(),
            entitlements: EntitlementService(),
            planGenerators: [
                ClaudePlanGenerator(),
                OpenAIPlanGenerator(),
                GeminiPlanGenerator(),
                GrokPlanGenerator(),
                PrivateCloudComputePlanGenerator(),
                FoundationModelsPlanGenerator(),
                TemplatePlanGenerator(),
            ],
            adProvider: HouseAdProvider()
        )
    }

    /// In-memory wiring for previews and UI tests.
    public static func preview() -> AppEnvironment {
        let container = try! Persistence.modelContainer(inMemory: true)
        return AppEnvironment(
            modelContainer: container,
            analytics: NoopAnalytics(),
            entitlements: StubEntitlementService(),
            planGenerators: [],
            adProvider: NoAdProvider()
        )
    }
}
