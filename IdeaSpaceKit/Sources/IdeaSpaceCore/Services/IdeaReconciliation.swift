import Foundation
import SwiftData

/// One-shot data reconciliation run on board appearance (founder direction
/// 2026-07-13): the Archived section merged into Someday, so legacy
/// `.archived` ideas flip to `.someday`. Idempotent and cheap — a no-op
/// fetch once no archived rows remain.
public enum IdeaReconciliation {
    @MainActor
    public static func reconcile(context: ModelContext) {
        let archivedRaw = IdeaStatus.archived.rawValue
        let descriptor = FetchDescriptor<Idea>(
            predicate: #Predicate { $0.statusRaw == archivedRaw }
        )
        guard let archived = try? context.fetch(descriptor), !archived.isEmpty else { return }
        for idea in archived {
            idea.status = .someday
        }
        try? context.save()
    }
}
