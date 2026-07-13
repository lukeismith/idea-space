import CryptoKit
import Foundation

/// Synchronous projection of a Project's plan tree into the wire snapshot
/// (docs/backend-api.md "Snapshots"). Engine-style: takes the SwiftData model
/// as a synchronous input and returns a Sendable value — never photos, notes,
/// or materials.
///
/// Conventions carried over from the app (mirroring MarkdownExporter's walk):
/// - Top-level tasks and *untitled* milestone containers flatten into an
///   implicit section; titled milestones each become a section.
/// - A flat checklist therefore projects as a single milestone with an empty
///   title — the contract's convention.
/// - Nested sub-tasks flatten depth-first into their section's step list.
public enum SnapshotBuilder {

    // Contract limits, enforced by truncation.
    public static let maxMilestones = 5
    public static let maxStepsPerMilestone = 15
    public static let maxTitleLength = 200

    public static func snapshot(for project: Project, updatedAt: Date = .now) -> ShareSnapshot {
        var sections: [(id: String?, title: String, steps: [PlanNode])] = []
        var implicitSteps: [PlanNode] = []
        // When exactly one untitled milestone node feeds the implicit section,
        // its own id keeps the projection stable; otherwise a deterministic id
        // is derived from the project id + section ordinal.
        var implicitContainerIDs: [UUID] = []

        func flushImplicit() {
            guard !implicitSteps.isEmpty else { return }
            let id = implicitContainerIDs.count == 1 ? implicitContainerIDs[0].uuidString.lowercased() : nil
            sections.append((id: id, title: "", steps: implicitSteps))
            implicitSteps = []
            implicitContainerIDs = []
        }

        for node in project.topLevelNodes {
            switch node.kind {
            case .task:
                appendFlattened(node, to: &implicitSteps)
            case .milestone where node.title.isEmpty:
                implicitContainerIDs.append(node.id)
                for child in node.orderedChildren {
                    appendFlattened(child, to: &implicitSteps)
                }
            case .milestone:
                flushImplicit()
                var steps: [PlanNode] = []
                for child in node.orderedChildren {
                    appendFlattened(child, to: &steps)
                }
                sections.append((id: node.id.uuidString.lowercased(), title: node.title, steps: steps))
            }
        }
        flushImplicit()

        let milestones = sections.prefix(maxMilestones).enumerated().map { ordinal, section in
            SnapshotMilestone(
                id: section.id ?? derivedSectionID(projectID: project.id, ordinal: ordinal),
                title: truncatedTitle(section.title),
                steps: section.steps.prefix(maxStepsPerMilestone).map(step(from:))
            )
        }

        return ShareSnapshot(
            projectID: project.id.uuidString.lowercased(),
            title: truncatedTitle(project.title),
            updatedAt: updatedAt,
            milestones: milestones
        )
    }

    /// Stable digest of everything the buddy sees. `updatedAt` is excluded so
    /// rebuilding an unchanged plan produces the same hash — BuddySession uses
    /// this to skip redundant PUTs.
    public static func contentHash(of snapshot: ShareSnapshot) -> String {
        // Titles are length-prefixed so user text containing the delimiters
        // ("|", "m:", "s:") can never make two different snapshots canonicalize
        // identically — a collision would skip a PUT and leave the buddy stale.
        var canonical = "v1|\(snapshot.projectID)|\(snapshot.title.count):\(snapshot.title)"
        for milestone in snapshot.milestones {
            canonical += "|m:\(milestone.id)|\(milestone.title.count):\(milestone.title)"
            for step in milestone.steps {
                let completed = step.completedAt.map(RelayDate.string(from:)) ?? "-"
                canonical += "|s:\(step.id)|\(step.title.count):\(step.title)|\(step.isComplete)|\(completed)"
            }
        }
        let digest = SHA256.hash(data: Data(canonical.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Helpers

    /// Depth-first: the task itself, then its sub-tasks in display order.
    private static func appendFlattened(_ node: PlanNode, to steps: inout [PlanNode]) {
        if node.kind == .task {
            steps.append(node)
        }
        for child in node.orderedChildren {
            appendFlattened(child, to: &steps)
        }
    }

    private static func step(from node: PlanNode) -> SnapshotStep {
        SnapshotStep(
            id: node.id.uuidString.lowercased(),
            title: truncatedTitle(node.title),
            isComplete: node.isComplete,
            completedAt: node.isComplete ? node.completedAt : nil
        )
    }

    /// Truncates by Unicode scalars, not Characters: the server counts runes
    /// (code points), and a 200-Character title full of multi-scalar graphemes
    /// would otherwise pass here and be rejected there.
    static func truncatedTitle(_ title: String) -> String {
        guard title.unicodeScalars.count > maxTitleLength else { return title }
        return String(String.UnicodeScalarView(title.unicodeScalars.prefix(maxTitleLength)))
    }

    /// Deterministic UUID for an implicit (flat-checklist) section, derived
    /// from the project id so successive rebuilds agree.
    private static func derivedSectionID(projectID: UUID, ordinal: Int) -> String {
        let seed = "ideaspace.buddy.section.\(projectID.uuidString.lowercased()).\(ordinal)"
        let digest = SHA256.hash(data: Data(seed.utf8))
        var bytes = Array(digest.prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x40
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        let uuid = UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3],
            bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11],
            bytes[12], bytes[13], bytes[14], bytes[15]
        ))
        return uuid.uuidString.lowercased()
    }
}
