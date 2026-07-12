import Foundation

// Pure sanitizer applied to any PlanDraft before it reaches the store or the
// eval sheet. Guided generation constrains counts, but a template or a slightly
// off model response can still violate the shape rules in the contract
// (§5.1): flat checklist == a single milestone with an empty title; complex ==
// 2-5 milestones. This enforces those invariants deterministically.
public enum DraftValidator {
    private static let maxMilestones = 5
    private static let maxStepsPerMilestone = 15
    private static let emptyStepFallback = "Define the first concrete step"

    public static func validate(_ draft: PlanDraft) -> PlanDraft {
        var result = draft
        result.title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)

        var milestones: [DraftMilestone] = []
        for milestone in draft.milestones {
            let steps = cleanSteps(milestone.steps)
            guard !steps.isEmpty else { continue }        // drop empty milestones
            var kept = milestone
            kept.title = milestone.title.trimmingCharacters(in: .whitespacesAndNewlines)
            kept.steps = steps
            milestones.append(kept)
        }

        if milestones.count > maxMilestones {
            milestones = Array(milestones.prefix(maxMilestones))
        }

        // Ensure >= 1 step overall.
        if milestones.isEmpty {
            milestones = [DraftMilestone(title: "", steps: [DraftStep(title: emptyStepFallback)])]
        }

        // A single milestone is always a flat checklist: force its title empty
        // (collapses a "complex" draft that produced only one milestone).
        if milestones.count == 1 {
            milestones[0].title = ""
        }

        // Multi-milestone drafts render titles as section headers — name any
        // the generator left blank.
        if milestones.count > 1 {
            for index in milestones.indices where milestones[index].title.isEmpty {
                milestones[index].title = "Phase \(index + 1)"
            }
        }

        result.milestones = milestones
        // Complexity follows the final structure, never the incoming claim.
        result.complexity = milestones.count == 1 ? .simple : .complex
        result.materials = draft.materials
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return result
    }

    private static func cleanSteps(_ steps: [DraftStep]) -> [DraftStep] {
        var cleaned: [DraftStep] = []
        for step in steps {
            let title = step.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { continue }
            var kept = step
            kept.title = title
            if let detail = step.detail?.trimmingCharacters(in: .whitespacesAndNewlines) {
                kept.detail = detail.isEmpty ? nil : detail
            }
            cleaned.append(kept)
            if cleaned.count == maxStepsPerMilestone { break }
        }
        return cleaned
    }
}
