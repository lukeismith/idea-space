import SwiftUI

/// Design tokens — "calm, but not sparse" (charter §9). Restrained color and
/// motion; density comes from layout, not decoration. Wave B expands this
/// with the signature components (CaptureButton, PlanTreeView).
public enum Theme {
    // Semantic colors (asset-catalog-free so the package stays self-contained).
    public static let accent = Color(hue: 0.58, saturation: 0.55, brightness: 0.78)
    public static let success = Color(hue: 0.36, saturation: 0.50, brightness: 0.70)
    public static let warning = Color(hue: 0.10, saturation: 0.60, brightness: 0.85)

    public enum Spacing {
        public static let xs: CGFloat = 4
        public static let s: CGFloat = 8
        public static let m: CGFloat = 16
        public static let l: CGFloat = 24
        public static let xl: CGFloat = 32
    }

    public static let cornerRadius: CGFloat = 12
}
