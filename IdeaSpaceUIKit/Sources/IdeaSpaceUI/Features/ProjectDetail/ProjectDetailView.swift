import SwiftUI
import SwiftData
import StoreKit
import IdeaSpaceCore

/// Cross-feature contract: Today, Inbox, and Library all navigate here.
/// The signature `ProjectDetailView(project:)` is frozen; the body is not.
///
/// This is the heart of the app — the plan loop. It owns the header, the plan
/// tree with its check-off cascade and completion celebration, the plan
/// generation flow, and the materials / notes / photos sections.
public struct ProjectDetailView: View {
    @Bindable private var project: Project

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.modelContext) private var modelContext
    @Environment(\.requestReview) private var requestReview

    // Plan loop
    @State private var celebrationTrigger = 0
    @State private var showProjectDoneDialog = false
    @State private var editingNode: PlanNode?
    @State private var showEditPlan = false

    // Plan generation flow
    @State private var planSheet: PlanSheet?
    @State private var isGenerating = false
    @State private var generationError: String?
    @State private var generationTask: Task<Void, Never>?
    @State private var showReplanConfirm = false

    public init(project: Project) {
        self._project = Bindable(project)
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.l) {
                header
                planSection
                MaterialsSection(project: project)
                ProjectNotesSection(project: project)
                ProjectPhotosSection(project: project)
            }
            .padding(Theme.Spacing.m)
        }
        .background(Theme.background)
        .navigationTitle(project.status == .active ? "Project" : project.status.rawValue.capitalized)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbarContent }
        .overlay { if isGenerating { GeneratingOverlay(onCancel: cancelGeneration) } }
        .overlay { CelebrationView(trigger: celebrationTrigger).allowsHitTesting(false) }
        .confirmationDialog("Mark project done?", isPresented: $showProjectDoneDialog, titleVisibility: .visible) {
            Button("Mark done") { completeProject() }
            Button("Not yet", role: .cancel) {}
        } message: {
            Text("Every step is checked off. Nice work.")
        }
        .confirmationDialog("Replace the current plan?", isPresented: $showReplanConfirm, titleVisibility: .visible) {
            Button("Replace plan", role: .destructive) { beginPlanGeneration() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This clears the current steps and sketches a new plan. Materials you've added stay.")
        }
        .alert(
            "Couldn't sketch a plan",
            isPresented: Binding(get: { generationError != nil }, set: { if !$0 { generationError = nil } })
        ) {
            Button("Try again") { beginPlanGeneration() }
            Button("Use a template") { beginTemplateAutoMatch() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(generationError ?? "")
        }
        .sheet(item: $planSheet) { sheet in
            switch sheet {
            case .review(let identified):
                DraftReviewSheet(
                    draft: identified.draft,
                    onAccept: acceptDraft,
                    onCancel: cancelDraft
                )
                .interactiveDismissDisabled()
            case .templatePicker:
                TemplatePickerSheet(context: ideaContext()) { template, score in
                    presentReview(TemplateEngine.instantiate(template, confidence: score))
                }
            case .aiGate:
                AIGateSheet(remaining: environment.entitlements.remainingAIPlans(in: modelContext)) {
                    beginTemplateAutoMatch()
                }
            }
        }
        .sheet(item: $editingNode) { node in
            PlanNodeEditorSheet(node: node, project: project) { save() }
        }
        .sheet(isPresented: $showEditPlan) {
            PlanEditorView(project: project)
        }
        .onDisappear {
            generationTask?.cancel()
            save()
        }
    }

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            TextField("Project title", text: $project.title, axis: .vertical)
                .font(Theme.Font.screenTitle)
                .foregroundStyle(Theme.primaryText)
                .textInputAutocapitalization(.sentences)
                .onSubmit { save() }

            HStack(alignment: .center, spacing: Theme.Spacing.m) {
                statusMenu
                Spacer(minLength: Theme.Spacing.s)
                ProgressRing(progress: StatsEngine.progress(for: project), size: 56, lineWidth: 6)
            }

            datesRow
        }
    }

    private var statusMenu: some View {
        Menu {
            Picker("Status", selection: statusBinding) {
                Label("Active", systemImage: "circle").tag(ProjectStatus.active)
                Label("Done", systemImage: "checkmark.circle").tag(ProjectStatus.done)
                Label("Archived", systemImage: "archivebox").tag(ProjectStatus.archived)
            }
        } label: {
            HStack(spacing: Theme.Spacing.xs) {
                Image(systemName: statusIcon)
                Text(statusLabel)
                Image(systemName: "chevron.up.chevron.down").font(Theme.Font.caption)
            }
            .font(Theme.Font.subheadline.weight(.medium))
            .foregroundStyle(project.status == .done ? Theme.success : Theme.accent)
            .padding(.horizontal, Theme.Spacing.m)
            .padding(.vertical, Theme.Spacing.s)
            .background(Theme.fill, in: Capsule())
        }
    }

    @ViewBuilder private var datesRow: some View {
        HStack(spacing: Theme.Spacing.m) {
            Label(project.createdAt.formatted(date: .abbreviated, time: .omitted), systemImage: "calendar")
            if let completedAt = project.completedAt {
                Label(completedAt.formatted(date: .abbreviated, time: .omitted), systemImage: "checkmark.seal")
                    .foregroundStyle(Theme.success)
            }
        }
        .font(Theme.Font.footnote)
        .foregroundStyle(Theme.secondaryText)
    }

    private var statusIcon: String {
        switch project.status {
        case .active: "circle"
        case .done: "checkmark.circle.fill"
        case .archived: "archivebox"
        }
    }

    private var statusLabel: String {
        switch project.status {
        case .active: "Active"
        case .done: "Done"
        case .archived: "Archived"
        }
    }

    // MARK: - Plan section

    @ViewBuilder private var planSection: some View {
        SectionCard(title: "Plan", systemImage: "checklist") {
            if project.topLevelNodes.isEmpty {
                GeneratePlanCard(
                    isGenerating: isGenerating,
                    onGenerate: beginPlanGeneration,
                    onChooseTemplate: { planSheet = .templatePicker }
                )
            } else {
                PlanTreeView(
                    nodes: project.topLevelNodes,
                    highlightedNodeID: NextActionEngine.nextAction(for: project)?.id,
                    onToggle: toggle,
                    onTapNode: { editingNode = $0 }
                )
            }
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Menu {
                if !project.topLevelNodes.isEmpty {
                    Button {
                        showEditPlan = true
                    } label: {
                        Label("Edit plan", systemImage: "slider.horizontal.3")
                    }
                    Button(role: .destructive) {
                        showReplanConfirm = true
                    } label: {
                        Label("Re-plan\u{2026}", systemImage: "arrow.triangle.2.circlepath")
                    }
                }
            } label: {
                Label("More", systemImage: "ellipsis.circle")
            }
            .disabled(project.topLevelNodes.isEmpty)
        }
    }

    // MARK: - Check-off + completion

    /// `Haptics.tick()` is fired by the design-system `CheckToggle` inside
    /// `PlanTreeView`, so it is intentionally not repeated here.
    private func toggle(_ node: PlanNode) {
        let nowComplete = !node.isComplete
        node.isComplete = nowComplete
        node.completedAt = nowComplete ? .now : nil
        PlanCascade.reconcileAncestors(of: node)
        if nowComplete { environment.analytics.track(.stepCompleted()) }
        save()

        if nowComplete, project.status == .active, PlanCascade.allLeavesComplete(project) {
            showProjectDoneDialog = true
        }
    }

    private func completeProject() {
        project.status = .done
        project.completedAt = .now
        save()
        celebrationTrigger += 1
        Haptics.success()
        environment.analytics.track(.projectCompleted())
        requestReview()
    }

    // MARK: - Plan generation flow

    private func beginPlanGeneration() {
        generationError = nil
        guard let generator = environment.preferredPlanGenerator else {
            beginTemplateAutoMatch()
            return
        }
        if generator.origin != .template,
           !environment.entitlements.canGenerateAIPlan(in: modelContext) {
            planSheet = .aiGate
            return
        }
        runGeneration(with: generator)
    }

    private func runGeneration(with generator: any PlanGenerating) {
        generationTask?.cancel()
        planSheet = nil
        isGenerating = true
        let context = ideaContext()
        generationTask = Task {
            do {
                let complexity = try await generator.estimateComplexity(for: context)
                let draft = try await generator.generatePlan(for: context, complexity: complexity)
                if Task.isCancelled { isGenerating = false; return }
                isGenerating = false
                presentReview(draft)
            } catch is CancellationError {
                isGenerating = false
            } catch PlanGenerationError.cancelled {
                // User-initiated cancel; never surface it as an error.
                isGenerating = false
            } catch {
                isGenerating = false
                if !Task.isCancelled {
                    generationError = friendlyMessage(error)
                }
            }
        }
    }

    /// The template path never consumes the AI cap. Used by the secondary
    /// button, the AI gate, and the generation-error fallback.
    private func beginTemplateAutoMatch() {
        let matches = TemplateEngine.match(context: ideaContext())
        if let top = matches.first, top.score >= TemplatePlanGenerator.matchThreshold {
            presentReview(TemplateEngine.instantiate(top.template, confidence: top.score))
        } else {
            planSheet = .templatePicker
        }
    }

    private func presentReview(_ draft: PlanDraft) {
        planSheet = .review(IdentifiableDraft(draft: DraftValidator.validate(draft)))
    }

    private func acceptDraft(_ edited: PlanDraft) {
        let draft = DraftValidator.validate(edited)
        try? ProjectFactory.apply(draft, to: project, in: modelContext)
        if draft.origin != .template {
            environment.entitlements.recordAIPlanGeneration(in: modelContext)
        }
        environment.analytics.track(
            .planGenerated(origin: draft.origin, complexity: draft.complexity, accepted: true)
        )
        Haptics.success()
        planSheet = nil
    }

    private func cancelDraft(_ draft: PlanDraft) {
        environment.analytics.track(
            .planGenerated(origin: draft.origin, complexity: draft.complexity, accepted: false)
        )
        planSheet = nil
    }

    private func cancelGeneration() {
        generationTask?.cancel()
        isGenerating = false
    }

    private func ideaContext() -> IdeaContext {
        let text = [project.title, project.notesPlainText]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
        let profile = (try? modelContext.fetch(FetchDescriptor<UserProfile>()))?.first
        let tone = profile.map {
            ToneProfile(tone: $0.tone, structureAppetite: $0.structureAppetite, projectKinds: $0.projectKinds)
        } ?? ToneProfile()
        return IdeaContext(text: text, domainTag: project.domainTag, profile: tone)
    }

    private func friendlyMessage(_ error: Error) -> String {
        guard let error = error as? PlanGenerationError else {
            return "Something went wrong while sketching your plan."
        }
        switch error {
        case .modelUnavailable:
            return "On-device planning isn't available right now. You can start from a template instead."
        case .generationFailed(let message):
            return message.isEmpty ? "Something went wrong while sketching your plan." : message
        case .cancelled:
            return "Generation was cancelled."
        }
    }

    // MARK: - Binding + persistence

    private var statusBinding: Binding<ProjectStatus> {
        Binding(
            get: { project.status },
            set: { newValue in
                let wasDone = project.status == .done
                project.status = newValue
                switch newValue {
                case .done: project.completedAt = project.completedAt ?? .now
                case .active: project.completedAt = nil
                case .archived: break   // preserve the completion date
                }
                if newValue == .done, !wasDone {
                    // The status menu is a completion path too (design §12);
                    // completeProject() bypasses this binding, so no double-fire.
                    environment.analytics.track(.projectCompleted())
                }
                save()
            }
        )
    }

    private func save() {
        try? modelContext.save()
    }
}

/// The plan flow's three modal states, driven through one `.sheet(item:)` so
/// they can hand off to each other (gate → template picker → review) without
/// two sheets fighting for the same presentation.
enum PlanSheet: Identifiable {
    case review(IdentifiableDraft)
    case templatePicker
    case aiGate

    var id: String {
        switch self {
        case .review(let draft): "review-\(draft.id)"
        case .templatePicker: "template-picker"
        case .aiGate: "ai-gate"
        }
    }
}

/// A `PlanDraft` is a value type without identity; box it for `.sheet(item:)`.
struct IdentifiableDraft: Identifiable {
    let id = UUID()
    var draft: PlanDraft
}

/// A titled, bordered container used for every project-detail section so the
/// surface stays dense but calm (charter §9).
struct SectionCard<Content: View>: View {
    let title: String
    let systemImage: String
    var accessory: AnyView?
    @ViewBuilder let content: Content

    init(
        title: String,
        systemImage: String,
        accessory: AnyView? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.systemImage = systemImage
        self.accessory = accessory
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            HStack(spacing: Theme.Spacing.s) {
                Label(title, systemImage: systemImage)
                    .font(Theme.Font.headline)
                    .foregroundStyle(Theme.primaryText)
                Spacer(minLength: Theme.Spacing.s)
                if let accessory { accessory }
            }
            content
        }
        .padding(Theme.Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
    }
}

#if DEBUG
#Preview("Detail — milestone plan") {
    let (container, project, _) = PreviewSampleData.kitchenProject()
    return NavigationStack {
        ProjectDetailView(project: project)
    }
    .modelContainer(container)
    .environment(AppEnvironment.preview())
}

#Preview("Detail — empty plan") {
    let container = try! Persistence.modelContainer(inMemory: true)
    let project = Project(title: "Build raised garden beds", domainTag: "diy")
    container.mainContext.insert(project)
    return NavigationStack {
        ProjectDetailView(project: project)
    }
    .modelContainer(container)
    .environment(AppEnvironment.preview())
}
#endif
