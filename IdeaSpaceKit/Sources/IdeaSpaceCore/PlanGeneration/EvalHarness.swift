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
        // Founder-pain cases (2026-07-14): big, vague, or multi-month asks where
        // the single-call model hallucinated or drifted into minutiae. These
        // should classify complex and exercise the staged (four-call) pipeline.
        "start a podcast about home renovation, record and edit some episodes, get it onto the podcast apps, and slowly build up a small audience over the next few months",
        "turn the whole backyard into a proper vegetable garden this year with several raised beds, a drip irrigation system, a compost area, and maybe a small greenhouse",
        "start a little weekend business selling handmade birdhouses at the local farmers market, figure out the materials and pricing, sort out a booth, and actually get some customers",
    ]

    /// Assessment eval (v2 plan §W2): sparse captures a good assessor should
    /// question — each is missing the facts a plan would have to guess at. The
    /// first is the founder repro: a title-only idea that drew no questions
    /// on device until PlanContextGate forced them. The founder round
    /// (2026-07-19) added the four bare titles whose plans must read as
    /// decision-first templates — they must all draw questions AND (once "Just
    /// draft it" is chosen) produce a sparse plan with no effort, no invented
    /// numbers, and generic materials.
    public static let founderSparseTitles: [String] = [
        "Hang an address sign",
        "Build a bookshelf",
        "Fix the squeaky door",
        "Plant a herb garden",
    ]

    public static let sparseAssessmentIdeas: [String] = [
        "Paint the door",
        "fix the thing in the garage",
        "make the backyard nicer somehow",
        "build some kind of storage for the kids' stuff",
        "do something about the hall closet",
    ] + founderSparseTitles

    /// Assessment eval: rich captures that must pass as sufficient — they carry
    /// dimensions, current state, budget, or deadline, so questions would nag.
    public static let richAssessmentIdeas: [String] = [
        "Paint the 12x14 ft bedroom the dark green we picked (Behr Vine Leaf); walls are beige and in good shape, ceiling and trim stay white, want it done before the in-laws visit on the 24th, budget about $150",
        "build three 4ft x 8ft cedar raised garden beds about 18 inches tall along the south fence, soil delivery already booked for Saturday, total budget $400",
        "Replace the dripping kitchen faucet with the Delta single-handle model I already bought; standard 3-hole stainless sink, the shutoff valves under the sink work fine",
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

    /// Runs `generator.assessContext` over the sparse and rich assessment
    /// fixtures and returns a Markdown grading sheet. Same contract as `run`:
    /// never throws, one section per fixture with failures noted inline.
    public static func runAssessment(
        generator: any PlanGenerating,
        sparse: [String] = EvalFixtures.sparseAssessmentIdeas,
        rich: [String] = EvalFixtures.richAssessmentIdeas
    ) async -> String {
        var out = ""
        out += "# idea-space assessment eval sheet\n\n"
        out += "Engine: `\(generator.origin.rawValue)` · available: \(generator.isAvailable) · \(sparse.count) sparse + \(rich.count) rich\n\n"
        out += "Ship bar: every sparse idea draws 1-3 concrete questions (no \"tell me more\"); every rich idea passes as sufficient.\n\n"

        var index = 0
        for (ideas, expectation) in [(sparse, "should ask questions"), (rich, "should be sufficient")] {
            for idea in ideas {
                index += 1
                out += "---\n\n"
                out += "## \(index). \(sectionTitle(idea)) — expected: \(expectation)\n\n"
                out += "> \(idea.replacingOccurrences(of: "\n", with: " "))\n\n"

                let context = IdeaContext(text: idea, domainTag: "diy")
                do {
                    let assessment = try await generator.assessContext(for: context)
                    out += "**Sufficient:** \(assessment.isSufficient)\n\n"
                    for question in assessment.questions {
                        var line = "- Q: \(question.prompt)"
                        if let placeholder = question.placeholder { line += " _(e.g. \(placeholder))_" }
                        out += line + "\n"
                    }
                    if !assessment.questions.isEmpty { out += "\n" }
                } catch {
                    out += "_Assessment failed: \(error)_\n\n"
                }

                out += "Verdict correct? \n\n"
                out += "Questions concrete? \n\n"
            }
        }
        return out
    }

    private static func render(_ draft: PlanDraft) -> String {
        var out = ""
        out += "**Plan:** \(draft.title)  \n"
        out += "**Complexity:** \(draft.complexity.rawValue) · confidence \(String(format: "%.2f", draft.confidence))\n\n"

        // Per-milestone step counts make the staged pipeline gradeable at a
        // glance: a complex plan should read as three phases with a small,
        // high-level 2–6 steps each, not one giant list or a pile of minutiae.
        let stepCounts = draft.milestones.map(\.steps.count)
        let countsDesc = stepCounts.map(String.init).joined(separator: ", ")
        out += "**Structure:** \(draft.milestones.count) milestone(s) · steps per milestone: \(countsDesc) · \(stepCounts.reduce(0, +)) total\n\n"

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
