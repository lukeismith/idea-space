import SwiftUI

/// A self-contained confetti burst for project completion (design §11). No
/// third-party code: particles are drawn in a `Canvas` driven by a
/// `TimelineView`, running ~1.5s and then pausing itself. A success haptic
/// fires with the burst. Overlay it and bump `trigger` to fire.
public struct CelebrationView<Trigger: Equatable>: View {
    private let trigger: Trigger
    @State private var controller = ConfettiController()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let duration: TimeInterval = 1.5

    public init(trigger: Trigger) {
        self.trigger = trigger
    }

    public var body: some View {
        TimelineView(.animation(paused: !controller.isAnimating)) { timeline in
            Canvas { context, size in
                guard controller.isAnimating else { return }
                let elapsed = timeline.date.timeIntervalSince(controller.startDate)
                guard elapsed >= 0, elapsed <= duration else { return }
                draw(into: context, size: size, elapsed: elapsed)
            }
        }
        .allowsHitTesting(false)
        .onChange(of: trigger) { _, _ in
            if reduceMotion {
                // Keep the moment (haptic crescendo), drop the particle motion.
                Haptics.success()
            } else {
                controller.fire(duration: duration)
            }
        }
        .accessibilityHidden(true)
    }

    private func draw(into context: GraphicsContext, size: CGSize, elapsed: TimeInterval) {
        let origin = CGPoint(x: size.width / 2, y: size.height * 0.42)
        let gravity = 540.0
        let fadeStart = duration - 0.5

        for particle in controller.particles {
            let vx = cos(particle.angle) * particle.speed
            let vy = sin(particle.angle) * particle.speed
            let x = origin.x + vx * elapsed
            let y = origin.y + vy * elapsed + 0.5 * gravity * elapsed * elapsed

            let fade = elapsed > fadeStart
                ? max(0, 1 - (elapsed - fadeStart) / 0.5)
                : 1

            var layer = context
            layer.opacity = fade
            layer.translateBy(x: x, y: y)

            if particle.isCircle {
                let rect = CGRect(
                    x: -particle.size / 2, y: -particle.size / 2,
                    width: particle.size, height: particle.size
                )
                layer.fill(Path(ellipseIn: rect), with: .color(particle.color))
            } else {
                layer.rotate(by: .radians(particle.spin * elapsed))
                let rect = CGRect(
                    x: -particle.size / 2, y: -particle.size * 0.3,
                    width: particle.size, height: particle.size * 0.6
                )
                layer.fill(Path(roundedRect: rect, cornerRadius: 1.5), with: .color(particle.color))
            }
        }
    }
}

@MainActor
@Observable
private final class ConfettiController {
    var particles: [ConfettiParticle] = []
    var startDate = Date.distantPast
    var isAnimating = false

    func fire(duration: TimeInterval) {
        particles = ConfettiParticle.burst(count: 42)
        startDate = .now
        isAnimating = true
        Haptics.success()
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(duration))
            isAnimating = false
        }
    }
}

private struct ConfettiParticle: Sendable {
    let angle: Double
    let speed: Double
    let size: CGFloat
    let spin: Double
    let color: Color
    let isCircle: Bool

    static func burst(count: Int) -> [ConfettiParticle] {
        var rng = SystemRandomNumberGenerator()
        let palette: [Color] = [
            Theme.accent,
            Theme.success,
            Theme.warning,
            Color(hue: 0.92, saturation: 0.55, brightness: 0.85),
            Color(hue: 0.75, saturation: 0.45, brightness: 0.85),
        ]
        return (0..<count).map { _ in
            ConfettiParticle(
                angle: Double.random(in: 0..<(2 * .pi), using: &rng),
                speed: Double.random(in: 150...370, using: &rng),
                size: CGFloat.random(in: 6...12, using: &rng),
                spin: Double.random(in: -6...6, using: &rng),
                color: palette.randomElement(using: &rng)!,
                isCircle: Bool.random(using: &rng)
            )
        }
    }
}

#if DEBUG
private struct CelebrationPreviewHost: View {
    @State private var trigger = 0
    var body: some View {
        ZStack {
            VStack(spacing: Theme.Spacing.l) {
                ProgressRing(progress: 1, size: 72, lineWidth: 8)
                Text("Project complete")
                    .font(Theme.Font.title)
                Button("Celebrate again") { trigger += 1 }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
            }
            CelebrationView(trigger: trigger)
        }
        .padding(Theme.Spacing.xl)
    }
}

#Preview("CelebrationView") {
    CelebrationPreviewHost()
}
#endif
