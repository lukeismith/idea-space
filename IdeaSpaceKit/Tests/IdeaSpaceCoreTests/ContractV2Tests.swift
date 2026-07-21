import Foundation
import Testing
@testable import IdeaSpaceCore

// A conformer that opts out of assessContext entirely, proving the protocol
// extension default keeps TemplatePlanGenerator-style generators compiling
// and never blocking the draft path.
private struct MinimalGenerator: PlanGenerating {
    let origin: PlanOrigin = .template
    let isAvailable = true
    func estimateComplexity(for idea: IdeaContext) async throws -> Complexity { .simple }
    func generatePlan(for idea: IdeaContext, complexity: Complexity) async throws -> PlanDraft {
        PlanDraft(title: "t", complexity: .simple,
                  milestones: [DraftMilestone(title: "", steps: [DraftStep(title: "s")])],
                  origin: .template)
    }
}

@Suite("Plan generator contract v2")
struct ContractV2Tests {

    @Test("PlanAssessment caps questions at three, keeping the first three")
    func assessmentQuestionCap() {
        let questions = (1...5).map { ClarifyingQuestion(prompt: "Q\($0)") }
        let assessment = PlanAssessment(isSufficient: false, questions: questions)
        #expect(assessment.questions.count == 3)
        #expect(assessment.questions.map(\.prompt) == ["Q1", "Q2", "Q3"])
    }

    @Test("PlanAssessment keeps zero to three questions untouched")
    func assessmentUnderCap() {
        #expect(PlanAssessment(isSufficient: true, questions: []).questions.isEmpty)
        let two = [ClarifyingQuestion(prompt: "a"), ClarifyingQuestion(prompt: "b")]
        #expect(PlanAssessment(isSufficient: false, questions: two).questions.count == 2)
    }

    @Test("ClarifyingQuestion is Identifiable with unique ids and round-trips through Codable")
    func clarifyingQuestionCodable() throws {
        let question = ClarifyingQuestion(prompt: "How big is the wall?", placeholder: "10x12 ft")
        #expect(question.id != ClarifyingQuestion(prompt: "How big is the wall?").id)

        let decoded = try JSONDecoder().decode(
            ClarifyingQuestion.self, from: JSONEncoder().encode(question)
        )
        #expect(decoded == question)

        let bare = ClarifyingQuestion(prompt: "Budget?")
        #expect(bare.placeholder == nil)
    }

    @Test("Clarification round-trips through Codable")
    func clarificationCodable() throws {
        let clarification = Clarification(question: "Budget?", answer: "$200")
        let decoded = try JSONDecoder().decode(
            Clarification.self, from: JSONEncoder().encode(clarification)
        )
        #expect(decoded == clarification)
    }

    @Test("IdeaContext defaults to no clarifications and the v1 init stays source-compatible")
    func ideaContextClarificationsDefault() {
        // v1 call shape — must keep compiling untouched.
        let v1 = IdeaContext(text: "paint the wall", transcript: nil, domainTag: "diy")
        #expect(v1.clarifications.isEmpty)

        let v2 = IdeaContext(
            text: "paint the wall",
            clarifications: [Clarification(question: "Color?", answer: "dark green")]
        )
        #expect(v2.clarifications.count == 1)
    }

    @Test("Generators without an assessor default to sufficient with no questions")
    func defaultAssessContext() async throws {
        let assessment = try await MinimalGenerator().assessContext(
            for: IdeaContext(text: "fix the thing")
        )
        #expect(assessment.isSufficient)
        #expect(assessment.questions.isEmpty)
    }

    @Test("A generator without the v3 progress variant emits exactly one stage and forwards to its v1 generatePlan")
    func defaultProgressSingleStage() async throws {
        // MinimalGenerator implements only the v1 `generatePlan(for:complexity:)`,
        // so the contract's defaulted progress variant must report one stage and
        // forward. (StageRecorder lives in StagedGenerationTests.swift.)
        let recorder = StageRecorder()
        let draft = try await MinimalGenerator().generatePlan(
            for: IdeaContext(text: "fix the thing"),
            complexity: .simple,
            onProgress: recorder.handler
        )
        // Forwarded to MinimalGenerator's own v1 output (title "t").
        #expect(draft.title == "t")
        let stages = recorder.snapshot()
        #expect(stages.count == 1)
        #expect(stages[0].stageIndex == 1)
        #expect(stages[0].stageCount == 1)
    }
}

@Suite("Analytics v2 events")
struct AnalyticsV2EventTests {

    @Test("planAssessed carries sufficiency and question count, no content")
    func planAssessed() {
        let event = AnalyticsEvent.planAssessed(sufficient: false, questionCount: 2)
        #expect(event.name == "plan_assessed")
        #expect(event.properties == ["sufficient": "false", "question_count": "2"])
    }

    @Test("planClarified carries the answered count only")
    func planClarified() {
        let event = AnalyticsEvent.planClarified(answeredCount: 3)
        #expect(event.name == "plan_clarified")
        #expect(event.properties == ["answered_count": "3"])
    }
}
