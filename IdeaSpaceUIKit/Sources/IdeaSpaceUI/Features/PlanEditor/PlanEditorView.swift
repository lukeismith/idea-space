import SwiftUI
import SwiftData
import IdeaSpaceCore

/// Structural plan editing: reorder within each level, swipe-delete, add
/// tasks/milestones, indent/outdent (respecting the depth-2 cap), inline rename,
/// and an effort stepper. Every mutation persists via `context.save`.
struct PlanEditorView: View {
    let project: Project

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    static let effortOptions: [Int?] = [nil, 15, 30, 45, 60, 90, 120, 180, 240]

    private var topLevelTasks: [PlanNode] {
        project.topLevelNodes.filter { $0.kind == .task }
    }
    private var milestones: [PlanNode] {
        project.topLevelNodes.filter { $0.kind == .milestone }
    }

    var body: some View {
        NavigationStack {
            List {
                if project.topLevelNodes.isEmpty {
                    ContentUnavailableView(
                        "Empty plan",
                        systemImage: "checklist",
                        description: Text("Add a task or a milestone to get started.")
                    )
                }

                if !topLevelTasks.isEmpty {
                    Section("Steps") {
                        ForEach(topLevelTasks) { task in
                            TaskEditRow(node: task, onChange: save)
                                .contextMenu {
                                    if !milestones.isEmpty {
                                        Button { indent(task) } label: {
                                            Label("Move under last milestone", systemImage: "arrow.turn.down.right")
                                        }
                                    }
                                    Button(role: .destructive) { deleteTopLevel(task) } label: {
                                        Label("Delete", systemImage: "trash")
                                    }
                                }
                        }
                        .onMove(perform: moveTasks)
                        .onDelete(perform: deleteTasks)
                    }
                }

                ForEach(milestones) { milestone in
                    Section {
                        ForEach(milestone.orderedChildren) { child in
                            TaskEditRow(node: child, onChange: save)
                                .contextMenu {
                                    Button { outdent(child, from: milestone) } label: {
                                        Label("Move to top level", systemImage: "arrow.turn.up.left")
                                    }
                                    Button(role: .destructive) { deleteChild(child, from: milestone) } label: {
                                        Label("Delete", systemImage: "trash")
                                    }
                                }
                        }
                        .onMove { moveChildren(in: milestone, from: $0, to: $1) }
                        .onDelete { deleteChildren(in: milestone, offsets: $0) }

                        Button { addTask(under: milestone) } label: {
                            Label("Add task", systemImage: "plus.circle")
                        }
                        .tint(Theme.accent)
                    } header: {
                        MilestoneHeaderRow(
                            milestone: milestone,
                            canMoveUp: milestones.first?.id != milestone.id,
                            canMoveDown: milestones.last?.id != milestone.id,
                            onChange: save,
                            onMoveUp: { moveMilestone(milestone, up: true) },
                            onMoveDown: { moveMilestone(milestone, up: false) },
                            onDelete: { deleteMilestone(milestone) }
                        )
                    }
                }
            }
            .navigationTitle("Edit plan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { save(); dismiss() }.fontWeight(.semibold)
                }
                ToolbarItem(placement: .topBarLeading) { EditButton() }
                ToolbarItem(placement: .secondaryAction) {
                    Button { addTask() } label: { Label("Add task", systemImage: "plus") }
                }
                ToolbarItem(placement: .secondaryAction) {
                    Button { addMilestone() } label: { Label("Add milestone", systemImage: "square.stack.3d.up") }
                }
            }
        }
    }

    // MARK: - Reordering

    private func moveTasks(from: IndexSet, to: Int) {
        var arr = topLevelTasks
        arr.move(fromOffsets: from, toOffset: to)
        for (index, task) in arr.enumerated() { task.orderIndex = index }
        let base = arr.count
        for (index, milestone) in milestones.enumerated() { milestone.orderIndex = base + index }
        save()
    }

    private func moveChildren(in milestone: PlanNode, from: IndexSet, to: Int) {
        var arr = milestone.orderedChildren
        arr.move(fromOffsets: from, toOffset: to)
        for (index, child) in arr.enumerated() { child.orderIndex = index }
        save()
    }

    private func moveMilestone(_ milestone: PlanNode, up: Bool) {
        var arr = milestones
        guard let index = arr.firstIndex(where: { $0.id == milestone.id }) else { return }
        let target = up ? index - 1 : index + 1
        guard arr.indices.contains(target) else { return }
        arr.swapAt(index, target)
        let base = topLevelTasks.count
        for (offset, node) in arr.enumerated() { node.orderIndex = base + offset }
        save()
    }

    // MARK: - Add

    private func addTask() {
        let node = PlanNode(title: "", kind: .task, orderIndex: nextOrderIndex(project.topLevelNodes))
        node.project = project
        modelContext.insert(node)
        reindexTopLevel()
        save()
    }

    private func addMilestone() {
        let node = PlanNode(title: "", kind: .milestone, orderIndex: nextOrderIndex(project.topLevelNodes))
        node.project = project
        modelContext.insert(node)
        reindexTopLevel()
        save()
    }

    private func addTask(under milestone: PlanNode) {
        let node = PlanNode(title: "", kind: .task, orderIndex: nextOrderIndex(milestone.children ?? []))
        node.parent = milestone
        node.project = project
        modelContext.insert(node)
        reindexChildren(of: milestone)
        save()
    }

    // MARK: - Indent / outdent (depth cap 2)

    private func indent(_ task: PlanNode) {
        guard let milestone = milestones.last else { return }
        task.orderIndex = nextOrderIndex(milestone.children ?? [])
        task.parent = milestone
        reindexChildren(of: milestone)
        reindexTopLevel()
        save()
    }

    private func outdent(_ task: PlanNode, from milestone: PlanNode) {
        task.parent = nil
        task.orderIndex = nextOrderIndex(project.topLevelNodes)
        reindexChildren(of: milestone)
        reindexTopLevel()
        save()
    }

    // MARK: - Delete

    private func deleteTasks(_ offsets: IndexSet) {
        let tasks = topLevelTasks
        for index in offsets { modelContext.delete(tasks[index]) }
        reindexTopLevel()
        save()
    }

    private func deleteTopLevel(_ node: PlanNode) {
        modelContext.delete(node)
        reindexTopLevel()
        save()
    }

    private func deleteChildren(in milestone: PlanNode, offsets: IndexSet) {
        let kids = milestone.orderedChildren
        for index in offsets { modelContext.delete(kids[index]) }
        reindexChildren(of: milestone)
        save()
    }

    private func deleteChild(_ child: PlanNode, from milestone: PlanNode) {
        modelContext.delete(child)
        reindexChildren(of: milestone)
        save()
    }

    private func deleteMilestone(_ milestone: PlanNode) {
        modelContext.delete(milestone)
        reindexTopLevel()
        save()
    }

    // MARK: - Reindex + persist

    private func reindexTopLevel() {
        var index = 0
        for task in topLevelTasks { task.orderIndex = index; index += 1 }
        for milestone in milestones { milestone.orderIndex = index; index += 1 }
    }

    private func reindexChildren(of milestone: PlanNode) {
        for (index, child) in milestone.orderedChildren.enumerated() { child.orderIndex = index }
    }

    private func save() {
        try? modelContext.save()
    }
}

// MARK: - Rows

private struct TaskEditRow: View {
    @Bindable var node: PlanNode
    let onChange: () -> Void

    var body: some View {
        HStack(spacing: Theme.Spacing.s) {
            Image(systemName: "line.3.horizontal")
                .font(Theme.Font.footnote)
                .foregroundStyle(Theme.tertiaryText)

            TextField("Step", text: $node.title, axis: .vertical)
                .onChange(of: node.title) { onChange() }

            Spacer(minLength: Theme.Spacing.s)

            Menu {
                ForEach(PlanEditorView.effortOptions, id: \.self) { option in
                    Button {
                        node.effortMinutes = option
                        onChange()
                    } label: {
                        if node.effortMinutes == option {
                            Label(effortLabel(option), systemImage: "checkmark")
                        } else {
                            Text(effortLabel(option))
                        }
                    }
                }
            } label: {
                Text(node.effortMinutes.map { PlanTreeMath.effortLabel($0) } ?? "Effort")
                    .font(Theme.Font.numeric)
                    .foregroundStyle(Theme.secondaryText)
                    .padding(.horizontal, Theme.Spacing.s)
                    .padding(.vertical, 3)
                    .background(Theme.fill, in: Capsule())
            }
        }
    }

    private func effortLabel(_ minutes: Int?) -> String {
        guard let minutes else { return "None" }
        return PlanTreeMath.effortLabel(minutes)
    }
}

private struct MilestoneHeaderRow: View {
    @Bindable var milestone: PlanNode
    let canMoveUp: Bool
    let canMoveDown: Bool
    let onChange: () -> Void
    let onMoveUp: () -> Void
    let onMoveDown: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: Theme.Spacing.s) {
            TextField("Milestone", text: $milestone.title)
                .font(Theme.Font.headline)
                .textCase(nil)
                .foregroundStyle(Theme.primaryText)
                .onChange(of: milestone.title) { onChange() }

            Spacer(minLength: Theme.Spacing.s)

            Menu {
                Button(action: onMoveUp) { Label("Move up", systemImage: "arrow.up") }
                    .disabled(!canMoveUp)
                Button(action: onMoveDown) { Label("Move down", systemImage: "arrow.down") }
                    .disabled(!canMoveDown)
                Button(role: .destructive, action: onDelete) {
                    Label("Delete milestone", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .foregroundStyle(Theme.accent)
            }
        }
    }
}

#if DEBUG
#Preview("Plan editor — milestones") {
    let (container, project, _) = PreviewSampleData.kitchenProject()
    return PlanEditorView(project: project)
        .modelContainer(container)
}

#Preview("Plan editor — flat") {
    let (container, project) = PreviewSampleData.flatChecklist()
    return PlanEditorView(project: project)
        .modelContainer(container)
}
#endif

/// Deleting low-index nodes then appending used count-based indices, which
/// collide with survivors and make DFS order nondeterministic.
private func nextOrderIndex(_ nodes: [PlanNode]) -> Int {
    (nodes.map(\.orderIndex).max() ?? -1) + 1
}
