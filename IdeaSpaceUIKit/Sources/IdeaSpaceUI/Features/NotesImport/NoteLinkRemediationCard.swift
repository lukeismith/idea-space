import SwiftUI

/// Calm remediation for an idea whose body is a bare shared-Apple-Note link
/// (v2 plan §W3). Invite-only note links are auth-gated — no app can read
/// them — so instead of a dead URL the detail screen explains, offers Notes,
/// and routes to the Send Copy guide. The tech lead owns the integration:
/// show this when the idea's body `isBareLink` and its extracted URL
/// `isSharedNoteLink` (IdeaSpaceCore.IdeaLinkClassifier).
public struct NoteLinkRemediationCard: View {
    private let url: URL
    @Environment(\.openURL) private var openURL

    public init(url: URL) {
        self.url = url
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            HStack(alignment: .top, spacing: Theme.Spacing.m) {
                ZStack {
                    Circle()
                        .fill(Theme.accentSoft)
                        .frame(width: 44, height: 44)
                    Image(systemName: "note.text")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                }
                VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                    Text("This is a link to a shared Apple Note")
                        .font(Theme.Font.headline)
                        .foregroundStyle(Theme.primaryText)
                    Text(url.host() ?? url.absoluteString)
                        .font(Theme.Font.caption)
                        .foregroundStyle(Theme.tertiaryText)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)

            Text("Shared-note links are private to your iCloud account, so idea-space can't read the note's content. You can open it in Notes — or bring the text across with Send Copy.")
                .font(Theme.Font.subheadline)
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)

            VStack(spacing: Theme.Spacing.s) {
                Button {
                    openURL(url)
                } label: {
                    Label("Open in Notes", systemImage: "arrow.up.forward.app")
                        .font(Theme.Font.headline)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)

                NavigationLink {
                    NotesImportGuideView()
                } label: {
                    Label("How to import the content", systemImage: "questionmark.circle")
                        .font(Theme.Font.subheadline)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(Theme.accent)
            }
        }
        .padding(Theme.Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
                .strokeBorder(Theme.separator, lineWidth: 1)
        )
    }
}

#if DEBUG
#Preview("Note-link remediation — light") {
    NavigationStack {
        ScrollView {
            NoteLinkRemediationCard(
                url: URL(string: "https://www.icloud.com/notes/09fJ3xkc#Deck_project")!
            )
            .padding(Theme.Spacing.l)
        }
        .background(Theme.background)
    }
}

#Preview("Note-link remediation — dark") {
    NavigationStack {
        ScrollView {
            NoteLinkRemediationCard(
                url: URL(string: "https://www.icloud.com/notes/09fJ3xkc#Deck_project")!
            )
            .padding(Theme.Spacing.l)
        }
        .background(Theme.background)
    }
    .preferredColorScheme(.dark)
}
#endif
