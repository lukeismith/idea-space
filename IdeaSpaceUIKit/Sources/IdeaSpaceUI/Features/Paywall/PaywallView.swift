import SwiftUI
import StoreKit
import IdeaSpaceCore

/// Cross-feature contract: any feature that hits a Basic-tier cap presents this.
/// The signature `PaywallView()` is frozen; the body is not. Calm and honest —
/// an upsell, never a wall. It never blocks export or data access (design §8,
/// §10).
public struct PaywallView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    @State private var purchase = PurchaseModel()
    @State private var monthly: Product?
    @State private var annual: Product?
    @State private var isLoading = true
    @State private var purchasingID: String?
    @State private var didTrackView = false

    public init() {}

    public var body: some View {
        ScrollView {
            VStack(spacing: Theme.Spacing.l) {
                hero
                trialContext
                comparison
                productCards
                restoreAndFinePrint
            }
            .padding(Theme.Spacing.l)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.background)
        .overlay(alignment: .topTrailing) { closeButton }
        .task {
            if !didTrackView {
                env.analytics.track(.paywallViewed())
                didTrackView = true
            }
            await loadProducts()
        }
    }

    // MARK: - Hero

    private var hero: some View {
        VStack(spacing: Theme.Spacing.s) {
            Image(systemName: "sparkles")
                .font(.system(size: 46, weight: .semibold))
                .foregroundStyle(Theme.accent)
            Text("idea-space Pro")
                .font(Theme.Font.screenTitle)
                .foregroundStyle(Theme.primaryText)
            Text("Unlimited AI planning, unlimited projects, no ads.")
                .font(Theme.Font.callout)
                .foregroundStyle(Theme.secondaryText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, Theme.Spacing.xl)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Trial context

    private var trialContext: some View {
        Text(trialContextText)
            .font(Theme.Font.subheadline)
            .foregroundStyle(Theme.primaryText)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(Theme.Spacing.m)
            .frame(maxWidth: .infinity)
            .background(Theme.accentSoft, in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
    }

    private var trialContextText: String {
        switch env.entitlements.entitlement {
        case .trial(let endsAt):
            "You're on the full experience free until \(endsAt.formatted(date: .abbreviated, time: .omitted))."
        case .basic:
            "You're on Basic — keep it forever, or go Pro."
        case .pro:
            "You're on Pro — thanks for the support."
        }
    }

    // MARK: - Comparison table

    private var comparison: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            Grid(alignment: .leading, horizontalSpacing: Theme.Spacing.m, verticalSpacing: Theme.Spacing.s) {
                GridRow {
                    Text("")
                        .gridColumnAlignment(.leading)
                    Text("Basic")
                        .font(Theme.Font.caption)
                        .foregroundStyle(Theme.secondaryText)
                        .gridColumnAlignment(.center)
                    Text("Pro")
                        .font(Theme.Font.caption.weight(.semibold))
                        .foregroundStyle(Theme.accent)
                        .gridColumnAlignment(.center)
                }
                Divider().overlay(Theme.separator)
                featureRow("AI plans", basic: "3 / mo", pro: "Unlimited")
                featureRow("Active projects", basic: "3", pro: "Unlimited")
                featureRow("Ads", basic: "Yes", pro: "None")
                featureRow("Personalized coaching", basic: "—", pro: "Yes")
            }
            roadmapNote
        }
        .padding(Theme.Spacing.l)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
                .strokeBorder(Theme.separator, lineWidth: 1)
        )
    }

    @ViewBuilder
    private func featureRow(_ feature: String, basic: String, pro: String) -> some View {
        GridRow {
            Text(feature)
                .font(Theme.Font.subheadline)
                .foregroundStyle(Theme.primaryText)
            Text(basic)
                .font(Theme.Font.subheadline)
                .foregroundStyle(Theme.secondaryText)
            Text(pro)
                .font(Theme.Font.subheadline.weight(.semibold))
                .foregroundStyle(Theme.primaryText)
        }
    }

    private var roadmapNote: some View {
        HStack(alignment: .top, spacing: Theme.Spacing.s) {
            Image(systemName: "hourglass")
                .foregroundStyle(Theme.secondaryText)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: Theme.Spacing.xs) {
                    Text("Accountability buddy")
                        .font(Theme.Font.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.primaryText)
                    Text("ROADMAP")
                        .font(.system(.caption2, weight: .bold))
                        .foregroundStyle(Theme.accent)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Theme.accentSoft, in: Capsule())
                }
                Text("Share a project with a friend for milestone nudges. Coming in a future update — not included today.")
                    .font(Theme.Font.footnote)
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.top, Theme.Spacing.xs)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Product cards

    @ViewBuilder
    private var productCards: some View {
        VStack(spacing: Theme.Spacing.m) {
            if isLoading {
                ProgressView().padding(Theme.Spacing.m)
            } else if monthly == nil, annual == nil {
                Text("Pricing is unavailable right now. Please check your connection and try again.")
                    .font(Theme.Font.footnote)
                    .foregroundStyle(Theme.secondaryText)
                    .multilineTextAlignment(.center)
            } else {
                if let annual { productCard(annual, plan: "annual") }
                if let monthly { productCard(monthly, plan: "monthly") }
            }
        }
    }

    private func productCard(_ product: Product, plan: String) -> some View {
        let isAnnual = plan == "annual"
        let isBusy = purchasingID == product.id
        return Button {
            Task { await buy(product, plan: plan) }
        } label: {
            HStack(spacing: Theme.Spacing.m) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: Theme.Spacing.s) {
                        Text(isAnnual ? "Annual" : "Monthly")
                            .font(Theme.Font.headline)
                            .foregroundStyle(Theme.primaryText)
                        if isAnnual, let pct = savingsPercent {
                            Text("Save \(pct)%")
                                .font(.system(.caption2, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Theme.success, in: Capsule())
                        }
                    }
                    Text(subtitle(for: product, isAnnual: isAnnual))
                        .font(Theme.Font.footnote)
                        .foregroundStyle(Theme.secondaryText)
                }
                Spacer(minLength: Theme.Spacing.s)
                if isBusy {
                    ProgressView()
                } else {
                    Text(product.displayPrice)
                        .font(Theme.Font.headline)
                        .foregroundStyle(Theme.primaryText)
                        .monospacedDigit()
                }
            }
            .padding(Theme.Spacing.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
                    .strokeBorder(isAnnual ? Theme.accent : Theme.separator, lineWidth: isAnnual ? 2 : 1)
            )
        }
        .buttonStyle(.plain)
        .disabled(purchasingID != nil)
    }

    private func subtitle(for product: Product, isAnnual: Bool) -> String {
        guard isAnnual else { return "Billed monthly" }
        let perMonth = product.price / Decimal(12)
        return "\(perMonth.formatted(product.priceFormatStyle)) / month, billed annually"
    }

    private var savingsPercent: Int? {
        guard let monthly, let annual else { return nil }
        let yearAtMonthly = monthly.price * Decimal(12)
        guard yearAtMonthly > 0 else { return nil }
        let fraction = (yearAtMonthly - annual.price) / yearAtMonthly
        let pct = (NSDecimalNumber(decimal: fraction).doubleValue * 100).rounded()
        return pct > 0 ? Int(pct) : nil
    }

    // MARK: - Restore + fine print

    private var restoreAndFinePrint: some View {
        VStack(spacing: Theme.Spacing.s) {
            Button("Restore purchases") {
                Task { await restore() }
            }
            .font(Theme.Font.subheadline)
            .tint(Theme.accent)

            Text("Subscriptions auto-renew until cancelled. Manage or cancel anytime in Settings.")
                .font(Theme.Font.caption)
                .foregroundStyle(Theme.tertiaryText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, Theme.Spacing.s)
    }

    private var closeButton: some View {
        Button {
            dismiss()
        } label: {
            Image(systemName: "xmark.circle.fill")
                .font(.system(size: 28))
                .foregroundStyle(Theme.tertiaryText)
                .padding(Theme.Spacing.m)
        }
        .accessibilityLabel("Close")
    }

    // MARK: - Actions

    private func loadProducts() async {
        let list = await purchase.loadProducts()
        monthly = list.first { $0.id == EntitlementService.monthlyProductID }
        annual = list.first { $0.id == EntitlementService.annualProductID }
        isLoading = false
    }

    private func buy(_ product: Product, plan: String) async {
        purchasingID = product.id
        defer { purchasingID = nil }
        do {
            if try await purchase.purchase(product) {
                Haptics.success()
                env.analytics.track(.subscribed(plan: plan))
                await env.entitlements.refresh()
                dismiss()
            }
            // Pending / cancelled: stay put, no error noise (design §8).
        } catch {
            // Verification / StoreKit failure: quiet, the user can retry.
        }
    }

    private func restore() async {
        await purchase.restore()
        await env.entitlements.refresh()
        if env.entitlements.entitlement == .pro { dismiss() }
    }
}

#if DEBUG
#Preview("Paywall — light") {
    PaywallView()
        .environment(AppEnvironment.preview())
}

#Preview("Paywall — dark") {
    PaywallView()
        .environment(AppEnvironment.preview())
        .preferredColorScheme(.dark)
}
#endif
