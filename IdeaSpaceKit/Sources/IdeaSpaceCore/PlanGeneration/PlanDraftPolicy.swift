import Foundation

/// Deterministic post-validation policy applied to every generated draft, in
/// code rather than merely prompted, so the founder rubric holds no matter what
/// the model returned or which backend produced it (founder round, 2026-07-19).
///
/// It enforces three deterministic sparse rules — a sparse plan is one where the
/// clarification gate fired and the user answered nothing (see
/// `PlanContextGate.isSparse`):
///
/// 1. NO per-step effort estimate. The AI is offering a rough template with as
///    few assumptions as possible; invented minutes on every step are exactly
///    the false precision the rubric forbids (§2).
/// 2. NO guessed specific PART in the materials list (§3). The founder's repro
///    committed "mounting brackets, anchors" from a bare title; the small model
///    still dumps the fastener OPTIONS it enumerates inside decision steps into
///    the materials list. A sparse materials list must stay generic categories
///    ("mounting hardware", "the main material"), so any entry naming a specific
///    part/fastener or carrying a specific size (a digit) is dropped. Generic
///    entries survive untouched.
/// 3. A DECISION-FIRST opening (§1). The plan must teach the user what to decide
///    before committing to a method. The prompt asks for this, but the small
///    model sometimes writes a confident procedure that quietly assumes the
///    method (e.g. jumping straight to "lubricate the hinges" for "Fix the
///    squeaky door"). When NO early step is a decision, a single generic decision
///    step is prepended — content-free (it names no specific), so it enforces the
///    scaffold without inventing anything. A no-op when the model already led
///    with a decision.
///
/// All three are prompted first (see `PromptBuilder`'s sparse scaffold) and
/// enforced here in code as the foolproof backstop, because non-greedy sampling
/// on the small model slips otherwise. Rich-context plans keep their estimates
/// and specifics, so the policy is gated on `isSparse` and is a no-op otherwise.
///
/// Applied AFTER `DraftValidator` in every generator's `generatePlan` path
/// (on-device simple + staged, and every cloud backend), so the app inherits it
/// with no call-site logic.
public enum PlanDraftPolicy {
    /// Returns `draft` unchanged when the context is not sparse; otherwise strips
    /// per-step effort and any guessed-specific material, and guarantees a
    /// decision-first opening.
    public static func applySparsePolicy(_ draft: PlanDraft, for idea: IdeaContext) -> PlanDraft {
        guard PlanContextGate.isSparse(idea) else { return draft }
        return ensuringDecisionFirstOpening(sanitizingSparseMaterials(strippingEffort(draft)))
    }

    /// Pure helper (unit-tested directly): drops `effortMinutes` on every step of
    /// every milestone, leaving all other fields untouched.
    static func strippingEffort(_ draft: PlanDraft) -> PlanDraft {
        var result = draft
        result.milestones = draft.milestones.map { milestone in
            var kept = milestone
            kept.steps = milestone.steps.map { step in
                var keptStep = step
                keptStep.effortMinutes = nil
                return keptStep
            }
            return kept
        }
        return result
    }

    /// Specific parts / attributes a sparse materials list must never commit to
    /// (rubric §3): the founder's cited examples plus their close fastener family.
    /// Matched case-insensitively as a substring.
    static let sparseSpecificMaterialTokens = [
        "bracket", "anchor", "screw", "nail", "dowel",
        "weatherproof", "weather-resistant", "weather resistant",
    ]

    /// Pure helper: drops any materials entry that names a specific part/fastener
    /// or carries a digit (a specific size/quantity), keeping generic categories.
    static func sanitizingSparseMaterials(_ draft: PlanDraft) -> PlanDraft {
        var result = draft
        result.materials = draft.materials.filter { material in
            let lower = material.lowercased()
            if sparseSpecificMaterialTokens.contains(where: { lower.contains($0) }) { return false }
            if material.contains(where: \.isNumber) { return false }
            return true
        }
        return result
    }

    /// How many leading steps count as "the opening" for the decision-first rule.
    static let decisionOpeningWindow = 3

    /// The generic decision step prepended when the model led with none. Names no
    /// specific — it only tells the user to settle the big choices first — so it
    /// enforces rubric §1 without inventing anything.
    static let genericDecisionStep = DraftStep(
        title: "Decide your overall approach before starting",
        detail: "Settle the big choices this project hinges on — what to make, fix, or buy, and how — before committing to any specific method or materials."
    )

    /// A step reads as a decision when its title opens with a decision verb or it
    /// otherwise talks about choosing/deciding — the same heuristic the eval judges by.
    static func isDecisionShaped(_ step: DraftStep) -> Bool {
        let title = step.title.lowercased()
        if ["choose", "decide", "pick", "select"].contains(where: { title.hasPrefix($0) }) { return true }
        let detail = (step.detail ?? "").lowercased()
        return ["decide", "choose"].contains(where: { title.contains($0) || detail.contains($0) })
    }

    /// Pure helper: guarantees an early decision step. If one of the first
    /// `decisionOpeningWindow` flattened steps is already decision-shaped, the
    /// draft is returned unchanged; otherwise a generic decision step is prepended
    /// to the first milestone (or seeds a milestone if somehow empty).
    static func ensuringDecisionFirstOpening(_ draft: PlanDraft) -> PlanDraft {
        let opening = draft.milestones.flatMap(\.steps).prefix(decisionOpeningWindow)
        if opening.contains(where: isDecisionShaped) { return draft }

        var result = draft
        if result.milestones.isEmpty {
            result.milestones = [DraftMilestone(title: "", steps: [genericDecisionStep])]
        } else {
            result.milestones[0].steps.insert(genericDecisionStep, at: 0)
        }
        return result
    }
}
