import SwiftUI
import SwiftData
import IdeaSpaceCore

/// The universal-search surface, presented full-screen from the global search
/// bar that sits atop Today, Idea Space, and Projects. One `.searchable` field
/// runs a debounced, on-device query across the user's ideas and projects;
/// results group into sections and push into the existing detail views.
/// Strictly read-only: it fetches and ranks, and never mutates the store,
/// touches the network, or consults the entitlement / AI-cap machinery.
public struct GlobalSearchView: View {
    public init() {}

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @State private var rawQuery = ""
    @State private var results = SearchResults(query: SearchQuery(""), hits: [])
    @State private var path = NavigationPath()
    /// Auto-focuses the search field once the cover has settled.
    @FocusState private var searchFocused: Bool

    /// Coalesce keystrokes so a fetch runs only after typing settles.
    private static let debounce = Duration.milliseconds(250)

    public var body: some View {
        NavigationStack(path: $path) {
            content
                .navigationTitle("Search")
                .navigationBarTitleDisplayMode(.inline)
                .background(Theme.background)
                .navigationDestination(for: Idea.self) { idea in
                    IdeaDetailView(idea: idea, path: $path)
                }
                .navigationDestination(for: Project.self) { project in
                    ProjectDetailView(project: project)
                }
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            dismiss()
                        } label: {
                            Image(systemName: "xmark")
                        }
                        .accessibilityLabel("Close search")
                        .accessibilityIdentifier("search.close")
                    }
                }
        }
        .searchable(text: $rawQuery, prompt: "Search your ideas and projects")
        .searchFocused($searchFocused)
        .accessibilityIdentifier("search.field")
        // `.task(id:)` restarts on every keystroke, cancelling the pending
        // sleep — so the fetch fires once, ~250ms after typing settles.
        .task(id: rawQuery) {
            try? await Task.sleep(for: Self.debounce)
            guard !Task.isCancelled else { return }
            results = SearchService(context: modelContext).search(rawQuery)
        }
        // Focus the field once the presentation transition has finished; the
        // system otherwise drops focus set during the cover's appearance.
        .task {
            try? await Task.sleep(for: .milliseconds(350))
            searchFocused = true
        }
    }

    @ViewBuilder private var content: some View {
        if !results.hits.isEmpty {
            resultsList
        } else if !results.query.isEmpty {
            // A completed search that found nothing (keyed off the searched
            // query, so it never flashes while a fresh query is still debouncing).
            emptyState(
                title: "No matches",
                message: "Nothing matches “\(results.query.raw)”. Try a different word."
            )
        } else {
            // Before anything searchable has been typed.
            emptyState(
                title: "Search everything",
                message: "Find ideas and projects by title, notes, tags, and voice transcripts — even text inside your photos."
            )
        }
    }

    private var resultsList: some View {
        List {
            ForEach(results.sections) { section in
                Section {
                    ForEach(section.hits) { hit in
                        Button { open(hit) } label: { SearchResultRow(hit: hit) }
                            .buttonStyle(.plain)
                            .listRowBackground(Theme.surface)
                    }
                } header: {
                    Text(section.title)
                        .font(Theme.Font.footnote.weight(.semibold))
                        .foregroundStyle(Theme.secondaryText)
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Theme.background)
    }

    private func emptyState(title: String, message: String) -> some View {
        ScrollView {
            EmptyState(icon: "magnifyingglass", title: title, message: message)
                .padding(.top, Theme.Spacing.xl)
        }
        .background(Theme.background)
    }

    // MARK: - Navigation

    /// Resolve a hit to its live model (read-only fetch) and push the existing
    /// detail view.
    private func open(_ hit: SearchHit) {
        switch hit.source {
        case .idea:
            if let idea = fetchIdea(hit.entityID) { path.append(idea) }
        case .project:
            if let project = fetchProject(hit.entityID) { path.append(project) }
        default:
            break
        }
    }

    private func fetchIdea(_ id: UUID) -> Idea? {
        var descriptor = FetchDescriptor<Idea>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try? modelContext.fetch(descriptor).first
    }

    private func fetchProject(_ id: UUID) -> Project? {
        var descriptor = FetchDescriptor<Project>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try? modelContext.fetch(descriptor).first
    }
}

#if DEBUG
#Preview("Search") {
    let env = AppEnvironment.preview()
    return GlobalSearchView()
        .environment(env)
        .modelContainer(env.modelContainer)
}
#endif
