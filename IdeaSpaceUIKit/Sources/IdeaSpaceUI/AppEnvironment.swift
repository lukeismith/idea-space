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
    /// Ordered by preference; the first available generator wins.
    /// Template generation is always last and always available.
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

    /// Production wiring. On-device Foundation Models first; templates are the
    /// always-available fallback (design §5.2). Ads default to the house banner
    /// until an AdMob account exists (design §8.3).
    public static func live() throws -> AppEnvironment {
        let container = try Persistence.modelContainer()
        return AppEnvironment(
            modelContainer: container,
            analytics: ConsoleAnalytics(),
            entitlements: EntitlementService(),
            planGenerators: [FoundationModelsPlanGenerator(), TemplatePlanGenerator()],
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
