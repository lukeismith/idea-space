import Foundation
import SwiftData
import Testing
@testable import IdeaSpaceCore

@Suite("NextActionEngine")
struct NextActionEngineTests {
    typealias S = EngineTestSupport

    @Test("First incomplete leaf in depth-first order across a deep tree")
    func firstIncompleteLeafDeep() throws {
        let context = try S.makeContext()
        let project = S.addProject(context)

        // m1 (milestone)
        //   t1a  (complete)
        //   sub  (milestone)
        //     t1b1 (complete)
        //     t1b2 (INCOMPLETE)  <-- expected
        //     t1b3
        // m2 (milestone)
        //   t2a
        let m1 = S.addNode(context, project: project, title: "m1", kind: .milestone, orderIndex: 0)
        _ = S.addNode(context, project: project, title: "t1a", orderIndex: 0, parent: m1, isComplete: true)
        let sub = S.addNode(context, project: project, title: "sub", kind: .milestone, orderIndex: 1, parent: m1)
        _ = S.addNode(context, project: project, title: "t1b1", orderIndex: 0, parent: sub, isComplete: true)
        let target = S.addNode(context, project: project, title: "t1b2", orderIndex: 1, parent: sub)
        _ = S.addNode(context, project: project, title: "t1b3", orderIndex: 2, parent: sub)
        let m2 = S.addNode(context, project: project, title: "m2", kind: .milestone, orderIndex: 1)
        _ = S.addNode(context, project: project, title: "t2a", orderIndex: 0, parent: m2)
        try context.save()

        #expect(NextActionEngine.nextAction(for: project)?.id == target.id)
    }

    @Test("Order index, not insertion order, drives depth-first selection")
    func respectsOrderIndex() throws {
        let context = try S.makeContext()
        let project = S.addProject(context)
        // Insert out of order; orderIndex 0 should win.
        let later = S.addNode(context, project: project, title: "later", orderIndex: 5)
        let first = S.addNode(context, project: project, title: "first", orderIndex: 0)
        _ = later
        try context.save()

        #expect(NextActionEngine.nextAction(for: project)?.id == first.id)
    }

    @Test("A pinned incomplete node overrides the leaf rule")
    func pinnedOverrides() throws {
        let context = try S.makeContext()
        let project = S.addProject(context)
        // The first leaf is t1; a later node is pinned and must win.
        _ = S.addNode(context, project: project, title: "t1", orderIndex: 0)
        let m = S.addNode(context, project: project, title: "m", kind: .milestone, orderIndex: 1)
        let pinned = S.addNode(context, project: project, title: "pinned", orderIndex: 0, parent: m, pinned: true)
        try context.save()

        #expect(NextActionEngine.nextAction(for: project)?.id == pinned.id)
    }

    @Test("A completed pinned node is ignored; selection falls back to the leaf rule")
    func completedPinnedIgnored() throws {
        let context = try S.makeContext()
        let project = S.addProject(context)
        _ = S.addNode(context, project: project, title: "pinnedDone", orderIndex: 0, isComplete: true, pinned: true)
        let leaf = S.addNode(context, project: project, title: "realNext", orderIndex: 1)
        try context.save()

        #expect(NextActionEngine.nextAction(for: project)?.id == leaf.id)
    }

    @Test("Milestone nodes are never returned as next actions")
    func milestonesNeverReturned() throws {
        let context = try S.makeContext()
        let project = S.addProject(context)
        // A childless milestone precedes the only real task. The milestone is a
        // structural leaf but must be skipped.
        _ = S.addNode(context, project: project, title: "emptyMilestone", kind: .milestone, orderIndex: 0)
        let task = S.addNode(context, project: project, title: "task", orderIndex: 1)
        try context.save()

        let action = NextActionEngine.nextAction(for: project)
        #expect(action?.id == task.id)
        #expect(action?.kind == .task)
    }

    @Test("An all-complete active project has no next action")
    func allCompleteReturnsNil() throws {
        let context = try S.makeContext()
        let project = S.addProject(context)
        let m = S.addNode(context, project: project, title: "m", kind: .milestone, orderIndex: 0)
        _ = S.addNode(context, project: project, title: "t1", orderIndex: 0, parent: m, isComplete: true)
        _ = S.addNode(context, project: project, title: "t2", orderIndex: 1, parent: m, isComplete: true)
        try context.save()

        #expect(NextActionEngine.nextAction(for: project) == nil)
    }

    @Test("A done project returns nil even with incomplete leaves")
    func doneProjectReturnsNil() throws {
        let context = try S.makeContext()
        let project = S.addProject(context, status: .done, completedAt: .now)
        _ = S.addNode(context, project: project, title: "leftover", orderIndex: 0)
        try context.save()

        #expect(NextActionEngine.nextAction(for: project) == nil)
    }

    @Test("An empty plan returns nil")
    func emptyPlanReturnsNil() throws {
        let context = try S.makeContext()
        let project = S.addProject(context)
        try context.save()

        #expect(NextActionEngine.nextAction(for: project) == nil)
    }

    @Test("A pinned milestone redirects to its first incomplete leaf, never itself")
    func pinnedMilestoneRedirectsToLeaf() throws {
        let context = try S.makeContext()
        let project = S.addProject(context)
        // An earlier unpinned task exists; the pinned milestone must still win,
        // but through its own first incomplete leaf.
        _ = S.addNode(context, project: project, title: "earlier", orderIndex: 0)
        let m = S.addNode(context, project: project, title: "pinnedGroup", kind: .milestone,
                          orderIndex: 1, pinned: true)
        _ = S.addNode(context, project: project, title: "done", orderIndex: 0, parent: m, isComplete: true)
        let target = S.addNode(context, project: project, title: "insidePinned", orderIndex: 1, parent: m)
        try context.save()

        let action = NextActionEngine.nextAction(for: project)
        #expect(action?.id == target.id)
        #expect(action?.kind == .task)
    }

    @Test("A pinned milestone with no incomplete leaves is inert; leaf rule applies")
    func pinnedExhaustedMilestoneInert() throws {
        let context = try S.makeContext()
        let project = S.addProject(context)
        let m = S.addNode(context, project: project, title: "pinnedDoneGroup", kind: .milestone,
                          orderIndex: 0, pinned: true)
        _ = S.addNode(context, project: project, title: "done", orderIndex: 0, parent: m, isComplete: true)
        let fallback = S.addNode(context, project: project, title: "elsewhere", orderIndex: 1)
        try context.save()

        #expect(NextActionEngine.nextAction(for: project)?.id == fallback.id)
    }

    @Test("A pinned childless milestone never surfaces as the next action")
    func pinnedChildlessMilestoneNeverReturned() throws {
        let context = try S.makeContext()
        let project = S.addProject(context)
        _ = S.addNode(context, project: project, title: "emptyPinned", kind: .milestone,
                      orderIndex: 0, pinned: true)
        let task = S.addNode(context, project: project, title: "realWork", orderIndex: 1)
        try context.save()

        let action = NextActionEngine.nextAction(for: project)
        #expect(action?.id == task.id)
        #expect(action?.kind == .task)
    }

    // MARK: - todayItems

    @Test("todayItems includes one entry per active project that has a next action")
    func todayOneEntryPerActiveWithAction() throws {
        let context = try S.makeContext()
        let now = utcInstant(2026, 7, 11)

        let active = S.addProject(context, title: "active", status: .active, createdAt: now)
        _ = S.addNode(context, project: active, title: "todo", orderIndex: 0)

        let done = S.addProject(context, title: "done", status: .done, createdAt: now)
        _ = S.addNode(context, project: done, title: "todo", orderIndex: 0)

        let archived = S.addProject(context, title: "archived", status: .archived, createdAt: now)
        _ = S.addNode(context, project: archived, title: "todo", orderIndex: 0)

        let activeNoAction = S.addProject(context, title: "activeAllDone", status: .active, createdAt: now)
        _ = S.addNode(context, project: activeNoAction, title: "todo", orderIndex: 0, isComplete: true)
        try context.save()

        let items = NextActionEngine.todayItems(
            projects: [active, done, archived, activeNoAction],
            now: now,
            calendar: .current
        )
        #expect(items.count == 1)
        #expect(items.first?.project.id == active.id)
    }

    @Test("todayItems places projects with a pinned action first")
    func todayPinnedFirst() throws {
        let context = try S.makeContext()
        let base = utcInstant(2026, 7, 1)

        // stale but unpinned
        let stale = S.addProject(context, title: "stale", createdAt: base)
        _ = S.addNode(context, project: stale, title: "t", orderIndex: 0)

        // fresh (recent completion) but pinned -> should still come first
        let pinned = S.addProject(context, title: "pinned", createdAt: base.addingTimeInterval(1000))
        _ = S.addNode(context, project: pinned, title: "done", orderIndex: 0,
                      isComplete: true, completedAt: utcInstant(2026, 7, 10))
        _ = S.addNode(context, project: pinned, title: "pin", orderIndex: 1, pinned: true)
        try context.save()

        let items = NextActionEngine.todayItems(
            projects: [stale, pinned],
            now: utcInstant(2026, 7, 11),
            calendar: .current
        )
        let ids: [UUID] = items.map { $0.project.id }
        #expect(ids == [pinned.id, stale.id])
    }

    @Test("todayItems orders unpinned projects by staleness; never-touched are stalest, then createdAt")
    func todayStalenessOrdering() throws {
        let context = try S.makeContext()
        let base = utcInstant(2026, 6, 1)

        // Never-touched, older createdAt -> stalest overall.
        let neverOld = S.addProject(context, title: "neverOld", createdAt: base)
        _ = S.addNode(context, project: neverOld, title: "t", orderIndex: 0)

        // Never-touched, newer createdAt -> stalest tier, after neverOld.
        let neverNew = S.addProject(context, title: "neverNew", createdAt: base.addingTimeInterval(10))
        _ = S.addNode(context, project: neverNew, title: "t", orderIndex: 0)

        // Completed long ago -> staler than recent.
        let oldTouch = S.addProject(context, title: "oldTouch", createdAt: base)
        _ = S.addNode(context, project: oldTouch, title: "done", orderIndex: 0,
                      isComplete: true, completedAt: utcInstant(2026, 6, 5))
        _ = S.addNode(context, project: oldTouch, title: "todo", orderIndex: 1)

        // Completed recently -> least stale.
        let recentTouch = S.addProject(context, title: "recentTouch", createdAt: base)
        _ = S.addNode(context, project: recentTouch, title: "done", orderIndex: 0,
                      isComplete: true, completedAt: utcInstant(2026, 7, 9))
        _ = S.addNode(context, project: recentTouch, title: "todo", orderIndex: 1)
        try context.save()

        let items = NextActionEngine.todayItems(
            projects: [recentTouch, oldTouch, neverNew, neverOld],
            now: utcInstant(2026, 7, 11),
            calendar: .current
        )
        let ids: [UUID] = items.map { $0.project.id }
        #expect(ids == [neverOld.id, neverNew.id, oldTouch.id, recentTouch.id])
    }
}
