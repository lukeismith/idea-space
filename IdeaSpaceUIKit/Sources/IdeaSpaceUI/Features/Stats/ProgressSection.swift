import SwiftUI
import IdeaSpaceCore

/// The "physically recorded progress" surface (charter §4, research implication
/// 4 / Harkin 2016): a single card holding the weekly-completion mini-chart and
/// a running weekly total, with a streak explainer as a footnote beneath it.
/// Rendered at the bottom of Today so a check-off is visibly consequential — the
/// week bar grows and the total ticks up in place. Per-project progress now
/// lives on the Today rows themselves, not here.
///
/// A dumb view: all streak/week math is `StatsEngine`, computed by the caller.
struct ProgressSection: View {
    let weeklyCounts: [Int]
    let streak: Int
    let today: Date

    private var weekTotal: Int { weeklyCounts.reduce(0, +) }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            weekCard

            if streak >= 2 {
                streakExplainer
            }
        }
    }

    /// The one card: "THIS WEEK" header + seven-day bars on the left, a bold
    /// running total on the right.
    private var weekCard: some View {
        HStack(alignment: .center, spacing: Theme.Spacing.m) {
            VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                sectionHeader("This week")
                WeekChart(counts: weeklyCounts, today: today)
            }
            weekTotalFigure
        }
        .padding(Theme.Spacing.m)
        .background(
            Theme.surface,
            in: RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
                .strokeBorder(Theme.separator, lineWidth: 1)
        )
    }

    private var weekTotalFigure: some View {
        VStack(alignment: .trailing, spacing: 0) {
            Text("\(weekTotal) \(weekTotal == 1 ? "step" : "steps")")
                .font(.system(.title2, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(Theme.primaryText)
            Text("this week")
                .font(Theme.Font.caption)
                .foregroundStyle(Theme.secondaryText)
        }
        .accessibilityElement(children: .combine)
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
/// the spring when a step is checked off. Weekday initials sit under each bar.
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

// MARK: - Leaf math

/// Completed / total leaf tasks for a whole project — the same leaf definition
/// `StatsEngine` uses (a node with no children is a leaf), lifted to the view
/// layer so Today can distinguish "all steps done" from "no plan yet" and drive
/// the per-row progress rings. Not engine logic; presentation glue.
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
    let (container, _, _) = PreviewSampleData.kitchenProject()
    return ScrollView {
        ProgressSection(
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
