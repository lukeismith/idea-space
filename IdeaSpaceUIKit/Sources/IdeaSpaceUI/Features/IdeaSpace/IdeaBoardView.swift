import SwiftData
import SwiftUI
import IdeaSpaceCore

/// One Idea Space board: a two-axis corkboard canvas of draggable idea cards
/// (v2 plan §W4). Each of the three segments (Idea Space, Priority, Someday)
/// renders its own board with identical mechanics. Positions live in
/// `Idea.boardX`/`boardY` and are written on drag END; an idea with no position
/// (a fresh capture, or one just moved from another board) is scattered
/// deterministically and persisted at first render, so it lands directly on the
/// board — there is no shelf. Dragging a card onto the single bottom zone plans
/// a project; moving between boards happens through the card's context menu and
/// VoiceOver custom actions (the full "Move to …" verb set) and — as a drag
/// shortcut — by dropping a card onto another board's segment in the selector.
struct IdeaBoardView: View {
    let ideas: [Idea]
    /// The board this view represents — drives which "Move to …" verbs a card
    /// offers (the two boards other than this one).
    let status: IdeaStatus
    /// Per-board drop targets over the selector, in `.global` coordinates:
    /// dropping a dragged card onto another board's segment moves it there.
    /// Keyed by destination board. Measured and supplied by IdeaSpaceRootView.
    let segmentFrames: [IdeaStatus: CGRect]
    let onOpen: (Idea) -> Void
    let onPlanProject: (Idea) -> Void
    let onMove: (Idea, IdeaStatus) -> Void
    let onDelete: (Idea) -> Void
    let onCapture: () -> Void
    /// Reports card-drag state up so the root can render the selector's
    /// receptive glow and hovered-segment highlight: (true, hovered-board-or-nil)
    /// while dragging, (false, nil) the instant the drag resolves or is cut off.
    let onSelectorDrag: (Bool, IdeaStatus?) -> Void

    @Environment(\.modelContext) private var modelContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var drag: DragState?

    private struct DragState {
        let id: UUID
        var translation: CGSize = .zero
        var location: CGPoint = .zero
        var overPlanZone: Bool = false
        /// Selector segment currently hovered (a board other than this one), so
        /// we report only changes to the root, not every drag frame.
        var selectorHover: IdeaStatus?
    }

    private struct CardPlacement: Identifiable {
        let idea: Idea
        let id: UUID
        let position: CGPoint
        let z: Double
    }

    var body: some View {
        GeometryReader { geo in
            let scatter = pendingScatter()
            let cards = cardPlacements(scatter: scatter)
            let canvas = BoardLayout.canvasSize(positions: cards.map(\.position), viewport: geo.size)
            // Global viewport frame drives the plan-zone band test, since the
            // card drag now works in `.global` (so it can also hit-test the
            // top-of-screen selector — see `dragGesture`).
            let boardFrame = geo.frame(in: .global)

            ZStack {
                if ideas.isEmpty {
                    emptyBoard
                } else {
                    boardCanvas(cards: cards, canvas: canvas, boardFrame: boardFrame)
                }
                dropZone
            }
        }
        .background(BoardBackdrop().ignoresSafeArea())
        // Assign + persist a spot for any unplaced idea on first render and on
        // every change to the visible set (a new capture, or a move onto this
        // board). Deterministic, so the frame that renders matches what persists.
        .onChange(of: ideas.map(\.id), initial: true) { _, _ in placeUnplaced() }
        .onDisappear {
            // A drag interrupted by this board leaving never fires onEnded —
            // clear the root's selector cue so it can't stick on.
            if drag != nil {
                drag = nil
                onSelectorDrag(false, nil)
            }
        }
    }

    // MARK: - Canvas

    private func boardCanvas(
        cards: [CardPlacement],
        canvas: CGSize,
        boardFrame: CGRect
    ) -> some View {
        ScrollView([.horizontal, .vertical], showsIndicators: false) {
            ZStack(alignment: .topLeading) {
                BoardBackdrop()
                ForEach(cards) { placement in
                    card(placement, canvas: canvas, boardFrame: boardFrame)
                }
            }
            .frame(width: canvas.width, height: canvas.height)
        }
    }

    private func card(_ placement: CardPlacement, canvas: CGSize, boardFrame: CGRect) -> some View {
        let idea = placement.idea
        let isDragged = drag?.id == placement.id
        let displayed = isDragged
            ? CGPoint(
                x: placement.position.x + (drag?.translation.width ?? 0),
                y: placement.position.y + (drag?.translation.height ?? 0)
            )
            : placement.position
        let others = InboxTriage.otherBoards(for: status)

        return IdeaCard(
            content: cardContent(for: idea),
            age: idea.createdAt,
            rotation: reduceMotion || isDragged
                ? .zero
                : .degrees(BoardLayout.rotationDegrees(for: placement.id)),
            isLifted: isDragged
        )
        .onTapGesture { onOpen(idea) }
        .contextMenu {
            Button { onOpen(idea) } label: { Label("Open", systemImage: "arrow.up.right.square") }
            Button { onPlanProject(idea) } label: { Label("Plan a Project", systemImage: "arrow.up.forward.circle.fill") }
            ForEach(others, id: \.self) { dest in
                Button { onMove(idea, dest) } label: {
                    Label(moveTitle(dest), systemImage: InboxTriage.moveIcon(for: dest))
                }
            }
            Button(role: .destructive) { onDelete(idea) } label: { Label("Delete", systemImage: "trash") }
        }
        .highPriorityGesture(dragGesture(for: placement, canvas: canvas, boardFrame: boardFrame))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel(for: idea))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("ideaspace.card")
        .accessibilityAction { onOpen(idea) }
        .accessibilityAction(named: Text("Open")) { onOpen(idea) }
        .accessibilityAction(named: Text("Plan a Project")) { onPlanProject(idea) }
        .accessibilityAction(named: Text(moveTitle(others[0]))) { onMove(idea, others[0]) }
        .accessibilityAction(named: Text(moveTitle(others[1]))) { onMove(idea, others[1]) }
        .accessibilityAction(named: Text("Delete")) { onDelete(idea) }
        .position(displayed)
        .zIndex(isDragged ? 10_000 : placement.z)
        .animation(
            isDragged || reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.8),
            value: displayed
        )
    }

    private func moveTitle(_ dest: IdeaStatus) -> String {
        "Move to " + InboxTriage.boardTitle(for: dest)
    }

    // MARK: - Dragging

    private func dragGesture(
        for placement: CardPlacement,
        canvas: CGSize,
        boardFrame: CGRect
    ) -> some Gesture {
        // `.global` so a dragged card can hit-test both this board's plan zone
        // AND the selector segments at the top of the screen (they live outside
        // this view). `value.translation` is a delta, identical in any space, so
        // card positions are unchanged; only `value.location` moves to global —
        // the sole consumer, `isOverPlanZone`, now bands off the global frame.
        DragGesture(minimumDistance: 8, coordinateSpace: .global)
            .onChanged { value in
                if drag?.id != placement.id {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                        drag = DragState(id: placement.id)
                    }
                    Haptics.press()
                    onSelectorDrag(true, nil)   // selector becomes receptive
                }
                drag?.translation = value.translation
                drag?.location = value.location

                // Selector hover wins over the plan zone. Dropping onto this
                // board's own segment is a no-op, so treat it as no hover.
                let raw = segmentFrames.first { $0.value.contains(value.location) }?.key
                let hovered = raw == status ? nil : raw
                if hovered != drag?.selectorHover {
                    drag?.selectorHover = hovered
                    onSelectorDrag(true, hovered)
                    if hovered != nil { Haptics.tick() }
                }

                let over = hovered == nil && isOverPlanZone(value.location, in: boardFrame)
                if over != (drag?.overPlanZone ?? false) {
                    drag?.overPlanZone = over
                    if over { Haptics.tick() }
                }
            }
            .onEnded { value in
                let raw = segmentFrames.first { $0.value.contains(value.location) }?.key
                let targetBoard = raw == status ? nil : raw
                let over = targetBoard == nil && isOverPlanZone(value.location, in: boardFrame)
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                    drag = nil
                }
                onSelectorDrag(false, nil)
                if let targetBoard {
                    // Move boards. InboxTriage.move nils boardX/boardY so the
                    // card re-scatters on its destination — no position write.
                    onMove(placement.idea, targetBoard)
                } else if over {
                    onPlanProject(placement.idea)
                } else {
                    let target = BoardLayout.clampedPosition(
                        CGPoint(
                            x: placement.position.x + value.translation.width,
                            y: placement.position.y + value.translation.height
                        ),
                        in: canvas
                    )
                    placement.idea.boardX = target.x
                    placement.idea.boardY = target.y
                    try? modelContext.save()
                }
            }
    }

    // MARK: - Drop zone

    /// The single "Plan a Project" target, revealed while a card is dragged.
    @ViewBuilder
    private var dropZone: some View {
        if drag != nil {
            PlanProjectDropZone(isTargeted: drag?.overPlanZone == true)
                .transition(
                    reduceMotion
                        ? .opacity
                        : .move(edge: .bottom).combined(with: .opacity)
                )
        }
    }

    private static let zoneHeight: CGFloat = 76

    private func isOverPlanZone(_ location: CGPoint, in globalFrame: CGRect) -> Bool {
        // `location` arrives in `.global`; band off the viewport's global maxY so
        // the strip stays pixel-identical to the old local-height computation.
        let top = globalFrame.maxY - Self.zoneHeight - Theme.Spacing.s
        // Forgiving hit band: anything in the bottom strip counts as the zone.
        return location.y >= top - 12
    }

    // MARK: - Placement

    /// Scatter spots for every unplaced idea. Deterministic, so the rendered
    /// first frame and the positions we persist agree exactly.
    private func pendingScatter() -> [UUID: CGPoint] {
        let unplaced = ideas
            .filter { $0.boardX == nil || $0.boardY == nil }
            .sorted { $0.createdAt < $1.createdAt }
        guard !unplaced.isEmpty else { return [:] }
        let occupied = ideas.compactMap { idea -> CGPoint? in
            guard let x = idea.boardX, let y = idea.boardY else { return nil }
            return CGPoint(x: x, y: y)
        }
        return BoardLayout.scatterPlacements(ids: unplaced.map(\.id), occupied: occupied)
    }

    private func cardPlacements(scatter: [UUID: CGPoint]) -> [CardPlacement] {
        var result: [CardPlacement] = []
        result.reserveCapacity(ideas.count)
        // `ideas` arrive newest-first; z stacks newer cards above older ones.
        for (index, idea) in ideas.enumerated() {
            let position: CGPoint
            if let x = idea.boardX, let y = idea.boardY {
                position = CGPoint(x: x, y: y)
            } else if let pending = scatter[idea.id] {
                position = pending
            } else {
                position = CGPoint(x: BoardLayout.margin + BoardLayout.cardSize.width / 2, y: BoardLayout.minYCenter)
            }
            result.append(CardPlacement(
                idea: idea,
                id: idea.id,
                position: position,
                z: Double(ideas.count - index)
            ))
        }
        return result
    }

    private func placeUnplaced() {
        let scatter = pendingScatter()
        guard !scatter.isEmpty else { return }
        for idea in ideas {
            if let spot = scatter[idea.id] {
                idea.boardX = spot.x
                idea.boardY = spot.y
            }
        }
        try? modelContext.save()
    }

    // MARK: - Card content

    private func cardContent(for idea: Idea) -> IdeaCard.Content {
        switch idea.source {
        case .text:
            return .text(title: idea.title, snippet: idea.bodyPlainText)
        case .photo:
            let caption = idea.attachments?
                .first(where: { $0.type == .photo })?
                .caption
            return .photo(
                image: InboxTriage.photo(for: idea),
                caption: caption?.isEmpty == false ? caption : idea.title
            )
        case .voice:
            if InboxTriage.isTranscribing(idea) {
                return .voice(snippet: nil, isTranscribing: true)
            }
            let snippet = idea.transcript ?? idea.bodyPlainText
            return .voice(snippet: snippet, isTranscribing: false)
        case .share:
            let body = idea.bodyPlainText.trimmingCharacters(in: .whitespacesAndNewlines)
            let url = URL(string: body).flatMap { $0.host() != nil ? $0 : nil }
            let host = url?.host()
            let fallback = url == nil && !body.isEmpty ? body : nil
            let title = idea.title ?? fallback ?? host ?? "Shared link"
            return .link(title: title, host: host)
        }
    }

    private func accessibilityLabel(for idea: Idea) -> String {
        let age = idea.createdAt.formatted(.relative(presentation: .named))
        return "\(cardContent(for: idea).summary), \(age)"
    }

    // MARK: - Empty state

    private var emptyBoard: some View {
        VStack(spacing: Theme.Spacing.m) {
            ZStack {
                RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
                    .strokeBorder(Theme.separator, style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                    .frame(width: IdeaCard.boardSize.width, height: IdeaCard.boardSize.height)
                Image(systemName: emptyIcon)
                    .font(.system(size: 28, weight: .regular))
                    .foregroundStyle(Theme.accent.opacity(0.65))
            }
            .rotationEffect(reduceMotion ? .zero : .degrees(-2))
            .padding(.bottom, Theme.Spacing.xs)

            Text(emptyTitle)
                .font(Theme.Font.title)
                .foregroundStyle(Theme.primaryText)

            Text(emptyMessage)
                .font(Theme.Font.callout)
                .foregroundStyle(Theme.secondaryText)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 300)

            if status == .inbox {
                Button(action: onCapture) {
                    Text("Capture an idea")
                        .font(Theme.Font.headline)
                        .padding(.horizontal, Theme.Spacing.m)
                        .padding(.vertical, Theme.Spacing.s)
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
                .padding(.top, Theme.Spacing.xs)
            }
        }
        .padding(Theme.Spacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyIcon: String {
        switch status {
        case .priority: "flag"
        case .someday: "moon.zzz"
        default: "lightbulb"
        }
    }

    private var emptyTitle: String {
        switch status {
        case .priority: "Nothing prioritized"
        case .someday: "Nothing parked"
        default: "Room to think"
        }
    }

    private var emptyMessage: String {
        switch status {
        case .priority: "Move an idea here when you're ready to focus on it — it becomes a card you can arrange."
        case .someday: "Ideas you want to revisit later live here — move one over whenever you like."
        default: "Capture a thought, a photo, or a voice note — it lands here, ready to pin and shuffle."
        }
    }
}

/// The lone "Plan a Project" drop target. Its lifetime is exactly one drag
/// session — it mounts when the drag begins and unmounts when it ends — so the
/// 5-second helper timer starts on appear and is cancelled cleanly (via task
/// cancellation) the moment the drag ends. A fresh mount resets the helper.
private struct PlanProjectDropZone: View {
    let isTargeted: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showHelper = false

    var body: some View {
        VStack(spacing: Theme.Spacing.s) {
            // Reserves its own height so revealing it never nudges the zone.
            Text("Drag and drop your idea to turn it into a project")
                .font(Theme.Font.caption)
                .foregroundStyle(Theme.secondaryText)
                .multilineTextAlignment(.center)
                .opacity(showHelper ? 1 : 0)

            BoardDropZone(
                title: "Plan a Project",
                systemImage: "arrow.up.forward.circle.fill",
                tint: Theme.success,
                isTargeted: isTargeted
            )
        }
        .padding(.horizontal, Theme.Spacing.m)
        .padding(.bottom, Theme.Spacing.s)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task {
            // Helper text earns its place only after the zone has lingered a
            // while — a quiet nudge, never an instant instruction.
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.5)) {
                showHelper = true
            }
        }
    }
}

#if DEBUG
#Preview("Idea Space board") {
    let env = AppEnvironment.preview()
    let context = env.modelContainer.mainContext
    let voice = Idea(source: .voice, bodyPlainText: "Voice memo (transcribing…)")
    context.insert(voice)
    let audio = Attachment(type: .audio)
    audio.idea = voice
    context.insert(audio)
    context.insert(Idea(source: .text, title: "Build raised garden beds", bodyPlainText: "Two 4x8 cedar beds along the south fence"))
    context.insert(Idea(source: .share, bodyPlainText: "https://example.com/fence-repair-guide"))

    return IdeaBoardView(
        ideas: (try? context.fetch(FetchDescriptor<Idea>())) ?? [],
        status: .inbox,
        segmentFrames: [:],
        onOpen: { _ in },
        onPlanProject: { _ in },
        onMove: { _, _ in },
        onDelete: { _ in },
        onCapture: {},
        onSelectorDrag: { _, _ in }
    )
    .environment(env)
    .modelContainer(env.modelContainer)
}
#endif
