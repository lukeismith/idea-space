import Foundation
import Testing
@testable import IdeaSpaceCore

@Suite("Template library")
struct TemplateTests {
    static let expectedIDs: Set<String> = [
        "paint-a-room", "build-raised-garden-beds", "bathroom-refresh", "fence-repair",
        "garage-organization", "tile-a-backsplash", "build-a-workbench", "install-floating-shelves",
        "lay-laminate-flooring", "pressure-wash-exterior", "set-up-composting", "declutter-a-room",
        "hang-a-gallery-wall", "install-smart-thermostat",
    ]

    /// The 14 shipped templates, ignoring any foreign JSON that other targets bundle.
    var shipped: [PlanTemplate] {
        TemplateStore.shared.all().filter { Self.expectedIDs.contains($0.id) }
    }

    // MARK: JSON integrity

    @Test("All fourteen templates decode from the bundle")
    func allDecode() {
        let ids = Set(TemplateStore.shared.all().map(\.id))
        #expect(Self.expectedIDs.isSubset(of: ids))
        #expect(shipped.count == 14)
    }

    @Test("Every template is well-formed")
    func wellFormed() {
        for template in shipped {
            #expect(!template.title.isEmpty)
            #expect(!template.keywords.isEmpty, "\(template.id) has no keywords")
            #expect(!template.materials.isEmpty, "\(template.id) has no materials")
            #expect(template.stepCount >= 5, "\(template.id) has only \(template.stepCount) steps")
            for step in template.milestones.flatMap(\.steps) {
                #expect(!step.title.isEmpty, "\(template.id) has an empty step title")
            }
        }
    }

    @Test("Simple templates are one unnamed milestone; complex are 2–5 named milestones")
    func shapeMatchesComplexity() {
        for template in shipped {
            switch template.complexity {
            case .simple:
                #expect(template.milestones.count == 1, "\(template.id) simple but \(template.milestones.count) milestones")
                #expect(template.milestones.first?.title.isEmpty == true, "\(template.id) simple milestone should be unnamed")
                #expect((5...15).contains(template.stepCount), "\(template.id) has \(template.stepCount) steps")
            case .complex:
                #expect((2...5).contains(template.milestones.count), "\(template.id) complex with \(template.milestones.count) milestones")
                #expect(template.milestones.allSatisfy { !$0.title.isEmpty }, "\(template.id) has an unnamed milestone")
            }
        }
    }

    @Test("Every template's first step is an implementation intention with a time cue")
    func firstStepHasTimeCue() {
        let cues = ["today", "tonight", "this week", "this weekend", "this morning", "this evening"]
        for template in shipped {
            let firstTitle = template.milestones.first?.steps.first?.title.lowercased() ?? ""
            #expect(cues.contains { firstTitle.contains($0) }, "\(template.id) first step lacks a time cue")
        }
    }

    // MARK: Matching

    @Test("A paint idea matches the paint template first")
    func paintMatchesFirst() {
        let matches = TemplateEngine.match(context: IdeaContext(text: "paint my bedroom a new color"))
        #expect(matches.first?.template.id == "paint-a-room")
        #expect((matches.first?.score ?? 0) >= TemplatePlanGenerator.matchThreshold)
    }

    @Test("Matching reads transcript and caption too")
    func matchesAcrossFields() {
        let ctx = IdeaContext(text: "", transcript: "I should build a workbench in the garage", photoCaption: nil)
        #expect(TemplateEngine.match(context: ctx).first?.template.id == "build-a-workbench")
    }

    @Test("Search ranks by relevance and handles empty / miss queries")
    func search() {
        let store = TemplateStore.shared
        #expect(store.search(query: "paint").first?.id == "paint-a-room")
        #expect(store.search(query: "   ").count == store.all().count)
        #expect(store.search(query: "quantumchromodynamics").isEmpty)
    }

    // MARK: Complexity heuristic

    @Test("A full renovation reads as complex")
    func renovationIsComplex() async throws {
        let complexity = try await TemplatePlanGenerator().estimateComplexity(
            for: IdeaContext(text: "my kitchen needs a full renovation")
        )
        #expect(complexity == .complex)
    }

    @Test("A short unmatched idea reads as simple")
    func shortIdeaIsSimple() async throws {
        let complexity = try await TemplatePlanGenerator().estimateComplexity(
            for: IdeaContext(text: "sketch a logo idea")
        )
        #expect(complexity == .simple)
    }

    @Test("Two rooms mentioned (no template match) reads as complex via the heuristic")
    func multiRoomIsComplex() async throws {
        // No template keyword covers recessed lighting, so the heuristic runs and
        // the two distinct room words push it to complex.
        let complexity = try await TemplatePlanGenerator().estimateComplexity(
            for: IdeaContext(text: "add recessed lighting in the basement and the attic")
        )
        #expect(complexity == .complex)
    }

    // MARK: Generation

    @Test("A strong match instantiates the template with high confidence")
    func strongMatchGeneratesTemplate() async throws {
        let gen = TemplatePlanGenerator()
        let ctx = IdeaContext(text: "I want to build raised garden beds for vegetables")
        let complexity = try await gen.estimateComplexity(for: ctx)
        #expect(complexity == .complex)
        let draft = try await gen.generatePlan(for: ctx, complexity: complexity)
        #expect(draft.title == "Build Raised Garden Beds")
        #expect(draft.origin == .template)
        #expect(draft.milestones.count >= 2)
        #expect(!draft.materials.isEmpty)
        #expect(draft.confidence >= TemplatePlanGenerator.strongMatchThreshold)
    }

    @Test("A loose match keeps the idea's own title and its score as confidence")
    func looseMatchKeepsIdeaTitle() async throws {
        let gen = TemplatePlanGenerator()
        let ctx = IdeaContext(text: "install a thermostat")
        let draft = try await gen.generatePlan(
            for: ctx,
            complexity: try await gen.estimateComplexity(for: ctx)
        )
        #expect(draft.title == "install a thermostat")
        #expect(draft.confidence >= TemplatePlanGenerator.matchThreshold)
        #expect(draft.confidence < TemplatePlanGenerator.strongMatchThreshold)
        #expect(!(draft.milestones.first?.steps.isEmpty ?? true))
    }

    @Test("A below-threshold idea still produces a non-empty starter draft")
    func belowThresholdStillDrafts() async throws {
        let gen = TemplatePlanGenerator()
        let ctx = IdeaContext(text: "write a science fiction novel about space pirates")
        let draft = try await gen.generatePlan(
            for: ctx,
            complexity: try await gen.estimateComplexity(for: ctx)
        )
        #expect(draft.origin == .template)
        #expect(draft.confidence == TemplatePlanGenerator.genericConfidence)
        #expect(draft.milestones.count == 1)
        #expect((draft.milestones.first?.steps.count ?? 0) >= 4)
        #expect(draft.title.contains("novel"))
    }

    @Test("The generator is always available")
    func alwaysAvailable() {
        #expect(TemplatePlanGenerator().isAvailable)
        #expect(TemplatePlanGenerator().origin == .template)
    }

    // MARK: Instantiation fidelity

    @Test("Instantiate maps milestones, steps, and materials faithfully")
    func instantiateFaithful() {
        let template = PlanTemplate(
            id: "t", title: "Test Template", keywords: ["k"], domainTag: "diy", complexity: .complex,
            milestones: [
                TemplateMilestone(title: "M1", steps: [
                    TemplateStep(title: "S1", detail: "D1", effortMinutes: 15),
                    TemplateStep(title: "S2", detail: nil, effortMinutes: nil),
                ]),
                TemplateMilestone(title: "M2", steps: [TemplateStep(title: "S3", effortMinutes: 30)]),
            ],
            materials: ["Hammer", "Nails"]
        )
        let draft = TemplateEngine.instantiate(template)

        #expect(draft.title == "Test Template")
        #expect(draft.origin == .template)
        #expect(draft.confidence == 1.0)
        #expect(draft.complexity == .complex)
        #expect(draft.materials == ["Hammer", "Nails"])
        #expect(draft.milestones.map(\.title) == ["M1", "M2"])
        #expect(draft.milestones[0].steps.map(\.title) == ["S1", "S2"])
        #expect(draft.milestones[0].steps[0].detail == "D1")
        #expect(draft.milestones[0].steps[0].effortMinutes == 15)
        #expect(draft.milestones[0].steps[1].detail == nil)
        #expect(draft.milestones[0].steps[1].effortMinutes == nil)
        #expect(draft.milestones[1].steps.map(\.title) == ["S3"])
    }

    @Test("Instantiate can override title and confidence for a loose match")
    func instantiateOverrides() {
        let template = shipped.first { $0.id == "paint-a-room" }!
        let draft = TemplateEngine.instantiate(template, title: "Repaint the hallway", confidence: 0.42)
        #expect(draft.title == "Repaint the hallway")
        #expect(draft.confidence == 0.42)
        #expect(draft.origin == .template)
        #expect(draft.materials == template.materials)
        #expect(draft.milestones.first?.steps.count == template.milestones.first?.steps.count)
    }
}
