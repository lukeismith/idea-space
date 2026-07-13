import SwiftData
import SwiftUI
import IdeaSpaceCore

/// The Idea Space board: a two-axis corkboard canvas of draggable idea cards
/// (v2 plan §W4). Positions live in `Idea.boardX`/`boardY` and are written on
/// drag END only. Unplaced ideas either scatter deterministically on the
/// board's first-ever layout (pre-existing ideas) or wait on the "New" shelf
/// strip until dragged out (boardX == nil is shelf membership). Dragging
/// reveals edge drop zones that route through the shared `InboxTriage`
/// plumbing; context menus and VoiceOver custom actions carry the same verbs.
struct IdeaBoardView: View {
    let ideas: [Idea]
    let onOpen: (Idea) -> Void
    let onPromote: (Idea) -> Void
    let onSomeday: (Idea) -> Void
    let onArchive: (Idea) -> Void
    let onCapture: () -> Void

    @Environment(\.modelContext) private var modelContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// One-time migration: the first board layout scatters every idea that
    /// predates the board. Afterwards, a nil position means "new — on the
    /// shelf".
    @AppStorage("ideaspace.board.seeded") private var boardSeeded = false

    @State private var drag: DragState?

    private static let coordinateSpace = "ideaspace.board"

    private struct DragState {
        let id: UUID
        var translation: CGSize = .zero
        var location: CGPoint = .zero
        var zone: TriageZone?
    }

    private enum TriageZone: CaseIterable {
        case someday, promote, archive

        var title: String {
            switch self {
            case .someday: "Someday"
            case .promote: "Promote"
            case .archive: "Archive"
            }
        }

        var icon: String {
            switch self {
            case .someday: "moon.zzz"
            case .promote: "arrow.up.forward.circle.fill"
            case .archive: "archivebox"
            }
        }

        var tint: Color {
            switch self {
            case .someday: Theme.accent
            case .promote: Theme.success
            case .archive: Theme.secondaryText
            }
        }
    }

    private struct CardPlacement: Identifiable {
        let idea: Idea
        let id: UUID
        let position: CGPoint
        let onShelf: Bool
        let z: Double
    }

    var body: some View {
        GeometryReader { geo in
            let scatter = pendingScatter()
            let cards = cardPlacements(scatter: scatter)
            let shelfCount = cards.count(where: \.onShelf)
            let canvas = BoardLayout.canvasSize(
                positions: cards.filter { !$0.onShelf }.map(\.position),
                shelfCount: shelfCount,
                viewport: geo.size
            )

            ZStack {
                if ideas.isEmpty {
                    emptyBoard
                } else {
                    boardCanvas(cards: cards, shelfCount: shelfCount, canvas: canvas, viewport: geo.size)
                }
                dropZones(in: geo.size)
            }
            .coordinateSpace(name: Self.coordinateSpace)
        }
        .background(BoardBackdrop().ignoresSafeArea())
        .safeAreaInset(edge: .bottom) {
            AdSlotView(surface: .inbox)
                .padding(.horizontal, Theme.Spacing.m)
                .padding(.bottom, Theme.Spacing.xs)
        }
        .onAppear(perform: seedIfNeeded)
    }

    // MARK: - Canvas

    private func boardCanvas(
        cards: [CardPlacement],
        shelfCount: Int,
        canvas: CGSize,
        viewport: CGSize
    ) -> some View {
        ScrollView([.horizontal, .vertical], showsIndicators: false) {
            ZStack(alignment: .topLeading) {
                BoardBackdrop()
                if shelfCount > 0 {
                    shelfStrip(count: shelfCount)
                }
                ForEach(cards) { placement in
                    card(placement, canvas: canvas, viewport: viewport)
                }
            }
            .frame(width: canvas.width, height: canvas.height)
        }
    }

    private func card(_ placement: CardPlacement, canvas: CGSize, viewport: CGSize) -> some View {
        let idea = placement.idea
        let isDragged = drag?.id == placement.id
        let displayed = isDragged
            ? CGPoint(
                x: placement.position.x + (drag?.translation.width ?? 0),
                y: placement.position.y + (drag?.translation.height ?? 0)
            )
            : placement.position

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
            Button { onPromote(idea) } label: { Label("Promote", systemImage: "arrow.up.forward.circle.fill") }
            Button { onSomeday(idea) } label: { Label("Someday", systemImage: "moon.zzz") }
            Button { onArchive(idea) } label: { Label("Archive", systemImage: "archivebox") }
        }
        .highPriorityGesture(dragGesture(for: placement, canvas: canvas, viewport: viewport))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel(for: idea))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("ideaspace.card")
        .accessibilityAction { onOpen(idea) }
        .accessibilityAction(named: "Open") { onOpen(idea) }
        .accessibilityAction(named: "Promote") { onPromote(idea) }
        .accessibilityAction(named: "Someday") { onSomeday(idea) }
        .accessibilityAction(named: "Archive") { onArchive(idea) }
        .position(displayed)
        .zIndex(isDragged ? 10_000 : placement.z)
        .animation(
            isDragged || reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.8),
            value: displayed
        )
    }

    // MARK: - Dragging

    private func dragGesture(
        for placement: CardPlacement,
        canvas: CGSize,
        viewport: CGSize
    ) -> some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .named(Self.coordinateSpace))
            .onChanged { value in
                if drag?.id != placement.id {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                        drag = DragState(id: placement.id)
                    }
                    Haptics.press()
                }
                drag?.translation = value.translation
                drag?.location = value.location
                let zone = zone(at: value.location, in: viewport)
                if zone != drag?.zone {
                    drag?.zone = zone
                    if zone != nil { Haptics.tick() }
                }
            }
            .onEnded { value in
                let zone = zone(at: value.location, in: viewport)
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                    drag = nil
                }
                if let zone {
                    switch zone {
                    case .promote: onPromote(placement.idea)
                    case .someday: onSomeday(placement.idea)
                    case .archive: onArchive(placement.idea)
                    }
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

    // MARK: - Drop zones

    @ViewBuilder
    private func dropZones(in viewport: CGSize) -> some View {
        if drag != nil {
            HStack(spacing: Theme.Spacing.s) {
                ForEach(TriageZone.allCases, id: \.title) { zone in
                    BoardDropZone(
                        title: zone.title,
                        systemImage: zone.icon,
                        tint: zone.tint,
                        isTargeted: drag?.zone == zone
                    )
                }
            }
            .frame(height: Self.zoneHeight)
            .padding(.horizontal, Theme.Spacing.m)
            .padding(.bottom, Theme.Spacing.s)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .transition(
                reduceMotion
                    ? .opacity
                    : .move(edge: .bottom).combined(with: .opacity)
            )
        }
    }

    private static let zoneHeight: CGFloat = 76

    private func zone(at location: CGPoint, in viewport: CGSize) -> TriageZone? {
        let pad = Theme.Spacing.m
        let spacing = Theme.Spacing.s
        let top = viewport.height - Self.zoneHeight - spacing
        // Forgiving hit band: anything below the zones' top edge counts.
        guard location.y >= top - 10 else { return nil }
        let width = (viewport.width - pad * 2 - spacing * 2) / 3
        for (index, zone) in TriageZone.allCases.enumerated() {
            let minX = pad + CGFloat(index) * (width + spacing)
            if location.x >= minX - spacing / 2, location.x < minX + width + spacing / 2 {
                return zone
            }
        }
        return nil
    }

    // MARK: - Shelf

    private func shelfStrip(count: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: Theme.Spacing.xs) {
                Image(systemName: "sparkle")
                    .font(.system(size: 10, weight: .semibold))
                Text("New")
                    .font(Theme.Font.caption.weight(.semibold))
                Text("— drag onto the board")
                    .font(Theme.Font.caption)
                    .foregroundStyle(Theme.tertiaryText)
            }
            .foregroundStyle(Theme.secondaryText)
            .padding(.leading, 2)
            Spacer(minLength: 0)
        }
        .padding(BoardLayout.shelfInset)
        .frame(
            width: max(BoardLayout.shelfWidth(count: count), 320),
            height: BoardLayout.shelfHeight,
            alignment: .topLeading
        )
        .background(
            Theme.fill.opacity(0.5),
            in: RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
                .strokeBorder(Theme.separator, style: StrokeStyle(lineWidth: 1, dash: [6, 5]))
        )
        .offset(x: BoardLayout.shelfOrigin.x, y: BoardLayout.shelfOrigin.y)
        .accessibilityHidden(true)
    }

    // MARK: - Placement

    /// Scatter spots for unplaced ideas before the one-time seeding persists
    /// them. Deterministic, so the rendered first frame and the persisted
    /// positions agree exactly.
    private func pendingScatter() -> [UUID: CGPoint] {
        guard !boardSeeded else { return [:] }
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
        var shelfIndex = 0
        var result: [CardPlacement] = []
        result.reserveCapacity(ideas.count)
        // `ideas` arrive newest-first; z stacks newer cards above older ones
        // and the newest shelf idea takes the leftmost slot.
        for (index, idea) in ideas.enumerated() {
            let position: CGPoint
            var onShelf = false
            if let x = idea.boardX, let y = idea.boardY {
                position = CGPoint(x: x, y: y)
            } else if let pending = scatter[idea.id] {
                position = pending
            } else {
                position = BoardLayout.shelfSlot(index: shelfIndex)
                shelfIndex += 1
                onShelf = true
            }
            result.append(CardPlacement(
                idea: idea,
                id: idea.id,
                position: position,
                onShelf: onShelf,
                z: Double(ideas.count - index)
            ))
        }
        return result
    }

    private func seedIfNeeded() {
        guard !boardSeeded else { return }
        let scatter = pendingScatter()
        for idea in ideas {
            if let spot = scatter[idea.id] {
                idea.boardX = spot.x
                idea.boardY = spot.y
            }
        }
        if !scatter.isEmpty {
            try? modelContext.save()
        }
        boardSeeded = true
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
                Image(systemName: "lightbulb")
                    .font(.system(size: 28, weight: .regular))
                    .foregroundStyle(Theme.accent.opacity(0.65))
            }
            .rotationEffect(reduceMotion ? .zero : .degrees(-2))
            .padding(.bottom, Theme.Spacing.xs)

            Text("Room to think")
                .font(Theme.Font.title)
                .foregroundStyle(Theme.primaryText)

            Text("Capture a thought, a photo, or a voice note — it lands here, ready to pin and shuffle.")
                .font(Theme.Font.callout)
                .foregroundStyle(Theme.secondaryText)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 300)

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
        .padding(Theme.Spacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
        onOpen: { _ in },
        onPromote: { _ in },
        onSomeday: { _ in },
        onArchive: { _ in },
        onCapture: {}
    )
    .environment(env)
    .modelContainer(env.modelContainer)
}
#endif
