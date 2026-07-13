import SwiftUI

/// A calm circular progress indicator: a quiet track with an accent arc that
/// eases as `progress` changes. Used for per-project completion.
public struct ProgressRing: View {
    private let progress: Double
    private let size: CGFloat
    private let lineWidth: CGFloat
    private let showsPercent: Bool

    public init(
        progress: Double,
        size: CGFloat = 44,
        lineWidth: CGFloat = 5,
        showsPercent: Bool = true
    ) {
        self.progress = progress
        self.size = size
        self.lineWidth = lineWidth
        self.showsPercent = showsPercent
    }

    private var clamped: Double { min(max(progress, 0), 1) }
    private var isComplete: Bool { clamped >= 1 }

    public var body: some View {
        ZStack {
            Circle()
                .stroke(Theme.fill, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: clamped)
                .stroke(
                    isComplete ? Theme.success : Theme.accent,
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .animation(.easeInOut(duration: 0.35), value: clamped)

            if showsPercent {
                if isComplete {
                    Image(systemName: "checkmark")
                        .font(.system(size: size * 0.32, weight: .bold))
                        .foregroundStyle(Theme.success)
                } else {
                    Text("\(Int((clamped * 100).rounded()))")
                        .font(.system(size: size * 0.3, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(Theme.secondaryText)
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityElement()
        .accessibilityLabel("Progress")
        .accessibilityValue("\(Int((clamped * 100).rounded())) percent")
    }
}

#if DEBUG
#Preview("ProgressRing") {
    HStack(spacing: Theme.Spacing.l) {
        ProgressRing(progress: 0)
        ProgressRing(progress: 0.35)
        ProgressRing(progress: 0.7)
        ProgressRing(progress: 1)
        ProgressRing(progress: 0.5, size: 64, lineWidth: 7)
    }
    .padding(Theme.Spacing.xl)
}
#endif
