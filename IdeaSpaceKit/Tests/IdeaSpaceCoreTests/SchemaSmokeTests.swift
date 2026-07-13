import Foundation
import SwiftData
import Testing
@testable import IdeaSpaceCore

@Suite("Schema smoke tests")
struct SchemaSmokeTests {
    @Test("Container builds and a full object graph round-trips")
    func graphRoundTrip() throws {
        let container = try Persistence.modelContainer(inMemory: true)
        let context = ModelContext(container)

        let idea = Idea(source: .voice, title: "Fix the fence", bodyPlainText: "Back fence is leaning")
        context.insert(idea)

        let project = Project(title: "Fix the fence", domainTag: "diy")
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

        let projects = try context.fetch(FetchDescriptor<Project>())
        #expect(projects.count == 1)
        let fetched = try #require(projects.first)
        #expect(fetched.topLevelNodes.count == 1)
        #expect(fetched.topLevelNodes.first?.orderedChildren.count == 1)
        #expect(fetched.sourceIdea?.status == .promoted)
        #expect(fetched.materials?.count == 1)
    }

    @Test("Deleting a project cascades to nodes and materials but not the idea")
    func cascadeDelete() throws {
        let container = try Persistence.modelContainer(inMemory: true)
        let context = ModelContext(container)

        let idea = Idea(title: "Paint bedroom")
        context.insert(idea)
        let project = Project(title: "Paint bedroom")
        project.sourceIdea = idea
        context.insert(project)
        let node = PlanNode(title: "Buy paint")
        node.project = project
        context.insert(node)
        try context.save()

        context.delete(project)
        try context.save()

        #expect(try context.fetch(FetchDescriptor<PlanNode>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<Idea>()).count == 1)
    }
}
