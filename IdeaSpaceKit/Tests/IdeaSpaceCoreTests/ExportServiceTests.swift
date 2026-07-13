import Foundation
import SwiftData
import Testing
@testable import IdeaSpaceCore

@MainActor
@Suite("Export service", .serialized)
struct ExportServiceTests {

    @Test("Produces a non-empty zip and stages the expected file tree")
    func exportProducesArchive() async throws {
        let container = try Persistence.modelContainer(inMemory: true)
        let context = ModelContext(container)

        let project = Project(title: "Fix the Fence", domainTag: "diy")
        context.insert(project)

        let photo = Attachment(type: .photo)
        photo.data = Data([0x00, 0x01, 0x02, 0x03, 0x04])
        photo.project = project
        context.insert(photo)

        let node = PlanNode(title: "Buy post mix", kind: .task, orderIndex: 0)
        node.project = project
        context.insert(node)

        let idea = Idea(source: .text, title: "Buy a drill", bodyPlainText: "Cordless, 18V")
        context.insert(idea)

        try context.save()

        let url = try await ExportService().export(context: context)

        let fileManager = FileManager.default
        #expect(fileManager.fileExists(atPath: url.path))
        let size = try (fileManager.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        #expect(size > 0)

        let staging = ExportService.stagingDirectory
        #expect(fileManager.fileExists(atPath: staging.appending(path: "ideas.md").path))
        #expect(fileManager.fileExists(atPath: staging.appending(path: "Projects/fix-the-fence.md").path))
        #expect(fileManager.fileExists(atPath: staging.appending(path: "Attachments/fix-the-fence/001.heic").path))

        let projectMarkdown = try String(
            contentsOf: staging.appending(path: "Projects/fix-the-fence.md"),
            encoding: .utf8
        )
        #expect(projectMarkdown.contains("# Fix the Fence"))
        #expect(projectMarkdown.contains("- [ ] Buy post mix"))
    }

    @Test("Slug collisions get numeric suffixes")
    func slugCollisions() async throws {
        let container = try Persistence.modelContainer(inMemory: true)
        let context = ModelContext(container)

        for _ in 0..<3 {
            let project = Project(title: "Paint the Room")
            context.insert(project)
        }
        try context.save()

        _ = try await ExportService().export(context: context)

        let projectsDir = ExportService.stagingDirectory.appending(path: "Projects")
        let names = try FileManager.default
            .contentsOfDirectory(atPath: projectsDir.path)
            .sorted()
        #expect(names == ["paint-the-room-2.md", "paint-the-room-3.md", "paint-the-room.md"])
    }
}
