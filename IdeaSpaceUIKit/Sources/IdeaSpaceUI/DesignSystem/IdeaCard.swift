import SwiftUI
import UIKit

/// A pinned card on the Idea Space board (v2 plan §W4). Renders one idea's
/// content by capture source — text snippet, photo thumbnail with caption
/// strip, voice waveform + transcript, or a link row — inside a fixed-size
/// corkboard card: warm surface, hairline border, a quiet pin dot, and a
/// resting shadow that deepens while the card is lifted for a drag.
public struct IdeaCard: View {
    /// What the card shows. Value-typed so the design system stays
    /// previewable without SwiftData; features map their models into this.
    public enum Content {
        case text(title: String?, snippet: String)
        case photo(image: UIImage?, caption: String?)
        case voice(snippet: String?, isTranscribing: Bool)
        case link(title: String, host: String?)

        /// One-line description for accessibility labels.
        public var summary: String {
            switch self {
            case .text(let title, let snippet):
                if let title, !title.isEmpty { return title }
                return snippet.isEmpty ? "Untitled idea" : String(snippet.prefix(90))
            case .photo(_, let caption):
                if let caption, !caption.isEmpty { return "Photo, \(caption)" }
                return "Photo idea"
            case .voice(let snippet, let isTranscribing):
                if isTranscribing { return "Voice memo, transcribing" }
                if let snippet, !snippet.isEmpty { return "Voice memo, \(String(snippet.prefix(90)))" }
                return "Voice memo"
            case .link(let title, let host):
                if let host { return "Link, \(title), \(host)" }
                return "Link, \(title)"
            }
        }
    }

    /// Board-native footprint. The board's layout math and the card agree on
    /// this one constant.
    public nonisolated static let boardSize = CGSize(width: 168, height: 124)

    private let content: Content
    private let age: Date
    private let rotation: Angle
    private let isLifted: Bool

    public init(content: Content, age: Date, rotation: Angle = .zero, isLifted: Bool = false) {
        self.content = content
        self.age = age
        self.rotation = rotation
        self.isLifted = isLifted
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            contentBody
            Spacer(minLength: 0)
            footer
        }
        .padding(10)
        .padding(.top, 4)
        .frame(width: Self.boardSize.width, height: Self.boardSize.height, alignment: .topLeading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
                .strokeBorder(Theme.separator, lineWidth: 1)
        )
        .overlay(alignment: .top) { pin }
        .themeShadow(isLifted ? Theme.Shadows.floating : Theme.Shadows.card)
        .scaleEffect(isLifted ? 1.05 : 1)
        .rotationEffect(rotation)
    }

    // MARK: - Content variants

    @ViewBuilder
    private var contentBody: some View {
        switch content {
        case .text(let title, let snippet):
            if let title, !title.isEmpty {
                Text(title)
                    .font(Theme.Font.footnote.weight(.semibold))
                    .foregroundStyle(Theme.primaryText)
                    .lineLimit(2)
                Text(snippet)
                    .font(Theme.Font.caption)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(3)
            } else {
                Text(snippet.isEmpty ? "Untitled idea" : snippet)
                    .font(Theme.Font.footnote)
                    .foregroundStyle(snippet.isEmpty ? Theme.tertiaryText : Theme.primaryText)
                    .lineLimit(4)
            }

        case .photo(let image, let caption):
            Group {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    Theme.fill.overlay {
                        Image(systemName: "photo")
                            .foregroundStyle(Theme.tertiaryText)
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 62)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous))
            Text(caption?.isEmpty == false ? caption! : "Photo")
                .font(Theme.Font.caption)
                .foregroundStyle(caption?.isEmpty == false ? Theme.secondaryText : Theme.tertiaryText)
                .lineLimit(1)

        case .voice(let snippet, let isTranscribing):
            HStack(alignment: .top, spacing: Theme.Spacing.s) {
                Image(systemName: "waveform")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 22, height: 22)
                    .background(Theme.accentSoft, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                if isTranscribing {
                    Text("Transcribing…")
                        .font(Theme.Font.footnote)
                        .foregroundStyle(Theme.secondaryText)
                        .transcribingShimmer()
                } else {
                    Text(snippet?.isEmpty == false ? snippet! : "Voice memo")
                        .font(Theme.Font.footnote)
                        .foregroundStyle(snippet?.isEmpty == false ? Theme.primaryText : Theme.secondaryText)
                        .lineLimit(3)
                }
            }

        case .link(let title, let host):
            HStack(alignment: .top, spacing: Theme.Spacing.s) {
                Image(systemName: "globe")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 22, height: 22)
                    .background(Theme.accentSoft, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(Theme.Font.footnote.weight(.medium))
                        .foregroundStyle(Theme.primaryText)
                        .lineLimit(2)
                    if let host, !host.isEmpty {
                        Text(host)
                            .font(Theme.Font.caption)
                            .foregroundStyle(Theme.tertiaryText)
                            .lineLimit(1)
                    }
                }
            }
        }
    }

    private var footer: some View {
        HStack(spacing: Theme.Spacing.xs) {
            Text(age, format: .relative(presentation: .named))
                .font(Theme.Font.caption)
                .foregroundStyle(Theme.tertiaryText)
                .lineLimit(1)
            Spacer(minLength: 0)
            Image(systemName: sourceGlyph)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Theme.tertiaryText)
        }
    }

    /// The corkboard pin: a small dimple at the card's top edge.
    private var pin: some View {
        Circle()
            .fill(Theme.fill)
            .overlay(Circle().strokeBorder(Theme.separator, lineWidth: 1))
            .frame(width: 9, height: 9)
            .offset(y: 5)
    }

    private var sourceGlyph: String {
        switch content {
        case .text: "text.alignleft"
        case .photo: "photo"
        case .voice: "waveform"
        case .link: "link"
        }
    }
}

#if DEBUG
#Preview("IdeaCard variants") {
    ZStack {
        BoardBackdrop().ignoresSafeArea()
        VStack(spacing: Theme.Spacing.l) {
            HStack(spacing: Theme.Spacing.l) {
                IdeaCard(
                    content: .text(title: "Raised garden beds", snippet: "Two 4x8 cedar beds along the south fence, drip line off the spigot"),
                    age: .now.addingTimeInterval(-3600),
                    rotation: .degrees(-1.6)
                )
                IdeaCard(
                    content: .voice(snippet: "Look into a rain barrel for the downspout by the garage", isTranscribing: false),
                    age: .now.addingTimeInterval(-86400),
                    rotation: .degrees(1.2)
                )
            }
            HStack(spacing: Theme.Spacing.l) {
                IdeaCard(
                    content: .voice(snippet: nil, isTranscribing: true),
                    age: .now,
                    rotation: .degrees(0.8)
                )
                IdeaCard(
                    content: .link(title: "Fence repair guide", host: "example.com"),
                    age: .now.addingTimeInterval(-7200),
                    rotation: .degrees(-0.9),
                    isLifted: true
                )
            }
            IdeaCard(
                content: .photo(image: nil, caption: "Paint chip for the hallway"),
                age: .now.addingTimeInterval(-172800),
                rotation: .degrees(1.8)
            )
        }
    }
}
#endif
