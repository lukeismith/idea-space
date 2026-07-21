import SwiftUI
import UIKit

/// The Idea Space corkboard surface: the Theme background under a barely-there
/// warm wash and a deterministic speckle field, so the canvas reads as a
/// physical board without shouting. Sized by its container — place it behind
/// the full canvas so the texture pans with the cards.
public struct BoardBackdrop: View {
    public init() {}

    /// Warm wash over the base background — cork temperature, kept faint so
    /// light and dark both stay calm.
    private static let wash = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(hue: 0.09, saturation: 0.30, brightness: 0.85, alpha: 0.035)
            : UIColor(hue: 0.09, saturation: 0.45, brightness: 0.55, alpha: 0.045)
    })

    private static let speckle = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(hue: 0.09, saturation: 0.20, brightness: 0.95, alpha: 0.05)
            : UIColor(hue: 0.09, saturation: 0.50, brightness: 0.35, alpha: 0.06)
    })

    public var body: some View {
        ZStack {
            Theme.background
            Self.wash
            Canvas { context, size in
                // Deterministic speckle: one fleck per grid cell, jittered by a
                // fixed-seed generator so the texture is stable frame to frame.
                let cell: CGFloat = 30
                var state: UInt64 = 0x9E3779B97F4A7C15
                func nextUnit() -> CGFloat {
                    state &+= 0x9E3779B97F4A7C15
                    var z = state
                    z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
                    z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
                    z ^= z >> 31
                    return CGFloat(z >> 11) / CGFloat(1 << 53)
                }
                let cols = Int(ceil(size.width / cell))
                let rows = Int(ceil(size.height / cell))
                for row in 0..<rows {
                    for col in 0..<cols {
                        let x = CGFloat(col) * cell + nextUnit() * cell
                        let y = CGFloat(row) * cell + nextUnit() * cell
                        let radius = 0.8 + nextUnit() * 1.1
                        context.fill(
                            Path(ellipseIn: CGRect(x: x, y: y, width: radius * 2, height: radius * 2)),
                            with: .color(Self.speckle)
                        )
                    }
                }
            }
        }
    }
}

#if DEBUG
#Preview("BoardBackdrop") {
    BoardBackdrop()
        .ignoresSafeArea()
}
#endif
