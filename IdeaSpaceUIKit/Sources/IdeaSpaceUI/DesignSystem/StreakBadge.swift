import SwiftUI

/// Completion-streak indicator: a flame and a day count. Deliberately quiet at
/// zero (no warmth, no accent) so a broken streak doesn't nag; lights up warm
/// once the streak is live.
public struct StreakBadge: View {
    private let days: Int

    public init(days: Int) {
        self.days = days
    }

    private var isActive: Bool { days > 0 }

    public var body: some View {
        HStack(spacing: Theme.Spacing.xs) {
            Image(systemName: isActive ? "flame.fill" : "flame")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(isActive ? Theme.warning : Theme.tertiaryText)
            Text("\(days)")
                .font(Theme.Font.numeric)
                .monospacedDigit()
                .foregroundStyle(isActive ? Theme.primaryText : Theme.tertiaryText)
        }
        .padding(.horizontal, Theme.Spacing.s)
        .padding(.vertical, Theme.Spacing.xs)
        .background(isActive ? Theme.warning.opacity(0.12) : Theme.fill, in: Capsule())
        .accessibilityElement()
        .accessibilityLabel("Streak")
        .accessibilityValue(days == 1 ? "1 day" : "\(days) days")
    }
}

#if DEBUG
#Preview("StreakBadge") {
    VStack(spacing: Theme.Spacing.m) {
        StreakBadge(days: 0)
        StreakBadge(days: 1)
        StreakBadge(days: 7)
        StreakBadge(days: 42)
    }
    .padding(Theme.Spacing.xl)
}
#endif
