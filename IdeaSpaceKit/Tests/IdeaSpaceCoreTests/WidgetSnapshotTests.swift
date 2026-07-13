import Foundation
import SwiftData
import Testing
@testable import IdeaSpaceCore

@Suite("WidgetSnapshotProvider")
struct WidgetSnapshotTests {
    typealias S = EngineTestSupport

    @Test("Snapshot exposes the top action and orders items like Today")
    func topActionAndOrdering() throws {
        let context = try S.makeContext()
        let base = utcInstant(2026, 6, 1)

        let neverOld = S.addProject(context, title: "Fence", createdAt: base)
        _ = S.addNode(context, project: neverOld, title: "Buy post mix", orderIndex: 0)

        let recent = S.addProject(context, title: "Deck", createdAt: base)
        _ = S.addNode(context, project: recent, title: "done", orderIndex: 0,
                      isComplete: true, completedAt: utcInstant(2026, 7, 9))
        _ = S.addNode(context, project: recent, title: "Sand rails", orderIndex: 1)
        try context.save()

        let snap = WidgetSnapshotProvider.snapshot(
            projects: [recent, neverOld],
            now: utcInstant(2026, 7, 11),
            calendar: .current
        )
        #expect(snap.hasContent)
        // Never-touched project is stalest -> comes first.
        #expect(snap.topItem?.projectTitle == "Fence")
        #expect(snap.topItem?.actionTitle == "Buy post mix")
        #expect(snap.items.map(\.projectTitle) == ["Fence", "Deck"])
    }

    @Test("Only active projects contribute action rows")
    func onlyActiveProjectsProduceItems() throws {
        let context = try S.makeContext()
        let now = utcInstant(2026, 7, 11)

        let active = S.addProject(context, title: "Active", status: .active, createdAt: now)
        _ = S.addNode(context, project: active, title: "todo", orderIndex: 0)
        let done = S.addProject(context, title: "Done", status: .done, createdAt: now)
        _ = S.addNode(context, project: done, title: "todo", orderIndex: 0)
        try context.save()

        let snap = WidgetSnapshotProvider.snapshot(projects: [active, done], now: now, calendar: .current)
        #expect(snap.items.count == 1)
        #expect(snap.topItem?.projectTitle == "Active")
    }

    @Test("Items are capped at maxItems for the medium widget")
    func itemsCapped() throws {
        let context = try S.makeContext()
        let now = utcInstant(2026, 7, 11)
        for i in 0..<5 {
            let p = S.addProject(context, title: "P\(i)", createdAt: now.addingTimeInterval(Double(i)))
            _ = S.addNode(context, project: p, title: "t\(i)", orderIndex: 0)
        }
        try context.save()
        let all = try context.fetch(FetchDescriptor<Project>())

        let snap = WidgetSnapshotProvider.snapshot(projects: all, now: now, calendar: .current)
        #expect(snap.items.count == WidgetSnapshotProvider.maxItems)
    }

    @Test("Streak counts consecutive completion days across all projects")
    func streakAcrossProjects() throws {
        let context = try S.makeContext()
        let calendar = fixedCalendar(offsetHours: 0)
        let today = utcInstant(2026, 7, 11, 12, 0)

        let p = S.addProject(context, title: "Streaky")
        _ = S.addNode(context, project: p, title: "d0", orderIndex: 0,
                      isComplete: true, completedAt: utcInstant(2026, 7, 11, 9, 0))
        _ = S.addNode(context, project: p, title: "d1", orderIndex: 1,
                      isComplete: true, completedAt: utcInstant(2026, 7, 10, 9, 0))
        _ = S.addNode(context, project: p, title: "d2", orderIndex: 2,
                      isComplete: true, completedAt: utcInstant(2026, 7, 9, 9, 0))
        _ = S.addNode(context, project: p, title: "todo", orderIndex: 3)
        try context.save()

        let snap = WidgetSnapshotProvider.snapshot(projects: [p], now: today, calendar: calendar)
        #expect(snap.streak == 3)
    }

    @Test("No actionable projects yields the empty state")
    func emptyState() throws {
        let context = try S.makeContext()
        let now = utcInstant(2026, 7, 11)
        let snap = WidgetSnapshotProvider.snapshot(projects: [], now: now, calendar: .current)
        #expect(!snap.hasContent)
        #expect(snap.topItem == nil)
        #expect(snap.streak == 0)
        #expect(snap == WidgetSnapshotProvider.empty)
    }
}
