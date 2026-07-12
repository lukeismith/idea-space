import Foundation

/// Pure next-action selection for Today (design §6). Reads model objects
/// synchronously; called from @MainActor contexts. No store, no UI, no
/// ModelContext access.
public enum NextActionEngine {

    /// The single next action for a project:
    /// 1. A completed project (status `.done`) has none.
    /// 2. An incomplete pinned node (`isPinnedNextAction`) overrides everything.
    /// 3. Otherwise the first incomplete leaf task in depth-first plan order.
    ///
    /// Milestones (grouping nodes) are never returned — only leaf tasks. A
    /// milestone with children isn't a leaf; a childless milestone is skipped
    /// by the `.task` requirement. A pinned milestone redirects to its first
    /// incomplete leaf task (pinning a group means "work here next"), never
    /// to the milestone itself.
    public static func nextAction(for project: Project) -> PlanNode? {
        guard project.status != .done else { return nil }
        let roots = project.topLevelNodes
        if let pinned = firstPinnedIncomplete(in: roots) {
            return pinned
        }
        return firstIncompleteLeaf(in: roots)
    }

    /// One entry per ACTIVE project that has a next action. Ordering:
    /// projects whose next action is pinned come first; then by staleness
    /// (oldest most-recent node completion first; never-touched projects are
    /// the stalest), tie-broken by `createdAt`.
    ///
    /// `now`/`calendar` are part of the Today contract for callers that bucket
    /// staleness by calendar day; the ordering here is date-monotonic so it
    /// produces the same result without consulting them.
    public static func todayItems(
        projects: [Project],
        now: Date,
        calendar: Calendar
    ) -> [(project: Project, action: PlanNode)] {
        _ = now
        _ = calendar
        let items: [(project: Project, action: PlanNode)] = projects
            .filter { $0.status == .active }
            .compactMap { project in
                nextAction(for: project).map { (project, $0) }
            }
        return items.sorted(by: orderBefore)
    }

    // MARK: - Ordering

    private static func orderBefore(
        _ lhs: (project: Project, action: PlanNode),
        _ rhs: (project: Project, action: PlanNode)
    ) -> Bool {
        let lPinned = lhs.action.isPinnedNextAction
        let rPinned = rhs.action.isPinnedNextAction
        if lPinned != rPinned { return lPinned }

        let lDate = mostRecentCompletion(in: lhs.project)
        let rDate = mostRecentCompletion(in: rhs.project)
        switch (lDate, rDate) {
        case (nil, nil):
            break
        case (nil, _):
            return true      // never-touched is stalest
        case (_, nil):
            return false
        case let (l?, r?):
            if l != r { return l < r }   // older completion first
        }

        if lhs.project.createdAt != rhs.project.createdAt {
            return lhs.project.createdAt < rhs.project.createdAt
        }
        // Final deterministic tie-break for a total order.
        return lhs.project.id.uuidString < rhs.project.id.uuidString
    }

    private static func mostRecentCompletion(in project: Project) -> Date? {
        (project.nodes ?? []).compactMap(\.completedAt).max()
    }

    // MARK: - Traversal (pre-order DFS over topLevelNodes / orderedChildren)

    private static func firstPinnedIncomplete(in nodes: [PlanNode]) -> PlanNode? {
        for node in nodes {
            if node.isPinnedNextAction && !node.isComplete {
                if node.kind == .task { return node }
                // A pinned milestone is not itself actionable: completing it
                // from Today would mark a grouping node done over incomplete
                // children. Redirect into it; with no incomplete leaf inside,
                // the pin is inert and the scan continues.
                if let leaf = firstIncompleteLeaf(in: node.orderedChildren) {
                    return leaf
                }
            }
            if let found = firstPinnedIncomplete(in: node.orderedChildren) {
                return found
            }
        }
        return nil
    }

    private static func firstIncompleteLeaf(in nodes: [PlanNode]) -> PlanNode? {
        for node in nodes {
            let children = node.orderedChildren
            if children.isEmpty {
                if node.kind == .task && !node.isComplete { return node }
            } else if let found = firstIncompleteLeaf(in: children) {
                return found
            }
        }
        return nil
    }
}
