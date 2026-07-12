import Foundation
import IdeaSpaceCore

/// Pure completion-cascade helpers for the plan tree. No store or UI access:
/// they read and mutate the passed model objects only, so the caller owns the
/// `save()`. Depth is capped at 2 (milestone → task) but the walk is general.
enum PlanCascade {

    /// Reconcile every ancestor of `node` after its completion flips. A parent
    /// whose children are now all complete becomes complete; if any child is
    /// incomplete, the parent (and, transitively, its ancestors) is un-completed.
    static func reconcileAncestors(of node: PlanNode) {
        var current = node.parent
        while let parent = current {
            let children = parent.orderedChildren
            let shouldComplete = !children.isEmpty && children.allSatisfy(\.isComplete)
            if shouldComplete {
                if !parent.isComplete {
                    parent.isComplete = true
                    parent.completedAt = .now
                }
            } else if parent.isComplete {
                parent.isComplete = false
                parent.completedAt = nil
            }
            current = parent.parent
        }
    }

    /// True when the project has at least one leaf and every leaf is complete.
    static func allLeavesComplete(_ project: Project) -> Bool {
        let leaves = self.leaves(in: project.topLevelNodes)
        return !leaves.isEmpty && leaves.allSatisfy(\.isComplete)
    }

    static func leaves(in nodes: [PlanNode]) -> [PlanNode] {
        var result: [PlanNode] = []
        for node in nodes {
            let children = node.orderedChildren
            if children.isEmpty {
                // A childless milestone is a grouping node, not an actionable
                // leaf — excluding it keeps progress, the finish prompt, and
                // the next-action engine consistent.
                if node.kind != .milestone { result.append(node) }
            } else {
                result.append(contentsOf: leaves(in: children))
            }
        }
        return result
    }
}
