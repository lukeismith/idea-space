import Foundation
import SwiftData
import Testing
@testable import IdeaSpaceCore

// All tests inject fakes: an in-memory key/value store for the trial clock and a
// canned Pro checker, so nothing touches StoreKit, iCloud, or real UserDefaults.

private final class InMemoryKeyValueStore: KeyValueStoring {
    private var storage: [String: Any] = [:]
    func object(forKey key: String) -> Any? { storage[key] }
    func set(_ value: Any?, forKey key: String) { storage[key] = value }
    @discardableResult func synchronize() -> Bool { true }
}

private struct FakeProChecker: ProEntitlementChecking {
    let isPro: Bool
    func hasProEntitlement() async -> Bool { isPro }
}

/// Mutable "now" so a single service can be walked across the trial boundary.
private final class Clock {
    var date: Date
    init(_ date: Date) { self.date = date }
}

@MainActor
@Suite("Entitlements", .serialized)
struct EntitlementTests {

    // MARK: Helpers

    private func day(_ y: Int, _ mo: Int, _ d: Int, _ h: Int = 12) -> Date {
        Calendar.current.date(from: DateComponents(year: y, month: mo, day: d, hour: h))!
    }

    private func storedDate(_ store: InMemoryKeyValueStore) -> Date? {
        switch store.object(forKey: TrialClock.firstLaunchKey) {
        case let date as Date: return date
        case let number as NSNumber: return Date(timeIntervalSinceReferenceDate: number.doubleValue)
        case let seconds as Double: return Date(timeIntervalSinceReferenceDate: seconds)
        default: return nil
        }
    }

    /// Builds a service whose trial clock reads a seeded first-launch date.
    private func makeService(
        firstLaunch: Date,
        now: @escaping () -> Date,
        isPro: Bool
    ) async -> EntitlementService {
        clearDebugOverride()
        let cloud = InMemoryKeyValueStore()
        let local = InMemoryKeyValueStore()
        cloud.set(firstLaunch, forKey: TrialClock.firstLaunchKey)
        local.set(firstLaunch, forKey: TrialClock.firstLaunchKey)
        let clock = TrialClock(ubiquitous: cloud, local: local, now: now)
        let service = EntitlementService(
            trialClock: clock,
            proChecker: FakeProChecker(isPro: isPro),
            now: now,
            autoStart: false
        )
        await service.refresh()
        return service
    }

    private func clearDebugOverride() {
        #if DEBUG
        EntitlementService.setDebugOverride(nil)
        #endif
    }

    // MARK: TrialClock

    @Test("firstLaunch: earliest across the two stores wins and is written back")
    func earliestWins() {
        let earlier = day(2026, 7, 5)
        let later = day(2026, 7, 10)
        let cloud = InMemoryKeyValueStore()
        let local = InMemoryKeyValueStore()
        cloud.set(later, forKey: TrialClock.firstLaunchKey)     // iCloud has the later stamp
        local.set(earlier, forKey: TrialClock.firstLaunchKey)   // device has the earlier stamp

        let clock = TrialClock(ubiquitous: cloud, local: local, now: { self.day(2026, 8, 1) })
        let resolved = clock.firstLaunchAt()

        #expect(abs(resolved.timeIntervalSince(earlier)) < 0.001)
        #expect(abs(storedDate(cloud)!.timeIntervalSince(earlier)) < 0.001)
        #expect(abs(storedDate(local)!.timeIntervalSince(earlier)) < 0.001)
    }

    @Test("firstLaunch: a missing store is backfilled from the present one")
    func backfillMissingStore() {
        let seeded = day(2026, 7, 5)
        let cloud = InMemoryKeyValueStore()          // empty
        let local = InMemoryKeyValueStore()
        local.set(seeded, forKey: TrialClock.firstLaunchKey)

        let clock = TrialClock(ubiquitous: cloud, local: local, now: { self.day(2026, 8, 1) })
        let resolved = clock.firstLaunchAt()

        #expect(abs(resolved.timeIntervalSince(seeded)) < 0.001)
        #expect(abs(storedDate(cloud)!.timeIntervalSince(seeded)) < 0.001)
    }

    @Test("firstLaunch: first ever launch stamps now() into both stores")
    func firstEverLaunch() {
        let launchNow = day(2026, 7, 11)
        let cloud = InMemoryKeyValueStore()
        let local = InMemoryKeyValueStore()

        let clock = TrialClock(ubiquitous: cloud, local: local, now: { launchNow })
        let resolved = clock.firstLaunchAt()

        #expect(abs(resolved.timeIntervalSince(launchNow)) < 0.001)
        #expect(abs(storedDate(cloud)!.timeIntervalSince(launchNow)) < 0.001)
        #expect(abs(storedDate(local)!.timeIntervalSince(launchNow)) < 0.001)
    }

    @Test("trialEndsAt is firstLaunch + trialDays")
    func trialEndsAt() {
        let start = day(2026, 7, 5)
        let store = InMemoryKeyValueStore()
        store.set(start, forKey: TrialClock.firstLaunchKey)
        let clock = TrialClock(ubiquitous: store, local: InMemoryKeyValueStore(), now: { start })
        let expected = Calendar.current.date(byAdding: .day, value: EntitlementLimits.trialDays, to: start)!
        #expect(abs(clock.trialEndsAt().timeIntervalSince(expected)) < 0.001)
    }

    // MARK: Resolution matrix

    @Test("Resolution: pro beats trial beats basic")
    func resolutionMatrix() async {
        let now = day(2026, 7, 11)
        let withinTrial = day(2026, 7, 8)   // endsAt 07-15, after now
        let expiredTrial = day(2026, 6, 1)  // endsAt 06-08, before now

        let proInTrial = await makeService(firstLaunch: withinTrial, now: { now }, isPro: true)
        #expect(proInTrial.entitlement == .pro)

        let trialService = await makeService(firstLaunch: withinTrial, now: { now }, isPro: false)
        if case .trial = trialService.entitlement {} else { Issue.record("expected .trial, got \(trialService.entitlement)") }

        let basicService = await makeService(firstLaunch: expiredTrial, now: { now }, isPro: false)
        #expect(basicService.entitlement == .basic)
    }

    @Test("Trial boundary: one second before endsAt is trial, at/after is basic")
    func trialBoundary() async {
        let start = day(2026, 7, 5)
        let endsAt = Calendar.current.date(byAdding: .day, value: EntitlementLimits.trialDays, to: start)!
        let clock = Clock(start)

        let cloud = InMemoryKeyValueStore()
        let local = InMemoryKeyValueStore()
        cloud.set(start, forKey: TrialClock.firstLaunchKey)
        local.set(start, forKey: TrialClock.firstLaunchKey)
        clearDebugOverride()
        let service = EntitlementService(
            trialClock: TrialClock(ubiquitous: cloud, local: local, now: { clock.date }),
            proChecker: FakeProChecker(isPro: false),
            now: { clock.date },
            autoStart: false
        )

        clock.date = endsAt.addingTimeInterval(-1)
        await service.refresh()
        if case let .trial(e) = service.entitlement {
            #expect(abs(e.timeIntervalSince(endsAt)) < 0.001)
        } else {
            Issue.record("expected .trial just before endsAt, got \(service.entitlement)")
        }

        clock.date = endsAt
        await service.refresh()
        #expect(service.entitlement == .basic)

        clock.date = endsAt.addingTimeInterval(1)
        await service.refresh()
        #expect(service.entitlement == .basic)
    }

    // MARK: Gating

    @Test("Gating: ads and project limit follow the tier")
    func gating() async {
        let now = day(2026, 7, 11)
        let basic = await makeService(firstLaunch: day(2026, 6, 1), now: { now }, isPro: false)
        #expect(basic.adsEnabled)
        #expect(basic.activeProjectLimit == EntitlementLimits.basicActiveProjectLimit)

        let trial = await makeService(firstLaunch: day(2026, 7, 8), now: { now }, isPro: false)
        #expect(!trial.adsEnabled)
        #expect(trial.activeProjectLimit == nil)

        let pro = await makeService(firstLaunch: day(2026, 6, 1), now: { now }, isPro: true)
        #expect(!pro.adsEnabled)
        #expect(pro.activeProjectLimit == nil)
    }

    // MARK: AI plan ledger

    @Test("Ledger: Basic cap enforced at 3, remaining counts down")
    func ledgerCap() async throws {
        let context = ModelContext(try Persistence.modelContainer(inMemory: true))
        let now = day(2026, 7, 15)
        let service = await makeService(firstLaunch: day(2020, 1, 1), now: { now }, isPro: false)
        #expect(service.entitlement == .basic)

        #expect(service.canGenerateAIPlan(in: context))
        #expect(service.remainingAIPlans(in: context) == 3)

        service.recordAIPlanGeneration(in: context)
        #expect(service.remainingAIPlans(in: context) == 2)
        service.recordAIPlanGeneration(in: context)
        #expect(service.remainingAIPlans(in: context) == 1)
        service.recordAIPlanGeneration(in: context)
        #expect(service.remainingAIPlans(in: context) == 0)

        #expect(!service.canGenerateAIPlan(in: context))
    }

    @Test("Ledger: exactly one row per month, and a new month resets the cap")
    func ledgerMonthReset() async throws {
        let context = ModelContext(try Persistence.modelContainer(inMemory: true))
        let clock = Clock(day(2026, 7, 15))
        let service = await makeService(firstLaunch: day(2020, 1, 1), now: { clock.date }, isPro: false)

        for _ in 0..<3 { service.recordAIPlanGeneration(in: context) }
        let july = try context.fetch(FetchDescriptor<UsageLedger>())
        #expect(july.count == 1)
        #expect(july.first?.aiPlanCount == 3)
        #expect(!service.canGenerateAIPlan(in: context))

        clock.date = day(2026, 8, 3)
        #expect(service.canGenerateAIPlan(in: context))
        #expect(service.remainingAIPlans(in: context) == 3)

        service.recordAIPlanGeneration(in: context)
        let rows = try context.fetch(FetchDescriptor<UsageLedger>())
        #expect(rows.count == 2)
        #expect(rows.first(where: { $0.monthKey == "2026-07" })?.aiPlanCount == 3)
        #expect(rows.first(where: { $0.monthKey == "2026-08" })?.aiPlanCount == 1)
    }

    @Test("Ledger: uncapped tiers report nil remaining and never block")
    func ledgerUncapped() async throws {
        let context = ModelContext(try Persistence.modelContainer(inMemory: true))
        let now = day(2026, 7, 11)

        let trial = await makeService(firstLaunch: day(2026, 7, 8), now: { now }, isPro: false)
        #expect(trial.remainingAIPlans(in: context) == nil)
        #expect(trial.canGenerateAIPlan(in: context))

        let pro = await makeService(firstLaunch: day(2020, 1, 1), now: { now }, isPro: true)
        #expect(pro.remainingAIPlans(in: context) == nil)
        #expect(pro.canGenerateAIPlan(in: context))
    }

    // MARK: Debug override

    #if DEBUG
    @Test("Debug override short-circuits resolution for every tier")
    func debugOverride() async {
        defer { EntitlementService.setDebugOverride(nil) }
        // Underlying state would resolve to .basic (trial long expired, not pro).
        let expired = day(2026, 6, 1)
        let now = day(2026, 7, 11)

        EntitlementService.setDebugOverride("pro")
        #expect(await makeServiceKeepingOverride(firstLaunch: expired, now: { now }).entitlement == .pro)

        EntitlementService.setDebugOverride("trial")
        if case .trial = await makeServiceKeepingOverride(firstLaunch: expired, now: { now }).entitlement {} else {
            Issue.record("expected .trial from override")
        }

        EntitlementService.setDebugOverride("basic")
        #expect(await makeServiceKeepingOverride(firstLaunch: day(2026, 7, 8), now: { now }).entitlement == .basic)

        EntitlementService.setDebugOverride("trialExpired")
        #expect(await makeServiceKeepingOverride(firstLaunch: day(2026, 7, 8), now: { now }).entitlement == .basic)
    }

    /// Like `makeService` but does not clear the override first.
    private func makeServiceKeepingOverride(
        firstLaunch: Date,
        now: @escaping () -> Date
    ) async -> EntitlementService {
        let cloud = InMemoryKeyValueStore()
        let local = InMemoryKeyValueStore()
        cloud.set(firstLaunch, forKey: TrialClock.firstLaunchKey)
        local.set(firstLaunch, forKey: TrialClock.firstLaunchKey)
        let service = EntitlementService(
            trialClock: TrialClock(ubiquitous: cloud, local: local, now: now),
            proChecker: FakeProChecker(isPro: false),
            now: now,
            autoStart: false
        )
        await service.refresh()
        return service
    }
    #endif
}

// The money-path invariant, pinned (Wave D M3): only accepting a
// model-generated draft consumes the Basic monthly cap. If a refactor reroutes
// ledger writes so assessment/clarify/template/manual paths start burning the
// cap, this is the test that fails.
@Suite("AI cap policy")
struct AICapPolicyTests {
    @Test("Only model-generated origins consume the cap", arguments: [
        (PlanOrigin.foundationModel, true),
        (PlanOrigin.cloud, true),
        (PlanOrigin.template, false),
        (PlanOrigin.manual, false),
    ])
    func capPolicy(origin: PlanOrigin, consumes: Bool) {
        #expect(EntitlementService.planConsumesAICap(origin: origin) == consumes)
    }
}
