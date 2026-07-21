import SwiftUI
import SwiftData
import IdeaSpaceCore

/// The retention surface (charter §4): the screen a retained user opens every
/// morning. It reads as a spine — an orientation header (date eyebrow, greeting,
/// streak pill, one summary line), a single "Up next" hero step, a "Then" queue
/// of the remaining projects, and a physically-recorded-progress strip.
///
/// Check-off is deliberately consequential (Harkin 2016): a light haptic, the
/// check springs closed, the row's action is replaced in place by the project's
/// next step, and the streak pill / week chart visibly move. Completing a
/// project's last step does NOT auto-finish it — the row becomes a "wrap up"
/// prompt; the completion ceremony lives in `ProjectDetailView`.
public struct TodayRootView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(AppEnvironment.self) private var environment
    @Query(sort: \Project.createdAt, order: .forward) private var allProjects: [Project]
    @Query private var profiles: [UserProfile]

    @State private var path: [Project] = []

    public init() {}

    public var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.l) {
                    header
                    content
                    // The Pro upgrade card lives ONLY here — strictly below all
                    // content so it never sits between the action rows the E2E
                    // check-off taps. Self-gates: EmptyView for Trial/Pro.
                    AdSlotView(surface: .today)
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
            .globalSearchBar()
            .captureFAB()
        }
    }

    // MARK: - Sections

    private var header: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(dateLine.uppercased())
                        .font(Theme.Font.caption)
                        .foregroundStyle(Theme.secondaryText)
                    Text(greeting)
                        .font(Theme.Font.title)
                        .foregroundStyle(Theme.primaryText)
                }
                Spacer(minLength: Theme.Spacing.s)
                if streak > 0 {
                    streakPill
                }
            }
            if let summaryLine {
                Text(summaryLine)
                    .font(Theme.Font.subheadline)
                    .foregroundStyle(Theme.secondaryText)
            }
            if let paceLine {
                Text(paceLine)
                    .font(Theme.Font.caption)
                    .foregroundStyle(Theme.tertiaryText)
            }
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
                weeklyCounts: weeklyCounts,
                streak: streak,
                today: .now
            )
            .padding(.top, Theme.Spacing.s)
        }
    }

    /// The hero step, then (unless it's the only project) the "Then" queue. The
    /// order is the stable pinned-first-then-createdAt sequence from
    /// `displayProjects`; the hero is simply its first element.
    private var actionList: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.l) {
            if let hero = displayProjects.first {
                VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                    sectionHeader("Up next")
                    TodayProjectRow(
                        project: hero,
                        isHero: true,
                        coachingEnabled: isPaidOrTrial,
                        tone: toneProfile,
                        onComplete: { complete($0) },
                        onOpen: { path.append(hero) }
                    )
                }
            }

            let queued = Array(displayProjects.dropFirst())
            if !queued.isEmpty {
                VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                    sectionHeader("Then")
                    LazyVStack(spacing: Theme.Spacing.s) {
                        ForEach(queued, id: \.id) { project in
                            TodayProjectRow(
                                project: project,
                                isHero: false,
                                coachingEnabled: false,
                                tone: toneProfile,
                                onComplete: { complete($0) },
                                onOpen: { path.append(project) }
                            )
                        }
                    }
                }
            }
        }
    }

    /// Uppercased section eyebrow — the screen's header idiom, matching
    /// `ProgressSection`'s "THIS WEEK".
    private func sectionHeader(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.system(.caption2, weight: .semibold))
            .foregroundStyle(Theme.tertiaryText)
            .accessibilityAddTraits(.isHeader)
    }

    /// Warm streak pill — a local build (the shared `StreakBadge` shows a quiet
    /// zero, but Today hides the pill entirely at zero so a broken streak never
    /// nags). Only mounted when `streak > 0`.
    private var streakPill: some View {
        HStack(spacing: Theme.Spacing.xs) {
            Image(systemName: "flame.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.warning)
            Text("\(streak)-day streak")
                .font(Theme.Font.caption.weight(.semibold))
                .foregroundStyle(Theme.primaryText)
        }
        .padding(.horizontal, Theme.Spacing.s)
        .padding(.vertical, Theme.Spacing.xs)
        .background(Theme.warning.opacity(0.12), in: Capsule())
        .accessibilityElement()
        .accessibilityLabel("Streak")
        .accessibilityValue(streak == 1 ? "1 day" : "\(streak) days")
    }

    private var noProjectsState: some View {
        EmptyState(
            icon: "lightbulb",
            title: "Nothing on today",
            message: "Capture an idea with the + button, or start one from the Library. Once you plan a project from an idea, its next step shows up here every morning."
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

    /// The paid "Today-view intelligence" gate (charter §4). The coaching line
    /// and the pace/ETA line are a Pro/trial surface; a Basic user sees Today
    /// exactly as before. The generative path is gated further inside the row
    /// (AI-assist preference + model availability).
    private var isPaidOrTrial: Bool {
        environment.entitlements.entitlement.isPaidOrTrial
    }

    /// The user's coaching persona, sourced from the singleton profile so the
    /// framing is voiced the same everywhere. Defaults when onboarding hasn't
    /// written one yet.
    private var toneProfile: ToneProfile {
        profiles.first.map {
            ToneProfile(tone: $0.tone, structureAppetite: $0.structureAppetite, projectKinds: $0.projectKinds)
        } ?? ToneProfile()
    }

    /// A rough finish forecast for the hero project from recent throughput —
    /// the planning-fallacy guardrail (research §H2). nil unless the user is
    /// paid/trial, a trustworthy pace exists, and the hero has remaining work.
    private var heroFinishDate: Date? {
        guard isPaidOrTrial, let hero = displayProjects.first else { return nil }
        guard let pace = StatsEngine.completionPacePerWeek(
            completionDates: completionDates, calendar: .current, now: .now
        ) else { return nil }
        let counts = TodayPlanMath.leafCounts(for: hero)
        return StatsEngine.estimatedFinishDate(
            remainingLeaves: counts.total - counts.done,
            completionsPerWeek: pace,
            from: .now,
            calendar: .current
        )
    }

    /// "At your recent pace, done around <date>" — a directional "around when",
    /// never a deadline. Omitted whenever `heroFinishDate` is nil.
    private var paceLine: String? {
        guard let date = heroFinishDate else { return nil }
        return "At your recent pace, done around \(date.formatted(.dateTime.month(.abbreviated).day()))"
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

    /// The next action of each actionable row (celebrate rows have none). Drives
    /// the header summary's step count and effort sum.
    private var queuedActions: [PlanNode] {
        displayProjects.compactMap { NextActionEngine.nextAction(for: $0) }
    }

    /// "N steps queued · about M min" — M dropped when no effort is recorded.
    /// Nil (line omitted) when nothing is queued, including the empty states.
    private var summaryLine: String? {
        let actions = queuedActions
        guard !actions.isEmpty else { return nil }
        let stepWord = actions.count == 1 ? "step" : "steps"
        let minutes = actions.compactMap(\.effortMinutes).reduce(0, +)
        if minutes > 0 {
            return "\(actions.count) \(stepWord) queued · about \(minutes) min"
        }
        return "\(actions.count) \(stepWord) queued"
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

/// One project's Today card. The first row renders as the accent-washed "Up
/// next" hero; the rest render compact. Each shows the project's current next
/// action with a leading check that completes it right here; when the project
/// runs out of steps the same card morphs into a "wrap up" prompt. Reads its own
/// next action from the model so the swap is reactive.
private struct TodayProjectRow: View {
    let project: Project
    let isHero: Bool
    /// The paid "Today-view intelligence" gate (resolved by the parent from the
    /// entitlement). Only the hero carries coaching; a Basic user passes false
    /// and sees the row exactly as before.
    let coachingEnabled: Bool
    let tone: ToneProfile
    let onComplete: (PlanNode) -> Void
    let onOpen: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var committing = false
    /// The when/where/first-move framing for the hero's next action. nil until
    /// the off-main generation (or instant cache hit / fallback) resolves, so
    /// the first render is never blocked.
    @State private var coaching: CoachingLine?

    private var action: PlanNode? { NextActionEngine.nextAction(for: project) }
    private var counts: (done: Int, total: Int) { TodayPlanMath.leafCounts(for: project) }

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
        .clipShape(RoundedRectangle(cornerRadius: cardRadius, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: cardRadius, style: .continuous))
        .onTapGesture { onOpen() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onOpen() }
        .accessibilityAction(named: Text(action == nil ? "Open project" : "Complete step")) {
            if let action { beginComplete(action) } else { onOpen() }
        }
        .accessibilityIdentifier("today.projectRow")
        .task(id: coachingTaskID) { await refreshCoaching() }
    }

    private var cardRadius: CGFloat { isHero ? Theme.Radius.large : Theme.Radius.medium }

    // MARK: Row content

    @ViewBuilder private func actionRow(_ action: PlanNode) -> some View {
        if isHero {
            heroContent(action)
        } else {
            compactContent(action)
        }
    }

    /// The paid coaching framing under the hero step: a quiet secondary line
    /// with an on-device-AI caption ONLY when the model produced it (the
    /// deterministic fallback is never mislabeled). Capped at three lines so a
    /// long framing can't grow the hero past the height the check-off tap targets.
    @ViewBuilder private func coachingView(_ line: CoachingLine) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(line.text)
                .font(Theme.Font.subheadline)
                .foregroundStyle(Theme.secondaryText)
                .lineLimit(3)
            if line.isModelGenerated {
                Text("✨ On-device AI suggestion")
                    .font(Theme.Font.caption)
                    .foregroundStyle(Theme.tertiaryText)
            }
        }
        .padding(.top, 2)
    }

    /// Prominent hero: project eyebrow, the action title large, then a meta row
    /// (pin chip, effort, and a counted progress ring pushed to the trailing edge).
    private func heroContent(_ action: PlanNode) -> some View {
        HStack(alignment: .top, spacing: Theme.Spacing.m) {
            TodayCheckToggle(isComplete: committing) { beginComplete(action) }

            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                projectEyebrow
                Text(action.title)
                    .font(Theme.Font.headline)
                    .foregroundStyle(committing ? Theme.secondaryText : Theme.primaryText)
                    .strikethrough(committing, color: Theme.secondaryText)
                    .lineLimit(2)
                if let coaching {
                    coachingView(coaching)
                }
                HStack(spacing: Theme.Spacing.s) {
                    if action.isPinnedNextAction {
                        pinChip
                    }
                    if let minutes = action.effortMinutes {
                        EffortBadge(minutes: minutes)
                    }
                    Spacer(minLength: Theme.Spacing.s)
                    progressChip(showsCount: true)
                }
                .padding(.top, 2)
            }
        }
    }

    /// Compact queue row: project eyebrow over the action title, with effort and
    /// a bare progress ring trailing.
    private func compactContent(_ action: PlanNode) -> some View {
        HStack(alignment: .top, spacing: Theme.Spacing.m) {
            TodayCheckToggle(isComplete: committing) { beginComplete(action) }

            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                projectEyebrow
                Text(action.title)
                    .font(Theme.Font.body.weight(.semibold))
                    .foregroundStyle(committing ? Theme.secondaryText : Theme.primaryText)
                    .strikethrough(committing, color: Theme.secondaryText)
                    .lineLimit(2)
            }

            Spacer(minLength: Theme.Spacing.s)

            HStack(spacing: Theme.Spacing.s) {
                if let minutes = action.effortMinutes {
                    EffortBadge(minutes: minutes)
                }
                progressChip(showsCount: false)
            }
        }
    }

    /// "All steps done" morph target. The leading glyph occupies the same 44pt
    /// footprint as the check toggle so the card doesn't shift when it morphs;
    /// tapping anywhere opens the project to wrap it up.
    private var celebrateRow: some View {
        HStack(alignment: .top, spacing: Theme.Spacing.m) {
            ZStack {
                Circle().fill(Theme.success)
                Image(systemName: "checkmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 26, height: 26)
            .frame(width: 44, height: 44)

            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                projectEyebrow
                Text("All steps done")
                    .font(Theme.Font.body.weight(.semibold))
                    .foregroundStyle(Theme.success)
            }

            Spacer(minLength: Theme.Spacing.s)

            HStack(spacing: Theme.Spacing.xs) {
                Text("Wrap up")
                    .font(Theme.Font.subheadline.weight(.semibold))
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
            }
            .foregroundStyle(Theme.accent)
        }
    }

    private var projectEyebrow: some View {
        Text(project.title.uppercased())
            .font(Theme.Font.caption)
            .foregroundStyle(Theme.secondaryText)
            .lineLimit(1)
    }

    private var pinChip: some View {
        Image(systemName: "pin.fill")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Theme.accent.opacity(0.7))
            .padding(.horizontal, Theme.Spacing.s)
            .padding(.vertical, 3)
            .background(Theme.accentSoft, in: Capsule())
    }

    /// A ~16pt completion ring from the project's leaf counts, with an optional
    /// "5 of 8" count (hero only).
    private func progressChip(showsCount: Bool) -> some View {
        let counts = self.counts
        return HStack(spacing: Theme.Spacing.xs) {
            if showsCount {
                Text("\(counts.done) of \(counts.total)")
                    .font(Theme.Font.numeric)
                    .monospacedDigit()
                    .foregroundStyle(Theme.secondaryText)
            }
            ProgressRing(
                progress: counts.total > 0 ? Double(counts.done) / Double(counts.total) : 0,
                size: 16,
                lineWidth: 3,
                showsPercent: false
            )
        }
    }

    // MARK: Coaching

    /// Re-runs whenever the hero's next action or its content (title/detail/tone)
    /// changes; nil — so the task idles — for non-hero rows, Basic users, or a
    /// celebrate row with no action.
    private var coachingTaskID: String? {
        guard coachingEnabled, isHero, let action else { return nil }
        return "\(action.id.uuidString)#\(coachingRequest(for: action).contentHash)"
    }

    /// Generation runs off the main actor inside the coach; this closure is
    /// MainActor-bound, so state assignment hops back here. Clears first so a
    /// previous step's line never shows under a newly-swapped hero.
    private func refreshCoaching() async {
        coaching = nil
        guard coachingEnabled, isHero, let action else { return }
        let line = await NextActionCoach.shared.coachingLine(
            for: coachingRequest(for: action),
            generativeEnabled: coachingEnabled && AIAssistPreference.isEnabled
        )
        guard !Task.isCancelled else { return }
        coaching = line
    }

    private func coachingRequest(for action: PlanNode) -> CoachingRequest {
        let detail = RichText.plainText(from: action.detail)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return CoachingRequest(
            nodeID: action.id,
            stepTitle: action.title,
            stepDetail: detail.isEmpty ? nil : detail,
            projectTitle: project.title,
            milestoneTitle: nearestMilestoneTitle(for: action),
            tone: tone
        )
    }

    /// The next action's nearest ancestor milestone name, if any — extra context
    /// for the framing (a flat checklist has none).
    private func nearestMilestoneTitle(for action: PlanNode) -> String? {
        var cursor = action.parent
        while let node = cursor {
            if node.kind == .milestone {
                let title = node.title.trimmingCharacters(in: .whitespacesAndNewlines)
                return title.isEmpty ? nil : title
            }
            cursor = node.parent
        }
        return nil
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

    @ViewBuilder private var cardBackground: some View {
        if action == nil {
            RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
                .fill(Theme.success.opacity(0.10))
                .overlay(
                    RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
                        .strokeBorder(Theme.success.opacity(0.25), lineWidth: 1)
                )
        } else if isHero {
            // accentSoft is the "quiet next action" tint — a wash plus a matching
            // rim over the surface marks the one step to do next.
            RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
                .fill(Theme.surface)
                .overlay(
                    RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
                        .fill(Theme.accentSoft)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
                        .strokeBorder(Theme.accentSoft, lineWidth: 1)
                )
        } else {
            RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
                .fill(Theme.surface)
                .overlay(
                    RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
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
            // The coaching framing is a visible hero line, but the row ignores
            // its children for VoiceOver — fold it into the single label so it
            // isn't lost to assistive tech.
            if let coaching { parts.append(coaching.text) }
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

/// Today's check control. Visually identical to the design-system `CheckToggle`,
/// but its button hit target is a 44×44 rectangle so the journey test's check-off
/// tap (6% of row width, 30% of row height) lands inside it at any row height —
/// the shared 26pt circular toggle is too small at the hero's height. Anchored
/// top-leading by its host `HStack(alignment: .top)`; the 26pt glyph centers
/// within the frame.
private struct TodayCheckToggle: View {
    let isComplete: Bool
    let onToggle: () -> Void

    var body: some View {
        Button {
            Haptics.tick()
            onToggle()
        } label: {
            ZStack {
                Circle()
                    .strokeBorder(Theme.separator, lineWidth: 1.8)
                    .opacity(isComplete ? 0 : 1)
                Circle()
                    .fill(Theme.success)
                    .scaleEffect(isComplete ? 1 : 0.1)
                    .opacity(isComplete ? 1 : 0)
                Image(systemName: "checkmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    .scaleEffect(isComplete ? 1 : 0.3)
                    .opacity(isComplete ? 1 : 0)
            }
            .frame(width: 26, height: 26)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(.spring(response: 0.34, dampingFraction: 0.62), value: isComplete)
        .accessibilityHidden(true)
    }
}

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
