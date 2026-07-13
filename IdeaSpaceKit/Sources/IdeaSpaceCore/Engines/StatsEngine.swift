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
