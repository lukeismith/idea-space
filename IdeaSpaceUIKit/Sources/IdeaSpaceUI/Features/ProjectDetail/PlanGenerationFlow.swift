import SwiftUI
import IdeaSpaceCore

// MARK: - Clarifying questions (phase 1)

/// The calm Q&A between assessment and generation (v2 plan §W2): at most three
/// short optional questions. Continue sends whatever was answered, "Just draft
/// it" sends nothing, Cancel abandons the flow entirely — no generation, and
/// never any cap use (only accepting a draft consumes the cap).
struct ClarifyingQuestionsSheet: View {
    let questions: [ClarifyingQuestion]
    let onContinue: ([Clarification]) -> Void
    let onSkip: () -> Void
    let onCancel: () -> Void

    @State private var answers: [String]

    init(
        questions: [ClarifyingQuestion],
        onContinue: @escaping ([Clarification]) -> Void,
        onSkip: @escaping () -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.questions = questions
        self.onContinue = onContinue
        self.onSkip = onSkip
        self.onCancel = onCancel
        _answers = State(initialValue: Array(repeating: "", count: questions.count))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("A few details would make this draft better. Answer what you like, or skip straight to drafting.")
                        .font(Theme.Font.callout)
                        .foregroundStyle(Theme.secondaryText)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                }

                ForEach(Array(questions.enumerated()), id: \.element.id) { index, question in
                    Section {
                        TextField(question.placeholder ?? "Optional", text: $answers[index], axis: .vertical)
                            .accessibilityIdentifier("plan.clarifyAnswer.\(index)")
                    } header: {
                        Text(question.prompt)
                            .font(Theme.Font.subheadline)
                            .foregroundStyle(Theme.primaryText)
                            .textCase(nil)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle("Quick questions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onCancel)
                }
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: Theme.Spacing.s) {
                    Button {
                        onContinue(answeredPairs)
                    } label: {
                        Text("Continue")
                            .font(Theme.Font.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, Theme.Spacing.s)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
                    .accessibilityIdentifier("plan.clarifyContinue")

                    Button(action: onSkip) {
                        Text("Just draft it")
                            .font(Theme.Font.subheadline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, Theme.Spacing.xs)
                    }
                    .buttonStyle(.bordered)
                    .tint(Theme.accent)
                    .accessibilityIdentifier("plan.clarifySkip")
                }
                .padding(Theme.Spacing.m)
                .background(.thinMaterial)
            }
        }
    }

    /// Empty answers are dropped; every question is skippable.
    private var answeredPairs: [Clarification] {
        zip(questions, answers).compactMap { question, answer in
            let trimmed = answer.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : Clarification(question: question.prompt, answer: trimmed)
        }
    }
}

// MARK: - Assessing indicator

/// Brief, non-blocking progress while the phase-1 assessment runs — it is fast
/// and degrades to "sufficient" rather than throwing, so it gets a whisper of
/// progress instead of the modal generating overlay.
struct AssessingIndicator: View {
    var body: some View {
        HStack(spacing: Theme.Spacing.s) {
            ProgressView()
                .controlSize(.small)
                .tint(Theme.accent)
            Text("Checking your idea\u{2026}")
                .font(Theme.Font.subheadline)
                .foregroundStyle(Theme.secondaryText)
        }
        .padding(.horizontal, Theme.Spacing.m)
        .padding(.vertical, Theme.Spacing.s)
        .background(Theme.surface, in: Capsule())
        .themeShadow(Theme.Shadows.card)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .padding(.bottom, Theme.Spacing.l)
        .allowsHitTesting(false)
    }
}

// MARK: - Generating overlay

/// The calm progress state while a generator works. Before the first stage
/// arrives (nil progress) — and as the resting state for single-call generators
/// that never report — it keeps the original indeterminate spinner. Once the v3
/// generator reports a stage it switches to honest, determinate progress: the
/// stage description leads, a linear bar advances as stages START (so it never
/// reaches 1.0 until the review sheet replaces this overlay), a step caption and
/// ticks appear for multi-stage runs, and a quiet line sets the expected wait.
struct GeneratingOverlay: View {
    let progress: PlanGenerationProgress?
    /// Which backend is doing the work right now (e.g. "Planning with Claude"),
    /// or a brief "switching to …" note during a fallback. Sits under the stage
    /// description; nil hides the line. "Using a starter template" is the caller's
    /// wording for a generator with no backend id.
    var modelLabel: String? = nil
    let onCancel: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Rectangle()
                .fill(.ultraThinMaterial)
                .ignoresSafeArea()
            VStack(spacing: Theme.Spacing.l) {
                if let progress {
                    staged(progress)
                } else {
                    indeterminate
                }
                if let modelLabel {
                    Text(modelLabel)
                        .font(Theme.Font.footnote)
                        .foregroundStyle(Theme.secondaryText)
                        .multilineTextAlignment(.center)
                        .transition(.opacity)
                        .accessibilityIdentifier("plan.modelLabel")
                }
                Button("Cancel", action: onCancel)
                    .buttonStyle(.bordered)
                    .tint(Theme.secondaryText)
            }
            .padding(Theme.Spacing.xl)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: modelLabel)
        }
    }

    /// The original calm spinner: shown until the first stage lands.
    private var indeterminate: some View {
        VStack(spacing: Theme.Spacing.l) {
            ProgressView()
                .controlSize(.large)
                .tint(Theme.accent)
            Text("Sketching your plan\u{2026}")
                .font(Theme.Font.headline)
                .foregroundStyle(Theme.primaryText)
        }
    }

    private func staged(_ progress: PlanGenerationProgress) -> some View {
        VStack(spacing: Theme.Spacing.m) {
            Text(progress.stageDescription)
                .font(Theme.Font.headline)
                .foregroundStyle(Theme.primaryText)
                .multilineTextAlignment(.center)

            ProgressView(value: fraction(of: progress))
                .progressViewStyle(.linear)
                .tint(Theme.accent)
                .frame(maxWidth: 240)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: fraction(of: progress))

            if progress.stageCount > 1 {
                stageTicks(progress)
                Text("Step \(progress.stageIndex) of \(progress.stageCount)")
                    .font(Theme.Font.footnote)
                    .foregroundStyle(Theme.secondaryText)
                    .monospacedDigit()
            }

            Text("Usually takes under a minute")
                .font(Theme.Font.caption)
                .foregroundStyle(Theme.secondaryText)
        }
        // VoiceOver reads the stage as one element and re-reads it when the label
        // changes; the child controls' own announcements are suppressed.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(voiceOverLabel(for: progress))
    }

    /// Tiny per-stage ticks, filled through the stage in progress. Hidden from
    /// VoiceOver — the combined label already announces "step N of M".
    private func stageTicks(_ progress: PlanGenerationProgress) -> some View {
        HStack(spacing: Theme.Spacing.xs) {
            ForEach(Array(0..<progress.stageCount), id: \.self) { index in
                Capsule()
                    .fill(index < progress.stageIndex ? Theme.accent : Theme.accentSoft)
                    .frame(width: 18, height: 4)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: progress.stageIndex)
        .accessibilityHidden(true)
    }

    /// Completed stages over total. A stage is reported when it STARTS, so this
    /// is `(stageIndex - 1) / stageCount`, clamped, and honestly short of 1.0.
    private func fraction(of progress: PlanGenerationProgress) -> Double {
        guard progress.stageCount > 0 else { return 0 }
        let completed = Double(progress.stageIndex - 1) / Double(progress.stageCount)
        return min(max(completed, 0), 1)
    }

    private func voiceOverLabel(for progress: PlanGenerationProgress) -> String {
        progress.stageCount > 1
            ? "\(progress.stageDescription), step \(progress.stageIndex) of \(progress.stageCount)"
            : progress.stageDescription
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
#Preview("Clarifying questions") {
    ClarifyingQuestionsSheet(
        questions: [
            ClarifyingQuestion(prompt: "What exactly needs fixing?", placeholder: "The squeaky door, the shelf\u{2026}"),
            ClarifyingQuestion(prompt: "What tools or materials do you already have?", placeholder: "Drill, screws, spare wood\u{2026}"),
            ClarifyingQuestion(prompt: "How much time can you give it this week?", placeholder: "An hour on Saturday\u{2026}"),
        ],
        onContinue: { _ in },
        onSkip: {},
        onCancel: {}
    )
}

#Preview("Assessing indicator") {
    AssessingIndicator()
        .background(Theme.background)
}

#Preview("Generating — indeterminate") {
    GeneratingOverlay(progress: nil, modelLabel: "Planning with Claude", onCancel: {})
        .background(Theme.background)
}

#Preview("Generating — staged") {
    GeneratingOverlay(
        progress: PlanGenerationProgress(
            stageIndex: 2, stageCount: 4, stageDescription: "Mapping the journey"
        ),
        modelLabel: "Planning with Claude",
        onCancel: {}
    )
    .background(Theme.background)
}

#Preview("Generating — falling back") {
    GeneratingOverlay(
        progress: PlanGenerationProgress(
            stageIndex: 1, stageCount: 4, stageDescription: "Mapping the journey"
        ),
        modelLabel: "Claude unavailable \u{2014} switching to On-device",
        onCancel: {}
    )
    .background(Theme.background)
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
