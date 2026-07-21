import SwiftData
import SwiftUI
import IdeaSpaceCore

/// The full triage surface for one idea (design §4, §5.3). Renders rich body,
/// voice transcript, photo, and tags; offers confirm/dismiss AI suggestion
/// chips (never auto-applied, hidden entirely when AI assistance is switched
/// off); and carries the same Plan a Project and move-between-boards actions as
/// the Idea Space cards and rows.
struct IdeaDetailView: View {
    let idea: Idea
    @Binding var path: NavigationPath

    @Environment(AppEnvironment.self) private var env
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @State private var suggestionsLoaded = false
    @State private var titleSuggestion: String?
    @State private var tagSuggestions: [String] = []
    @State private var showPaywall = false
    @State private var inspectingPhoto: Attachment?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.l) {
                header
                noteLinkSection
                suggestionSection
                bodySection
                transcriptSection
                photoSection
                tagSection
            }
            .padding(Theme.Spacing.m)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Theme.background)
        .safeAreaInset(edge: .bottom) { triageBar }
        .navigationTitle(idea.title ?? "Idea")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showPaywall) { PaywallView() }
        .sheet(item: $inspectingPhoto) { attachment in
            ImageEnrichmentDetailView(attachment: attachment)
        }
        .task {
            guard !suggestionsLoaded else { return }
            suggestionsLoaded = true
            // Master "AI assistance" switch (v2 plan §W2): off means the
            // suggestion section never populates, so it never renders.
            guard AIAssistPreference.isEnabled else { return }
            await loadSuggestions()
        }
    }

    // MARK: - Sections

    /// A bare shared-note link can't be read by any app (invite-only iCloud
    /// permissions) — surface the remediation card instead of a dead URL.
    @ViewBuilder private var noteLinkSection: some View {
        if IdeaLinkClassifier.isBareLink(body: idea.bodyPlainText),
           let url = IdeaLinkClassifier.extractURL(fromBody: idea.bodyPlainText),
           IdeaLinkClassifier.isSharedNoteLink(url) {
            NoteLinkRemediationCard(url: url)
        }
    }

    private var header: some View {
        HStack(spacing: Theme.Spacing.s) {
            Image(systemName: InboxTriage.icon(for: idea.source))
                .foregroundStyle(Theme.accent)
            Text(idea.createdAt, format: .dateTime.weekday().month().day().hour().minute())
                .font(Theme.Font.footnote)
                .foregroundStyle(Theme.secondaryText)
        }
    }

    @ViewBuilder
    private var suggestionSection: some View {
        if titleSuggestion != nil || !tagSuggestions.isEmpty {
            VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                Text("Suggestions")
                    .font(Theme.Font.caption)
                    .foregroundStyle(Theme.secondaryText)
                    .textCase(.uppercase)

                if let title = titleSuggestion {
                    SuggestionChip(
                        text: title,
                        onAccept: { acceptTitle(title) },
                        onDismiss: { titleSuggestion = nil }
                    )
                }
                ForEach(tagSuggestions, id: \.self) { tag in
                    SuggestionChip(
                        text: "#\(tag)",
                        onAccept: { acceptTag(tag) },
                        onDismiss: { tagSuggestions.removeAll { $0 == tag } }
                    )
                }
            }
            .padding(Theme.Spacing.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
        }
    }

    @ViewBuilder
    private var bodySection: some View {
        if let body = idea.body, !body.isEmpty {
            Text(RichText.decode(body))
                .font(Theme.Font.body)
                .foregroundStyle(Theme.primaryText)
                .textSelection(.enabled)
        } else if !idea.bodyPlainText.isEmpty {
            Text(idea.bodyPlainText)
                .font(Theme.Font.body)
                .foregroundStyle(Theme.primaryText)
                .textSelection(.enabled)
        }
    }

    @ViewBuilder
    private var transcriptSection: some View {
        if let transcript = idea.transcript, !transcript.isEmpty {
            VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                Label("Transcript", systemImage: "waveform")
                    .font(Theme.Font.caption)
                    .foregroundStyle(Theme.secondaryText)
                Text(transcript)
                    .font(Theme.Font.body)
                    .foregroundStyle(Theme.primaryText)
                    .textSelection(.enabled)
            }
            .padding(Theme.Spacing.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
        } else if InboxTriage.isTranscribing(idea) {
            Label("Transcribing…", systemImage: "waveform")
                .font(Theme.Font.callout)
                .foregroundStyle(Theme.secondaryText)
                .transcribingShimmer()
        }
    }

    @ViewBuilder
    private var photoSection: some View {
        if let image = InboxTriage.photo(for: idea) {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
                .overlay(alignment: .topTrailing) {
                    Button {
                        inspectingPhoto = photoAttachment
                    } label: {
                        Image(systemName: "info.circle.fill")
                            .font(.system(size: 22))
                            .foregroundStyle(.white, .black.opacity(0.4))
                            .padding(Theme.Spacing.s)
                    }
                    .accessibilityLabel("Image details")
                    .accessibilityIdentifier("ideaDetail.imageDetails")
                }
        }
    }

    private var photoAttachment: Attachment? {
        idea.attachments?.first { $0.type == .photo && $0.data != nil }
    }

    @ViewBuilder
    private var tagSection: some View {
        if !idea.tags.isEmpty {
            FlowChips(tags: idea.tags)
        }
    }

    /// A planned idea lives on as its project — the stale detail view (reached
    /// by popping back after planning a project) must not offer board moves,
    /// which would strand a project-bearing idea back in the triage lists.
    @ViewBuilder private var triageBar: some View {
        if idea.status == .promoted {
            Button(action: planProject) {
                Label("Open project", systemImage: "arrow.up.forward.circle.fill")
                    .font(Theme.Font.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Theme.Spacing.xs)
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.accent)
            .padding(Theme.Spacing.m)
            .background(.bar)
        } else {
            HStack(spacing: Theme.Spacing.s) {
                ForEach(InboxTriage.otherBoards(for: idea.status), id: \.self) { dest in
                    triageButton(InboxTriage.boardTitle(for: dest), InboxTriage.moveIcon(for: dest), moveLabel: "Move to " + InboxTriage.boardTitle(for: dest)) {
                        InboxTriage.move(idea, to: dest, destination: dest.rawValue, env: env, context: modelContext)
                        dismiss()
                    }
                }
                Button(action: planProject) {
                    Label("Plan a Project", systemImage: "arrow.up.forward.circle.fill")
                        .font(Theme.Font.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, Theme.Spacing.xs)
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
            }
            .padding(Theme.Spacing.m)
            .background(.bar)
        }
    }

    private func triageButton(_ title: String, _ icon: String, moveLabel: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(Theme.Font.callout)
                .frame(maxWidth: .infinity)
                .padding(.vertical, Theme.Spacing.xs)
        }
        .buttonStyle(.bordered)
        .tint(Theme.secondaryText)
        .accessibilityLabel(moveLabel)
    }

    // MARK: - Actions

    private func planProject() {
        switch InboxTriage.promote(idea, env: env, context: modelContext) {
        case .promoted(let project): path.append(project)
        case .capped: showPaywall = true
        case .failed: break
        }
    }

    private func acceptTitle(_ title: String) {
        idea.title = title
        try? modelContext.save()
        titleSuggestion = nil
    }

    private func acceptTag(_ tag: String) {
        if !idea.tags.contains(tag) {
            idea.tags.append(tag)
            try? modelContext.save()
        }
        tagSuggestions.removeAll { $0 == tag }
    }

    private func loadSuggestions() async {
        let context = IdeaContext(
            text: idea.bodyPlainText,
            transcript: idea.transcript,
            photoCaption: idea.attachments?.first(where: { $0.type == .photo })?.caption
        )
        let provider = Self.suggestionProvider()
        let result = await provider.suggestions(for: context)

        if let title = result.title, !title.isEmpty,
           (idea.title ?? "").isEmpty {
            titleSuggestion = title
        }
        let existing = Set(idea.tags)
        tagSuggestions = result.tags.filter { !existing.contains($0) }
    }

    private static func suggestionProvider() -> any SuggestionProviding {
        #if canImport(FoundationModels)
        let fm = FMSuggestionService()
        if fm.isAvailable { return fm }
        #endif
        return HeuristicSuggestionService()
    }
}

/// Wraps read-only tag chips onto multiple lines.
private struct FlowChips: View {
    let tags: [String]

    var body: some View {
        FlowLayout(spacing: Theme.Spacing.s) {
            ForEach(tags, id: \.self) { TagChip(text: $0) }
        }
    }
}

/// Minimal wrapping layout for chips (Dynamic Type safe — flows on width).
private struct FlowLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var rows: [CGFloat] = [0]
        var rowWidth: CGFloat = 0
        var totalHeight: CGFloat = 0
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if rowWidth + size.width > maxWidth, rowWidth > 0 {
                totalHeight += rowHeight + spacing
                rowWidth = 0
                rowHeight = 0
                rows.append(0)
            }
            rowWidth += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        totalHeight += rowHeight
        return CGSize(width: maxWidth == .infinity ? rowWidth : maxWidth, height: totalHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX, x > bounds.minX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

