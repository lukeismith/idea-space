import Foundation
import SwiftData
import Testing
@testable import IdeaSpaceCore

// On-disk persistence coverage for the v2 board-position fields (v2 plan §W4).
// v1.1 adds boardX/boardY to `Idea` as additive optionals, keeping the schema
// at versionIdentifier 1.0.0 with no explicit migration stage — it relies on
// SwiftData's automatic lightweight migration for a v1 store. SchemaSmokeTests
// only exercise IN-MEMORY stores, which never migrate and never touch disk.
// These tests drive the real on-disk `ModelConfiguration` + `IdeaSpaceMigrationPlan`
// path: they prove the migration plan opens a persistent store cleanly and that
// the new columns round-trip to and from disk (including the nil default that a
// pre-board row would carry).
//
// NOTE (why this is a round-trip, not a two-schema migration test): a faithful
// v1→v1.1 test needs a second `@Model` type named `Idea` (same SwiftData entity
// name, minus the board columns) to write the "old" store. Two live @Model
// classes sharing an entity name pollute the process-global Core Data entity
// registry, and under Swift Testing's parallel execution that makes a
// production test setting `boardX` crash the whole process with
// NSUnknownKeyException. A faithful migration test therefore belongs in an
// isolated target or as a committed binary store fixture, not this shared
// `swift test` process. The old→new migration itself was verified manually and
// is safe; see the review report.
@Suite("Schema on-disk persistence (board fields)")
struct SchemaMigrationTests {

    private func makeStoreDirectory() throws -> URL {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appending(path: "ideaspace-storetest-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Opens the store the way the app does (current schema + migration plan +
    /// cloudKitDatabase: .none), tracking `Persistence.modelContainer`.
    private func openCurrent(at storeURL: URL) throws -> ModelContext {
        let schema = Schema(versionedSchema: SchemaV1.self)
        let config = ModelConfiguration(schema: schema, url: storeURL, cloudKitDatabase: .none)
        let container = try ModelContainer(
            for: schema,
            migrationPlan: IdeaSpaceMigrationPlan.self,
            configurations: [config]
        )
        return ModelContext(container)
    }

    @Test("The migration plan opens a persistent store and a full graph survives a reopen")
    func fullGraphRoundTripsOnDisk() throws {
        let dir = try makeStoreDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let storeURL = dir.appending(path: "IdeaSpace.store")

        let ideaID = UUID()
        let projectID = UUID()

        do {
            let context = try openCurrent(at: storeURL)
            let idea = Idea(source: .voice, title: nil, bodyPlainText: "Back fence is leaning")
            idea.id = ideaID
            idea.tags = ["outdoor", "urgent"]
            context.insert(idea)

            let project = Project(title: "Fix the fence", domainTag: "diy")
            project.id = projectID
            project.sourceIdea = idea
            context.insert(project)
            idea.status = .promoted

            let milestone = PlanNode(title: "Prep", kind: .milestone, orderIndex: 0)
            milestone.project = project
            let step = PlanNode(title: "Buy post mix", kind: .task, orderIndex: 0)
            step.parent = milestone
            step.project = project
            context.insert(milestone)
            context.insert(step)

            let material = Material(name: "Post mix", quantity: "2 bags")
            material.project = project
            context.insert(material)

            try context.save()
        }

        // Reopen from disk through the migration plan — this is the path a
        // launch takes, and it must not throw or drop rows.
        let context = try openCurrent(at: storeURL)

        #expect(try context.fetch(FetchDescriptor<Idea>()).count == 1)
        #expect(try context.fetch(FetchDescriptor<Project>()).count == 1)
        #expect(try context.fetch(FetchDescriptor<PlanNode>()).count == 2)
        #expect(try context.fetch(FetchDescriptor<Material>()).count == 1)

        let idea = try #require(try context.fetch(FetchDescriptor<Idea>()).first)
        #expect(idea.id == ideaID)
        #expect(idea.bodyPlainText == "Back fence is leaning")
        #expect(idea.status == .promoted)
        #expect(idea.tags == ["outdoor", "urgent"])
        // A freshly inserted idea leaves the board columns unset — exactly the
        // state a migrated pre-board row carries.
        #expect(idea.boardX == nil)
        #expect(idea.boardY == nil)
        let project = try #require(idea.project)
        #expect(project.id == projectID)
        #expect(project.materials?.count == 1)
        #expect(project.topLevelNodes.count == 1)
        #expect(project.topLevelNodes.first?.orderedChildren.count == 1)
    }

    @Test("Board positions persist to disk and default to nil for unsorted ideas")
    func boardPositionsRoundTripOnDisk() throws {
        let dir = try makeStoreDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let storeURL = dir.appending(path: "IdeaSpace.store")

        let ids = (0..<5).map { _ in UUID() }
        let placedID = ids[2]

        do {
            let context = try openCurrent(at: storeURL)
            for (offset, id) in ids.enumerated() {
                let idea = Idea(source: .text, bodyPlainText: "Idea \(offset)")
                idea.id = id
                idea.status = [.inbox, .someday, .archived][offset % 3]
                context.insert(idea)
            }
            try context.save()

            // Place exactly one card; the rest stay on the unsorted shelf (nil).
            let placed = try #require(
                try context.fetch(FetchDescriptor<Idea>()).first { $0.id == placedID }
            )
            placed.boardX = 42.5
            placed.boardY = -17.25
            try context.save()
        }

        let context = try openCurrent(at: storeURL)
        let ideas = try context.fetch(FetchDescriptor<Idea>())
        #expect(ideas.count == 5)                     // no loss
        #expect(Set(ideas.map(\.id)).count == 5)      // no duplication

        let placed = try #require(ideas.first { $0.id == placedID })
        #expect(placed.boardX == 42.5)
        #expect(placed.boardY == -17.25)
        // Only the placed card carries a position; the others round-trip as nil.
        #expect(ideas.filter { $0.boardX != nil }.count == 1)
        #expect(ideas.filter { $0.id != placedID }.allSatisfy { $0.boardX == nil && $0.boardY == nil })
    }
}
