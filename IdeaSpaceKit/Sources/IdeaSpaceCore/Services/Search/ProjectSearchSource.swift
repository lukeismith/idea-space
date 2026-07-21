import Foundation
import SwiftData

/// Searches projects: title, plain-text notes, every plan node's title and
/// detail (across the whole tree, not just top level), and material names.
/// Read-only.
///
/// Notes search reads `Project.notesPlainText`, the plain mirror that is always
/// written when notes exist: `ProjectFactory.promote` seeds it from the source
/// idea's `bodyPlainText`, and the notes editor mirrors it alongside the rich
/// `notes` on every edit. The rich `notes` is empty for factory-created
/// projects (it copies the idea's never-written `body`), so searching it would
/// miss a project's notes until the user hand-edited them.
///
/// Plan-node detail has no plain mirror, but every write path
/// (`ProjectFactory`, the plan-node editor, seed data) stores it as
/// `RichText.encode(AttributedString(plainString))`, and
/// `RichText.plainText(from:)` decodes that back to the same characters — so the
/// rich-decode read here round-trips exactly what the editor stored.
@MainActor
public struct ProjectSearchSource: SearchSource {
    public let kind: SearchSourceKind = .project
    private let context: ModelContext

    public init(context: ModelContext) {
        self.context = context
    }

    public func hits(for query: SearchQuery) -> [SearchHit] {
        guard !query.isEmpty else { return [] }
        let descriptor = FetchDescriptor<Project>(
            sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
        )
        guard let projects = try? context.fetch(descriptor) else { return [] }
        return projects.compactMap { hit(for: $0, query: query) }
    }

    private func hit(for project: Project, query: SearchQuery) -> SearchHit? {
        let title = Self.displayTitle(project)
        var fields: [FieldText] = [
            FieldText(field: .title, text: title),
            FieldText(field: .notes, text: project.notesPlainText),
        ]
        for node in project.nodes ?? [] {
            fields.append(FieldText(field: .planStep, text: node.title))
            let detail = RichText.plainText(from: node.detail)
            if !detail.isEmpty {
                fields.append(FieldText(field: .planStep, text: detail))
            }
        }
        for material in project.materials ?? [] {
            fields.append(FieldText(field: .material, text: material.name))
        }

        return SearchRanking.bestHit(
            source: kind,
            entityID: project.id,
            title: title,
            recency: project.createdAt,
            fields: fields,
            query: query
        )
    }

    static func displayTitle(_ project: Project) -> String {
        let title = project.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? "Untitled project" : project.title
    }
}
