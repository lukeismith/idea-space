import Foundation

/// Pure, side-effect-free selection of the fallback chain (contract v4). The
/// composition root passes the full candidate list in priority order — the
/// convention is `[claude, openAI, gemini, grok, pcc, onDevice, template]` — and
/// a `ModelBackendPreference`; the router returns the ordered list of generators
/// to try, best-first.
///
/// Rules (all tested in `ModelRouterTests`):
/// - Only `isAvailable` backend generators survive; progressive fallback is
///   never lost.
/// - `.automatic` keeps the given priority order.
/// - A pinned preference (`.onDevice` / `.claude` / `.openAI` / `.gemini` /
///   `.grok`) floats that backend to the front when it is available, then keeps
///   the rest in priority order; a pinned-but-unavailable backend degrades
///   silently to automatic order.
/// - Template-origin generators (the deterministic floor) always sort last and
///   are never dropped — even if one somehow reports unavailable.
public enum ModelRouter {
    public static func chain(
        from generators: [any PlanGenerating],
        preference: ModelBackendPreference
    ) -> [any PlanGenerating] {
        // The template floor is exempt from the availability filter and always
        // sorts last, preserving its relative order.
        let templates = generators.filter { $0.origin == .template }
        let backends = generators.filter { $0.origin != .template }

        // Availability filter preserves the input priority order.
        var available = backends.filter { $0.isAvailable }

        // Pin the preferred backend to the front when it survived the filter.
        if let pinned = pinnedBackendID(for: preference),
           let index = available.firstIndex(where: { $0.backendID == pinned }) {
            let chosen = available.remove(at: index)
            available.insert(chosen, at: 0)
        }
        // A pinned-but-unavailable backend leaves `available` in automatic order.

        return available + templates
    }

    /// `.automatic` pins nothing; every concrete preference maps to its backend
    /// id. `privateCloudCompute` is intentionally unpinnable (absent from
    /// `ModelBackendPreference`).
    private static func pinnedBackendID(for preference: ModelBackendPreference) -> ModelBackendID? {
        switch preference {
        case .automatic: return nil
        case .onDevice: return .onDevice
        case .claude: return .claude
        case .openAI: return .openAI
        case .gemini: return .gemini
        case .grok: return .grok
        }
    }
}
