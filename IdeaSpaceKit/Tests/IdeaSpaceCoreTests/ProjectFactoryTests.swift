import Foundation
import SwiftData
import Testing
@testable import IdeaSpaceCore

@Suite("ProjectFactory")
@MainActor
struct ProjectFactoryTests {
    private func makeContext() throws -> ModelContext {
        ModelContext(try Persistence.modelContainer(inMemory: true))
    }

    @Test("Promote links idea, carries notes and attachments")
    func promote() throws {
        let context = try makeContext()
        let idea = Idea(source: .photo, title: "Fix the fence", bodyPlainText: "Back fence leaning")
        let attachment = Attachment(type: .photo)
        attachment.idea = idea
        context.insert(idea)
        context.insert(attachment)

        let project = try ProjectFactory.promote(idea, in: context)

        #expect(project.title == "Fix the fence")
        #expect(project.sourceIdea?.id == idea.id)
        #expect(idea.status == .promoted)
        #expect(project.notesPlainText == "Back fence leaning")
        #expect(attachment.project?.id == project.id)
    }

    @Test("Flat draft becomes depth-1 task list")
    func flatDraft() throws {
        let context = try makeContext()
        let project = Project(title: "")
        context.insert(project)
        let draft = PlanDraft(
            title: "Paint the bedroom",
            complexity: .simple,
            milestones: [DraftMilestone(title: "", steps: [
                DraftStep(title: "Buy paint", effortMinutes: 45),
                DraftStep(title: "Tape edges", detail: "Use the good tape"),
            ])],
            materials: ["Paint", "Tape"],
            origin: .template
        )

        try ProjectFactory.apply(draft, to: project, in: context)

        #expect(project.title == "Paint the bedroom")
        let top = project.topLevelNodes
        #expect(top.count == 2)
        #expect(top.allSatisfy { $0.kind == .task && $0.isLeaf })
        #expect(top[0].effortMinutes == 45)
        #expect(RichText.plainText(from: top[1].detail) == "Use the good tape")
        #expect(project.materials?.count == 2)
    }

    @Test("Complex draft becomes milestone tree; re-apply replaces plan, appends materials")
    func complexDraftAndReplace() throws {
        let context = try makeContext()
        let project = Project(title: "Kitchen")
        context.insert(project)
        let material = Material(name: "Paint")
        material.isAcquired = true
        material.project = project
        context.insert(material)

        let draft = PlanDraft(
            title: "Redo the kitchen",
            complexity: .complex,
            milestones: [
                DraftMilestone(title: "Plan", steps: [DraftStep(title: "Measure")]),
                DraftMilestone(title: "Demo", steps: [DraftStep(title: "Remove cabinets")]),
            ],
            materials: ["paint", "Cabinets"],
            origin: .foundationModel
        )
        try ProjectFactory.apply(draft, to: project, in: context)

        #expect(project.title == "Kitchen")
        #expect(project.topLevelNodes.count == 2)
        #expect(project.topLevelNodes.allSatisfy { $0.kind == .milestone })
        #expect(project.topLevelNodes[0].orderedChildren.first?.title == "Measure")
        // "paint" deduped case-insensitively; acquired flag preserved
        #expect(project.materials?.count == 2)
        #expect(project.materials?.first { $0.name == "Paint" }?.isAcquired == true)

        let replacement = PlanDraft(
            title: "x",
            complexity: .simple,
            milestones: [DraftMilestone(title: "", steps: [DraftStep(title: "Just clean it")])],
            origin: .manual
        )
        try ProjectFactory.apply(replacement, to: project, in: context)
        #expect(project.topLevelNodes.count == 1)
        #expect(try context.fetch(FetchDescriptor<PlanNode>()).count == 1)
    }

    @Test("activeProjectCount counts only active")
    func activeCount() throws {
        let context = try makeContext()
        let active = Project(title: "A")
        let done = Project(title: "B")
        done.status = .done
        context.insert(active)
        context.insert(done)
        try context.save()
        #expect(ProjectFactory.activeProjectCount(in: context) == 1)
    }
}
