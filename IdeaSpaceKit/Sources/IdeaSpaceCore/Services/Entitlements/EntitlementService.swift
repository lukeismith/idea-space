import Foundation
import StoreKit
import SwiftData

// Entitlement resolution + Basic caps (design §8). Resolution order:
//   store "pro" purchase active  → .pro
//   now < firstLaunch + 7 days   → .trial(endsAt:)   (full Pro experience)
//   otherwise                    → .basic
// StoreKit sits behind `ProEntitlementChecking` so unit tests inject a fake and
// never touch StoreKit or iCloud.

/// Abstracts "does the customer currently own Pro?" so the resolution logic and
/// its tests are independent of StoreKit.
public protocol ProEntitlementChecking: Sendable {
    func hasProEntitlement() async -> Bool
}

/// Production checker: scans `Transaction.currentEntitlements` for a verified,
/// non-revoked transaction of either Pro product.
public struct StoreKitProEntitlementChecker: ProEntitlementChecking {
    public let productIDs: Set<String>

    public init(productIDs: Set<String>) {
        self.productIDs = productIDs
    }

    public func hasProEntitlement() async -> Bool {
        for await result in Transaction.currentEntitlements {
            guard case .verified(let transaction) = result else { continue }
            if productIDs.contains(transaction.productID), transaction.revocationDate == nil {
                return true
            }
        }
        return false
    }
}

@MainActor
@Observable
public final class EntitlementService: EntitlementProviding {
    public static let monthlyProductID = "com.lukesmith.ideaspace.pro.monthly"
    public static let annualProductID = "com.lukesmith.ideaspace.pro.annual"
    public static let productIDs: Set<String> = [monthlyProductID, annualProductID]

    #if DEBUG
    /// Testers set this to preview any tier without waiting out the 7-day trial.
    public static let debugOverrideKey = "debug.entitlementOverride"
    #endif

    public private(set) var entitlement: Entitlement = .basic

    private let trialClock: TrialClock
    private let proChecker: any ProEntitlementChecking
    private let now: () -> Date
    private var isPro = false
    private var updatesTask: Task<Void, Never>?

    /// - Parameter autoStart: when true (production) the initializer kicks off a
    ///   StoreKit scan and starts observing `Transaction.updates`. Tests pass
    ///   false and drive `refresh()` themselves so nothing hits StoreKit.
    public init(
        trialClock: TrialClock? = nil,
        proChecker: any ProEntitlementChecking = StoreKitProEntitlementChecker(productIDs: productIDs),
        now: @escaping () -> Date = { Date.now },
        autoStart: Bool = true
    ) {
        self.trialClock = trialClock
            ?? TrialClock(ubiquitous: NSUbiquitousKeyValueStore.default, local: UserDefaults.standard, now: now)
        self.proChecker = proChecker
        self.now = now
        resolve()
        if autoStart {
            Task { await self.refresh() }
            updatesTask = Task { [weak self] in
                for await _ in Transaction.updates {
                    await self?.refresh()
                }
            }
        }
    }

    isolated deinit {
        updatesTask?.cancel()
    }

    // MARK: - Resolution

    public func refresh() async {
        isPro = await proChecker.hasProEntitlement()
        resolve()
    }

    private func resolve() {
        #if DEBUG
        if let override = Self.debugOverrideEntitlement(now: now) {
            entitlement = override
            return
        }
        #endif
        if isPro {
            entitlement = .pro
            return
        }
        let endsAt = trialClock.trialEndsAt()
        entitlement = now() < endsAt ? .trial(endsAt: endsAt) : .basic
    }

    // MARK: - Gating

    public var adsEnabled: Bool { entitlement == .basic }

    public var activeProjectLimit: Int? {
        entitlement == .basic ? EntitlementLimits.basicActiveProjectLimit : nil
    }

    // MARK: - AI plan ledger (design §8.2)

    public func canGenerateAIPlan(in context: ModelContext) -> Bool {
        guard entitlement == .basic else { return true }
        return ledgerCount(forMonthOf: now(), in: context) < EntitlementLimits.basicAIPlansPerMonth
    }

    public func recordAIPlanGeneration(in context: ModelContext) {
        let key = Self.monthKey(for: now())
        let row = ledgerRow(forKey: key, in: context) ?? {
            let created = UsageLedger(monthKey: key)
            context.insert(created)
            return created
        }()
        row.aiPlanCount += 1
        try? context.save()
    }

    public func remainingAIPlans(in context: ModelContext) -> Int? {
        guard entitlement == .basic else { return nil }
        let used = ledgerCount(forMonthOf: now(), in: context)
        return max(0, EntitlementLimits.basicAIPlansPerMonth - used)
    }

    // MARK: - Cap policy

    /// THE money-path invariant (design §8.2): only accepting a MODEL-generated
    /// draft consumes the Basic monthly cap. Assessment, clarifying questions,
    /// template plans, and manual plans never do. Every ledger write must route
    /// through this policy — it exists so the invariant is testable and a
    /// refactor can't silently start burning the cap per attempt.
    public nonisolated static func planConsumesAICap(origin: PlanOrigin) -> Bool {
        switch origin {
        case .foundationModel, .cloud: return true
        case .template, .manual: return false
        }
    }

    // MARK: - Debug override

    #if DEBUG
    /// nil clears the override. "trial"/"pro"/"basic"/"trialExpired" force a tier.
    public static func setDebugOverride(_ value: String?) {
        if let value {
            UserDefaults.standard.set(value, forKey: debugOverrideKey)
        } else {
            UserDefaults.standard.removeObject(forKey: debugOverrideKey)
        }
    }

    private static func debugOverrideEntitlement(now: () -> Date) -> Entitlement? {
        switch UserDefaults.standard.string(forKey: debugOverrideKey) {
        case "pro": return .pro
        case "trial": return .trial(endsAt: now().addingTimeInterval(Double(EntitlementLimits.trialDays) * 86_400))
        // A just-expired trial with no purchase is the Basic tier; the alias
        // lets testers reach it by an obvious name.
        case "basic", "trialExpired": return .basic
        default: return nil
        }
    }
    #endif

    // MARK: - Ledger helpers

    /// Gregorian "yyyy-MM" in the device's time zone. Pinned to Gregorian so a
    /// change of the user's calendar preference (Buddhist, Japanese, …) can't
    /// mint a new key mid-month and reset the Basic cap.
    static func monthKey(for date: Date) -> String {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month], from: date)
        return String(format: "%04d-%02d", parts.year ?? 1970, parts.month ?? 1)
    }

    private func ledgerRow(forKey key: String, in context: ModelContext) -> UsageLedger? {
        var descriptor = FetchDescriptor<UsageLedger>(predicate: #Predicate { $0.monthKey == key })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    private func ledgerCount(forMonthOf date: Date, in context: ModelContext) -> Int {
        ledgerRow(forKey: Self.monthKey(for: date), in: context)?.aiPlanCount ?? 0
    }
}
