import SwiftUI
import IdeaSpaceCore

/// The "physically recorded progress" surface (charter §4, research implication
/// 4 / Harkin 2016): a weekly-completion mini-chart, per-project progress rings,
/// and a streak explainer. Rendered at the bottom of Today so a check-off is
/// visibly consequential — the week bar grows and the ring advances in place.
///
/// A dumb view: it derives nothing it isn't handed except per-project leaf
/// counts. All streak/week math is `StatsEngine`, computed by the caller.
struct ProgressSection: View {
    let projects: [Project]
    let weeklyCounts: [Int]
    let streak: Int
    let today: Date

    private var projectsWithPlans: [Project] {
        projects.filter { TodayPlanMath.leafCounts(for: $0).total > 0 }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            sectionHeader("This week")
            WeekChart(counts: weeklyCounts, today: today)

            if !projectsWithPlans.isEmpty {
                sectionHeader("Progress")
                    .padding(.top, Theme.Spacing.xs)
                VStack(spacing: Theme.Spacing.xs) {
                    ForEach(projectsWithPlans, id: \.id) { project in
                        ProjectProgressRow(project: project)
                    }
                }
            }

            if streak >= 2 {
                streakExplainer
                    .padding(.top, Theme.Spacing.xs)
            }
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.system(.caption2, weight: .semibold))
            .foregroundStyle(Theme.tertiaryText)
            .accessibilityAddTraits(.isHeader)
    }

    private var streakExplainer: some View {
        HStack(spacing: Theme.Spacing.s) {
            Image(systemName: "flame.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.warning)
            Text("\(streak) days in a row — checking one step keeps it alive")
                .font(Theme.Font.footnote)
                .foregroundStyle(Theme.secondaryText)
        }
        .padding(Theme.Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Theme.warning.opacity(0.10),
            in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
        )
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Week chart

/// Seven capsules, oldest → today, height scaled to the busiest day. Today's bar
/// carries the accent so the eye lands on "today's contribution"; it grows under
/// the spring when a step is checked off.
private struct WeekChart: View {
    let counts: [Int]
    let today: Date

    private let chartHeight: CGFloat = 56

    private var maxCount: Int { max(counts.max() ?? 0, 1) }

    private var days: [Date] {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: today)
        return counts.indices.map { index in
            calendar.date(byAdding: .day, value: -(counts.count - 1 - index), to: start) ?? start
        }
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: Theme.Spacing.s) {
            ForEach(counts.indices, id: \.self) { index in
                let isToday = Calendar.current.isDate(days[index], inSameDayAs: today)
                VStack(spacing: Theme.Spacing.xs) {
                    Capsule()
                        .fill(barColor(isToday: isToday, count: counts[index]))
                        .frame(height: barHeight(counts[index]))
                        .frame(height: chartHeight, alignment: .bottom)
                    Text(days[index].formatted(.dateTime.weekday(.narrow)))
                        .font(.caption2)
                        .monospacedDigit()
                        .foregroundStyle(isToday ? Theme.primaryText : Theme.tertiaryText)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: counts)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("This week")
        .accessibilityValue("\(counts.reduce(0, +)) steps completed over the last seven days")
    }

    private func barHeight(_ count: Int) -> CGFloat {
        guard count > 0 else { return 3 }
        return max(6, chartHeight * CGFloat(count) / CGFloat(maxCount))
    }

    private func barColor(isToday: Bool, count: Int) -> Color {
        if count == 0 { return Theme.fill }
        return isToday ? Theme.accent : Theme.accent.opacity(0.35)
    }
}

// MARK: - Per-project progress row

private struct ProjectProgressRow: View {
    let project: Project

    private var counts: (done: Int, total: Int) { TodayPlanMath.leafCounts(for: project) }

    var body: some View {
        HStack(spacing: Theme.Spacing.m) {
            VStack(alignment: .leading, spacing: 2) {
                Text(project.title)
                    .font(Theme.Font.callout)
                    .foregroundStyle(Theme.primaryText)
                    .lineLimit(1)
                Text("\(counts.done)/\(counts.total) steps")
                    .font(Theme.Font.footnote)
                    .monospacedDigit()
                    .foregroundStyle(Theme.secondaryText)
            }
            Spacer(minLength: Theme.Spacing.s)
            ProgressRing(
                progress: StatsEngine.progress(for: project),
                size: 34,
                lineWidth: 4,
                showsPercent: false
            )
        }
        .padding(.vertical, Theme.Spacing.xs)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(project.title)
        .accessibilityValue("\(counts.done) of \(counts.total) steps done")
    }
}

// MARK: - Leaf math

/// Completed / total leaf tasks for a whole project — the same leaf definition
/// `StatsEngine` uses (a node with no children is a leaf), lifted to the view
/// layer so Today can distinguish "all steps done" from "no plan yet" and label
/// the progress rows. Not engine logic; presentation glue.
enum TodayPlanMath {
    static func leafCounts(for project: Project) -> (done: Int, total: Int) {
        var done = 0
        var total = 0
        func walk(_ nodes: [PlanNode]) {
            for node in nodes {
                let children = node.orderedChildren
                if children.isEmpty {
                    total += 1
                    if node.isComplete { done += 1 }
                } else {
                    walk(children)
                }
            }
        }
        walk(project.topLevelNodes)
        return (done, total)
    }
}

#if DEBUG
#Preview("ProgressSection") {
    let (container, project, _) = PreviewSampleData.kitchenProject()
    return ScrollView {
        ProgressSection(
            projects: [project],
            weeklyCounts: [0, 2, 1, 4, 0, 3, 2],
            streak: 4,
            today: .now
        )
        .padding(Theme.Spacing.m)
    }
    .background(Theme.background)
    .modelContainer(container)
}
#endif
