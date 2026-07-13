#if DEBUG
import SwiftData
import SwiftUI
import IdeaSpaceCore

/// One scrolling screen showing every design-system component, so the
/// integration wave can eyeball tokens and controls in light and dark without
/// wiring a feature. Debug-only.
public struct DesignSystemGallery: View {
    @State private var data: GalleryData?
    @State private var celebrateTrigger = 0

    public init() {}

    public var body: some View {
        ScrollView {
            if let data {
                VStack(alignment: .leading, spacing: Theme.Spacing.xl) {
                    colorSection
                    typeSection
                    captureSection
                    boardSection
                    planSection(data)
                    progressSection
                    chipSection
                    emptyStateSection
                    celebrationSection
                    adSection(data)
                    hapticsSection
                }
                .padding(Theme.Spacing.m)
            } else {
                ProgressView().padding(Theme.Spacing.xl)
            }
        }
        .background(Theme.background)
        .task { if data == nil { data = GalleryData() } }
    }

    // MARK: Sections

    private var colorSection: some View {
        GallerySection("Color") {
            HStack(spacing: Theme.Spacing.s) {
                swatch(Theme.accent, "accent")
                swatch(Theme.success, "success")
                swatch(Theme.warning, "warning")
                swatch(Theme.surface, "surface")
                swatch(Theme.fill, "fill")
                swatch(Theme.separator, "sep")
            }
        }
    }

    private var typeSection: some View {
        GallerySection("Type ramp") {
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                Text("Screen title").font(Theme.Font.screenTitle)
                Text("Title").font(Theme.Font.title)
                Text("Headline").font(Theme.Font.headline)
                Text("Body — the calm reading size.").font(Theme.Font.body)
                Text("Callout").font(Theme.Font.callout)
                Text("Subheadline").font(Theme.Font.subheadline)
                Text("Footnote").font(Theme.Font.footnote)
                Text("Caption").font(Theme.Font.caption).foregroundStyle(Theme.secondaryText)
                Text("42 numeric").font(Theme.Font.numeric)
            }
        }
    }

    private var captureSection: some View {
        GallerySection("CaptureButton") {
            CaptureButton {}
        }
    }

    private var boardSection: some View {
        GallerySection("IdeaCard · BoardDropZone · BoardBackdrop") {
            ZStack {
                BoardBackdrop()
                HStack(alignment: .top, spacing: Theme.Spacing.m) {
                    IdeaCard(
                        content: .text(title: "Raised garden beds", snippet: "Two 4x8 cedar beds along the south fence"),
                        age: .now,
                        rotation: .degrees(-1.5)
                    )
                    IdeaCard(
                        content: .voice(snippet: nil, isTranscribing: true),
                        age: .now,
                        rotation: .degrees(1.2),
                        isLifted: true
                    )
                }
                .padding(Theme.Spacing.m)
            }
            .frame(height: IdeaCard.boardSize.height + 48)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
            HStack(spacing: Theme.Spacing.s) {
                BoardDropZone(title: "Someday", systemImage: "moon.zzz", tint: Theme.accent, isTargeted: false)
                BoardDropZone(title: "Promote", systemImage: "arrow.up.forward.circle.fill", tint: Theme.success, isTargeted: true)
                BoardDropZone(title: "Archive", systemImage: "archivebox", tint: Theme.secondaryText, isTargeted: false)
            }
            .frame(height: 64)
        }
    }

    private func planSection(_ data: GalleryData) -> some View {
        GallerySection("PlanTreeView") {
            PlanTreeView(
                nodes: data.project.topLevelNodes,
                highlightedNodeID: data.highlighted,
                onToggle: { node in
                    node.isComplete.toggle()
                    node.completedAt = node.isComplete ? .now : nil
                },
                onTapNode: { _ in }
            )
            .modelContainer(data.container)
        }
    }

    private var progressSection: some View {
        GallerySection("ProgressRing · StreakBadge") {
            HStack(spacing: Theme.Spacing.l) {
                ProgressRing(progress: 0.35)
                ProgressRing(progress: 0.7)
                ProgressRing(progress: 1)
                Spacer()
            }
            HStack(spacing: Theme.Spacing.m) {
                StreakBadge(days: 0)
                StreakBadge(days: 7)
                StreakBadge(days: 42)
            }
        }
    }

    private var chipSection: some View {
        GallerySection("TagChip · SuggestionChip") {
            HStack {
                TagChip(text: "kitchen")
                TagChip(text: "weekend")
            }
            SuggestionChip(text: "Redo the kitchen", onAccept: {}, onDismiss: {})
        }
    }

    private var emptyStateSection: some View {
        GallerySection("EmptyState") {
            EmptyState(
                icon: "lightbulb",
                title: "Room to think",
                message: "Every idea has been triaged.",
                actionTitle: "Capture an idea",
                action: {}
            )
        }
    }

    private var celebrationSection: some View {
        GallerySection("CelebrationView") {
            ZStack {
                Button("Celebrate") { celebrateTrigger += 1 }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
                    .frame(maxWidth: .infinity)
                CelebrationView(trigger: celebrateTrigger)
                    .frame(height: 160)
                    .allowsHitTesting(false)
            }
        }
    }

    private func adSection(_ data: GalleryData) -> some View {
        GallerySection("AdSlotView · HouseAdBanner") {
            AdSlotView(surface: .inbox)
                .environment(data.adsEnv)
            HouseAdBanner()
                .padding(Theme.Spacing.m)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.medium))
        }
    }

    private var hapticsSection: some View {
        GallerySection("Haptics") {
            HStack(spacing: Theme.Spacing.m) {
                Button("Tick") { Haptics.tick() }
                Button("Press") { Haptics.press() }
                Button("Success") { Haptics.success() }
            }
            .buttonStyle(.bordered)
            .tint(Theme.accent)
        }
    }

    // MARK: Helpers

    private func swatch(_ color: Color, _ label: String) -> some View {
        VStack(spacing: Theme.Spacing.xs) {
            RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous)
                .fill(color)
                .frame(width: 44, height: 44)
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous)
                        .strokeBorder(Theme.separator, lineWidth: 1)
                )
            Text(label).font(.system(size: 10)).foregroundStyle(Theme.secondaryText)
        }
    }
}

private struct GallerySection<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            Text(title.uppercased())
                .font(.system(.caption2, weight: .semibold))
                .foregroundStyle(Theme.tertiaryText)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct GalleryData {
    let container: ModelContainer
    let project: Project
    let highlighted: UUID
    let adsEnv: AppEnvironment

    @MainActor init() {
        (container, project, highlighted) = PreviewSampleData.kitchenProject()
        adsEnv = PreviewSampleData.adsOnEnvironment()
    }
}

#Preview("Gallery — light") {
    DesignSystemGallery()
}

#Preview("Gallery — dark") {
    DesignSystemGallery()
        .preferredColorScheme(.dark)
}
#endif
