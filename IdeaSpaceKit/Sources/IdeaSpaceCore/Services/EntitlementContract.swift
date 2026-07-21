import Foundation
import SwiftData

// Entitlement resolution (design §8.1):
//   store "pro" purchase active            → .pro
//   now < firstLaunch + 7 days             → .trial (full Pro experience)
//   otherwise                              → .basic

public enum Entitlement: Equatable, Sendable {
    case trial(endsAt: Date)
    case pro
    case basic

    public var isPaidOrTrial: Bool {
        switch self {
        case .trial, .pro: true
        case .basic: false
        }
    }
}

public enum EntitlementLimits {
    public static let trialDays = 7
    public static let basicActiveProjectLimit = 3
    public static let basicAIPlansPerMonth = 3
    public static let monthlyPriceUSD = 4.99
    public static let annualPriceUSD = 29.99
}

@MainActor
public protocol EntitlementProviding: AnyObject {
    var entitlement: Entitlement { get }
    /// Basic only, and only after the intro period (design §8.3).
    var adsEnabled: Bool { get }
    /// nil = unlimited.
    var activeProjectLimit: Int? { get }
    /// Checks the monthly ledger; template instantiation never counts.
    func canGenerateAIPlan(in context: ModelContext) -> Bool
    func recordAIPlanGeneration(in context: ModelContext)
    func remainingAIPlans(in context: ModelContext) -> Int?
    /// Re-reads purchases + trial clock.
    func refresh() async
}

public enum AdSurface: String, Sendable {
    case inbox, projectList, today
}
