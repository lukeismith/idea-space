import Foundation

// Week-4 ship-bar harness (design §5.3). Runs the active generator over a fixed
// set of real DIY ideas and renders a Markdown grading sheet for manual review.
// Ship bar: at least 8 of 10 plans the founder would genuinely execute with at
// most minor edits. The same fixtures double as prompt-regression tests.

public enum EvalFixtures {
    /// ~20 real-flavored DIY ideas: varied length and messiness, several written
    /// the way a voice capture transcribes (run-ons, filler, no punctuation).
    public static let ideas: [String] = [
        "Paint the bedroom wall the dark green color we picked",
        "build some raised garden beds for the backyard maybe three of them along the fence",
        "the back fence is leaning pretty bad after the storm need to fix or replace a couple posts",
        "Redo the whole hall bathroom - new vanity, retile the shower, paint, maybe move the towel bar",
        "hang the floating shelves in the office",
        "um so I want to organize the garage, get some shelving up on the walls and clear out all the boxes so I can actually park in there",
        "Replace the kitchen faucet, the old one drips",
        "Build a workbench for the garage with a pegboard for tools",
        "fix the squeaky stair, third one from the bottom",
        "install a smart thermostat",
        "Weatherstrip the front and back doors before winter, there's a draft",
        "Repaint the front porch and fix the loose railing so it's not wobbly",
        "convert the spare closet into a little reading nook with a bench and shelves",
        "mount the tv on the living room wall and hide the cables in the wall",
        "regrout the kitchen backsplash it's looking really grimy and cracked in places",
        "Build a raised planter box and a trellis for the tomatoes this spring",
        "seal the driveway cracks and reseal the whole thing",
        "put up a gallery wall in the stairwell with all the framed photos in the closet",
        "the gutters are clogged again and one section is pulling away from the house, need to clean them and re-secure that piece",
        "Refinish the old dresser I got at the flea market, sand it down and stain it",
    ]
}

public enum EvalRunner {
    /// Runs `generator` over `fixtures` and returns a Markdown grading sheet with
    /// one section per idea. Never throws: a per-idea failure is noted inline so
    /// the sheet always has one section per fixture.
    public static func run(generator: any PlanGenerating, fixtures: [String]) async -> String {
        var out = ""
        out += "# idea-space plan eval sheet\n\n"
        out += "Engine: `\(generator.origin.rawValue)` · available: \(generator.isAvailable) · \(fixtures.count) ideas\n\n"
        out += "Ship bar: at least 8 of 10 plans you would genuinely execute with at most minor edits.\n\n"

        for (index, idea) in fixtures.enumerated() {
            out += "---\n\n"
            out += "## \(index + 1). \(sectionTitle(idea))\n\n"
            out += "> \(idea.replacingOccurrences(of: "\n", with: " "))\n\n"

            let context = IdeaContext(text: idea, domainTag: "diy")
            do {
                let complexity = try await generator.estimateComplexity(for: context)
                let draft = DraftValidator.validate(
                    try await generator.generatePlan(for: context, complexity: complexity)
                )
                out += render(draft)
            } catch {
                out += "_Generation failed: \(error)_\n\n"
            }

            out += "Would execute? \n\n"
            out += "Edits needed: \n\n"
        }
        return out
    }

    private static func render(_ draft: PlanDraft) -> String {
        var out = ""
        out += "**Plan:** \(draft.title)  \n"
        out += "**Complexity:** \(draft.complexity.rawValue) · confidence \(String(format: "%.2f", draft.confidence))\n\n"

        let isFlat = draft.milestones.count == 1 && (draft.milestones.first?.title.isEmpty ?? true)
        for milestone in draft.milestones {
            if !isFlat, !milestone.title.isEmpty {
                out += "### \(milestone.title)\n\n"
            }
            for step in milestone.steps {
                var line = "- [ ] \(step.title)"
                if let minutes = step.effortMinutes { line += " (~\(minutes) min)" }
                out += line + "\n"
                if let detail = step.detail, !detail.isEmpty {
                    out += "  - \(detail)\n"
                }
            }
            out += "\n"
        }

        if !draft.materials.isEmpty {
            out += "**Materials & tools**\n\n"
            for material in draft.materials { out += "- \(material)\n" }
            out += "\n"
        }
        return out
    }

    private static func sectionTitle(_ idea: String) -> String {
        let firstLine = idea.split(whereSeparator: \.isNewline).first.map(String.init) ?? idea
        let trimmed = firstLine.trimmingCharacters(in: .whitespaces)
        return trimmed.count <= 60 ? trimmed : String(trimmed.prefix(57)) + "…"
    }
}
