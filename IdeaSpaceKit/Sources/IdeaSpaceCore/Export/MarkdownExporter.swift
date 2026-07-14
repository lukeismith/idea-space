import Foundation

/// Pure Markdown rendering for projects and ideas. No I/O and no store
/// dependency: takes SwiftData models as synchronous inputs and returns
/// deterministic strings (stable ordering by orderIndex / createdAt) so the
/// export golden tests can string-match the output.
public enum MarkdownExporter {

    // MARK: Project

    /// A single project: YAML front matter, an H1 title, flattened notes, the
    /// plan tree (titled milestones as `##` headings, tasks as GitHub
    /// checkboxes indented by depth with an effort suffix), and a materials
    /// checklist.
    public static func markdown(for project: Project) -> String {
        var segments: [String] = [frontMatter(project)]

        if !project.title.isEmpty {
            segments.append("# \(project.title)")
        }

        let notes = RichText.markdown(from: project.notes)
        if !notes.isEmpty {
            segments.append(notes)
        }

        segments.append(contentsOf: planSegments(for: project))

        let materials = sortedMaterials(project)
        if !materials.isEmpty {
            segments.append("## Materials")
            segments.append(materials.map(materialLine).joined(separator: "\n"))
        }

        return segments.joined(separator: "\n\n")
    }

    // MARK: Ideas

    /// Idea Space / Priority / Someday groups (the reworked board sections,
    /// founder 2026-07-13) rendered with source, date, text, and transcript.
    /// Promoted ideas are omitted (they live as projects). Legacy `.archived`
    /// rows fold defensively into Someday — reconciliation flips them on launch,
    /// so post-migration none should remain, but the export must not drop any.
    public static func markdown(forIdeas ideas: [Idea]) -> String {
        var segments: [String] = ["# Ideas"]

        let groups: [(heading: String, statuses: [IdeaStatus])] = [
            ("Idea Space", [.inbox]),
            ("Priority", [.priority]),
            ("Someday", [.someday, .archived]),
        ]
        for group in groups {
            let members = ideas
                .filter { group.statuses.contains($0.status) }
                .sorted(by: ideaOrder)
            guard !members.isEmpty else { continue }
            segments.append("## \(group.heading)")
            for idea in members {
                segments.append(contentsOf: ideaSegments(idea))
            }
        }

        return segments.joined(separator: "\n\n")
    }

    // MARK: - Front matter

    private static func frontMatter(_ project: Project) -> String {
        var lines = ["---"]
        lines.append("title: \(yaml(project.title))")
        lines.append("status: \(project.status.rawValue)")
        lines.append("created: \(dateString(project.createdAt))")
        if let completed = project.completedAt {
            lines.append("completed: \(dateString(completed))")
        }
        if let domain = project.domainTag, !domain.isEmpty {
            lines.append("domain: \(domain)")
        }
        lines.append("---")
        return lines.joined(separator: "\n")
    }

    // MARK: - Plan tree

    private static func planSegments(for project: Project) -> [String] {
        var segments: [String] = []
        var checklist: [String] = []

        func flush() {
            guard !checklist.isEmpty else { return }
            segments.append(checklist.joined(separator: "\n"))
            checklist = []
        }

        func walk(_ node: PlanNode, taskDepth: Int, headingLevel: Int) {
            switch node.kind {
            case .milestone:
                if node.title.isEmpty {
                    // Untitled milestone == flat-checklist container; pass through.
                    for child in node.orderedChildren {
                        walk(child, taskDepth: taskDepth, headingLevel: headingLevel)
                    }
                } else {
                    flush()
                    let hashes = String(repeating: "#", count: min(6, headingLevel))
                    segments.append("\(hashes) \(node.title)")
                    for child in node.orderedChildren {
                        walk(child, taskDepth: 0, headingLevel: headingLevel + 1)
                    }
                }
            case .task:
                let indent = String(repeating: "  ", count: taskDepth)
                let box = node.isComplete ? "[x]" : "[ ]"
                var line = "\(indent)- \(box) \(node.title)"
                if let minutes = node.effortMinutes {
                    line += " (~\(minutes) min)"
                }
                checklist.append(line)
                for child in node.orderedChildren {
                    walk(child, taskDepth: taskDepth + 1, headingLevel: headingLevel)
                }
            }
        }

        for node in project.topLevelNodes {
            walk(node, taskDepth: 0, headingLevel: 2)
        }
        flush()
        return segments
    }

    private static func sortedMaterials(_ project: Project) -> [Material] {
        (project.materials ?? []).sorted { lhs, rhs in
            if lhs.orderIndex != rhs.orderIndex { return lhs.orderIndex < rhs.orderIndex }
            if lhs.name != rhs.name { return lhs.name < rhs.name }
            return lhs.id.uuidString < rhs.id.uuidString
        }
    }

    private static func materialLine(_ material: Material) -> String {
        let box = material.isAcquired ? "[x]" : "[ ]"
        var line = "- \(box) \(material.name)"
        if let quantity = material.quantity, !quantity.isEmpty {
            line += " (\(quantity))"
        }
        return line
    }

    // MARK: - Ideas

    private static func ideaOrder(_ lhs: Idea, _ rhs: Idea) -> Bool {
        if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    private static func ideaSegments(_ idea: Idea) -> [String] {
        var segments = ["### \(ideaTitle(idea))"]
        segments.append([
            "- Source: \(idea.source.rawValue)",
            "- Captured: \(dateString(idea.createdAt))",
        ].joined(separator: "\n"))

        let body = ideaBody(idea)
        if !body.isEmpty {
            segments.append(body)
        }
        if let transcript = idea.transcript,
           !transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            segments.append("**Transcript:** \(transcript)")
        }
        return segments
    }

    private static func ideaTitle(_ idea: Idea) -> String {
        if let title = idea.title,
           !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return title
        }
        let firstLine = idea.bodyPlainText
            .split(whereSeparator: \.isNewline)
            .first
            .map(String.init)?
            .trimmingCharacters(in: .whitespaces) ?? ""
        if firstLine.isEmpty { return "Untitled idea" }
        return firstLine.count > 60 ? String(firstLine.prefix(60)) + "…" : firstLine
    }

    private static func ideaBody(_ idea: Idea) -> String {
        let markdown = RichText.markdown(from: idea.body)
        return markdown.isEmpty ? idea.bodyPlainText : markdown
    }

    // MARK: - Helpers

    private static func yaml(_ value: String) -> String {
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }

    /// Deterministic `yyyy-MM-dd` in UTC — no shared DateFormatter (keeps the
    /// pure functions concurrency-safe and locale-independent).
    static func dateString(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}
