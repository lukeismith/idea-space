import SwiftUI

/// A calm empty/placeholder state: icon, title, message, and an optional
/// primary action. Used for an empty Inbox, no active projects, etc.
public struct EmptyState: View {
    private let icon: String
    private let title: String
    private let message: String
    private let actionTitle: String?
    private let action: (() -> Void)?

    public init(
        icon: String,
        title: String,
        message: String,
        actionTitle: String? = nil,
        action: (() -> Void)? = nil
    ) {
        self.icon = icon
        self.title = title
        self.message = message
        self.actionTitle = actionTitle
        self.action = action
    }

    public var body: some View {
        VStack(spacing: Theme.Spacing.m) {
            Image(systemName: icon)
                .font(.system(size: 44, weight: .regular))
                .foregroundStyle(Theme.accent.opacity(0.7))
                .padding(.bottom, Theme.Spacing.xs)

            Text(title)
                .font(Theme.Font.title)
                .foregroundStyle(Theme.primaryText)
                .multilineTextAlignment(.center)

            Text(message)
                .font(Theme.Font.callout)
                .foregroundStyle(Theme.secondaryText)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)

            if let actionTitle, let action {
                Button(action: action) {
                    Text(actionTitle)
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
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

#if DEBUG
#Preview("EmptyState") {
    EmptyState(
        icon: "tray",
        title: "A clear board",
        message: "Every idea has been triaged. Capture the next one whenever it strikes.",
        actionTitle: "Capture an idea",
        action: {}
    )
}

#Preview("EmptyState — no action") {
    EmptyState(
        icon: "hammer",
        title: "No active projects",
        message: "Promote an idea from your Idea Space to start a project."
    )
}
#endif
