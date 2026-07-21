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

    // Manual plan composer
    @State private var isQuickAdding = false

    // Buddy sharing (renders only when the relay flag is on)
    @State private var showBuddyShare = false

    // Plan generation flow
    @State private var planSheet: PlanSheet?
    @State private var isAssessing = false
    @State private var isGenerating = false
    @State private var generationError: String?
    @State private var generationTask: Task<Void, Never>?
    @State private var lastClarifications: [Clarification] = []
    @State private var showReplanConfirm = false
    /// Latest stage the v3 generator reported (contract v3); nil until the first
    /// stage lands, so the overlay opens on its indeterminate default and no
    /// stale stage survives into the next run.
    @State private var generationProgress: PlanGenerationProgress?
    /// The AI (non-template) generators for the CURRENT flow, resolved once via
    /// `ModelRouter` when drafting begins so assessment and generation — and the
    /// mid-generation fallback — all walk the same ordered chain.
    @State private var activeAIChain: [any PlanGenerating] = []
    /// Secondary line under the generating overlay's stage: the active generator's
    /// planning label, or a brief "switching to …" note during a fallback.
    @State private var planModelLabel: String?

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
        .overlay { if isGenerating { GeneratingOverlay(progress: generationProgress, modelLabel: planModelLabel, onCancel: cancelGeneration) } }
        .overlay { if isAssessing { AssessingIndicator() } }
        .overlay { CelebrationView(trigger: celebrationTrigger).allowsHitTesting(false) }
        .confirmationDialog("Mark project done?", isPresented: $showProjectDoneDialog, titleVisibility: .visible) {
            Button("Mark done") { completeProject() }
            Button("Not yet", role: .cancel) {}
        } message: {
            Text("Every step is checked off. Nice work.")
        }
        .confirmationDialog("Replace the current plan?", isPresented: $showReplanConfirm, titleVisibility: .visible) {
            Button("Replace plan", role: .destructive) {
                if canDraftWithAI { beginAIDraft() } else { beginTemplateAutoMatch() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This clears the current steps and sketches a new plan. Materials you've added stay.")
        }
        .alert(
            "Couldn't sketch a plan",
            isPresented: Binding(get: { generationError != nil }, set: { if !$0 { generationError = nil } })
        ) {
            Button("Try again") { retryGeneration() }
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
                AIGateSheet {
                    beginTemplateAutoMatch()
                }
            case .clarify(let session):
                ClarifyingQuestionsSheet(
                    questions: session.questions,
                    onContinue: { clarifications in
                        environment.analytics.track(.planClarified(answeredCount: clarifications.count))
                        generateAIPlan(clarifications: clarifications)
                    },
                    onSkip: {
                        environment.analytics.track(.planClarified(answeredCount: 0))
                        generateAIPlan(clarifications: [])
                    },
                    onCancel: { planSheet = nil }
                )
            }
        }
        .sheet(item: $editingNode) { node in
            PlanNodeEditorSheet(node: node, project: project) { save() }
        }
        .sheet(isPresented: $showEditPlan, onDismiss: syncBuddySnapshots) {
            PlanEditorView(project: project)
        }
        .sheet(isPresented: $showBuddyShare) {
            ShareProjectSheet(project: project)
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

    /// Human-first (v2 plan §W2): the manual composer is the primary empty-plan
    /// surface, and it lingers inline after the first add so return-key entry
    /// can keep flowing; once the session ends, the tree alone takes over.
    @ViewBuilder private var planSection: some View {
        SectionCard(title: "Plan", systemImage: "checklist") {
            let planIsEmpty = project.topLevelNodes.isEmpty
            if !planIsEmpty {
                PlanTreeView(
                    nodes: project.topLevelNodes,
                    highlightedNodeID: NextActionEngine.nextAction(for: project)?.id,
                    onToggle: toggle,
                    onTapNode: { editingNode = $0 }
                )
            }
            if planIsEmpty || isQuickAdding {
                ManualPlanComposer(
                    hasPlan: !planIsEmpty,
                    showsAIDraft: canDraftWithAI,
                    onAddStep: addManualStep,
                    onAddMilestone: addManualMilestone,
                    onUseTemplate: { planSheet = .templatePicker },
                    onDraftWithAI: beginAIDraft,
                    onSessionEnd: { isQuickAdding = false }
                )
            }
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Menu {
                if BuddyConfig.isEnabled, project.status == .active {
                    Button {
                        showBuddyShare = true
                    } label: {
                        Label("Share with a buddy", systemImage: "person.badge.plus")
                    }
                }
                if !project.topLevelNodes.isEmpty {
                    Button {
                        showEditPlan = true
                    } label: {
                        Label("Edit plan", systemImage: "slider.horizontal.3")
                    }
                    Button(role: .destructive) {
                        showReplanConfirm = true
                    } label: {
                        // Honest labeling: when AI assist is off or unavailable,
                        // re-planning routes to templates, so say so.
                        Label(
                            canDraftWithAI ? "Re-plan\u{2026}" : "Re-plan from template",
                            systemImage: "arrow.triangle.2.circlepath"
                        )
                    }
                }
            } label: {
                Label("More", systemImage: "ellipsis.circle")
            }
            .disabled(project.topLevelNodes.isEmpty && !BuddyConfig.isEnabled)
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

    // MARK: - Manual plan composer

    /// Quick-added steps join the last milestone when one exists — a top-level
    /// task appended after a milestone would sort ABOVE it in tree order, which
    /// reads as the new step jumping away from where the user is working.
    private func addManualStep(_ title: String) {
        let wasEmpty = project.topLevelNodes.isEmpty
        let node = PlanNode(title: title, kind: .task, orderIndex: 0)
        if let milestone = project.topLevelNodes.last(where: { $0.kind == .milestone }) {
            node.orderIndex = nextOrderIndex(milestone.orderedChildren)
            node.parent = milestone
        } else {
            node.orderIndex = nextOrderIndex(project.topLevelNodes)
        }
        node.project = project
        modelContext.insert(node)
        // A milestone whose children were all complete is itself marked
        // complete; adding a fresh (incomplete) step under it must un-complete
        // the milestone, or its checkmark contradicts the new step.
        PlanCascade.reconcileAncestors(of: node)
        save()
        recordManualComposerAdd(planWasEmpty: wasEmpty)
    }

    private func addManualMilestone(_ title: String) {
        let wasEmpty = project.topLevelNodes.isEmpty
        let node = PlanNode(title: title, kind: .milestone, orderIndex: nextOrderIndex(project.topLevelNodes))
        node.project = project
        modelContext.insert(node)
        save()
        recordManualComposerAdd(planWasEmpty: wasEmpty)
    }

    /// Fires `planGenerated(origin: .manual)` exactly once per empty→has-steps
    /// transition; later adds in the same session find a non-empty plan.
    private func recordManualComposerAdd(planWasEmpty: Bool) {
        isQuickAdding = true
        guard planWasEmpty else { return }
        environment.analytics.track(
            .planGenerated(origin: .manual, complexity: .simple, accepted: true)
        )
    }

    // MARK: - Plan generation flow (two-phase, v2 plan §W2)

    /// The per-request generator chain: `ModelRouter` orders the candidate list by
    /// the user's model preference (and drops unavailable/disconnected backends),
    /// then we keep only the non-template AI generators. Templates stay a separate,
    /// honestly-labeled path, so they're filtered out here.
    private var aiChain: [any PlanGenerating] {
        ModelRouter.chain(from: environment.planGenerators, preference: ModelBackendPreference.current)
            .filter { $0.isAvailable && $0.origin != .template }
    }

    /// The first AI generator that would run — the only kind "Draft with AI" may
    /// use, and what "Draft with AI" visibility keys off (as before the router).
    private var aiGenerator: (any PlanGenerating)? {
        aiChain.first
    }

    private var canDraftWithAI: Bool {
        AIAssistPreference.isEnabled && aiGenerator != nil
    }

    /// Cap gate first, then assessment. Assessment never consumes the cap —
    /// only accepting a generated draft does (`acceptDraft`).
    private func beginAIDraft() {
        // The assessing indicator does not block hits, so the "Draft with AI"
        // button stays tappable while phase 1 runs; a second tap would cancel
        // the in-flight assessment task (clearing the spinner early) and waste
        // a redundant assessment. Ignore re-entry while a phase is active.
        guard !isAssessing, !isGenerating else { return }
        generationError = nil
        // Resolve the chain ONCE for this whole flow so assessment, generation,
        // and any mid-generation fallback all walk the same ordered list.
        let chain = aiChain
        guard let first = chain.first else {
            beginTemplateAutoMatch()
            return
        }
        guard environment.entitlements.canGenerateAIPlan(in: modelContext) else {
            planSheet = .aiGate
            return
        }
        activeAIChain = chain
        assess(with: first)
    }

    private func assess(with generator: any PlanGenerating) {
        generationTask?.cancel()
        planSheet = nil
        isAssessing = true
        let context = ideaContext()
        generationTask = Task {
            // The FM assessor degrades to "sufficient" instead of throwing;
            // treat any error the same so assessment can never block drafting.
            let assessment = (try? await generator.assessContext(for: context))
                ?? PlanAssessment(isSufficient: true, questions: [])
            isAssessing = false
            if Task.isCancelled { return }
            environment.analytics.track(
                .planAssessed(sufficient: assessment.isSufficient, questionCount: assessment.questions.count)
            )
            if assessment.isSufficient || assessment.questions.isEmpty {
                generateAIPlan(clarifications: [])
            } else {
                planSheet = .clarify(ClarifySession(questions: assessment.questions))
            }
        }
    }

    private func generateAIPlan(clarifications: [Clarification]) {
        lastClarifications = clarifications
        guard !activeAIChain.isEmpty else {
            beginTemplateAutoMatch()
            return
        }
        runGeneration(clarifications: clarifications)
    }

    /// "Try again" re-checks the cap (matching the pre-v2 path) but does not
    /// re-run assessment: the answers the user already gave are kept. It re-resolves
    /// the chain in case the model preference changed since the flow began.
    private func retryGeneration() {
        generationError = nil
        let chain = aiChain
        guard !chain.isEmpty else {
            beginTemplateAutoMatch()
            return
        }
        guard environment.entitlements.canGenerateAIPlan(in: modelContext) else {
            planSheet = .aiGate
            return
        }
        activeAIChain = chain
        runGeneration(clarifications: lastClarifications)
    }

    /// Walks `activeAIChain` in order. Each generator gets ONE attempt; on a
    /// thrown error (other than cancellation) it falls back to the next AI
    /// generator, briefly showing a calm "switching to …" note and updating the
    /// model label. Only when every AI generator has failed does the existing
    /// failure alert (which offers templates) appear. The money-path is untouched:
    /// WHO generates changed, WHEN the cap is consumed did not — acceptance still
    /// routes through `acceptDraft`/`EntitlementService.planConsumesAICap`.
    private func runGeneration(clarifications: [Clarification] = []) {
        generationTask?.cancel()
        planSheet = nil
        isGenerating = true
        // Clear any stage left from a prior run so the overlay opens on its
        // indeterminate default until the first v3 stage lands.
        generationProgress = nil
        let chain = activeAIChain
        let context = ideaContext(clarifications: clarifications)
        generationTask = Task {
            var lastError: Error?
            for (index, generator) in chain.enumerated() {
                if Task.isCancelled { break }
                // Steady label for the generator that's about to run (this also
                // replaces any "switching to …" note from the previous iteration).
                planModelLabel = planningLabel(for: generator)
                do {
                    let complexity = try await generator.estimateComplexity(for: context)
                    // Contract v3: the generator reports each stage as it STARTS.
                    // The handler is @Sendable and may fire off the main actor, so
                    // it hops back before touching view state.
                    let draft = try await generator.generatePlan(for: context, complexity: complexity) { progress in
                        Task { @MainActor in generationProgress = progress }
                    }
                    if Task.isCancelled { break }
                    isGenerating = false
                    generationProgress = nil
                    planModelLabel = nil
                    presentReview(draft)
                    return
                } catch is CancellationError {
                    isGenerating = false; generationProgress = nil; planModelLabel = nil
                    return
                } catch PlanGenerationError.cancelled {
                    // User-initiated cancel; never surface it as an error.
                    isGenerating = false; generationProgress = nil; planModelLabel = nil
                    return
                } catch {
                    lastError = error
                    if Task.isCancelled { break }
                    // Fall back to the next AI generator, if any.
                    if index < chain.count - 1 {
                        planModelLabel = fallbackNotice(from: generator, to: chain[index + 1])
                        try? await Task.sleep(for: .seconds(1.2))
                        if Task.isCancelled { break }
                    }
                }
            }
            // Cancelled, or every AI generator failed.
            isGenerating = false
            generationProgress = nil
            planModelLabel = nil
            if !Task.isCancelled, let lastError {
                generationError = friendlyMessage(lastError)
            }
        }
    }

    /// The steady overlay caption for a generator: its backend planning label, or
    /// the template fallback wording when a generator carries no backend id.
    private func planningLabel(for generator: any PlanGenerating) -> String {
        generator.backendID?.planningLabel ?? "Using a starter template"
    }

    /// Calm, no-alarm note shown briefly while a fallback swaps generators.
    private func fallbackNotice(from: any PlanGenerating, to: any PlanGenerating) -> String {
        let fromName = from.backendID?.displayName ?? "This model"
        let toName = to.backendID?.displayName ?? "another model"
        return "\(fromName) unavailable \u{2014} switching to \(toName)"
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
        if EntitlementService.planConsumesAICap(origin: draft.origin) {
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
        generationProgress = nil
        planModelLabel = nil
    }

    private func ideaContext(clarifications: [Clarification] = []) -> IdeaContext {
        let text = [project.title, project.notesPlainText]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
        let profile = (try? modelContext.fetch(FetchDescriptor<UserProfile>()))?.first
        let tone = profile.map {
            ToneProfile(tone: $0.tone, structureAppetite: $0.structureAppetite, projectKinds: $0.projectKinds)
        } ?? ToneProfile()
        return IdeaContext(
            text: text,
            domainTag: project.domainTag,
            profile: tone,
            clarifications: clarifications
        )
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
        syncBuddySnapshots()
    }

    /// Owner-side snapshot push on plan changes (v2 plan §W5) — without this,
    /// a completed milestone would only reach the buddy on the next app
    /// foreground. Cheap when nothing changed (content-hash guard) and a no-op
    /// when the flag is off or the user is signed out.
    private func syncBuddySnapshots() {
        guard BuddyConfig.isEnabled, BuddySession.shared.isSignedIn else { return }
        let context = modelContext
        Task { await BuddySession.shared.syncSnapshots(context: context) }
    }
}

/// The plan flow's modal states, driven through one `.sheet(item:)` so they can
/// hand off to each other (gate → template picker → review, clarify → review)
/// without two sheets fighting for the same presentation.
enum PlanSheet: Identifiable {
    case review(IdentifiableDraft)
    case templatePicker
    case aiGate
    case clarify(ClarifySession)

    var id: String {
        switch self {
        case .review(let draft): "review-\(draft.id)"
        case .templatePicker: "template-picker"
        case .aiGate: "ai-gate"
        case .clarify(let session): "clarify-\(session.id)"
        }
    }
}

/// The clarify sheet's payload: phase-1 questions boxed with identity for
/// `.sheet(item:)`.
struct ClarifySession: Identifiable {
    let id = UUID()
    var questions: [ClarifyingQuestion]
}

/// Deleting low-index nodes then appending count-based indices would collide
/// with survivors and make DFS order nondeterministic (same rule as PlanEditor).
private func nextOrderIndex(_ nodes: [PlanNode]) -> Int {
    (nodes.map(\.orderIndex).max() ?? -1) + 1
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
