import Foundation
import SwiftData

/// The two funnel transitions every feature shares: idea → project (promote)
/// and draft → plan (acceptance). Drafts only become PlanNodes here, after
/// explicit user acceptance (design §5.1).
@MainActor
public enum ProjectFactory {

    @discardableResult
    public static func promote(_ idea: Idea, in context: ModelContext) throws -> Project {
        let fallbackTitle = String(idea.bodyPlainText.prefix(60))
        let project = Project(title: idea.title ?? (fallbackTitle.isEmpty ? "New project" : fallbackTitle))
        project.sourceIdea = idea
        project.notes = idea.body
        project.notesPlainText = idea.bodyPlainText
        context.insert(project)
        idea.status = .promoted
        // Hand attachments to the project entirely — keeping the idea link
        // would let a future idea deletion cascade into the project's photos.
        for attachment in idea.attachments ?? [] {
            attachment.project = project
            attachment.idea = nil
        }
        try context.save()
        return project
    }

    /// Replaces the project's current plan with the draft (initial acceptance
    /// and re-planning are the same operation in v1). Materials are appended,
    /// never removed — the user may have marked some acquired.
    public static func apply(_ draft: PlanDraft, to project: Project, in context: ModelContext) throws {
        for node in project.topLevelNodes {
            context.delete(node)
        }
        if project.title.isEmpty {
            project.title = draft.title
        }

        let isFlat = draft.milestones.count == 1 && draft.milestones[0].title.isEmpty
        if isFlat {
            for (index, step) in draft.milestones[0].steps.enumerated() {
                insertNode(from: step, kind: .task, orderIndex: index, parent: nil, project: project, context: context)
            }
        } else {
            for (mIndex, milestone) in draft.milestones.enumerated() {
                let milestoneNode = PlanNode(title: milestone.title, kind: .milestone, orderIndex: mIndex)
                milestoneNode.project = project
                context.insert(milestoneNode)
                for (sIndex, step) in milestone.steps.enumerated() {
                    insertNode(from: step, kind: .task, orderIndex: sIndex, parent: milestoneNode, project: project, context: context)
                }
            }
        }

        var existingMaterials = Set((project.materials ?? []).map { $0.name.lowercased() })
        var nextIndex = (project.materials ?? []).count
        for name in draft.materials where !existingMaterials.contains(name.lowercased()) {
            existingMaterials.insert(name.lowercased())
            let material = Material(name: name, orderIndex: nextIndex)
            material.project = project
            context.insert(material)
            nextIndex += 1
        }
        try context.save()
    }

    public static func activeProjectCount(in context: ModelContext) -> Int {
        let active = ProjectStatus.active.rawValue
        let descriptor = FetchDescriptor<Project>(predicate: #Predicate { $0.statusRaw == active })
        return (try? context.fetchCount(descriptor)) ?? 0
    }

    private static func insertNode(
        from step: DraftStep,
        kind: NodeKind,
        orderIndex: Int,
        parent: PlanNode?,
        project: Project,
        context: ModelContext
    ) {
        let node = PlanNode(title: step.title, kind: kind, orderIndex: orderIndex)
        node.parent = parent
        node.project = project
        node.effortMinutes = step.effortMinutes
        if let detail = step.detail, !detail.isEmpty {
            node.detail = RichText.encode(AttributedString(detail))
        }
        context.insert(node)
    }
}
