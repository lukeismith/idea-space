import SwiftUI
import UIKit

/// Design tokens — "calm, but not sparse" (charter §9). Things 3 / Bear
/// temperament: restrained color and motion, but the surface stays dense and
/// capable. Colors are adaptive (dynamic providers, no asset catalog) so light
/// and dark both read calm; type/spacing/radius/shadow are the layout grammar
/// the feature waves build on.
public enum Theme {

    // MARK: - Semantic color

    /// Signature blue. Slightly deeper in light so it reads on white; lifted in
    /// dark so it doesn't muddy.
    public static let accent = adaptive(
        light: hsb(0.58, 0.62, 0.66),
        dark: hsb(0.57, 0.52, 0.82)
    )

    /// Low-opacity accent wash for the "quiet next action" highlight and AI
    /// affordances — a tint, never a fill.
    public static let accentSoft = adaptive(
        light: hsba(0.58, 0.55, 0.85, 0.14),
        dark: hsba(0.57, 0.55, 0.95, 0.20)
    )

    /// Calm green for completion and streaks.
    public static let success = adaptive(
        light: hsb(0.38, 0.55, 0.58),
        dark: hsb(0.38, 0.48, 0.72)
    )

    /// Warm amber for caps/attention — deliberately not an alarm red.
    public static let warning = adaptive(
        light: hsb(0.09, 0.68, 0.82),
        dark: hsb(0.10, 0.62, 0.90)
    )

    // MARK: - Surfaces & text

    /// Base screen background — a warm near-white / warm near-black.
    public static let background = adaptive(
        light: hsb(0.10, 0.02, 0.99),
        dark: hsb(0.62, 0.06, 0.09)
    )

    /// Card / grouped surface, one step off the background.
    public static let surface = adaptive(
        light: hsb(0.60, 0.01, 1.00),
        dark: hsb(0.62, 0.07, 0.14)
    )

    /// Subtle fill for chips, badges, and quiet controls.
    public static let fill = adaptive(
        light: hsba(0.60, 0.06, 0.50, 0.08),
        dark: hsba(0.60, 0.10, 0.90, 0.12)
    )

    /// Hairline separators.
    public static let separator = adaptive(
        light: hsba(0.60, 0.08, 0.40, 0.14),
        dark: hsba(0.60, 0.10, 0.85, 0.16)
    )

    public static let primaryText = Color(uiColor: .label)
    public static let secondaryText = Color(uiColor: .secondaryLabel)
    public static let tertiaryText = Color(uiColor: .tertiaryLabel)

    // MARK: - Type ramp

    /// Compact ramp built on the system faces so Dynamic Type is respected for
    /// free (charter: Dynamic Type from day one). `.rounded` is reserved for
    /// numerals in badges/rings, applied at the call site.
    public enum Font {
        public static let screenTitle = SwiftUI.Font.system(.largeTitle, design: .default).weight(.bold)
        public static let title = SwiftUI.Font.system(.title2, design: .default).weight(.semibold)
        public static let headline = SwiftUI.Font.system(.headline)
        public static let body = SwiftUI.Font.system(.body)
        public static let callout = SwiftUI.Font.system(.callout)
        public static let subheadline = SwiftUI.Font.system(.subheadline)
        public static let footnote = SwiftUI.Font.system(.footnote)
        public static let caption = SwiftUI.Font.system(.caption)
        /// Rounded, tabular numerals for rings, streaks, and effort badges.
        public static let numeric = SwiftUI.Font.system(.footnote, design: .rounded).weight(.semibold)
    }

    // MARK: - Spacing

    public enum Spacing {
        public static let xs: CGFloat = 4
        public static let s: CGFloat = 8
        public static let m: CGFloat = 16
        public static let l: CGFloat = 24
        public static let xl: CGFloat = 32
    }

    // MARK: - Radius

    /// Default corner radius (kept for source compatibility). Equal to `Radius.medium`.
    public static let cornerRadius: CGFloat = 12

    public enum Radius {
        public static let small: CGFloat = 8
        public static let medium: CGFloat = 12
        public static let large: CGFloat = 18
        /// Sentinel for fully-rounded (Capsule) shapes.
        public static let pill: CGFloat = 999
    }

    // MARK: - Shadow

    public struct Shadow: Sendable {
        public let color: Color
        public let radius: CGFloat
        public let x: CGFloat
        public let y: CGFloat

        public init(color: Color, radius: CGFloat, x: CGFloat = 0, y: CGFloat) {
            self.color = color
            self.radius = radius
            self.x = x
            self.y = y
        }
    }

    public enum Shadows {
        /// Resting elevation for cards.
        public static let card = Shadow(color: .black.opacity(0.06), radius: 6, y: 3)
        /// The floating capture button.
        public static let floating = Shadow(color: .black.opacity(0.18), radius: 10, y: 5)
    }

    // MARK: - Adaptive color helpers

    private static func adaptive(light: UIColor, dark: UIColor) -> Color {
        Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? dark : light
        })
    }

    private static func hsb(_ h: CGFloat, _ s: CGFloat, _ b: CGFloat) -> UIColor {
        UIColor(hue: h, saturation: s, brightness: b, alpha: 1)
    }

    private static func hsba(_ h: CGFloat, _ s: CGFloat, _ b: CGFloat, _ a: CGFloat) -> UIColor {
        UIColor(hue: h, saturation: s, brightness: b, alpha: a)
    }
}

// MARK: - Shadow convenience

public extension View {
    /// Applies a `Theme.Shadow` token.
    func themeShadow(_ shadow: Theme.Shadow) -> some View {
        self.shadow(color: shadow.color, radius: shadow.radius, x: shadow.x, y: shadow.y)
    }
}

// MARK: - Haptics

/// Thin wrapper over the UIKit feedback generators. `tick` is the check-off
/// pulse; `success` marks a milestone or project completion (charter §9 delight
/// budget). Main-actor because the generators are UIKit.
@MainActor
public enum Haptics {
    /// Light impact — checklist check-off, chip accept.
    public static func tick() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    /// Soft impact — the capture button press-down.
    public static func press() {
        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
    }

    /// Success notification — milestone / project completion, celebration.
    public static func success() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    /// Warning notification — hitting a Basic-tier cap.
    public static func warning() {
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
    }
}
