import SwiftUI
import SwiftData
import IdeaSpaceCore

/// The project list: active projects as dense cards, done/archived tucked into
/// collapsed disclosure groups, one ad slot below the active section, and a
/// "New project" flow that respects the Basic-tier active-project cap.
public struct ProjectsRootView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Project.createdAt, order: .reverse) private var projects: [Project]

    @State private var path: [Project] = []
    @State private var showNewProject = false
    @State private var newProjectTitle = ""
    @State private var showPaywall = false

    public init() {}

    private var active: [Project] { projects.filter { $0.status == .active } }
    private var done: [Project] {
        projects.filter { $0.status == .done }
            .sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }
    }
    private var archived: [Project] { projects.filter { $0.status == .archived } }

    public var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Theme.Spacing.m) {
                    activeSection
                    AdSlotView(surface: .projectList)
                    disclosure("Done", systemImage: "checkmark.circle", projects: done, showsCompletion: true)
                    disclosure("Archived", systemImage: "archivebox", projects: archived, showsCompletion: false)
                }
                .padding(Theme.Spacing.m)
            }
            .background(Theme.background)
            .navigationTitle("Projects")
            .navigationDestination(for: Project.self) { ProjectDetailView(project: $0) }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showNewProject = true
                    } label: {
                        Label("New project", systemImage: "plus")
                    }
                }
            }
            .alert("New project", isPresented: $showNewProject) {
                TextField("Title", text: $newProjectTitle)
                Button("Create") { attemptCreate() }
                Button("Cancel", role: .cancel) { newProjectTitle = "" }
            } message: {
                Text("Name your project. You can rename it later.")
            }
            .sheet(isPresented: $showPaywall) { PaywallView() }
        }
    }

    @ViewBuilder private var activeSection: some View {
        if active.isEmpty {
            EmptyState(
                icon: "hammer",
                title: "No active projects",
                message: "Plan a project from an idea in your Idea Space, or start one here.",
                actionTitle: "New project",
                action: { showNewProject = true }
            )
            .padding(.top, Theme.Spacing.xl)
        } else {
            ForEach(active) { project in
                NavigationLink(value: project) {
                    ProjectCardView(project: project)
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder private func disclosure(
        _ title: String,
        systemImage: String,
        projects: [Project],
        showsCompletion: Bool
    ) -> some View {
        if !projects.isEmpty {
            DisclosureGroup {
                VStack(spacing: Theme.Spacing.s) {
                    ForEach(projects) { project in
                        NavigationLink(value: project) {
                            SecondaryProjectRow(project: project, showsCompletion: showsCompletion)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.top, Theme.Spacing.s)
            } label: {
                Label("\(title) (\(projects.count))", systemImage: systemImage)
                    .font(Theme.Font.headline)
                    .foregroundStyle(Theme.secondaryText)
            }
            .tint(Theme.accent)
            .padding(Theme.Spacing.m)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
        }
    }

    private func attemptCreate() {
        defer { newProjectTitle = "" }
        if let limit = environment.entitlements.activeProjectLimit,
           ProjectFactory.activeProjectCount(in: modelContext) >= limit {
            Haptics.warning()
            showPaywall = true
            return
        }
        let trimmed = newProjectTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let project = Project(title: trimmed.isEmpty ? "New project" : trimmed)
        modelContext.insert(project)
        try? modelContext.save()
        path.append(project)
    }
}

/// A dense active-project card: title, next action, progress ring, and the
/// materials / photos counts that give a project view its density (charter §9).
struct ProjectCardView: View {
    let project: Project

    private var progress: Double { StatsEngine.progress(for: project) }
    private var nextTitle: String? { NextActionEngine.nextAction(for: project)?.title }
    private var materials: (acquired: Int, total: Int) {
        let all = project.materials ?? []
        return (all.filter(\.isAcquired).count, all.count)
    }
    private var photoCount: Int {
        (project.attachments ?? []).filter { $0.type == .photo }.count
    }

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Spacing.m) {
            VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                Text(project.title.isEmpty ? "Untitled project" : project.title)
                    .font(Theme.Font.headline)
                    .foregroundStyle(Theme.primaryText)
                    .lineLimit(2)

                if let nextTitle {
                    Label {
                        Text(nextTitle).lineLimit(1)
                    } icon: {
                        Image(systemName: "arrow.right.circle")
                    }
                    .font(Theme.Font.subheadline)
                    .foregroundStyle(Theme.accent)
                } else {
                    Text("No plan yet")
                        .font(Theme.Font.subheadline)
                        .foregroundStyle(Theme.secondaryText)
                }

                if materials.total > 0 || photoCount > 0 {
                    HStack(spacing: Theme.Spacing.m) {
                        if materials.total > 0 {
                            metric("shippingbox", "\(materials.acquired)/\(materials.total)")
                        }
                        if photoCount > 0 {
                            metric("photo", "\(photoCount)")
                        }
                    }
                }
            }

            Spacer(minLength: Theme.Spacing.s)

            ProgressRing(progress: progress, size: 48, lineWidth: 5)
        }
        .padding(Theme.Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
        .themeShadow(Theme.Shadows.card)
        .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
    }

    private func metric(_ icon: String, _ value: String) -> some View {
        Label {
            Text(value).monospacedDigit()
        } icon: {
            Image(systemName: icon)
        }
        .font(Theme.Font.numeric)
        .foregroundStyle(Theme.secondaryText)
    }
}

/// The lighter row used inside Done / Archived disclosure groups.
struct SecondaryProjectRow: View {
    let project: Project
    let showsCompletion: Bool

    var body: some View {
        HStack(spacing: Theme.Spacing.m) {
            VStack(alignment: .leading, spacing: 2) {
                Text(project.title.isEmpty ? "Untitled project" : project.title)
                    .font(Theme.Font.body)
                    .foregroundStyle(Theme.primaryText)
                    .lineLimit(1)
                if showsCompletion, let completedAt = project.completedAt {
                    Text("Completed \(completedAt.formatted(date: .abbreviated, time: .omitted))")
                        .font(Theme.Font.footnote)
                        .foregroundStyle(Theme.secondaryText)
                }
            }
            Spacer(minLength: Theme.Spacing.s)
            Image(systemName: "chevron.right")
                .font(Theme.Font.footnote)
                .foregroundStyle(Theme.tertiaryText)
        }
        .padding(.vertical, Theme.Spacing.xs)
        .contentShape(Rectangle())
    }
}

#if DEBUG
#Preview("Projects") {
    ProjectsRootView()
        .environment(AppEnvironment.preview())
}
#endif
