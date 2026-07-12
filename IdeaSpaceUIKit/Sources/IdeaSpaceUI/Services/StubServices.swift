import Foundation
import SwiftData
import SwiftUI
import IdeaSpaceCore

// Temporary implementations so the app shell runs before Wave B lands.
// EntitlementService (StoreKit 2 + trial clock) replaces the stub; the
// HouseAdProvider remains the no-key default until an AdMob account exists.

@MainActor
@Observable
public final class StubEntitlementService: EntitlementProviding {
    public init() {}
    public var entitlement: Entitlement {
        .trial(endsAt: Date.now.addingTimeInterval(7 * 24 * 3600))
    }
    public var adsEnabled: Bool { false }
    public var activeProjectLimit: Int? { nil }
    public func canGenerateAIPlan(in context: ModelContext) -> Bool { true }
    public func recordAIPlanGeneration(in context: ModelContext) {}
    public func remainingAIPlans(in context: ModelContext) -> Int? { nil }
    public func refresh() async {}
}

@MainActor
public protocol AdProviding: AnyObject {
    /// nil = no ad to show on this surface right now.
    func banner(for surface: AdSurface) -> AnyView?
}

@MainActor
public final class NoAdProvider: AdProviding {
    public init() {}
    public func banner(for surface: AdSurface) -> AnyView? { nil }
}

/// No-SDK default for the Basic tier: a self-promo card in the ad slot.
/// Swapped for a Google Mobile Ads adapter when an AdMob account exists —
/// non-personalized only, per charter §8.
@MainActor
public final class HouseAdProvider: AdProviding {
    public init() {}
    public func banner(for surface: AdSurface) -> AnyView? {
        AnyView(HouseAdBanner())
    }
}
