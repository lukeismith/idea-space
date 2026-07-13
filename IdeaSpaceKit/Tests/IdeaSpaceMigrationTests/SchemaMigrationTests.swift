import Foundation
import SwiftData
import Testing
@testable import IdeaSpaceCore

// Migration coverage for the SchemaV1 → SchemaV2 lineage (v2 plan §W4).
//
// This target exists BECAUSE these tests are unsafe to run beside the main
// suite: exercising the migration plan materializes the legacy SchemaV1
// entities, and two same-named entity sets in one process corrupt SwiftData's
// process-global registry under parallel container creation (casts start
// resolving "Idea" to the wrong class). In this dedicated process — with the
// suite serialized so container lifecycles never overlap — the canonical
// versioned-schema pattern is safe, and we can do what the shared suite
// cannot: write a store with the REAL shipped v1 schema and migrate it.
@Suite("SchemaV1 → SchemaV2 migration", .serialized)
struct SchemaMigrationTests {

    private func makeStoreDirectory() throws -> URL {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appending(path: "ideaspace-migrationtest-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Opens the store exactly the way the app does (current schema + full
    /// migration plan + cloudKitDatabase: .none), tracking `Persistence.modelContainer`.
    private func openCurrent(at storeURL: URL) throws -> ModelContainer {
        let schema = Schema(versionedSchema: SchemaV2.self)
        let config = ModelConfiguration(schema: schema, url: storeURL, cloudKitDatabase: .none)
        return try ModelContainer(
            for: schema,
            migrationPlan: IdeaSpaceMigrationPlan.self,
            configurations: [config]
        )
    }

    @Test("A store written by the shipped v1 schema migrates losslessly, board fields nil")
    func legacyStoreMigratesLosslessly() throws {
        let dir = try makeStoreDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let storeURL = dir.appending(path: "IdeaSpace.store")

        let ideaID = UUID()
        let projectID = UUID()

        // Write with the REAL v1 schema (1.0.0, no board columns) — the shape
        // sitting on every shipped v1 device.
        do {
            let legacySchema = Schema(versionedSchema: SchemaV1.self)
            let config = ModelConfiguration(schema: legacySchema, url: storeURL, cloudKitDatabase: .none)
            let container = try ModelContainer(for: legacySchema, configurations: config)
            let context = ModelContext(container)

            let idea = SchemaV1.Idea()
            idea.id = ideaID
            idea.sourceRaw = "voice"
            idea.statusRaw = "promoted"
            idea.bodyPlainText = "Back fence is leaning"
            idea.tags = ["outdoor", "urgent"]
            context.insert(idea)

            let project = SchemaV1.Project()
            project.id = projectID
            project.title = "Fix the fence"
            project.domainTag = "diy"
            project.sourceIdea = idea
            context.insert(project)

            let milestone = SchemaV1.PlanNode()
            milestone.title = "Prep"
            milestone.kindRaw = "milestone"
            milestone.project = project
            let step = SchemaV1.PlanNode()
            step.title = "Buy post mix"
            step.orderIndex = 0
            step.parent = milestone
            step.project = project
            context.insert(milestone)
            context.insert(step)

            let material = SchemaV1.Material()
            material.name = "Post mix"
            material.quantity = "2 bags"
            material.project = project
            context.insert(material)

            try context.save()
        }

        // Reopen through the migration plan — the exact path a v1 device's
        // first v1.1 launch takes. Must not throw, must not lose or duplicate.
        let container = try openCurrent(at: storeURL)
        let context = ModelContext(container)

        #expect(try context.fetch(FetchDescriptor<Idea>()).count == 1)
        #expect(try context.fetch(FetchDescriptor<Project>()).count == 1)
        #expect(try context.fetch(FetchDescriptor<PlanNode>()).count == 2)
        #expect(try context.fetch(FetchDescriptor<Material>()).count == 1)

        let idea = try #require(try context.fetch(FetchDescriptor<Idea>()).first)
        #expect(idea.id == ideaID)
        #expect(idea.bodyPlainText == "Back fence is leaning")
        #expect(idea.status == .promoted)
        #expect(idea.tags == ["outdoor", "urgent"])
        // The migrated pre-board row lands on the unsorted shelf.
        #expect(idea.boardX == nil)
        #expect(idea.boardY == nil)

        let project = try #require(idea.project)
        #expect(project.id == projectID)
        #expect(project.materials?.count == 1)
        #expect(project.topLevelNodes.count == 1)
        #expect(project.topLevelNodes.first?.orderedChildren.count == 1)

        // The migrated store is fully writable under the new schema.
        idea.boardX = 100
        idea.boardY = 200
        try context.save()
    }

    @Test("A migrated store reopens as current with no second migration surprises")
    func migratedStoreReopensCleanly() throws {
        let dir = try makeStoreDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let storeURL = dir.appending(path: "IdeaSpace.store")

        do {
            let legacySchema = Schema(versionedSchema: SchemaV1.self)
            let config = ModelConfiguration(schema: legacySchema, url: storeURL, cloudKitDatabase: .none)
            let container = try ModelContainer(for: legacySchema, configurations: config)
            let context = ModelContext(container)
            let idea = SchemaV1.Idea()
            idea.bodyPlainText = "One legacy idea"
            context.insert(idea)
            try context.save()
        }

        // First open migrates; second open must be a plain load.
        do {
            let container = try openCurrent(at: storeURL)
            let context = ModelContext(container)
            let idea = try #require(try context.fetch(FetchDescriptor<Idea>()).first)
            idea.boardX = 42.5
            idea.boardY = -17.25
            try context.save()
        }
        let container = try openCurrent(at: storeURL)
        let context = ModelContext(container)
        let ideas = try context.fetch(FetchDescriptor<Idea>())
        #expect(ideas.count == 1)
        #expect(ideas.first?.boardX == 42.5)
        #expect(ideas.first?.boardY == -17.25)
    }

    @Test("A store created by the current schema round-trips a full graph")
    func fullGraphRoundTripsOnDisk() throws {
        let dir = try makeStoreDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let storeURL = dir.appending(path: "IdeaSpace.store")

        let ideaID = UUID()

        do {
            let container = try openCurrent(at: storeURL)
            let context = ModelContext(container)
            let idea = Idea(source: .voice, title: nil, bodyPlainText: "Back fence is leaning")
            idea.id = ideaID
            context.insert(idea)
            let project = Project(title: "Fix the fence", domainTag: "diy")
            project.sourceIdea = idea
            context.insert(project)
            try context.save()
        }

        let container = try openCurrent(at: storeURL)
        let context = ModelContext(container)
        let idea = try #require(try context.fetch(FetchDescriptor<Idea>()).first)
        #expect(idea.id == ideaID)
        #expect(idea.boardX == nil && idea.boardY == nil)
        #expect(idea.project?.title == "Fix the fence")
    }
}
