import Foundation

/// Pure, derived stats — progress, streaks, weekly history (design §6).
/// Nothing here is persisted; everything is computed from the model graph or
/// from injected completion dates. Calendar/timezone are always injected so
/// day-boundary behavior is deterministic and testable.
public enum StatsEngine {

    /// Fraction of leaf nodes completed. A plan with no leaves is 0.
    public static func progress(for project: Project) -> Double {
        let all = leaves(in: project.topLevelNodes)
        guard !all.isEmpty else { return 0 }
        let done = all.lazy.filter(\.isComplete).count
        return Double(done) / Double(all.count)
    }

    /// Every node completion date across the given projects (milestones and
    /// tasks alike), unordered.
    public static func completionDates(in projects: [Project]) -> [Date] {
        projects.flatMap { ($0.nodes ?? []).compactMap(\.completedAt) }
    }

    /// Consecutive calendar days (in `calendar`'s timezone) with at least one
    /// completion, counting back from `today`. Grace: if today has no
    /// completion yet, a streak that ended yesterday still counts. The returned
    /// count only includes days that actually have completions.
    public static func currentStreak(
        completionDates: [Date],
        calendar: Calendar,
        today: Date
    ) -> Int {
        let days = Set(completionDates.map { calendar.startOfDay(for: $0) })
        guard !days.isEmpty else { return 0 }

        let todayStart = calendar.startOfDay(for: today)
        var cursor = todayStart
        if !days.contains(todayStart) {
            guard let yesterday = previousDayStart(of: todayStart, calendar: calendar),
                  days.contains(yesterday) else {
                return 0
            }
            cursor = yesterday
        }

        var count = 0
        while days.contains(cursor) {
            count += 1
            guard let previous = previousDayStart(of: cursor, calendar: calendar) else { break }
            cursor = previous
        }
        return count
    }

    /// `byAdding: .day` preserves the wall-clock time, which after crossing a
    /// midnight DST transition (a day whose start is e.g. 01:00) stops matching
    /// `startOfDay` values — so every step is re-normalized to the day's start.
    private static func previousDayStart(of dayStart: Date, calendar: Calendar) -> Date? {
        calendar.date(byAdding: .day, value: -1, to: dayStart)
            .map { calendar.startOfDay(for: $0) }
    }

    /// Seven day-buckets, oldest first, the last bucket being `today`. Each
    /// value is the number of completions on that calendar day; days out of
    /// the trailing-week window are ignored.
    public static func weeklyCompletions(
        completionDates: [Date],
        calendar: Calendar,
        today: Date
    ) -> [Int] {
        let todayStart = calendar.startOfDay(for: today)
        let bucketDays: [Date] = stride(from: 6, through: 0, by: -1).compactMap {
            calendar.date(byAdding: .day, value: -$0, to: todayStart)
        }
        var counts = [Int](repeating: 0, count: bucketDays.count)
        for date in completionDates {
            let dayStart = calendar.startOfDay(for: date)
            if let index = bucketDays.firstIndex(where: { calendar.isDate($0, inSameDayAs: dayStart) }) {
                counts[index] += 1
            }
        }
        return counts
    }

    // MARK: - Pace & forecasting (planning-fallacy guardrail, research §H2)

    /// Trailing window, in calendar days, over which recent completion pace is
    /// measured. A generalization of `weeklyCompletions`' 7-day lattice.
    public static let paceWindowDays = 28

    /// The fewest completions that must fall inside the window before a pace is
    /// trustworthy enough to extrapolate from. Below this we return nil rather
    /// than forecast from one or two data points — the planning-fallacy
    /// literature debiases by anchoring on real reference data, and two points
    /// are noise, not a reference class.
    public static let paceMinimumSampleCount = 3

    /// Recent throughput in completions per week, over the trailing
    /// `paceWindowDays` calendar days ending on `now`'s day (in `calendar`'s
    /// timezone). Returns nil when fewer than `paceMinimumSampleCount`
    /// completions fall inside the window.
    ///
    /// This is deliberately coarse. There is NO per-step actual-duration data in
    /// the model, so this is a throughput RATE (how many steps you have finished
    /// per week lately), never a per-task time estimate. The fixed 4-week
    /// denominator means a user who has only been active a few days reads
    /// conservatively slow — which is the correct direction for a planning
    /// fallacy guardrail (it counteracts optimism, it never inflates it).
    public static func completionPacePerWeek(
        completionDates: [Date],
        calendar: Calendar,
        now: Date
    ) -> Double? {
        let todayStart = calendar.startOfDay(for: now)
        guard let windowStart = calendar.date(
            byAdding: .day, value: -(paceWindowDays - 1), to: todayStart
        ) else { return nil }

        let count = completionDates.reduce(into: 0) { total, date in
            let dayStart = calendar.startOfDay(for: date)
            // Inclusive of both ends; future-dated completions are ignored.
            if dayStart >= windowStart && dayStart <= todayStart { total += 1 }
        }
        guard count >= paceMinimumSampleCount else { return nil }

        let weeks = Double(paceWindowDays) / 7.0
        return Double(count) / weeks
    }

    /// A rough finish date derived ONLY from recent throughput: at
    /// `completionsPerWeek`, when would `remainingLeaves` incomplete leaf steps
    /// be done? Day math runs through `calendar` (DST-safe) and rounds the
    /// needed days UP, so the estimate leans late, not early.
    ///
    /// Returns nil when there is no remaining work or the pace is not positive.
    /// This is pace extrapolation, not a per-task duration promise — surface it
    /// as a directional "around when", never a deadline.
    public static func estimatedFinishDate(
        remainingLeaves: Int,
        completionsPerWeek: Double,
        from now: Date,
        calendar: Calendar
    ) -> Date? {
        guard remainingLeaves > 0, completionsPerWeek > 0 else { return nil }
        let weeksNeeded = Double(remainingLeaves) / completionsPerWeek
        let daysNeeded = Int((weeksNeeded * 7.0).rounded(.up))
        let todayStart = calendar.startOfDay(for: now)
        return calendar.date(byAdding: .day, value: daysNeeded, to: todayStart)
    }

    // MARK: - Traversal

    private static func leaves(in nodes: [PlanNode]) -> [PlanNode] {
        var result: [PlanNode] = []
        for node in nodes {
            let children = node.orderedChildren
            if children.isEmpty {
                // A childless milestone is a grouping node, not an actionable
                // leaf — excluding it keeps progress, the finish prompt, and
                // the next-action engine consistent.
                if node.kind != .milestone { result.append(node) }
            } else {
                result.append(contentsOf: leaves(in: children))
            }
        }
        return result
    }
}
