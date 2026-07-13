import Foundation
import SwiftData

/// A rendered next-action row for the widget: value type so it crosses the
/// timeline-provider actor boundary safely (SwiftData models never leave Core).
public struct WidgetActionItem: Equatable, Sendable {
    public let actionTitle: String
    public let projectTitle: String

    public init(actionTitle: String, projectTitle: String) {
        self.actionTitle = actionTitle
        self.projectTitle = projectTitle
    }
}

/// Everything the home-screen widget needs to render one entry, precomputed in
/// Core (design §4: the widget target stays thin). `items` is ordered exactly as
/// `NextActionEngine.todayItems` orders Today; `streak` is the cross-project
/// completion streak from `StatsEngine`.
public struct WidgetSnapshot: Equatable, Sendable {
    public let streak: Int
    public let items: [WidgetActionItem]

    public init(streak: Int, items: [WidgetActionItem]) {
        self.streak = streak
        self.items = items
    }

    public var topItem: WidgetActionItem? { items.first }
    public var hasContent: Bool { !items.isEmpty }
}

/// Builds a `WidgetSnapshot`. The pure overload takes models synchronously
/// (engine style — models are not Sendable, so they stay behind the boundary);
/// the `@MainActor` overload fetches from a `ModelContext` first.
public enum WidgetSnapshotProvider {
    /// One row per active project with a next action, capped for the medium
    /// widget's row budget.
    public static let maxItems = 3

    /// Empty-state snapshot (no projects / nothing actionable).
    public static let empty = WidgetSnapshot(streak: 0, items: [])

    public static func snapshot(
        projects: [Project],
        now: Date,
        calendar: Calendar,
        maxItems: Int = maxItems
    ) -> WidgetSnapshot {
        let streak = StatsEngine.currentStreak(
            completionDates: StatsEngine.completionDates(in: projects),
            calendar: calendar,
            today: now
        )
        let items = NextActionEngine.todayItems(projects: projects, now: now, calendar: calendar)
            .prefix(maxItems)
            .map { WidgetActionItem(actionTitle: $0.action.title, projectTitle: $0.project.title) }
        return WidgetSnapshot(streak: streak, items: Array(items))
    }

    @MainActor
    public static func snapshot(
        context: ModelContext,
        now: Date = .now,
        calendar: Calendar = .current
    ) -> WidgetSnapshot {
        // All projects feed the streak (completed projects still count); the
        // engine filters items to active projects on its own.
        let projects = (try? context.fetch(FetchDescriptor<Project>())) ?? []
        return snapshot(projects: projects, now: now, calendar: calendar)
    }

    /// Extension entry point: opens a fresh read-only context and builds the
    /// snapshot. Safe off the main actor — the context and its (non-Sendable)
    /// models never escape this call; only the Sendable `WidgetSnapshot`
    /// returns. Lets the widget's timeline provider stay a thin caller.
    public static func snapshot(
        container: ModelContainer,
        now: Date = .now,
        calendar: Calendar = .current
    ) -> WidgetSnapshot {
        let projects = (try? ModelContext(container).fetch(FetchDescriptor<Project>())) ?? []
        return snapshot(projects: projects, now: now, calendar: calendar)
    }
}
