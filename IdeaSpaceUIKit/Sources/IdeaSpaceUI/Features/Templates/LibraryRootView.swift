import SwiftUI
import SwiftData
import IdeaSpaceCore

/// The starter template library (charter §4, design §7). A browsable shelf of
/// pre-built plans that double as the `TemplatePlanGenerator` corpus. Owns its
/// own NavigationStack; searchable over `TemplateStore.search`.
public struct LibraryRootView: View {
    @State private var query = ""
    @State private var path: [LibraryRoute] = []

    private let store = TemplateStore.shared

    public init() {}

    private var results: [PlanTemplate] { store.search(query: query) }

    public var body: some View {
        NavigationStack(path: $path) {
            content
                .navigationTitle("Library")
                .navigationDestination(for: LibraryRoute.self) { route in
                    switch route {
                    case .template(let template):
                        TemplateDetailView(template: template) { project in
                            path.append(.project(project))
                        }
                    case .project(let project):
                        ProjectDetailView(project: project)
                    }
                }
        }
        .searchable(text: $query, prompt: "Search starter projects")
    }

    @ViewBuilder private var content: some View {
        if results.isEmpty {
            ScrollView {
                EmptyState(
                    icon: "books.vertical",
                    title: "No matches",
                    message: "No starter project matches “\(query.trimmingCharacters(in: .whitespacesAndNewlines))”. Try a different word, or clear the search to browse them all."
                )
                .padding(.top, Theme.Spacing.xl)
            }
            .background(Theme.background)
        } else {
            ScrollView {
                LazyVStack(spacing: Theme.Spacing.m) {
                    ForEach(results) { template in
                        NavigationLink(value: LibraryRoute.template(template)) {
                            TemplateCard(template: template)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, Theme.Spacing.m)
                .padding(.vertical, Theme.Spacing.m)
            }
            .background(Theme.background)
        }
    }
}

/// Navigation targets for the Library stack. `Project` is a `PersistentModel`
/// (Hashable via its persistent id) so it rides the same typed path as the
/// value-type `PlanTemplate`.
enum LibraryRoute: Hashable {
    case template(PlanTemplate)
    case project(Project)
}

// MARK: - Card

private struct TemplateCard: View {
    let template: PlanTemplate

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.s) {
                Text(template.title)
                    .font(Theme.Font.headline)
                    .foregroundStyle(Theme.primaryText)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: Theme.Spacing.s)
                Image(systemName: "chevron.forward")
                    .font(Theme.Font.footnote.weight(.semibold))
                    .foregroundStyle(Theme.tertiaryText)
            }

            HStack(spacing: Theme.Spacing.s) {
                ComplexityBadge(complexity: template.complexity)
                Text(TemplateMeta.line(for: template))
                    .font(Theme.Font.footnote)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
            }

            if let teaser = template.milestones.first?.steps.first?.title {
                Text("First: \(teaser)")
                    .font(Theme.Font.footnote)
                    .foregroundStyle(Theme.tertiaryText)
                    .lineLimit(1)
                    .padding(.top, Theme.Spacing.xs)
            }
        }
        .padding(Theme.Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
                .strokeBorder(Theme.separator, lineWidth: 1)
        )
        .themeShadow(Theme.Shadows.card)
        .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(template.title). \(ComplexityBadge.label(template.complexity)). \(TemplateMeta.line(for: template)).")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("library.templateCard")
    }
}

// MARK: - Shared bits

struct ComplexityBadge: View {
    let complexity: Complexity

    static func label(_ complexity: Complexity) -> String {
        switch complexity {
        case .simple: "Checklist"
        case .complex: "Milestones"
        }
    }

    private var icon: String {
        switch complexity {
        case .simple: "checklist"
        case .complex: "flag.checkered"
        }
    }

    var body: some View {
        HStack(spacing: Theme.Spacing.xs) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
            Text(Self.label(complexity))
                .font(Theme.Font.caption.weight(.semibold))
        }
        .foregroundStyle(Theme.accent)
        .padding(.horizontal, Theme.Spacing.s)
        .padding(.vertical, Theme.Spacing.xs)
        .background(Theme.accentSoft, in: Capsule())
        .accessibilityHidden(true)
    }
}

enum TemplateMeta {
    static func count(_ n: Int, _ noun: String) -> String {
        "\(n) \(noun)\(n == 1 ? "" : "s")"
    }

    /// "11 steps · 12 materials" — materials dropped when there are none.
    static func line(for template: PlanTemplate) -> String {
        var parts = [count(template.stepCount, "step")]
        if !template.materials.isEmpty {
            parts.append(count(template.materials.count, "material"))
        }
        return parts.joined(separator: " · ")
    }

    /// Total padded effort across every step, nil when no step carries an estimate.
    static func totalEffortMinutes(_ template: PlanTemplate) -> Int? {
        let total = template.milestones
            .flatMap(\.steps)
            .compactMap(\.effortMinutes)
            .reduce(0, +)
        return total > 0 ? total : nil
    }
}

#if DEBUG
#Preview("Library") {
    let env = AppEnvironment.preview()
    return LibraryRootView()
        .environment(env)
        .modelContainer(env.modelContainer)
}
#endif
