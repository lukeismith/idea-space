import SwiftUI

/// A tappable faux search field — the global entry point to universal search.
/// It is not a live text field: tapping it presents `GlobalSearchView`
/// full-screen, where the real `.searchable` field lives and auto-focuses. It
/// nestles at the top of Today, Idea Space, and Projects via `.globalSearchBar()`.
struct GlobalSearchBar: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.Spacing.s) {
                Image(systemName: "magnifyingglass")
                    .font(Theme.Font.body)
                    .foregroundStyle(Theme.secondaryText)
                Text("Search")
                    .font(Theme.Font.body)
                    .foregroundStyle(Theme.secondaryText)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Theme.Spacing.m)
            .padding(.vertical, 10)
            .background(Theme.surface, in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.separator, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, Theme.Spacing.m)
        .padding(.vertical, Theme.Spacing.s)
        .accessibilityIdentifier("search.bar")
        .accessibilityLabel("Search")
        .accessibilityAddTraits(.isButton)
    }
}

extension View {
    /// Pins the global search bar to the top of a screen's root content and
    /// owns the full-screen presentation of `GlobalSearchView`.
    ///
    /// Attach to the ROOT content INSIDE a screen's `NavigationStack` so pushed
    /// detail screens never inherit the bar. The bar rides a top
    /// `safeAreaInset`, so it stays put while the content scrolls under it.
    public func globalSearchBar() -> some View {
        modifier(GlobalSearchBarModifier())
    }
}

/// Owns the presentation state and the single `.fullScreenCover` — one cover on
/// one view, per the repo's presentation rule (never on a Group/ForEach that
/// vends multiple rows).
private struct GlobalSearchBarModifier: ViewModifier {
    @State private var isPresented = false

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .top) {
                GlobalSearchBar { isPresented = true }
            }
            .fullScreenCover(isPresented: $isPresented) {
                GlobalSearchView()
            }
    }
}

#if DEBUG
#Preview("Global search bar") {
    ScrollView {
        VStack(spacing: Theme.Spacing.m) {
            ForEach(0..<20) { i in
                Text("Row \(i)")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
            }
        }
    }
    .background(Theme.background)
    .globalSearchBar()
}
#endif
