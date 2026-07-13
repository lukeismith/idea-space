import Foundation
import SwiftData
import Testing
@testable import IdeaSpaceCore

@Suite("StatsEngine")
struct StatsEngineTests {
    typealias S = EngineTestSupport

    // MARK: - progress

    @Test("Progress counts completed leaves over total leaves, ignoring milestones")
    func progressCountsLeaves() throws {
        let context = try S.makeContext()
        let project = S.addProject(context)
        // Two milestones, four leaf tasks total, two complete -> 0.5.
        let m1 = S.addNode(context, project: project, title: "m1", kind: .milestone, orderIndex: 0)
        _ = S.addNode(context, project: project, title: "t1", orderIndex: 0, parent: m1, isComplete: true)
        _ = S.addNode(context, project: project, title: "t2", orderIndex: 1, parent: m1)
        let m2 = S.addNode(context, project: project, title: "m2", kind: .milestone, orderIndex: 1)
        _ = S.addNode(context, project: project, title: "t3", orderIndex: 0, parent: m2, isComplete: true)
        _ = S.addNode(context, project: project, title: "t4", orderIndex: 1, parent: m2)
        try context.save()

        #expect(StatsEngine.progress(for: project) == 0.5)
    }

    @Test("Progress across a deep tree counts leaves at every depth")
    func progressDeepTree() throws {
        let context = try S.makeContext()
        let project = S.addProject(context)
        let m = S.addNode(context, project: project, title: "m", kind: .milestone, orderIndex: 0)
        let sub = S.addNode(context, project: project, title: "sub", kind: .milestone, orderIndex: 0, parent: m)
        _ = S.addNode(context, project: project, title: "d1", orderIndex: 0, parent: sub, isComplete: true)
        _ = S.addNode(context, project: project, title: "d2", orderIndex: 1, parent: sub, isComplete: true)
        _ = S.addNode(context, project: project, title: "d3", orderIndex: 2, parent: sub)
        try context.save()

        #expect(abs(StatsEngine.progress(for: project) - (2.0 / 3.0)) < 1e-9)
    }

    @Test("An empty plan reports zero progress")
    func progressEmptyPlan() throws {
        let context = try S.makeContext()
        let project = S.addProject(context)
        try context.save()

        #expect(StatsEngine.progress(for: project) == 0)
    }

    @Test("A fully complete plan reports 1.0")
    func progressComplete() throws {
        let context = try S.makeContext()
        let project = S.addProject(context)
        _ = S.addNode(context, project: project, title: "t1", orderIndex: 0, isComplete: true)
        _ = S.addNode(context, project: project, title: "t2", orderIndex: 1, isComplete: true)
        try context.save()

        #expect(StatsEngine.progress(for: project) == 1.0)
    }

    // MARK: - completionDates

    @Test("completionDates gathers every node completion across projects")
    func completionDatesGathersAll() throws {
        let context = try S.makeContext()
        let d1 = utcInstant(2026, 7, 1)
        let d2 = utcInstant(2026, 7, 2)
        let d3 = utcInstant(2026, 7, 3)

        let p1 = S.addProject(context, title: "p1")
        let m = S.addNode(context, project: p1, title: "m", kind: .milestone, orderIndex: 0,
                          isComplete: true, completedAt: d1)
        _ = S.addNode(context, project: p1, title: "t1", orderIndex: 0, parent: m,
                      isComplete: true, completedAt: d2)
        _ = S.addNode(context, project: p1, title: "t2", orderIndex: 1, parent: m) // incomplete, no date

        let p2 = S.addProject(context, title: "p2")
        _ = S.addNode(context, project: p2, title: "t3", orderIndex: 0, isComplete: true, completedAt: d3)
        try context.save()

        let dates = StatsEngine.completionDates(in: [p1, p2])
        #expect(dates.count == 3)
        #expect(Set(dates) == Set([d1, d2, d3]))
    }

    // MARK: - currentStreak

    @Test("Streak counts consecutive days including today")
    func streakIncludingToday() {
        let cal = fixedCalendar(offsetHours: 0)
        let today = utcInstant(2026, 7, 11, 9)
        let dates = [
            utcInstant(2026, 7, 11, 8),
            utcInstant(2026, 7, 10, 15),
            utcInstant(2026, 7, 9, 20),
        ]
        #expect(StatsEngine.currentStreak(completionDates: dates, calendar: cal, today: today) == 3)
    }

    @Test("Grace: a streak that ended yesterday still counts when today is untouched")
    func streakGraceEndedYesterday() {
        let cal = fixedCalendar(offsetHours: 0)
        let today = utcInstant(2026, 7, 11, 9)
        let dates = [
            utcInstant(2026, 7, 10, 12),
            utcInstant(2026, 7, 9, 12),
        ]
        #expect(StatsEngine.currentStreak(completionDates: dates, calendar: cal, today: today) == 2)
    }

    @Test("No completion today or yesterday breaks the streak to zero")
    func streakBrokenWhenYesterdayEmpty() {
        let cal = fixedCalendar(offsetHours: 0)
        let today = utcInstant(2026, 7, 11, 9)
        let dates = [
            utcInstant(2026, 7, 9, 12),
            utcInstant(2026, 7, 8, 12),
        ]
        #expect(StatsEngine.currentStreak(completionDates: dates, calendar: cal, today: today) == 0)
    }

    @Test("A gap day stops the streak count")
    func streakStopsAtGap() {
        let cal = fixedCalendar(offsetHours: 0)
        let today = utcInstant(2026, 7, 11, 9)
        let dates = [
            utcInstant(2026, 7, 11, 8),   // today
            utcInstant(2026, 7, 10, 8),   // yesterday
            // gap on the 9th
            utcInstant(2026, 7, 8, 8),
            utcInstant(2026, 7, 7, 8),
        ]
        #expect(StatsEngine.currentStreak(completionDates: dates, calendar: cal, today: today) == 2)
    }

    @Test("Multiple completions on the same day count once")
    func streakDeduplicatesSameDay() {
        let cal = fixedCalendar(offsetHours: 0)
        let today = utcInstant(2026, 7, 11, 9)
        let dates = [
            utcInstant(2026, 7, 11, 8),
            utcInstant(2026, 7, 11, 18),
            utcInstant(2026, 7, 10, 6),
        ]
        #expect(StatsEngine.currentStreak(completionDates: dates, calendar: cal, today: today) == 2)
    }

    @Test("No completions yields a zero streak")
    func streakEmpty() {
        let cal = fixedCalendar(offsetHours: 0)
        #expect(StatsEngine.currentStreak(completionDates: [], calendar: cal, today: utcInstant(2026, 7, 11)) == 0)
    }

    @Test("The same instants yield different streaks under different timezones")
    func streakTimezoneSensitive() {
        // Ctoday = local Jul 11 05:00 in UTC-7 (Jul 11 12:00Z, Jul 11 UTC).
        // Cyest  = local Jul 10 23:00 in UTC-7 (Jul 11 06:00Z, Jul 11 UTC).
        let cToday = utcInstant(2026, 7, 11, 12)
        let cYest = utcInstant(2026, 7, 11, 6)
        let today = utcInstant(2026, 7, 11, 12)
        let dates = [cToday, cYest]

        // West of UTC: the two instants fall on Jul 11 and Jul 10 -> streak 2.
        let west = fixedCalendar(offsetHours: -7)
        #expect(StatsEngine.currentStreak(completionDates: dates, calendar: west, today: today) == 2)

        // UTC: both instants are Jul 11 -> a single-day streak.
        let utc = fixedCalendar(offsetHours: 0)
        #expect(StatsEngine.currentStreak(completionDates: dates, calendar: utc, today: today) == 1)
    }

    // MARK: - currentStreak across DST transitions

    // America/Sao_Paulo began DST at midnight on 2018-11-04: 00:00 jumped to
    // 01:00, so that day's `startOfDay` is 01:00 and naive day-stepping with
    // `byAdding: .day` drifts off the start-of-day lattice.

    private var saoPaulo: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/Sao_Paulo")!
        cal.locale = Locale(identifier: "en_US_POSIX")
        return cal
    }

    private func spInstant(_ day: Int, _ hour: Int) -> Date {
        saoPaulo.date(from: DateComponents(year: 2018, month: 11, day: day, hour: hour))!
    }

    @Test("Streak walks through a midnight DST spring-forward without breaking")
    func streakAcrossMidnightDST() {
        let dates = [spInstant(3, 10), spInstant(4, 10), spInstant(5, 10)]
        #expect(StatsEngine.currentStreak(completionDates: dates, calendar: saoPaulo, today: spInstant(5, 15)) == 3)
    }

    @Test("Grace day counting continues past a midnight DST transition")
    func streakGraceAcrossMidnightDST() {
        // Today (Nov 5) untouched; completions on Nov 3 + 4 -> streak 2.
        let dates = [spInstant(3, 10), spInstant(4, 10)]
        #expect(StatsEngine.currentStreak(completionDates: dates, calendar: saoPaulo, today: spInstant(5, 15)) == 2)
    }

    @Test("Grace works when today is itself the DST transition day")
    func streakGraceOnTransitionDay() {
        // Today (Nov 4, starts at 01:00) untouched; completions Nov 2 + 3 -> streak 2.
        let dates = [spInstant(2, 10), spInstant(3, 10)]
        #expect(StatsEngine.currentStreak(completionDates: dates, calendar: saoPaulo, today: spInstant(4, 15)) == 2)
    }

    // MARK: - weeklyCompletions

    @Test("Weekly completions returns 7 buckets, oldest first, ending today, with empty days as zero")
    func weeklyBuckets() {
        let cal = fixedCalendar(offsetHours: 0)
        let today = utcInstant(2026, 7, 11, 9)
        let dates = [
            utcInstant(2026, 7, 11, 8),   // today -> index 6
            utcInstant(2026, 7, 11, 20),  // today again -> index 6
            utcInstant(2026, 7, 8, 12),   // 3 days ago -> index 3
            utcInstant(2026, 7, 5, 1),    // 6 days ago -> index 0 (oldest)
        ]
        let result = StatsEngine.weeklyCompletions(completionDates: dates, calendar: cal, today: today)
        #expect(result == [1, 0, 0, 1, 0, 0, 2])
    }

    @Test("Weekly completions ignores days outside the trailing week")
    func weeklyIgnoresOutOfRange() {
        let cal = fixedCalendar(offsetHours: 0)
        let today = utcInstant(2026, 7, 11, 9)
        let dates = [
            utcInstant(2026, 7, 4, 12),    // 7 days ago -> out of window
            utcInstant(2026, 7, 13, 12),   // future -> out of window
            utcInstant(2026, 7, 6, 12),    // 5 days ago -> index 1
        ]
        let result = StatsEngine.weeklyCompletions(completionDates: dates, calendar: cal, today: today)
        #expect(result == [0, 1, 0, 0, 0, 0, 0])
    }

    @Test("Weekly completions buckets the same instant by the calendar's timezone")
    func weeklyTimezoneSensitive() {
        let today = utcInstant(2026, 7, 11, 12)
        // Completion at Jul 11 02:00Z: Jul 11 in UTC, Jul 10 19:00 in UTC-7.
        let completion = utcInstant(2026, 7, 11, 2)

        let utc = fixedCalendar(offsetHours: 0)
        #expect(StatsEngine.weeklyCompletions(completionDates: [completion], calendar: utc, today: today)
                == [0, 0, 0, 0, 0, 0, 1])

        let west = fixedCalendar(offsetHours: -7)
        #expect(StatsEngine.weeklyCompletions(completionDates: [completion], calendar: west, today: today)
                == [0, 0, 0, 0, 0, 1, 0])
    }
}
