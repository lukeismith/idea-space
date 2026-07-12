import Foundation

// Trial clock (design §8.1): `firstLaunchAt` is stamped once and never reset by
// reinstalls. It lives in NSUbiquitousKeyValueStore (survives reinstall via
// iCloud) mirrored to UserDefaults (survives offline / no-iCloud). Whichever
// store holds the EARLIER value wins, and the resolved value is written back to
// both so they converge.

/// The narrow slice of NSUbiquitousKeyValueStore / UserDefaults the trial clock
/// needs. Both system stores satisfy it as-is; tests inject an in-memory fake so
/// no real defaults or iCloud store is touched.
public protocol KeyValueStoring: AnyObject {
    func object(forKey key: String) -> Any?
    func set(_ value: Any?, forKey key: String)
    @discardableResult func synchronize() -> Bool
}

extension UserDefaults: KeyValueStoring {}
extension NSUbiquitousKeyValueStore: KeyValueStoring {}

public struct TrialClock {
    public static let firstLaunchKey = "firstLaunchAt"

    private let ubiquitous: any KeyValueStoring
    private let local: any KeyValueStoring
    private let now: () -> Date

    public init(
        ubiquitous: any KeyValueStoring,
        local: any KeyValueStoring,
        now: @escaping () -> Date = { Date.now }
    ) {
        self.ubiquitous = ubiquitous
        self.local = local
        self.now = now
    }

    /// Resolves `firstLaunchAt`, establishing it as `now()` on the very first
    /// launch. Reads both stores, keeps the earliest, and writes that value back
    /// to whichever store is missing or later. Idempotent after the first call.
    @discardableResult
    public func firstLaunchAt() -> Date {
        let cloud = date(from: ubiquitous)
        let device = date(from: local)

        let resolved: Date
        switch (cloud, device) {
        case let (c?, d?): resolved = min(c, d)
        case let (c?, nil): resolved = c
        case let (nil, d?): resolved = d
        case (nil, nil): resolved = now()
        }

        if cloud != resolved { write(resolved, to: ubiquitous) }
        if device != resolved { write(resolved, to: local) }
        return resolved
    }

    /// firstLaunch + `EntitlementLimits.trialDays` days.
    public func trialEndsAt() -> Date {
        let start = firstLaunchAt()
        return Calendar.current.date(byAdding: .day, value: EntitlementLimits.trialDays, to: start)
            ?? start.addingTimeInterval(Double(EntitlementLimits.trialDays) * 86_400)
    }

    private func date(from store: any KeyValueStoring) -> Date? {
        switch store.object(forKey: Self.firstLaunchKey) {
        case let date as Date: return date
        case let number as NSNumber: return Date(timeIntervalSinceReferenceDate: number.doubleValue)
        case let seconds as Double: return Date(timeIntervalSinceReferenceDate: seconds)
        default: return nil
        }
    }

    private func write(_ date: Date, to store: any KeyValueStoring) {
        store.set(date.timeIntervalSinceReferenceDate, forKey: Self.firstLaunchKey)
        store.synchronize()
    }
}
