import SwiftUI
import SwiftData
import IdeaSpaceCore

/// The retention surface (charter §4): the screen a retained user opens every
/// morning. A friendly date + streak header, one next-action row per active
/// project framed as an implementation intention (project context, the concrete
/// next step, effort, detail), and a physically-recorded-progress section.
///
/// Check-off is deliberately consequential (Harkin 2016): a light haptic, the
/// check springs closed, the row's action is replaced in place by the project's
/// next step, and the streak badge / week chart / ring visibly move. Completing
/// a project's last step does NOT auto-finish it — the row becomes a "ready to
/// finish" prompt; the completion ceremony lives in `ProjectDetailView`.
public struct TodayRootView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(AppEnvironment.self) private var environment
    @Query(sort: \Project.createdAt, order: .forward) private var allProjects: [Project]

    @State private var path: [Project] = []

    public init() {}

    public var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.l) {
                    header
                    content
                }
                .padding(.horizontal, Theme.Spacing.m)
                .padding(.top, Theme.Spacing.s)
                .padding(.bottom, Theme.Spacing.xl)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Theme.background.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Project.self) { project in
                ProjectDetailView(project: project)
            }
        }
    }

    // MARK: - Sections

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(greeting)
                    .font(Theme.Font.title)
                    .foregroundStyle(Theme.primaryText)
                Text(dateLine)
                    .font(Theme.Font.callout)
                    .foregroundStyle(Theme.secondaryText)
            }
            Spacer(minLength: Theme.Spacing.s)
            StreakBadge(days: streak)
        }
    }

    @ViewBuilder private var content: some View {
        if activeProjects.isEmpty {
            noProjectsState
        } else if displayProjects.isEmpty {
            noPlansState
        } else {
            actionList
            ProgressSection(
                projects: activeProjects,
                weeklyCounts: weeklyCounts,
                streak: streak,
                today: .now
            )
            .padding(.top, Theme.Spacing.s)
        }
    }

    private var actionList: some View {
        LazyVStack(spacing: Theme.Spacing.s) {
            ForEach(displayProjects, id: \.id) { project in
                TodayProjectRow(
                    project: project,
                    onComplete: { complete($0) },
                    onOpen: { path.append(project) }
                )
            }
        }
    }

    private var noProjectsState: some View {
        EmptyState(
            icon: "lightbulb",
            title: "Nothing on today",
            message: "Capture an idea with the + button, or start one from the Library. Once you promote an idea into a project, its next step shows up here every morning."
        )
        .padding(.top, Theme.Spacing.xl)
    }

    private var noPlansState: some View {
        EmptyState(
            icon: "list.bullet.rectangle",
            title: "No plan yet",
            message: "Your projects don't have any steps yet. Open one and add the plan — the first step lands here.",
            actionTitle: activeProjects.first.map { "Open \($0.title)" },
            action: activeProjects.first.map { project in { path.append(project) } }
        )
        .padding(.top, Theme.Spacing.xl)
    }

    // MARK: - Derived state

    private var activeProjects: [Project] {
        allProjects.filter { $0.status == .active }
    }

    private var completionDates: [Date] {
        StatsEngine.completionDates(in: allProjects)
    }

    private var streak: Int {
        StatsEngine.currentStreak(completionDates: completionDates, calendar: .current, today: .now)
    }

    private var weeklyCounts: [Int] {
        StatsEngine.weeklyCompletions(completionDates: completionDates, calendar: .current, today: .now)
    }

    /// One row per active project that is either actionable or "all steps done".
    /// Sourced from `NextActionEngine.todayItems` (which selects the single next
    /// action and drops completed projects), unioned with projects whose plan is
    /// fully checked but not yet marked done. Presented pinned-first then by
    /// creation order — a stable order so the morning list never reshuffles under
    /// a finger and the congrats row appears in place when a project runs out.
    private var displayProjects: [Project] {
        let actionable = NextActionEngine
            .todayItems(projects: activeProjects, now: .now, calendar: .current)
            .map(\.project)
        return (actionable + celebratableProjects).sorted(by: rowOrderBefore)
    }

    private var celebratableProjects: [Project] {
        activeProjects.filter { project in
            guard NextActionEngine.nextAction(for: project) == nil else { return false }
            let counts = TodayPlanMath.leafCounts(for: project)
            return counts.total > 0 && counts.done == counts.total
        }
    }

    private func rowOrderBefore(_ lhs: Project, _ rhs: Project) -> Bool {
        let lPinned = NextActionEngine.nextAction(for: lhs)?.isPinnedNextAction ?? false
        let rPinned = NextActionEngine.nextAction(for: rhs)?.isPinnedNextAction ?? false
        if lPinned != rPinned { return lPinned }
        return lhs.createdAt < rhs.createdAt
    }

    private var greeting: String {
        switch Calendar.current.component(.hour, from: .now) {
        case 0..<12: return "Good morning"
        case 12..<17: return "Good afternoon"
        default: return "Good evening"
        }
    }

    private var dateLine: String {
        Date.now.formatted(.dateTime.weekday(.wide).month(.wide).day())
    }

    // MARK: - Actions

    private func complete(_ node: PlanNode) {
        node.isComplete = true
        node.completedAt = .now
        // Same cascade as the ProjectDetail check-off: a milestone whose last
        // child completes here must flip too, or the two paths diverge.
        PlanCascade.reconcileAncestors(of: node)
        try? modelContext.save()
        environment.analytics.track(.stepCompleted())
    }
}

// MARK: - Project row

/// One project's Today card. Shows the project's current next action with a
/// leading check that completes it right here; when the project runs out of
/// steps the same card morphs into a "ready to finish" prompt. Reads its own
/// next action from the model so the swap is reactive.
private struct TodayProjectRow: View {
    let project: Project
    let onComplete: (PlanNode) -> Void
    let onOpen: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var committing = false

    private var action: PlanNode? { NextActionEngine.nextAction(for: project) }

    var body: some View {
        Group {
            if let action {
                actionRow(action)
                    .id(action.id)
                    .transition(rowTransition)
            } else {
                celebrateRow
                    .id("celebrate")
                    .transition(rowTransition)
            }
        }
        .padding(Theme.Spacing.m)
        .background(cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
        .onTapGesture { onOpen() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onOpen() }
        .accessibilityAction(named: Text(action == nil ? "Open project" : "Complete step")) {
            if let action { beginComplete(action) } else { onOpen() }
        }
        .accessibilityIdentifier("today.projectRow")
    }

    // MARK: Row content

    private func actionRow(_ action: PlanNode) -> some View {
        HStack(alignment: .top, spacing: Theme.Spacing.m) {
            CheckToggle(isComplete: committing) { beginComplete(action) }

            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.xs) {
                    if action.isPinnedNextAction {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.accent.opacity(0.7))
                    }
                    Text(action.title)
                        .font(Theme.Font.headline)
                        .foregroundStyle(committing ? Theme.secondaryText : Theme.primaryText)
                        .strikethrough(committing, color: Theme.secondaryText)
                    Spacer(minLength: Theme.Spacing.s)
                    if let minutes = action.effortMinutes {
                        EffortBadge(minutes: minutes)
                    }
                }
                Text(project.title)
                    .font(Theme.Font.footnote)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
                if let detail = detailLine(for: action) {
                    Text(detail)
                        .font(Theme.Font.footnote)
                        .foregroundStyle(Theme.tertiaryText)
                        .lineLimit(1)
                }
            }
        }
    }

    private var celebrateRow: some View {
        HStack(alignment: .top, spacing: Theme.Spacing.m) {
            ZStack {
                Circle().fill(Theme.success)
                Image(systemName: "checkmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 26, height: 26)

            VStack(alignment: .leading, spacing: 3) {
                Text("All steps done")
                    .font(Theme.Font.headline)
                    .foregroundStyle(Theme.primaryText)
                Text(project.title)
                    .font(Theme.Font.footnote)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
                Text("Open the project to finish it")
                    .font(Theme.Font.footnote)
                    .foregroundStyle(Theme.success)
            }
            Spacer(minLength: Theme.Spacing.s)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Theme.tertiaryText)
        }
    }

    // MARK: Behaviour

    private func beginComplete(_ node: PlanNode) {
        guard !committing else { return }
        guard !reduceMotion else {
            onComplete(node)
            return
        }
        withAnimation(.spring(response: 0.34, dampingFraction: 0.62)) {
            committing = true
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(360))
            withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
                onComplete(node)
                committing = false
            }
        }
    }

    private func detailLine(for action: PlanNode) -> String? {
        let text = RichText.plainText(from: action.detail)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        return text.replacingOccurrences(of: "\n", with: " ")
    }

    @ViewBuilder private var cardBackground: some View {
        if action == nil {
            RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
                .fill(Theme.success.opacity(0.10))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
                        .strokeBorder(Theme.success.opacity(0.25), lineWidth: 1)
                )
        } else {
            RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
                .fill(Theme.surface)
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
                        .strokeBorder(Theme.separator, lineWidth: 1)
                )
        }
    }

    private var rowTransition: AnyTransition {
        reduceMotion
            ? .opacity
            : .asymmetric(
                insertion: .opacity.combined(with: .scale(scale: 0.97, anchor: .leading)),
                removal: .opacity
            )
    }

    private var accessibilityLabel: String {
        if let action {
            var parts = [action.title, project.title]
            if let minutes = action.effortMinutes {
                parts.append(PlanTreeMath.effortLabel(minutes))
            }
            parts.append("Next action")
            return parts.joined(separator: ", ")
        }
        return "\(project.title), all steps done, ready to finish"
    }
}

// MARK: - Small parts

/// Rounded effort pill — mirrors the plan-tree badge, reusing the shared label
/// formatter so "~45 min" reads the same everywhere.
private struct EffortBadge: View {
    let minutes: Int

    var body: some View {
        Text(PlanTreeMath.effortLabel(minutes))
            .font(Theme.Font.numeric)
            .monospacedDigit()
            .foregroundStyle(Theme.secondaryText)
            .padding(.horizontal, Theme.Spacing.s)
            .padding(.vertical, 3)
            .background(Theme.fill, in: Capsule())
    }
}

#if DEBUG
#Preview("Today — populated") {
    TodayRootView()
        .environment(AppEnvironment.preview())
        .modelContainer(TodayPreviewData.populated())
}

#Preview("Today — no projects") {
    TodayRootView()
        .environment(AppEnvironment.preview())
        .modelContainer(TodayPreviewData.empty())
}

@MainActor
private enum TodayPreviewData {
    static func empty() -> ModelContainer {
        try! Persistence.modelContainer(inMemory: true)
    }

    static func populated() -> ModelContainer {
        let container = try! Persistence.modelContainer(inMemory: true)
        let context = container.mainContext
        let calendar = Calendar.current

        func project(_ title: String, createdDaysAgo: Int) -> Project {
            let p = Project(title: title, domainTag: "diy")
            p.createdAt = calendar.date(byAdding: .day, value: -createdDaysAgo, to: .now) ?? .now
            context.insert(p)
            return p
        }

        func task(
            _ title: String,
            under parent: PlanNode? = nil,
            in project: Project,
            order: Int,
            done: Bool = false,
            completedDaysAgo: Int? = nil,
            effort: Int? = nil,
            pinned: Bool = false,
            detail: String? = nil
        ) -> PlanNode {
            let node = PlanNode(title: title, kind: .task, orderIndex: order)
            node.project = project
            node.parent = parent
            node.isComplete = done
            node.completedAt = done
                ? (completedDaysAgo.flatMap { calendar.date(byAdding: .day, value: -$0, to: .now) } ?? .now)
                : nil
            node.effortMinutes = effort
            node.isPinnedNextAction = pinned
            if let detail { node.detail = RichText.encode(AttributedString(detail)) }
            context.insert(node)
            return node
        }

        func milestone(_ title: String, in project: Project, order: Int) -> PlanNode {
            let node = PlanNode(title: title, kind: .milestone, orderIndex: order)
            node.project = project
            context.insert(node)
            return node
        }

        // Milestone-shaped project, mid-flight, with a pinned next action.
        let kitchen = project("Redo the kitchen", createdDaysAgo: 12)
        let demo = milestone("Demo & prep", in: kitchen, order: 0)
        _ = task("Clear the counters", under: demo, in: kitchen, order: 0, done: true, completedDaysAgo: 3, effort: 20)
        _ = task("Protect the floors", under: demo, in: kitchen, order: 1, done: true, completedDaysAgo: 1, effort: 15)
        let cabinets = milestone("Cabinets", in: kitchen, order: 1)
        _ = task("Order the new doors", under: cabinets, in: kitchen, order: 0, effort: 45, pinned: true,
                 detail: "This weekend, from the laptop — measure opening #3 first, then order.")
        _ = task("Install hardware", under: cabinets, in: kitchen, order: 1, effort: 60)

        // Flat checklist, partway done.
        let bedroom = project("Paint the bedroom wall", createdDaysAgo: 6)
        _ = task("Wash and sand the wall", in: bedroom, order: 0, done: true, completedDaysAgo: 2, effort: 30)
        _ = task("Tape the trim", in: bedroom, order: 1, done: true, completedDaysAgo: 0, effort: 20)
        _ = task("Cut in the edges", in: bedroom, order: 2, effort: 25)
        _ = task("Roll the first coat", in: bedroom, order: 3, effort: 40)

        // All steps done — celebratable, not yet finished.
        let workbench = project("Build the workbench", createdDaysAgo: 20)
        _ = task("Cut the legs", in: workbench, order: 0, done: true, completedDaysAgo: 5, effort: 30)
        _ = task("Assemble the frame", in: workbench, order: 1, done: true, completedDaysAgo: 0, effort: 90)

        // Active but planless — excluded from the list, absent from progress.
        _ = project("Fix the fence", createdDaysAgo: 1)

        try? context.save()
        return container
    }
}
#endif
