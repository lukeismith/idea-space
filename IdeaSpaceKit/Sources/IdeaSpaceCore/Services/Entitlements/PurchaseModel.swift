import Foundation
import StoreKit

// Thin, UI-facing StoreKit 2 wrapper for the paywall (design §8.1). StoreKit 2
// is cross-platform, so this compiles on macOS for `swift test` as-is. It owns
// no resolution logic — after a purchase or restore it just asks the
// entitlement provider to re-read.

@MainActor
@Observable
public final class PurchaseModel {
    public private(set) var products: [Product] = []

    private let productIDs: Set<String>
    private let entitlements: (any EntitlementProviding)?

    public init(
        productIDs: Set<String> = EntitlementService.productIDs,
        entitlements: (any EntitlementProviding)? = nil
    ) {
        self.productIDs = productIDs
        self.entitlements = entitlements
    }

    /// Loads the two Pro products, cheapest first. Returns [] on failure.
    @discardableResult
    public func loadProducts() async -> [Product] {
        do {
            products = try await Product.products(for: productIDs).sorted { $0.price < $1.price }
        } catch {
            products = []
        }
        return products
    }

    /// True only for a verified, finished purchase; false for pending/cancelled.
    public func purchase(_ product: Product) async throws -> Bool {
        switch try await product.purchase() {
        case .success(let verification):
            let transaction = try verified(verification)
            await transaction.finish()
            await entitlements?.refresh()
            return true
        case .pending, .userCancelled:
            return false
        @unknown default:
            return false
        }
    }

    public func restore() async {
        try? await AppStore.sync()
        await entitlements?.refresh()
    }

    private func verified<T>(_ result: VerificationResult<T>) throws -> T {
        switch result {
        case .unverified(_, let error): throw error
        case .verified(let safe): return safe
        }
    }
}
