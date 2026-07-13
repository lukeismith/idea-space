import Foundation
import Testing
@testable import IdeaSpaceCore

@Suite("NotificationPlanner")
struct NotificationPlannerTests {

    @Test("shouldSchedule is true only when daily AND authorized")
    func shouldScheduleMatrix() {
        #expect(NotificationPlanner.shouldSchedule(appetite: .daily, authorized: true))
        #expect(!NotificationPlanner.shouldSchedule(appetite: .daily, authorized: false))
        #expect(!NotificationPlanner.shouldSchedule(appetite: .none, authorized: true))
        #expect(!NotificationPlanner.shouldSchedule(appetite: .none, authorized: false))
    }

    @Test("Seven full-component fire dates, starting today when the hour is still ahead")
    func startsTodayWhenHourAhead() {
        let calendar = fixedCalendar(offsetHours: 0)
        let now = utcInstant(2026, 7, 11, 8, 0)  // 08:00, hour 9 is ahead
        let comps = NotificationPlanner.fireDateComponents(hour: 9, now: now, calendar: calendar)

        #expect(comps.count == 7)
        #expect(comps.first?.day == 11)
        #expect(comps.first?.hour == 9)
        #expect(comps.first?.minute == 0)
        #expect(comps.first?.year == 2026)
        #expect(comps.first?.month == 7)
        #expect(comps.last?.day == 17)  // 11..17 inclusive = 7 days
    }

    @Test("Starts tomorrow when today's hour has already passed")
    func startsTomorrowWhenHourPassed() {
        let calendar = fixedCalendar(offsetHours: 0)
        let now = utcInstant(2026, 7, 11, 10, 0)  // 10:00, hour 9 already passed
        let comps = NotificationPlanner.fireDateComponents(hour: 9, now: now, calendar: calendar)

        #expect(comps.count == 7)
        #expect(comps.first?.day == 12)
        #expect(comps.last?.day == 18)
    }

    @Test("Every fire date carries a complete component set for a one-shot trigger")
    func componentsAreComplete() {
        let calendar = fixedCalendar(offsetHours: 0)
        let now = utcInstant(2026, 7, 11, 0, 30)
        let comps = NotificationPlanner.fireDateComponents(hour: 9, now: now, calendar: calendar)
        for c in comps {
            #expect(c.year != nil && c.month != nil && c.day != nil && c.hour != nil && c.minute != nil)
        }
        // Distinct days -> distinct requests.
        #expect(Set(comps.compactMap(\.day)).count == comps.count)
    }

    @Test("Identifiers are unique per index and share the daily prefix")
    func identifiers() {
        let ids = (0..<7).map(NotificationPlanner.identifier(index:))
        #expect(Set(ids).count == 7)
        #expect(ids.allSatisfy { $0.hasPrefix(NotificationPlanner.requestIdentifierPrefix) })
    }
}
