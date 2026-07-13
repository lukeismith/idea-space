import SwiftUI
import SwiftData
import UIKit
import IdeaSpaceCore

/// The "easy to leave" export (design §10, charter §8): one Markdown file per
/// project plus photos, zipped and handed to the share sheet. Free on every
/// tier — this view is never gated. Designed to sit as rows inside a Form
/// `Section`, so its body vends a `Group` of rows rather than a container.
public struct ExportDataView: View {
    @Environment(\.modelContext) private var modelContext

    @State private var isExporting = false
    @State private var archive: ExportedArchive?
    @State private var failed = false

    public init() {}

    public var body: some View {
        Group {
            Button {
                Task { await runExport() }
            } label: {
                HStack {
                    Label("Export everything", systemImage: "square.and.arrow.up.on.square")
                        .foregroundStyle(Theme.primaryText)
                    Spacer()
                    if isExporting {
                        ProgressView()
                    }
                }
            }
            .disabled(isExporting)
            // The sheet must hang off exactly ONE row. On the enclosing Group,
            // SwiftUI replicates the modifier onto every vended row, creating
            // duplicate presenters whose racing presentations tear the just-
            // presented sheet back down.
            .sheet(item: $archive) { archive in
                ShareSheet(items: [archive.url])
            }

            Text("Markdown + your photos. Yours to keep — no lock-in.")
                .font(Theme.Font.footnote)
                .foregroundStyle(Theme.secondaryText)

            if failed {
                Text("Export didn't finish. Please try again.")
                    .font(Theme.Font.footnote)
                    .foregroundStyle(Theme.warning)
            }
        }
    }

    @MainActor
    private func runExport() async {
        isExporting = true
        failed = false
        defer { isExporting = false }
        do {
            let url = try await ExportService().export(context: modelContext)
            archive = ExportedArchive(url: url)
        } catch {
            failed = true
        }
    }
}

/// Identifiable wrapper so the produced zip can drive `.sheet(item:)`.
private struct ExportedArchive: Identifiable {
    let id = UUID()
    let url: URL
}

/// Thin `UIActivityViewController` bridge — the share sheet the export zip is
/// handed to. `ShareLink` needs the item up front; export produces it after an
/// async run, so this presents it on completion instead.
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
