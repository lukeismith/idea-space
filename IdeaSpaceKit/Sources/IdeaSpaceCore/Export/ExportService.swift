import Foundation
import SwiftData

/// Builds the full "easy to leave" export: one Markdown file per project, an
/// `ideas.md`, and photo attachments, then zips the staging directory into a
/// stable temp URL. Zipping uses `NSFileCoordinator`'s `.forUploading` option —
/// the system produces a zip of the directory, so there is no third-party ZIP
/// dependency in Core. Export is never paywalled (design §10).
@MainActor
public final class ExportService {

    public enum ExportError: Error {
        case archiveUnavailable
    }

    public init() {}

    /// Stable staging directory (rebuilt on each export). Exposed so callers and
    /// tests can inspect the written file tree.
    public static var stagingDirectory: URL {
        FileManager.default.temporaryDirectory
            .appending(path: "idea-space-export", directoryHint: .isDirectory)
    }

    /// Stable output location for the produced archive.
    public static var archiveURL: URL {
        FileManager.default.temporaryDirectory
            .appending(path: "idea-space-export.zip")
    }

    /// Exports everything in `context` and returns the zip's URL. Suitable for
    /// handing to `ShareLink`.
    public func export(context: ModelContext) async throws -> URL {
        let fileManager = FileManager.default
        let staging = Self.stagingDirectory
        let archive = Self.archiveURL

        try? fileManager.removeItem(at: staging)
        try? fileManager.removeItem(at: archive)

        let projectsDir = staging.appending(path: "Projects", directoryHint: .isDirectory)
        let attachmentsDir = staging.appending(path: "Attachments", directoryHint: .isDirectory)
        try fileManager.createDirectory(at: projectsDir, withIntermediateDirectories: true)

        try writeProjects(context: context, projectsDir: projectsDir, attachmentsDir: attachmentsDir)
        try writeIdeas(context: context, staging: staging)

        return try zip(directory: staging, to: archive)
    }

    // MARK: - Projects

    private func writeProjects(context: ModelContext, projectsDir: URL, attachmentsDir: URL) throws {
        let projects = try context.fetch(FetchDescriptor<Project>()).sorted { lhs, rhs in
            if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
            if lhs.title != rhs.title { return lhs.title < rhs.title }
            return lhs.id.uuidString < rhs.id.uuidString
        }

        var usedSlugs = Set<String>()
        for project in projects {
            let slug = uniqueSlug(for: project.title, used: &usedSlugs)

            let markdown = MarkdownExporter.markdown(for: project)
            try Data(markdown.utf8).write(
                to: projectsDir.appending(path: "\(slug).md"),
                options: .atomic
            )

            try writePhotos(for: project, slug: slug, attachmentsDir: attachmentsDir)
        }
    }

    private func writePhotos(for project: Project, slug: String, attachmentsDir: URL) throws {
        let photos = (project.attachments ?? [])
            .filter { $0.type == .photo && $0.data != nil }
            .sorted { lhs, rhs in
                if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
                return lhs.id.uuidString < rhs.id.uuidString
            }
        guard !photos.isEmpty else { return }

        let dir = attachmentsDir.appending(path: slug, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for (index, photo) in photos.enumerated() {
            guard let data = photo.data else { continue }
            let name = String(format: "%03d.heic", index + 1)
            try data.write(to: dir.appending(path: name), options: .atomic)
        }
    }

    // MARK: - Ideas

    private func writeIdeas(context: ModelContext, staging: URL) throws {
        let ideas = try context.fetch(FetchDescriptor<Idea>())
        let markdown = MarkdownExporter.markdown(forIdeas: ideas)
        try Data(markdown.utf8).write(
            to: staging.appending(path: "ideas.md"),
            options: .atomic
        )
    }

    // MARK: - Zip (dependency-free)

    private func zip(directory: URL, to destination: URL) throws -> URL {
        let coordinator = NSFileCoordinator()
        var coordinationError: NSError?
        var copyError: Error?
        var result: URL?

        coordinator.coordinate(
            readingItemAt: directory,
            options: .forUploading,
            error: &coordinationError
        ) { zippedURL in
            do {
                try? FileManager.default.removeItem(at: destination)
                try FileManager.default.copyItem(at: zippedURL, to: destination)
                result = destination
            } catch {
                copyError = error
            }
        }

        if let coordinationError { throw coordinationError }
        if let copyError { throw copyError }
        guard let result else { throw ExportError.archiveUnavailable }
        return result
    }

    // MARK: - Slugging

    private func uniqueSlug(for title: String, used: inout Set<String>) -> String {
        let base = Self.slug(title)
        var candidate = base
        var suffix = 2
        while used.contains(candidate) {
            candidate = "\(base)-\(suffix)"
            suffix += 1
        }
        used.insert(candidate)
        return candidate
    }

    static func slug(_ title: String) -> String {
        var result = ""
        var pendingDash = false
        for character in title.lowercased() {
            if character.isASCII, character.isLetter || character.isNumber {
                if pendingDash, !result.isEmpty { result.append("-") }
                pendingDash = false
                result.append(character)
            } else {
                pendingDash = true
            }
        }
        return result.isEmpty ? "untitled" : result
    }
}
