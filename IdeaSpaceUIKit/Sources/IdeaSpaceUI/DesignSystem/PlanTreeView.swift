import SwiftUI
import IdeaSpaceCore

/// The signature plan renderer (design §11). Draws a `PlanNode` tree: milestones
/// become section headers with a progress fraction, tasks become rows with a
/// satisfying check-off. Indentation tracks depth; a completed milestone dims;
/// the highlighted node (the Today next action) gets a quiet accent wash.
///
/// This view **mutates nothing** — it reads models and routes intent through the
/// `onToggle` / `onTapNode` callbacks. The caller owns the SwiftData writes.
public struct PlanTreeView: View {
    private let nodes: [PlanNode]
    private let highlightedNodeID: UUID?
    private let onToggle: (PlanNode) -> Void
    private let onTapNode: ((PlanNode) -> Void)?

    public init(
        nodes: [PlanNode],
        highlightedNodeID: UUID? = nil,
        onToggle: @escaping (PlanNode) -> Void,
        onTapNode: ((PlanNode) -> Void)? = nil
    ) {
        self.nodes = nodes
        self.highlightedNodeID = highlightedNodeID
        self.onToggle = onToggle
        self.onTapNode = onTapNode
    }

    public var body: some View {
        LazyVStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            ForEach(nodes, id: \.id) { node in
                PlanNodeRows(
                    node: node,
                    depth: 0,
                    highlightedNodeID: highlightedNodeID,
                    onToggle: onToggle,
                    onTapNode: onTapNode
                )
            }
        }
    }
}

// MARK: - Recursive rows

private struct PlanNodeRows: View {
    let node: PlanNode
    let depth: Int
    let highlightedNodeID: UUID?
    let onToggle: (PlanNode) -> Void
    let onTapNode: ((PlanNode) -> Void)?

    var body: some View {
        if node.kind == .milestone {
            MilestoneHeader(node: node, depth: depth)
                .padding(.top, depth == 0 ? Theme.Spacing.s : 0)
            ForEach(node.orderedChildren, id: \.id) { child in
                PlanNodeRows(
                    node: child,
                    depth: depth + 1,
                    highlightedNodeID: highlightedNodeID,
                    onToggle: onToggle,
                    onTapNode: onTapNode
                )
            }
        } else {
            TaskRow(
                node: node,
                depth: depth,
                isHighlighted: node.id == highlightedNodeID,
                onToggle: onToggle,
                onTapNode: onTapNode
            )
            // Defensive: tasks are leaves in v1, but a sub-tree still renders.
            ForEach(node.orderedChildren, id: \.id) { child in
                PlanNodeRows(
                    node: child,
                    depth: depth + 1,
                    highlightedNodeID: highlightedNodeID,
                    onToggle: onToggle,
                    onTapNode: onTapNode
                )
            }
        }
    }
}

// MARK: - Milestone header

private struct MilestoneHeader: View {
    let node: PlanNode
    let depth: Int

    private var progress: (done: Int, total: Int) { PlanTreeMath.leafProgress(of: node) }
    private var isComplete: Bool { progress.total > 0 && progress.done == progress.total }
    private var fraction: Double {
        progress.total == 0 ? 0 : Double(progress.done) / Double(progress.total)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.s) {
                Text(node.title)
                    .font(Theme.Font.headline)
                    .foregroundStyle(Theme.primaryText)
                Spacer(minLength: Theme.Spacing.s)
                if progress.total > 0 {
                    Text("\(progress.done)/\(progress.total)")
                        .font(Theme.Font.numeric)
                        .monospacedDigit()
                        .foregroundStyle(isComplete ? Theme.success : Theme.secondaryText)
                }
            }
            if progress.total > 0 {
                MilestoneProgressBar(fraction: fraction, isComplete: isComplete)
            }
        }
        .padding(.vertical, Theme.Spacing.xs)
        .padding(.leading, PlanTreeMath.indent(depth))
        .opacity(isComplete ? 0.5 : 1)
        .animation(.easeInOut(duration: 0.25), value: isComplete)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(node.title), milestone")
        .accessibilityValue("\(progress.done) of \(progress.total) done")
    }
}

private struct MilestoneProgressBar: View {
    let fraction: Double
    let isComplete: Bool

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.fill)
                Capsule()
                    .fill(isComplete ? Theme.success : Theme.accent)
                    .frame(width: max(0, geo.size.width * fraction))
            }
        }
        .frame(height: 3)
        .animation(.easeInOut(duration: 0.3), value: fraction)
    }
}

// MARK: - Task row

private struct TaskRow: View {
    let node: PlanNode
    let depth: Int
    let isHighlighted: Bool
    let onToggle: (PlanNode) -> Void
    let onTapNode: ((PlanNode) -> Void)?

    var body: some View {
        HStack(alignment: .center, spacing: Theme.Spacing.s) {
            CheckToggle(isComplete: node.isComplete) { onToggle(node) }

            Text(node.title)
                .font(Theme.Font.body)
                .foregroundStyle(node.isComplete ? Theme.secondaryText : Theme.primaryText)
                .strikethrough(node.isComplete, color: Theme.secondaryText)
                .animation(.easeInOut(duration: 0.25), value: node.isComplete)

            Spacer(minLength: Theme.Spacing.s)

            if isHighlighted && !node.isComplete {
                NextTag()
            }
            if let minutes = node.effortMinutes {
                EffortBadge(minutes: minutes)
            }
        }
        .padding(.vertical, Theme.Spacing.s)
        .padding(.horizontal, Theme.Spacing.s)
        .padding(.leading, PlanTreeMath.indent(depth))
        .background(rowBackground)
        .contentShape(Rectangle())
        .onTapGesture { onTapNode?(node) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(node.title)
        .accessibilityValue(node.isComplete ? "Completed" : (isHighlighted ? "Next action" : "Not started"))
        .accessibilityAddTraits(onTapNode == nil ? [] : .isButton)
        // The visual CheckToggle is hidden from VoiceOver, so the combined row
        // must expose check-off itself; activation is reserved for the editor.
        .accessibilityAction(named: node.isComplete ? "Mark incomplete" : "Mark complete") {
            onToggle(node)
        }
        .accessibilityIdentifier("plan.taskRow")
    }

    @ViewBuilder private var rowBackground: some View {
        if isHighlighted && !node.isComplete {
            RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
                .fill(Theme.accentSoft)
        }
    }
}

// MARK: - CheckToggle

/// Animated circle → checkmark with a spring, plus a light haptic. Calls back;
/// never writes the model itself.
struct CheckToggle: View {
    let isComplete: Bool
    let onToggle: () -> Void

    var body: some View {
        Button {
            Haptics.tick()
            onToggle()
        } label: {
            ZStack {
                Circle()
                    .strokeBorder(Theme.separator, lineWidth: 1.8)
                    .opacity(isComplete ? 0 : 1)
                Circle()
                    .fill(Theme.success)
                    .scaleEffect(isComplete ? 1 : 0.1)
                    .opacity(isComplete ? 1 : 0)
                Image(systemName: "checkmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    .scaleEffect(isComplete ? 1 : 0.3)
                    .opacity(isComplete ? 1 : 0)
            }
            .frame(width: 26, height: 26)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .animation(.spring(response: 0.34, dampingFraction: 0.62), value: isComplete)
        .accessibilityHidden(true)
    }
}

// MARK: - Small parts

private struct EffortBadge: View {
    let minutes: Int

    var body: some View {
        Text(PlanTreeMath.effortLabel(minutes))
            .font(Theme.Font.numeric)
            .monospacedDigit()
            .foregroundStyle(Theme.secondaryText)
            .padding(.horizontal, Theme.Spacing.s)
            .padding(.vertical, 3)
            .background(Theme.fill, in: Capsule())
    }
}

private struct NextTag: View {
    var body: some View {
        Text("Next")
            .font(Theme.Font.caption.weight(.semibold))
            .foregroundStyle(Theme.accent)
            .padding(.horizontal, Theme.Spacing.s)
            .padding(.vertical, 3)
            .background(Theme.accentSoft, in: Capsule())
            .accessibilityHidden(true)
    }
}

// MARK: - Math

enum PlanTreeMath {
    static let indentPerLevel: CGFloat = 22

    static func indent(_ depth: Int) -> CGFloat {
        CGFloat(depth) * indentPerLevel
    }

    /// Completed vs total leaf descendants under a milestone.
    static func leafProgress(of node: PlanNode) -> (done: Int, total: Int) {
        var done = 0
        var total = 0
        func walk(_ n: PlanNode) {
            let children = n.orderedChildren
            if children.isEmpty {
                total += 1
                if n.isComplete { done += 1 }
            } else {
                for child in children { walk(child) }
            }
        }
        for child in node.orderedChildren { walk(child) }
        return (done, total)
    }

    static func effortLabel(_ minutes: Int) -> String {
        if minutes < 60 { return "~\(minutes) min" }
        let hours = minutes / 60
        let remainder = minutes % 60
        return remainder == 0 ? "~\(hours) hr" : "~\(hours) hr \(remainder) min"
    }
}

#if DEBUG
#Preview("Milestone plan") {
    let (container, project, highlighted) = PreviewSampleData.kitchenProject()
    return ScrollView {
        PlanTreeView(
            nodes: project.topLevelNodes,
            highlightedNodeID: highlighted,
            onToggle: { node in
                node.isComplete.toggle()
                node.completedAt = node.isComplete ? .now : nil
            },
            onTapNode: { _ in }
        )
        .padding(Theme.Spacing.m)
    }
    .modelContainer(container)
}

#Preview("Flat checklist") {
    let (container, project) = PreviewSampleData.flatChecklist()
    return ScrollView {
        PlanTreeView(
            nodes: project.topLevelNodes,
            highlightedNodeID: project.topLevelNodes.first(where: { !$0.isComplete })?.id,
            onToggle: { node in
                node.isComplete.toggle()
                node.completedAt = node.isComplete ? .now : nil
            }
        )
        .padding(Theme.Spacing.m)
    }
    .modelContainer(container)
}
#endif
