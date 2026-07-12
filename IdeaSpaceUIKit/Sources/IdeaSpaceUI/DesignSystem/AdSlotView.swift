import SwiftUI
import IdeaSpaceCore

/// The single ad placement (design §8.3). Renders the environment's ad provider
/// banner inside a labelled, bordered container — but **only** when the user is
/// on Basic with ads enabled AND the provider actually has something to show.
/// Otherwise it is `EmptyView`, so capture / plan / Today surfaces that never
/// mount it pay nothing. Used on Inbox and the project list only.
public struct AdSlotView: View {
    @Environment(AppEnvironment.self) private var environment
    private let surface: AdSurface

    public init(surface: AdSurface) {
        self.surface = surface
    }

    public var body: some View {
        if environment.entitlements.adsEnabled,
           let banner = environment.adProvider.banner(for: surface) {
            banner
                .frame(maxWidth: .infinity)
                .padding(Theme.Spacing.s)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
                        .strokeBorder(Theme.separator, lineWidth: 1)
                )
                .overlay(alignment: .topTrailing) {
                    Text("Ad")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Theme.tertiaryText)
                        .padding(.horizontal, Theme.Spacing.xs)
                        .padding(.vertical, 1)
                        .background(Theme.fill, in: Capsule())
                        .padding(Theme.Spacing.xs)
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Advertisement")
                .onAppear {
                    environment.analytics.track(.adImpression(surface: surface))
                }
        } else {
            EmptyView()
        }
    }
}

/// The no-SDK default banner: a static self-promo card for Pro. A house
/// ad provider wraps this until an AdMob account exists (see StubServices).
public struct HouseAdBanner: View {
    @State private var showPaywall = false

    public init() {}

    public var body: some View {
        HStack(spacing: Theme.Spacing.m) {
            Image(systemName: "sparkles")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(Theme.accent)
                .frame(width: 40, height: 40)
                .background(Theme.accentSoft, in: RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text("idea-space Pro")
                    .font(Theme.Font.headline)
                    .foregroundStyle(Theme.primaryText)
                Text("Unlimited AI plans, no ads")
                    .font(Theme.Font.footnote)
                    .foregroundStyle(Theme.secondaryText)
            }

            Spacer(minLength: Theme.Spacing.s)

            Text("Upgrade")
                .font(Theme.Font.footnote.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, Theme.Spacing.m)
                .padding(.vertical, Theme.Spacing.xs)
                .background(Theme.accent, in: Capsule())
        }
        .padding(.vertical, Theme.Spacing.xs)
        .contentShape(Rectangle())
        .onTapGesture { showPaywall = true }
        .sheet(isPresented: $showPaywall) { PaywallView() }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("idea-space Pro. Unlimited AI plans, no ads. Upgrade.")
        .accessibilityAddTraits(.isButton)
    }
}

#if DEBUG
#Preview("HouseAdBanner") {
    HouseAdBanner()
        .padding(Theme.Spacing.m)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.medium))
        .padding(Theme.Spacing.xl)
}

#Preview("AdSlotView") {
    AdSlotView(surface: .inbox)
        .padding(Theme.Spacing.m)
        .environment(PreviewSampleData.adsOnEnvironment())
}
#endif
