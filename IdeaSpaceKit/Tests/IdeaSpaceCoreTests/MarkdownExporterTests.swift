import Foundation
import SwiftData
import Testing
@testable import IdeaSpaceCore

@Suite("Markdown export golden files")
struct MarkdownExporterTests {

    private func utcDate(_ year: Int, _ month: Int, _ day: Int) -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = 12
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar.date(from: components)!
    }

    @Test("Project renders to the expected Markdown")
    func projectGolden() throws {
        let container = try Persistence.modelContainer(inMemory: true)
        let context = ModelContext(container)

        let project = Project(title: "Fix the Fence", domainTag: "diy")
        project.createdAt = utcDate(2026, 3, 15)
        project.completedAt = utcDate(2026, 4, 1)
        project.status = .done
        let notes = try AttributedString(
            markdown: "This is **important**.",
            options: .init(interpretedSyntax: .full)
        )
        project.notes = RichText.encode(notes)
        context.insert(project)

        let prep = PlanNode(title: "Prep", kind: .milestone, orderIndex: 0)
        prep.project = project
        context.insert(prep)

        let buy = PlanNode(title: "Buy post mix", kind: .task, orderIndex: 0)
        buy.effortMinutes = 45
        buy.parent = prep
        buy.project = project
        context.insert(buy)

        let measure = PlanNode(title: "Measure the gap", kind: .task, orderIndex: 0)
        measure.isComplete = true
        measure.parent = buy
        measure.project = project
        context.insert(measure)

        let clear = PlanNode(title: "Clear the area", kind: .task, orderIndex: 1)
        clear.isComplete = true
        clear.parent = prep
        clear.project = project
        context.insert(clear)

        let build = PlanNode(title: "Build", kind: .milestone, orderIndex: 1)
        build.project = project
        context.insert(build)

        let posts = PlanNode(title: "Set the posts", kind: .task, orderIndex: 0)
        posts.parent = build
        posts.project = project
        context.insert(posts)

        let postMix = Material(name: "Post mix", quantity: "2 bags", orderIndex: 0)
        postMix.project = project
        context.insert(postMix)
        let gravel = Material(name: "Gravel", orderIndex: 1)
        gravel.isAcquired = true
        gravel.project = project
        context.insert(gravel)

        try context.save()

        let expected = [
            "---",
            "title: \"Fix the Fence\"",
            "status: done",
            "created: 2026-03-15",
            "completed: 2026-04-01",
            "domain: diy",
            "---",
            "",
            "# Fix the Fence",
            "",
            "This is **important**.",
            "",
            "## Prep",
            "",
            "- [ ] Buy post mix (~45 min)",
            "  - [x] Measure the gap",
            "- [x] Clear the area",
            "",
            "## Build",
            "",
            "- [ ] Set the posts",
            "",
            "## Materials",
            "",
            "- [ ] Post mix (2 bags)",
            "- [x] Gravel",
        ].joined(separator: "\n")

        #expect(MarkdownExporter.markdown(for: project) == expected)
    }

    @Test("Ideas render grouped by board section, archived folds into Someday, promoted excluded")
    func ideasGolden() throws {
        let container = try Persistence.modelContainer(inMemory: true)
        let context = ModelContext(container)

        let drill = Idea(source: .text, title: "Buy a drill", bodyPlainText: "Cordless, 18V")
        drill.createdAt = utcDate(2026, 3, 10)  // .inbox by default

        let deck = Idea(source: .text, title: "Prioritize the deck", bodyPlainText: "Start this month")
        deck.createdAt = utcDate(2026, 3, 11)
        deck.status = .priority

        let weld = Idea(source: .photo, title: "Learn to weld")
        weld.createdAt = utcDate(2026, 3, 12)
        weld.status = .someday

        // Legacy archived row (reconciliation would flip it; export must still
        // place it — under Someday, never dropped).
        let old = Idea(source: .voice, title: "Old idea", transcript: "spoken words here")
        old.createdAt = utcDate(2026, 3, 13)
        old.status = .archived

        let promoted = Idea(source: .text, title: "Already a project")
        promoted.createdAt = utcDate(2026, 3, 14)
        promoted.status = .promoted

        for idea in [promoted, old, drill, deck, weld] { context.insert(idea) }
        try context.save()

        let expected = [
            "# Ideas",
            "",
            "## Idea Space",
            "",
            "### Buy a drill",
            "",
            "- Source: text",
            "- Captured: 2026-03-10",
            "",
            "Cordless, 18V",
            "",
            "## Priority",
            "",
            "### Prioritize the deck",
            "",
            "- Source: text",
            "- Captured: 2026-03-11",
            "",
            "Start this month",
            "",
            "## Someday",
            "",
            "### Learn to weld",
            "",
            "- Source: photo",
            "- Captured: 2026-03-12",
            "",
            "### Old idea",
            "",
            "- Source: voice",
            "- Captured: 2026-03-13",
            "",
            "**Transcript:** spoken words here",
        ].joined(separator: "\n")

        #expect(MarkdownExporter.markdown(forIdeas: [promoted, old, drill, deck, weld]) == expected)
    }
}
