import SwiftUI
import SwiftData
import IdeaSpaceCore

/// The per-node editor reached by tapping a plan row: pin/unpin as the next
/// action, edit title / detail / effort, or delete. All writes go through the
/// injected `modelContext`; `onChange` lets the parent persist and refresh.
struct PlanNodeEditorSheet: View {
    @Bindable var node: PlanNode
    let project: Project
    let onChange: () -> Void

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @State private var detailText: String = ""

    private static let effortOptions: [Int?] = [nil, 15, 30, 45, 60, 90, 120, 180, 240]

    var body: some View {
        NavigationStack {
            Form {
                Section("Title") {
                    TextField("Title", text: $node.title, axis: .vertical)
                        .onChange(of: node.title) { onChange() }
                }

                Section("Detail") {
                    TextField("When / where / first concrete step", text: $detailText, axis: .vertical)
                        .lineLimit(3...8)
                }

                if node.kind == .task {
                    Section("Effort") {
                        Picker("Estimated effort", selection: effortBinding) {
                            ForEach(Self.effortOptions, id: \.self) { option in
                                Text(effortLabel(option)).tag(option)
                            }
                        }
                    }
                }

                if node.kind == .task {
                    Section {
                        Toggle(isOn: pinBinding) {
                            Label("Pin as next action", systemImage: "pin")
                        }
                        .tint(Theme.accent)
                    } footer: {
                        Text("Pinning overrides the automatic next action for this project.")
                    }
                }

                Section {
                    Button(role: .destructive) {
                        modelContext.delete(node)
                        onChange()
                        dismiss()
                    } label: {
                        Label("Delete", systemImage: "trash")
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            .navigationTitle(node.kind == .milestone ? "Milestone" : "Task")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { commitDetail(); dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .onAppear { detailText = RichText.plainText(from: node.detail) }
            .onDisappear { commitDetail() }
        }
    }

    private var effortBinding: Binding<Int?> {
        Binding(
            get: { node.effortMinutes },
            set: { node.effortMinutes = $0; onChange() }
        )
    }

    private var pinBinding: Binding<Bool> {
        Binding(
            get: { node.isPinnedNextAction },
            set: { pinned in
                if pinned {
                    for other in project.nodes ?? [] where other.id != node.id {
                        other.isPinnedNextAction = false
                    }
                }
                node.isPinnedNextAction = pinned
                onChange()
            }
        )
    }

    private func commitDetail() {
        let trimmed = detailText.trimmingCharacters(in: .whitespacesAndNewlines)
        let newData = trimmed.isEmpty ? nil : RichText.encode(AttributedString(trimmed))
        if newData != node.detail {
            node.detail = newData
            onChange()
        }
    }

    private func effortLabel(_ minutes: Int?) -> String {
        guard let minutes else { return "None" }
        return PlanTreeMath.effortLabel(minutes)
    }
}

#if DEBUG
#Preview("Node editor") {
    let (container, project, highlighted) = PreviewSampleData.kitchenProject()
    let node = project.topLevelNodes.first?.orderedChildren.first ?? PlanNode(title: "Sample")
    _ = highlighted
    return PlanNodeEditorSheet(node: node, project: project, onChange: {})
        .modelContainer(container)
}
#endif
