import SwiftUI

/// Mounts the floating capture button on a tab's ROOT screen.
///
/// This replaces the old app-shell overlay that floated above every screen:
/// there it overlapped pinned CTAs ("Plan a Project" on idea detail, "Start
/// this project" on template detail) and stole their taps — the design audit's
/// P1 finding, confirmed to break the plan-a-project journey in a real E2E run.
/// Attach to the root content INSIDE a screen's `NavigationStack` (the same
/// pattern as `.globalSearchBar()`) so pushed detail screens never show it.
extension View {
    public func captureFAB() -> some View {
        modifier(CaptureFABModifier())
    }
}

/// Owns the presentation state and the single `.sheet` — one sheet on one view,
/// per the repo's presentation rule.
private struct CaptureFABModifier: ViewModifier {
    @State private var showCapture = false

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottomTrailing) {
                CaptureButton { showCapture = true }
                    .padding(.trailing, Theme.Spacing.l)
                    .padding(.bottom, Theme.Spacing.m)
            }
            .sheet(isPresented: $showCapture) {
                CaptureSheetView()
            }
    }
}
