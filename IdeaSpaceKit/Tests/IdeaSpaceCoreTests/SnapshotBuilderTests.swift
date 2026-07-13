import Foundation
import SwiftData
import Testing
@testable import IdeaSpaceCore

@Suite("SnapshotBuilder")
@MainActor
struct SnapshotBuilderTests {
    private func makeContext() throws -> ModelContext {
        ModelContext(try Persistence.modelContainer(inMemory: true))
    }

    private func uuid(_ suffix: Int) -> UUID {
        UUID(uuidString: String(format: "AAAAAAAA-0000-0000-0000-%012d", suffix))!
    }

    @discardableResult
    private func milestone(
        _ title: String,
        id: Int,
        order: Int,
        project: Project,
        context: ModelContext
    ) -> PlanNode {
        let node = PlanNode(title: title, kind: .milestone, orderIndex: order)
        node.id = uuid(id)
        node.project = project
        context.insert(node)
        return node
    }

    @discardableResult
    private func task(
        _ title: String,
        id: Int,
        order: Int,
        under parent: PlanNode? = nil,
        project: Project,
        context: ModelContext,
        done: Bool = false,
        completedAt: Date? = nil
    ) -> PlanNode {
        let node = PlanNode(title: title, kind: .task, orderIndex: order)
        node.id = uuid(id)
        node.parent = parent
        node.project = project
        node.isComplete = done
        node.completedAt = completedAt
        context.insert(node)
        return node
    }

    private func gardenProject(in context: ModelContext) -> Project {
        let project = Project(title: "Build raised garden beds")
        project.id = uuid(1)
        context.insert(project)

        let build = milestone("Build", id: 10, order: 0, project: project, context: context)
        task(
            "Cut the boards", id: 11, order: 0, under: build, project: project, context: context,
            done: true, completedAt: RelayDate.date(from: "2026-07-10T09:30:00Z")
        )
        task("Assemble the frame", id: 12, order: 1, under: build, project: project, context: context)

        let finish = milestone("Finish", id: 20, order: 1, project: project, context: context)
        task("Fill with soil", id: 21, order: 0, under: finish, project: project, context: context)
        return project
    }

    // MARK: - Golden JSON

    @Test("Milestone project encodes to the exact wire JSON")
    func goldenJSON() throws {
        let context = try makeContext()
        let project = gardenProject(in: context)

        let snapshot = SnapshotBuilder.snapshot(
            for: project,
            updatedAt: RelayDate.date(from: "2026-07-12T22:00:00Z")!
        )
        let json = String(decoding: try RelayJSON.encoder().encode(snapshot), as: UTF8.self)

        let expected = """
        {"milestones":[\
        {"id":"aaaaaaaa-0000-0000-0000-000000000010","steps":[\
        {"completedAt":"2026-07-10T09:30:00Z","id":"aaaaaaaa-0000-0000-0000-000000000011",\
        "isComplete":true,"title":"Cut the boards"},\
        {"id":"aaaaaaaa-0000-0000-0000-000000000012","isComplete":false,"title":"Assemble the frame"}],\
        "title":"Build"},\
        {"id":"aaaaaaaa-0000-0000-0000-000000000020","steps":[\
        {"id":"aaaaaaaa-0000-0000-0000-000000000021","isComplete":false,"title":"Fill with soil"}],\
        "title":"Finish"}],\
        "projectID":"aaaaaaaa-0000-0000-0000-000000000001",\
        "title":"Build raised garden beds",\
        "updatedAt":"2026-07-12T22:00:00Z"}
        """
        #expect(json == expected)
    }

    @Test("Snapshot round-trips through the wire coders")
    func roundTrip() throws {
        let context = try makeContext()
        let project = gardenProject(in: context)
        let snapshot = SnapshotBuilder.snapshot(
            for: project,
            updatedAt: RelayDate.date(from: "2026-07-12T22:00:00Z")!
        )

        let data = try RelayJSON.encoder().encode(snapshot)
        let decoded = try RelayJSON.decoder().decode(ShareSnapshot.self, from: data)
        #expect(decoded == snapshot)
    }

    // MARK: - Flat vs milestone convention

    @Test("Flat checklist projects as one empty-title milestone with a stable derived id")
    func flatChecklist() throws {
        let context = try makeContext()
        let project = Project(title: "Paint the bedroom wall")
        project.id = uuid(2)
        context.insert(project)
        task("Wash the wall", id: 30, order: 0, project: project, context: context, done: true,
             completedAt: RelayDate.date(from: "2026-07-01T08:00:00Z"))
        task("Tape the trim", id: 31, order: 1, project: project, context: context)

        let first = SnapshotBuilder.snapshot(for: project)
        let second = SnapshotBuilder.snapshot(for: project)

        #expect(first.milestones.count == 1)
        #expect(first.milestones[0].title.isEmpty)
        #expect(first.milestones[0].steps.map(\.title) == ["Wash the wall", "Tape the trim"])
        #expect(first.milestones[0].id == second.milestones[0].id)
        #expect(UUID(uuidString: first.milestones[0].id) != nil)
        #expect(first.milestones[0].id == first.milestones[0].id.lowercased())
    }

    @Test("A single untitled milestone container keeps its own node id")
    func untitledContainerKeepsID() throws {
        let context = try makeContext()
        let project = Project(title: "Flat via container")
        project.id = uuid(3)
        context.insert(project)
        let container = milestone("", id: 40, order: 0, project: project, context: context)
        task("Only step", id: 41, order: 0, under: container, project: project, context: context)

        let snapshot = SnapshotBuilder.snapshot(for: project)
        #expect(snapshot.milestones.count == 1)
        #expect(snapshot.milestones[0].title.isEmpty)
        #expect(snapshot.milestones[0].id == uuid(40).uuidString.lowercased())
    }

    @Test("Nested sub-tasks flatten depth-first into the milestone's steps")
    func nestedTasksFlatten() throws {
        let context = try makeContext()
        let project = Project(title: "Nested")
        project.id = uuid(4)
        context.insert(project)
        let phase = milestone("Phase", id: 50, order: 0, project: project, context: context)
        let parentTask = task("Parent", id: 51, order: 0, under: phase, project: project, context: context)
        task("Child", id: 52, order: 0, under: parentTask, project: project, context: context)
        task("Sibling", id: 53, order: 1, under: phase, project: project, context: context)

        let snapshot = SnapshotBuilder.snapshot(for: project)
        #expect(snapshot.milestones[0].steps.map(\.title) == ["Parent", "Child", "Sibling"])
    }

    // MARK: - Limits

    @Test("Truncates to 5 milestones, 15 steps each, 200-char titles")
    func truncation() throws {
        let context = try makeContext()
        let project = Project(title: String(repeating: "T", count: 250))
        project.id = uuid(5)
        context.insert(project)

        for m in 0..<7 {
            let node = milestone(
                String(repeating: "M", count: 250), id: 100 + m, order: m,
                project: project, context: context
            )
            for s in 0..<20 {
                task(
                    String(repeating: "S", count: 250), id: 1000 + m * 100 + s, order: s,
                    under: node, project: project, context: context
                )
            }
        }

        let snapshot = SnapshotBuilder.snapshot(for: project)
        #expect(snapshot.title.count == 200)
        #expect(snapshot.milestones.count == 5)
        #expect(snapshot.milestones.allSatisfy { $0.steps.count == 15 })
        #expect(snapshot.milestones.allSatisfy { $0.title.count == 200 })
        #expect(snapshot.milestones.allSatisfy { m in m.steps.allSatisfy { $0.title.count == 200 } })
    }

    @Test("Incomplete steps never carry a completedAt")
    func incompleteStepsDropCompletedAt() throws {
        let context = try makeContext()
        let project = Project(title: "Stale date")
        project.id = uuid(6)
        context.insert(project)
        // A step un-checked after completion can retain a stale date locally.
        task("Unchecked", id: 60, order: 0, project: project, context: context,
             done: false, completedAt: .now)

        let snapshot = SnapshotBuilder.snapshot(for: project)
        #expect(snapshot.milestones[0].steps[0].completedAt == nil)
    }

    // MARK: - Content hash

    @Test("Hash ignores updatedAt but tracks content")
    func hashStability() throws {
        let context = try makeContext()
        let project = gardenProject(in: context)

        let a = SnapshotBuilder.snapshot(for: project, updatedAt: RelayDate.date(from: "2026-07-12T22:00:00Z")!)
        let b = SnapshotBuilder.snapshot(for: project, updatedAt: RelayDate.date(from: "2026-07-13T09:00:00Z")!)
        #expect(SnapshotBuilder.contentHash(of: a) == SnapshotBuilder.contentHash(of: b))

        let step = (project.nodes ?? []).first { $0.id == uuid(12) }!
        step.isComplete = true
        step.completedAt = RelayDate.date(from: "2026-07-13T10:00:00Z")

        let c = SnapshotBuilder.snapshot(for: project, updatedAt: b.updatedAt)
        #expect(SnapshotBuilder.contentHash(of: c) != SnapshotBuilder.contentHash(of: a))
    }

    @Test("Hash tracks title edits")
    func hashTracksTitles() throws {
        let context = try makeContext()
        let project = gardenProject(in: context)
        let before = SnapshotBuilder.contentHash(of: SnapshotBuilder.snapshot(for: project))
        project.title = "Build raised garden beds, v2"
        let after = SnapshotBuilder.contentHash(of: SnapshotBuilder.snapshot(for: project))
        #expect(before != after)
    }
}
