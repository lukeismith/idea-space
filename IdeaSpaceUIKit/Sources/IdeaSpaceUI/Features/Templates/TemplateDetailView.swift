import SwiftUI
import SwiftData
import IdeaSpaceCore

/// Full preview of a starter template: the plan (flat checklist or milestones,
/// each step with its effort estimate), the materials list, and the "Start this
/// project" action. Starting instantiates the template through the same
/// `ProjectFactory.apply` path an accepted AI draft uses — a template start
/// never touches the monthly AI cap (design §8.2).
struct TemplateDetailView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(AppEnvironment.self) private var environment

    let template: PlanTemplate
    /// Hands the freshly-created project back to the Library so it can push
    /// `ProjectDetailView` onto the shared navigation stack.
    let onStart: (Project) -> Void

    @State private var showPaywall = false

    private var isFlat: Bool {
        template.milestones.count == 1 && template.milestones[0].title.isEmpty
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.l) {
                header
                if !template.materials.isEmpty {
                    materialsSection
                }
                planSection
            }
            .padding(Theme.Spacing.m)
            .padding(.bottom, Theme.Spacing.m)
        }
        .background(Theme.background)
        .navigationTitle(template.title)
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) { startBar }
        .sheet(isPresented: $showPaywall) { PaywallView() }
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            Text(template.title)
                .font(Theme.Font.screenTitle)
                .foregroundStyle(Theme.primaryText)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: Theme.Spacing.s) {
                ComplexityBadge(complexity: template.complexity)
                Text(TemplateMeta.line(for: template))
                    .font(Theme.Font.subheadline)
                    .foregroundStyle(Theme.secondaryText)
            }

            if let minutes = TemplateMeta.totalEffortMinutes(template) {
                Label("About \(PlanTreeMath.effortLabel(minutes).dropFirst(1)) of work in total", systemImage: "clock")
                    .font(Theme.Font.footnote)
                    .foregroundStyle(Theme.tertiaryText)
                    .labelStyle(.titleAndIcon)
            }
        }
    }

    // MARK: Materials

    private var materialsSection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            SectionHeader(title: "Materials", trailing: "\(template.materials.count)")
            VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                ForEach(Array(template.materials.enumerated()), id: \.offset) { _, name in
                    HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.s) {
                        Image(systemName: "square")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.tertiaryText)
                        Text(name)
                            .font(Theme.Font.callout)
                            .foregroundStyle(Theme.primaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(Theme.Spacing.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
        }
    }

    // MARK: Plan

    private var planSection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            SectionHeader(title: "The plan", trailing: TemplateMeta.count(template.stepCount, "step"))
            if isFlat {
                stepList(template.milestones[0].steps, startNumber: 1)
                    .padding(Theme.Spacing.m)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
            } else {
                VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                    ForEach(Array(template.milestones.enumerated()), id: \.offset) { index, milestone in
                        MilestoneSection(index: index + 1, milestone: milestone)
                    }
                }
            }
        }
    }

    @ViewBuilder private func stepList(_ steps: [TemplateStep], startNumber: Int) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            ForEach(Array(steps.enumerated()), id: \.offset) { offset, step in
                StepRow(number: startNumber + offset, step: step)
            }
        }
    }

    // MARK: Start

    private var startBar: some View {
        VStack(spacing: 0) {
            Divider().overlay(Theme.separator)
            Button(action: start) {
                Text("Start this project")
                    .font(Theme.Font.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Theme.Spacing.s)
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.accent)
            .padding(.horizontal, Theme.Spacing.m)
            .padding(.top, Theme.Spacing.s)
            .padding(.bottom, Theme.Spacing.xs)
        }
        .background(.bar)
    }

    private func start() {
        // Basic-tier active-project cap (design §8.2): nil limit == unlimited.
        if let limit = environment.entitlements.activeProjectLimit,
           ProjectFactory.activeProjectCount(in: modelContext) >= limit {
            Haptics.warning()
            showPaywall = true
            return
        }

        let project = Project(title: template.title, domainTag: template.domainTag)
        modelContext.insert(project)
        do {
            try ProjectFactory.apply(TemplateEngine.instantiate(template), to: project, in: modelContext)
        } catch {
            modelContext.delete(project)
            return
        }
        environment.analytics.track(
            .planGenerated(origin: .template, complexity: template.complexity, accepted: true)
        )
        Haptics.success()
        onStart(project)
    }
}

// MARK: - Pieces

private struct SectionHeader: View {
    let title: String
    var trailing: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(Theme.Font.title)
                .foregroundStyle(Theme.primaryText)
            Spacer()
            if let trailing {
                Text(trailing)
                    .font(Theme.Font.numeric)
                    .foregroundStyle(Theme.secondaryText)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct MilestoneSection: View {
    let index: Int
    let milestone: TemplateMilestone

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.s) {
                Text("\(index)")
                    .font(Theme.Font.numeric)
                    .foregroundStyle(Theme.accent)
                    .frame(minWidth: 22)
                Text(milestone.title.isEmpty ? "Steps" : milestone.title)
                    .font(Theme.Font.headline)
                    .foregroundStyle(Theme.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: Theme.Spacing.s)
                Text(TemplateMeta.count(milestone.steps.count, "step"))
                    .font(Theme.Font.caption)
                    .foregroundStyle(Theme.tertiaryText)
            }
            VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                ForEach(Array(milestone.steps.enumerated()), id: \.offset) { offset, step in
                    StepRow(number: offset + 1, step: step)
                }
            }
        }
        .padding(Theme.Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
    }
}

private struct StepRow: View {
    let number: Int
    let step: TemplateStep

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Spacing.s) {
            Image(systemName: "circle")
                .font(.system(size: 15))
                .foregroundStyle(Theme.tertiaryText)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                Text(step.title)
                    .font(Theme.Font.body)
                    .foregroundStyle(Theme.primaryText)
                    .fixedSize(horizontal: false, vertical: true)

                if let detail = step.detail, !detail.isEmpty {
                    Text(detail)
                        .font(Theme.Font.footnote)
                        .foregroundStyle(Theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let minutes = step.effortMinutes {
                    Text(PlanTreeMath.effortLabel(minutes))
                        .font(Theme.Font.numeric)
                        .monospacedDigit()
                        .foregroundStyle(Theme.secondaryText)
                        .padding(.horizontal, Theme.Spacing.s)
                        .padding(.vertical, 2)
                        .background(Theme.fill, in: Capsule())
                        .padding(.top, Theme.Spacing.xs)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Step \(number): \(step.title)")
    }
}

#if DEBUG
#Preview("Template detail — milestones") {
    let env = AppEnvironment.preview()
    let template = TemplateStore.shared.all().first { $0.complexity == .complex }
        ?? TemplateStore.shared.all()[0]
    return NavigationStack {
        TemplateDetailView(template: template, onStart: { _ in })
    }
    .environment(env)
    .modelContainer(env.modelContainer)
}

#Preview("Template detail — checklist") {
    let env = AppEnvironment.preview()
    let template = TemplateStore.shared.all().first { $0.complexity == .simple }
        ?? TemplateStore.shared.all()[0]
    return NavigationStack {
        TemplateDetailView(template: template, onStart: { _ in })
    }
    .environment(env)
    .modelContainer(env.modelContainer)
}
#endif
