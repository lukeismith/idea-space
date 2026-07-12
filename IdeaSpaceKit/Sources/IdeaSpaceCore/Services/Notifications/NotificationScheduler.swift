import Foundation
import SwiftData
#if canImport(UserNotifications)
import UserNotifications
#endif

// Daily next-action digest (design §9, charter §4). Three concerns, split so
// the copy and the schedule math are pure and unit-tested and only the thin
// UNUserNotificationCenter glue is untested:
//   • NotificationContent / NotificationContentBuilder — survey-voice copy.
//   • NotificationPlanner — schedule decision + fire-date math.
//   • NotificationScheduler — @MainActor UN glue (reads the profile, schedules).

/// Rendered notification copy (value type).
public struct NotificationContent: Equatable, Sendable {
    public let title: String
    public let body: String

    public init(title: String, body: String) {
        self.title = title
        self.body = body
    }
}

/// Pure copy generator in the four survey tones (charter §4). Action-specific
/// when a next action exists; a gentle generic nudge otherwise. Bodies are
/// capped so the lock screen never truncates mid-word.
public enum NotificationContentBuilder {
    /// Bodies longer than this are elided with a trailing "…".
    public static let bodyCharacterLimit = 120

    public static func content(
        tone: Tone,
        actionTitle: String?,
        projectTitle: String?
    ) -> NotificationContent {
        let action = normalized(actionTitle)
        let project = normalized(projectTitle)
        let body = action.map { actionBody(tone: tone, action: $0, project: project) }
            ?? genericBody(for: tone)
        return NotificationContent(title: title(for: tone), body: capped(body))
    }

    private static func title(for tone: Tone) -> String {
        switch tone {
        case .cheerleader: "You've got this"
        case .coach: "Your next step"
        case .drillSergeant: "Move out"
        case .justTheFacts: "Today"
        }
    }

    private static func actionBody(tone: Tone, action: String, project: String?) -> String {
        guard let project else {
            let lead = switch tone {
            case .cheerleader: "First win:"
            case .coach: "First up:"
            case .drillSergeant: "Get moving:"
            case .justTheFacts: "Next:"
            }
            return "\(lead) \(action)"
        }
        let lead = switch tone {
        case .cheerleader: "First win for"
        case .coach: "First up for"
        case .drillSergeant: "Get moving on"
        case .justTheFacts: "Next for"
        }
        return "\(lead) '\(project)': \(action)"
    }

    private static func genericBody(for tone: Tone) -> String {
        switch tone {
        case .cheerleader: "One small step today — you've got this!"
        case .coach: "One small step today?"
        case .drillSergeant: "Pick one thing and move on it today."
        case .justTheFacts: "No next action queued. Open to plan one."
        }
    }

    private static func normalized(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    private static func capped(_ body: String) -> String {
        guard body.count > bodyCharacterLimit else { return body }
        return body.prefix(bodyCharacterLimit - 1).trimmingCharacters(in: .whitespaces) + "…"
    }
}

/// Pure scheduling logic: the go/no-go decision and the next N daily fire dates.
/// No UserNotifications dependency, so it is fully unit-testable.
public enum NotificationPlanner {
    public static let dailyCount = 7
    public static let requestIdentifierPrefix = "ideaspace.daily."
    public static let deepLinkRouteKey = "route"
    public static let deepLinkRouteValue = "today"

    /// Daily digest is scheduled only when the user opted in AND granted the
    /// system permission.
    public static func shouldSchedule(appetite: NotificationAppetite, authorized: Bool) -> Bool {
        appetite == .daily && authorized
    }

    /// Full date components (year…minute) for the next `count` fire times at
    /// `hour` local time. The first is today if today's `hour` is still in the
    /// future, otherwise tomorrow. Components are complete (not just hour) so
    /// each request is a one-shot (`repeats: false`) on a distinct day.
    public static func fireDateComponents(
        hour: Int,
        count: Int = dailyCount,
        now: Date,
        calendar: Calendar
    ) -> [DateComponents] {
        let todayStart = calendar.startOfDay(for: now)
        guard let todayFire = calendar.date(byAdding: DateComponents(hour: hour), to: todayStart) else {
            return []
        }
        let firstDayStart = todayFire > now
            ? todayStart
            : (calendar.date(byAdding: .day, value: 1, to: todayStart) ?? todayStart)

        return (0..<count).compactMap { offset in
            guard let dayStart = calendar.date(byAdding: .day, value: offset, to: firstDayStart),
                  let fire = calendar.date(byAdding: DateComponents(hour: hour), to: dayStart) else {
                return nil
            }
            return calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
        }
    }

    public static func identifier(index: Int) -> String {
        "\(requestIdentifierPrefix)\(index)"
    }
}

/// Thin @MainActor glue over UNUserNotificationCenter. All logic worth testing
/// lives in `NotificationContentBuilder` / `NotificationPlanner`; this only
/// reads the singleton profile and pushes requests to the system.
///
/// v1 simplification (design §9): all 7 scheduled notifications carry the SAME
/// copy — today's current best-guess next action. The app calls `reschedule`
/// on every foreground, so the copy is refreshed well before the queue drains.
@MainActor
public enum NotificationScheduler {

    /// Wraps the system authorization request; returns false on any error.
    public static func requestAuthorization() async -> Bool {
        #if canImport(UserNotifications)
        do {
            return try await UNUserNotificationCenter.current()
                .requestAuthorization(options: [.alert, .sound, .badge])
        } catch {
            return false
        }
        #else
        return false
        #endif
    }

    /// Re-rolls the daily digest from the current store state. Removes all
    /// pending requests and returns early when the user hasn't opted in or
    /// hasn't authorized; otherwise schedules the next 7 days.
    public static func reschedule(
        context: ModelContext,
        now: Date = .now,
        calendar: Calendar = .current
    ) {
        #if canImport(UserNotifications)
        let center = UNUserNotificationCenter.current()
        guard let profile = try? context.fetch(FetchDescriptor<UserProfile>()).first,
              NotificationPlanner.shouldSchedule(
                appetite: profile.notificationAppetite,
                authorized: profile.notificationsAuthorized
              ) else {
            center.removeAllPendingNotificationRequests()
            return
        }

        let content = topContent(tone: profile.tone, context: context, now: now, calendar: calendar)
        let components = NotificationPlanner.fireDateComponents(
            hour: profile.notificationHour, now: now, calendar: calendar
        )

        center.removeAllPendingNotificationRequests()
        for (index, comps) in components.enumerated() {
            let payload = UNMutableNotificationContent()
            payload.title = content.title
            payload.body = content.body
            payload.sound = .default
            payload.userInfo = [
                NotificationPlanner.deepLinkRouteKey: NotificationPlanner.deepLinkRouteValue
            ]
            let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
            let request = UNNotificationRequest(
                identifier: NotificationPlanner.identifier(index: index),
                content: payload,
                trigger: trigger
            )
            center.add(request)
        }
        #endif
    }

    /// Copy for the top Today item (or a generic nudge when there is none).
    private static func topContent(
        tone: Tone,
        context: ModelContext,
        now: Date,
        calendar: Calendar
    ) -> NotificationContent {
        let active = ProjectStatus.active.rawValue
        let projects = (try? context.fetch(
            FetchDescriptor<Project>(predicate: #Predicate { $0.statusRaw == active })
        )) ?? []
        let top = NextActionEngine.todayItems(projects: projects, now: now, calendar: calendar).first
        return NotificationContentBuilder.content(
            tone: tone,
            actionTitle: top?.action.title,
            projectTitle: top?.project.title
        )
    }
}
