import SwiftUI
import IdeaSpaceCore

// Decorative cues layered over the board's segmented selector. All three are
// non-interactive and invisible to accessibility, so the selector stays a plain
// segmented Picker (the E2E suite taps it by label). They render in the
// selector's LOCAL geometry (equal thirds, matching Segment.allCases order);
// the drag hit-testing against these segments happens in GLOBAL space, computed
// separately in IdeaSpaceRootView. Feature 1 = the capture pulse; Feature 2 =
// the drag-to-move receptive glow and hovered-segment highlight.

/// Feature 1 — a "+" badge that blooms over the leading ("Idea Space") segment
/// when a capture lands while a different board is on screen. `active` flips
/// inside a `withAnimation` at the call site, so scale/opacity animate from
/// there; under Reduce Motion the scale is pinned and only opacity moves.
struct SelectorPulseChip: View {
    let active: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            Image(systemName: "plus.circle.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.accent)
                .padding(5)
                .background(Circle().fill(Theme.surface))
                .themeShadow(Theme.Shadows.card)
                .scaleEffect(active ? 1 : (reduceMotion ? 1 : 0.5))
                .opacity(active ? 1 : 0)
                // Centre of the leading third — the "Idea Space" segment.
                .position(x: geo.size.width / 6, y: geo.size.height / 2)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Feature 2 — a soft accent wash behind the whole selector that signals "these
/// segments are drop targets" for the duration of a card drag.
struct SelectorReceptiveGlow: View {
    let active: Bool

    var body: some View {
        RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
            .fill(Theme.accentSoft)
            .blur(radius: 8)
            .padding(-4)
            .opacity(active ? 1 : 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Feature 2 — the stronger highlight over the one segment a dragged card is
/// hovering. `hoveredIndex` is the segment's position in visual order (Idea
/// Space, Priority, Someday); nil fades it out. The tint/stroke always apply so
/// the target reads without motion; only the ~1.06 scale is Reduce-Motion gated.
struct SelectorHoverHighlight: View {
    let hoveredIndex: Int?
    let segmentCount: Int

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width / CGFloat(max(segmentCount, 1))
            // Always mounted at the hovered slot (index 0 when idle) so a change
            // between segments slides and a nil transition fades, both animated.
            RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous)
                .fill(Theme.accentSoft)
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous)
                        .strokeBorder(Theme.accent, lineWidth: 1.5)
                )
                .frame(width: width, height: geo.size.height)
                .scaleEffect(reduceMotion ? 1 : 1.06)
                .position(x: width * (CGFloat(hoveredIndex ?? 0) + 0.5), y: geo.size.height / 2)
                .opacity(hoveredIndex == nil ? 0 : 1)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .animation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.7), value: hoveredIndex)
    }
}
