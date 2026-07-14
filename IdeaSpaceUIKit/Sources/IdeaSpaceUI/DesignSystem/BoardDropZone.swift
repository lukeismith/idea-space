import SwiftUI

/// A triage drop target revealed while an idea card is dragged on the Idea
/// Space board. Quiet tinted wash with a dashed outline at rest; fills solid
/// when the drag hovers over it. Purely visual — hit-testing lives with the
/// board's drag gesture, and the board hides these from VoiceOver (cards carry
/// equivalent custom actions).
public struct BoardDropZone: View {
    private let title: String
    private let systemImage: String
    private let tint: Color
    private let isTargeted: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(title: String, systemImage: String, tint: Color, isTargeted: Bool) {
        self.title = title
        self.systemImage = systemImage
        self.tint = tint
        self.isTargeted = isTargeted
    }

    public var body: some View {
        VStack(spacing: Theme.Spacing.xs) {
            Image(systemName: systemImage)
                .font(.system(size: 19, weight: .semibold))
            Text(title)
                .font(Theme.Font.caption.weight(.semibold))
        }
        .foregroundStyle(isTargeted ? Color.white : tint)
        .frame(maxWidth: .infinity, minHeight: 68)
        .background(
            isTargeted ? tint : tint.opacity(0.12),
            in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
                .strokeBorder(
                    tint.opacity(isTargeted ? 0 : 0.4),
                    style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])
                )
        )
        // Soft glow when a card hovers — the only "hot" cue, kept calm. It is a
        // shadow, not motion, so it stays under Reduce Motion; the scale doesn't.
        .shadow(color: tint.opacity(isTargeted ? 0.5 : 0), radius: isTargeted ? 16 : 0, y: isTargeted ? 3 : 0)
        .scaleEffect(isTargeted && !reduceMotion ? 1.04 : 1)
        .animation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.8), value: isTargeted)
    }
}

#if DEBUG
#Preview("BoardDropZone") {
    VStack(spacing: Theme.Spacing.m) {
        BoardDropZone(title: "Plan a Project", systemImage: "arrow.up.forward.circle.fill", tint: Theme.success, isTargeted: false)
        BoardDropZone(title: "Plan a Project", systemImage: "arrow.up.forward.circle.fill", tint: Theme.success, isTargeted: true)
    }
    .padding(Theme.Spacing.m)
    .background(Theme.background)
}
#endif
