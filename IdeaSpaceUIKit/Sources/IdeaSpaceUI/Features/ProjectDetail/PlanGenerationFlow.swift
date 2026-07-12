import SwiftUI
import IdeaSpaceCore

// MARK: - Empty-plan prompt

/// The calm-but-prominent card shown when a project has no plan yet: a primary
/// "Plan this project" action and a "Choose a template" escape hatch that never
/// touches the AI cap.
struct GeneratePlanCard: View {
    let isGenerating: Bool
    let onGenerate: () -> Void
    let onChooseTemplate: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            HStack(spacing: Theme.Spacing.s) {
                Image(systemName: "wand.and.stars")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                Text("This project has no plan yet.")
                    .font(Theme.Font.callout)
                    .foregroundStyle(Theme.secondaryText)
            }

            Button(action: onGenerate) {
                Label("Plan this project", systemImage: "sparkles")
                    .font(Theme.Font.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Theme.Spacing.s)
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.accent)
            .disabled(isGenerating)

            Button(action: onChooseTemplate) {
                Label("Choose a template", systemImage: "square.grid.2x2")
                    .font(Theme.Font.subheadline)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .tint(Theme.accent)
            .disabled(isGenerating)
        }
        .padding(Theme.Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.accentSoft, in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
    }
}

// MARK: - Generating overlay

/// The calm progress state while a generator works.
struct GeneratingOverlay: View {
    let onCancel: () -> Void

    var body: some View {
        ZStack {
            Rectangle()
                .fill(.ultraThinMaterial)
                .ignoresSafeArea()
            VStack(spacing: Theme.Spacing.l) {
                ProgressView()
                    .controlSize(.large)
                    .tint(Theme.accent)
                Text("Sketching your plan\u{2026}")
                    .font(Theme.Font.headline)
                    .foregroundStyle(Theme.primaryText)
                Button("Cancel", action: onCancel)
                    .buttonStyle(.bordered)
                    .tint(Theme.secondaryText)
            }
            .padding(Theme.Spacing.xl)
        }
    }
}

// MARK: - Draft review

/// The editable draft the acceptance path presents: rename/delete steps and
/// milestones and add steps before committing. Accept runs `ProjectFactory.apply`
/// (via the parent); cancel records a declined generation. Interactive dismissal
/// is disabled by the caller so acceptance is always an explicit choice.
struct DraftReviewSheet: View {
    @State private var draft: PlanDraft
    private let onAccept: (PlanDraft) -> Void
    private let onCancel: (PlanDraft) -> Void

    init(
        draft: PlanDraft,
        onAccept: @escaping (PlanDraft) -> Void,
        onCancel: @escaping (PlanDraft) -> Void
    ) {
        _draft = State(initialValue: draft)
        self.onAccept = onAccept
        self.onCancel = onCancel
    }

    private var isFlat: Bool {
        draft.milestones.count == 1 && draft.milestones[0].title.isEmpty
    }

    private var totalSteps: Int {
        draft.milestones.reduce(0) { $0 + $1.steps.count }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: Theme.Spacing.s) {
                        Image(systemName: draft.origin == .template ? "square.grid.2x2" : "sparkles")
                            .foregroundStyle(Theme.accent)
                        Text(originLabel)
                        Spacer()
                        Text("\(totalSteps) steps")
                            .foregroundStyle(Theme.secondaryText)
                            .monospacedDigit()
                    }
                    .font(Theme.Font.subheadline)
                }

                ForEach($draft.milestones) { $milestone in
                    Section {
                        ForEach($milestone.steps) { $step in
                            TextField("Step", text: $step.title, axis: .vertical)
                        }
                        .onDelete { $milestone.wrappedValue.steps.remove(atOffsets: $0) }

                        Button {
                            $milestone.wrappedValue.steps.append(DraftStep(title: ""))
                        } label: {
                            Label("Add step", systemImage: "plus.circle")
                        }
                        .tint(Theme.accent)
                    } header: {
                        if isFlat {
                            Text("Steps")
                        } else {
                            HStack {
                                TextField("Milestone", text: $milestone.title)
                                    .font(Theme.Font.headline)
                                Button(role: .destructive) {
                                    draft.milestones.removeAll { $0.id == milestone.id }
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .disabled(draft.milestones.count <= 1)
                            }
                        }
                    }
                }

                if !draft.materials.isEmpty {
                    Section("Materials") {
                        ForEach(draft.materials, id: \.self) { material in
                            Label(material, systemImage: "shippingbox")
                                .foregroundStyle(Theme.secondaryText)
                        }
                    }
                }
            }
            .navigationTitle("Review plan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { onCancel(draft) }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Accept") { onAccept(draft) }
                        .fontWeight(.semibold)
                }
            }
        }
    }

    private var originLabel: String {
        switch draft.origin {
        case .template: "From a template"
        case .foundationModel: "AI draft"
        case .cloud: "AI draft"
        case .manual: "Draft"
        }
    }
}

// MARK: - Template picker

/// Browsable template chooser (the "Choose a template" path). Auto-matched
/// templates float to the top; selecting one hands a draft back for review.
struct TemplatePickerSheet: View {
    let context: IdeaContext
    let onSelect: (PlanTemplate, Double) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var scores: [String: Double] {
        Dictionary(TemplateEngine.match(context: context).map { ($0.template.id, $0.score) }) { first, _ in first }
    }

    private var templates: [PlanTemplate] {
        let all = query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? TemplateStore.shared.all()
            : TemplateStore.shared.search(query: query)
        let ranked = scores
        return all.sorted { lhs, rhs in
            let l = ranked[lhs.id] ?? 0
            let r = ranked[rhs.id] ?? 0
            return l != r ? l > r : lhs.title < rhs.title
        }
    }

    var body: some View {
        NavigationStack {
            List(templates) { template in
                Button {
                    onSelect(template, scores[template.id] ?? 1.0)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(template.title)
                                .font(Theme.Font.headline)
                                .foregroundStyle(Theme.primaryText)
                            if (scores[template.id] ?? 0) >= TemplatePlanGenerator.matchThreshold {
                                Text("Suggested")
                                    .font(Theme.Font.caption.weight(.semibold))
                                    .foregroundStyle(Theme.accent)
                                    .padding(.horizontal, Theme.Spacing.s)
                                    .padding(.vertical, 2)
                                    .background(Theme.accentSoft, in: Capsule())
                            }
                        }
                        Text("\(template.stepCount) steps \u{00B7} \(template.domainTag)")
                            .font(Theme.Font.footnote)
                            .foregroundStyle(Theme.secondaryText)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .searchable(text: $query, prompt: "Search templates")
            .navigationTitle("Templates")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}

// MARK: - AI cap gate

/// Shown when a Basic user is out of monthly AI plans: offers Pro or the free
/// template path. Consumes `PaywallView` (never edits it).
struct AIGateSheet: View {
    let remaining: Int?
    let onUseTemplate: () -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: Theme.Spacing.l) {
                Image(systemName: "sparkles")
                    .font(.system(size: 44, weight: .regular))
                    .foregroundStyle(Theme.accent.opacity(0.8))

                Text("You're out of AI plans")
                    .font(Theme.Font.title)
                    .multilineTextAlignment(.center)

                Text("Basic includes a few AI-generated plans each month. Upgrade for unlimited planning, or start from a template for free.")
                    .font(Theme.Font.callout)
                    .foregroundStyle(Theme.secondaryText)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 320)

                VStack(spacing: Theme.Spacing.s) {
                    NavigationLink {
                        PaywallView()
                    } label: {
                        Text("See idea-space Pro")
                            .font(Theme.Font.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, Theme.Spacing.s)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)

                    Button {
                        onUseTemplate()
                    } label: {
                        Text("Use a template instead")
                            .font(Theme.Font.subheadline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, Theme.Spacing.xs)
                    }
                    .buttonStyle(.bordered)
                    .tint(Theme.accent)
                }
                .padding(.top, Theme.Spacing.s)
            }
            .padding(Theme.Spacing.xl)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
    }
}

#if DEBUG
#Preview("Generate card") {
    GeneratePlanCard(isGenerating: false, onGenerate: {}, onChooseTemplate: {})
        .padding(Theme.Spacing.l)
}

#Preview("Draft review") {
    DraftReviewSheet(
        draft: PlanDraft(
            title: "Paint the bedroom",
            complexity: .simple,
            milestones: [DraftMilestone(title: "", steps: [
                DraftStep(title: "Wash and sand the wall", effortMinutes: 30),
                DraftStep(title: "Tape the trim", effortMinutes: 20),
                DraftStep(title: "Roll two coats", effortMinutes: 90),
            ])],
            materials: ["Primer", "Roller", "Painter's tape"],
            origin: .foundationModel
        ),
        onAccept: { _ in },
        onCancel: { _ in }
    )
}
#endif
