import SwiftData
import SwiftUI
import IdeaSpaceCore

/// The Idea Space — the app's namesake surface (charter §4, v2 plan §W4). Owns
/// its navigation stack; a segmented filter switches between three boards —
/// Idea Space (inbox), Priority, and Someday. Each segment is its own corkboard
/// with the same drag/position mechanics, and a persisted list-mode toggle is
/// the linear fallback for VoiceOver and large Dynamic Type. The page shows no
/// large title (the tab names the surface). Ideas planned into projects are
/// excluded everywhere — they live on as projects.
public struct IdeaSpaceRootView: View {
    public init() {}

    @Environment(AppEnvironment.self) private var env
    @Environment(\.modelContext) private var modelContext

    @Query(
        filter: #Predicate<Idea> { $0.statusRaw != "promoted" },
        sort: \Idea.createdAt,
        order: .reverse
    )
    private var ideas: [Idea]

    @AppStorage("ideaspace.viewMode") private var viewModeRaw = ViewMode.board.rawValue

    @State private var segment: Segment = .ideas
    @State private var path = NavigationPath()
    @State private var showCapture = false
    @State private var showPaywall = false
    @State private var pendingDelete: Idea?

    private var viewMode: ViewMode {
        ViewMode(rawValue: viewModeRaw) ?? .board
    }

    private var visibleIdeas: [Idea] {
        let raw = segment.status.rawValue
        return ideas.filter { $0.statusRaw == raw }
    }

    public var body: some View {
        NavigationStack(path: $path) {
            VStack(spacing: 0) {
                Picker("Filter", selection: $segment) {
                    ForEach(Segment.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, Theme.Spacing.m)
                .padding(.top, Theme.Spacing.s)
                .padding(.bottom, Theme.Spacing.s)

                content
            }
            .background(Theme.background)
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        viewModeRaw = (viewMode == .board ? ViewMode.list : .board).rawValue
                    } label: {
                        Image(systemName: viewMode == .board ? "list.bullet" : "square.grid.2x2")
                    }
                    .accessibilityLabel(viewMode == .board ? "Switch to list view" : "Switch to board view")
                }
                ToolbarItem(placement: .primaryAction) {
                    Button { showCapture = true } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("Capture an idea")
                }
            }
            .navigationDestination(for: Idea.self) { idea in
                IdeaDetailView(idea: idea, path: $path)
            }
            .navigationDestination(for: Project.self) { project in
                ProjectDetailView(project: project)
            }
            .sheet(isPresented: $showCapture) { CaptureSheetView() }
            .sheet(isPresented: $showPaywall) { PaywallView() }
            .confirmationDialog(
                "Delete this idea?",
                isPresented: Binding(
                    get: { pendingDelete != nil },
                    set: { if !$0 { pendingDelete = nil } }
                ),
                presenting: pendingDelete
            ) { idea in
                Button("Delete forever", role: .destructive) {
                    InboxTriage.deleteForever(idea, context: modelContext)
                }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("This idea and its attachments are removed for good.")
            }
            .onAppear {
                // Fold any legacy .archived ideas into Someday (the Archived
                // board is retired) before the boards render.
                IdeaReconciliation.reconcile(context: modelContext)
                try? AudioCleanup.sweep(context: modelContext)
            }
        }
    }

    // MARK: - Content

    /// Every segment is a board by default; list mode is the linear path for
    /// VoiceOver and large Dynamic Type. Each board handles its own empty state.
    @ViewBuilder
    private var content: some View {
        if viewMode == .board {
            IdeaBoardView(
                ideas: visibleIdeas,
                status: segment.status,
                onOpen: { path.append($0) },
                onPlanProject: { planProject($0) },
                onMove: { idea, dest in
                    InboxTriage.move(idea, to: dest, destination: dest.rawValue, env: env, context: modelContext)
                },
                onDelete: { pendingDelete = $0 },
                onCapture: { showCapture = true }
            )
        } else if visibleIdeas.isEmpty {
            emptyState.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ideaList
        }
    }

    private var ideaList: some View {
        List {
            if env.entitlements.adsEnabled {
                AdSlotView(surface: .inbox)
                    .listRowInsets(EdgeInsets(
                        top: Theme.Spacing.s, leading: Theme.Spacing.m,
                        bottom: Theme.Spacing.s, trailing: Theme.Spacing.m
                    ))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
            ForEach(visibleIdeas) { idea in
                row(idea)
            }
        }
        .listStyle(.plain)
        .animation(.default, value: segment)
    }

    private func row(_ idea: Idea) -> some View {
        let actions = triageActions(for: idea)
        return NavigationLink(value: idea) {
            IdeaRow(idea: idea)
        }
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            ForEach(actions.filter { $0.edge == .leading }) { swipeButton($0) }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            ForEach(actions.filter { $0.edge == .trailing }) { swipeButton($0) }
        }
        .contextMenu {
            ForEach(actions) { action in
                Button(role: action.role, action: action.perform) {
                    Label(action.title, systemImage: action.icon)
                }
            }
        }
    }

    private func swipeButton(_ action: TriageAction) -> some View {
        Button(role: action.role, action: action.perform) {
            Label(action.title, systemImage: action.icon)
        }
        .tint(action.tint)
    }

    @ViewBuilder
    private var emptyState: some View {
        switch segment {
        case .ideas:
            EmptyState(
                icon: "lightbulb",
                title: "Room to think",
                message: "Ideas land here — tap + to capture your first.",
                actionTitle: "Capture an idea",
                action: { showCapture = true }
            )
        case .priority:
            EmptyState(
                icon: "flag",
                title: "Nothing prioritized",
                message: "Move ideas here when you're ready to focus on them."
            )
        case .someday:
            EmptyState(
                icon: "moon.zzz",
                title: "Nothing parked",
                message: "Ideas you want to revisit later wait here."
            )
        }
    }

    // MARK: - Triage plumbing

    /// Full verb parity with the board: Plan a Project, a "Move to …" for each
    /// of the two other boards, and Delete.
    private func triageActions(for idea: Idea) -> [TriageAction] {
        let plan = TriageAction(title: "Plan a Project", icon: "arrow.up.forward.circle.fill", tint: Theme.success, edge: .leading) {
            planProject(idea)
        }
        var actions: [TriageAction] = [plan]
        for dest in InboxTriage.otherBoards(for: idea.status) {
            let title = "Move to " + InboxTriage.boardTitle(for: dest)
            actions.append(TriageAction(title: title, icon: InboxTriage.moveIcon(for: dest), tint: Theme.accent, edge: .trailing) {
                InboxTriage.move(idea, to: dest, destination: dest.rawValue, env: env, context: modelContext)
            })
        }
        actions.append(TriageAction(title: "Delete", icon: "trash", role: .destructive, tint: .red, edge: nil) {
            pendingDelete = idea
        })
        return actions
    }

    private func planProject(_ idea: Idea) {
        switch InboxTriage.promote(idea, env: env, context: modelContext) {
        case .promoted(let project): path.append(project)
        case .capped: showPaywall = true
        case .failed: break
        }
    }
}

private enum ViewMode: String {
    case board, list
}

private enum Segment: String, CaseIterable, Identifiable {
    case ideas, priority, someday
    var id: String { rawValue }
    var title: String {
        switch self {
        case .ideas: "Idea Space"
        case .priority: "Priority"
        case .someday: "Someday"
        }
    }
    var status: IdeaStatus {
        switch self {
        case .ideas: .inbox
        case .priority: .priority
        case .someday: .someday
        }
    }
}

private struct TriageAction: Identifiable {
    let id = UUID()
    let title: String
    let icon: String
    var role: ButtonRole?
    let tint: Color
    var edge: HorizontalEdge?
    let perform: () -> Void

    init(
        title: String,
        icon: String,
        role: ButtonRole? = nil,
        tint: Color,
        edge: HorizontalEdge?,
        perform: @escaping () -> Void
    ) {
        self.title = title
        self.icon = icon
        self.role = role
        self.tint = tint
        self.edge = edge
        self.perform = perform
    }
}

private struct IdeaRow: View {
    let idea: Idea

    var body: some View {
        HStack(spacing: Theme.Spacing.m) {
            Image(systemName: InboxTriage.icon(for: idea.source))
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Theme.accent)
                .frame(width: 26)

            VStack(alignment: .leading, spacing: 3) {
                if InboxTriage.isTranscribing(idea) {
                    Text("Transcribing…")
                        .font(Theme.Font.headline)
                        .foregroundStyle(Theme.secondaryText)
                        .transcribingShimmer()
                } else {
                    Text(primaryText)
                        .font(Theme.Font.headline)
                        .foregroundStyle(Theme.primaryText)
                        .lineLimit(2)
                }
                Text(idea.createdAt, format: .relative(presentation: .named))
                    .font(Theme.Font.caption)
                    .foregroundStyle(Theme.tertiaryText)
            }

            Spacer(minLength: Theme.Spacing.s)

            if let image = InboxTriage.photo(for: idea) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 44, height: 44)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous))
            }
        }
        .padding(.vertical, Theme.Spacing.xs)
    }

    private var primaryText: String {
        if let title = idea.title, !title.isEmpty { return title }
        let body = idea.bodyPlainText.trimmingCharacters(in: .whitespacesAndNewlines)
        return body.isEmpty ? "Untitled idea" : body
    }
}

#if DEBUG
#Preview("Idea Space") {
    let env = AppEnvironment.preview()
    let context = env.modelContainer.mainContext
    let voice = Idea(source: .voice, bodyPlainText: "Voice memo (transcribing…)")
    context.insert(voice)
    let audio = Attachment(type: .audio)
    audio.idea = voice
    context.insert(audio)
    context.insert(Idea(source: .text, title: "Build raised garden beds", bodyPlainText: "Two 4x8 cedar beds along the south fence"))
    context.insert(Idea(source: .share, bodyPlainText: "https://example.com/fence-repair-guide"))

    return IdeaSpaceRootView()
        .environment(env)
        .modelContainer(env.modelContainer)
}
#endif
