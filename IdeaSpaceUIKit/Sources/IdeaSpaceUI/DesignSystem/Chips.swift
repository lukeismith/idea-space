import SwiftUI

/// A quiet, read-only tag pill.
public struct TagChip: View {
    private let text: String

    public init(text: String) {
        self.text = text
    }

    public var body: some View {
        Text(text)
            .font(Theme.Font.footnote)
            .foregroundStyle(Theme.secondaryText)
            .lineLimit(1)
            .padding(.horizontal, Theme.Spacing.s)
            .padding(.vertical, Theme.Spacing.xs)
            .background(Theme.fill, in: Capsule())
            .accessibilityLabel("Tag: \(text)")
    }
}

/// The AI suggestion affordance (design §5.3): a proposed title/tag the user
/// must **confirm or dismiss** — it never auto-applies. The sparkles mark it as
/// machine-suggested; accept fires a light haptic.
public struct SuggestionChip: View {
    private let text: String
    private let onAccept: () -> Void
    private let onDismiss: () -> Void

    public init(
        text: String,
        onAccept: @escaping () -> Void,
        onDismiss: @escaping () -> Void
    ) {
        self.text = text
        self.onAccept = onAccept
        self.onDismiss = onDismiss
    }

    public var body: some View {
        HStack(spacing: Theme.Spacing.s) {
            Image(systemName: "sparkles")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.accent)

            Text(text)
                .font(Theme.Font.subheadline)
                .foregroundStyle(Theme.primaryText)
                .lineLimit(1)

            Button {
                onDismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.secondaryText)
                    .frame(width: 26, height: 26)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss suggestion")

            Button {
                Haptics.tick()
                onAccept()
            } label: {
                Image(systemName: "checkmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 26, height: 26)
                    .background(Theme.accent, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Accept suggestion")
        }
        .padding(.leading, Theme.Spacing.m)
        .padding(.trailing, Theme.Spacing.xs)
        .padding(.vertical, Theme.Spacing.xs)
        .background(
            Capsule()
                .fill(Theme.accentSoft)
                .overlay(Capsule().strokeBorder(Theme.accent.opacity(0.25), lineWidth: 1))
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Suggestion: \(text)")
    }
}

#if DEBUG
#Preview("TagChip") {
    HStack {
        TagChip(text: "kitchen")
        TagChip(text: "weekend")
        TagChip(text: "needs materials")
    }
    .padding(Theme.Spacing.xl)
}

#Preview("SuggestionChip") {
    VStack(alignment: .leading, spacing: Theme.Spacing.m) {
        SuggestionChip(text: "Redo the kitchen", onAccept: {}, onDismiss: {})
        SuggestionChip(text: "#home-improvement", onAccept: {}, onDismiss: {})
    }
    .padding(Theme.Spacing.xl)
}
#endif
