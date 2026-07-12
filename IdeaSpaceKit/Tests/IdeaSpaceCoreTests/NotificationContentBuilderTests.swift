import Foundation
import Testing
@testable import IdeaSpaceCore

@Suite("NotificationContentBuilder")
struct NotificationContentBuilderTests {

    @Test("Coach action copy uses the project-scoped 'First up for' register")
    func coachActionWithProject() {
        let content = NotificationContentBuilder.content(
            tone: .coach, actionTitle: "Buy post mix", projectTitle: "Fix the fence"
        )
        #expect(content.title == "Your next step")
        #expect(content.body == "First up for 'Fix the fence': Buy post mix")
    }

    @Test("Action copy without a project drops the project clause")
    func actionWithoutProject() {
        let content = NotificationContentBuilder.content(
            tone: .coach, actionTitle: "Buy post mix", projectTitle: nil
        )
        #expect(content.body == "First up: Buy post mix")
    }

    @Test("Each tone yields a distinct title and a distinct generic nudge")
    func tonesAreDistinct() {
        let generics = Tone.allCases.map {
            NotificationContentBuilder.content(tone: $0, actionTitle: nil, projectTitle: nil)
        }
        let titles = Set(generics.map(\.title))
        let bodies = Set(generics.map(\.body))
        #expect(titles.count == Tone.allCases.count)
        #expect(bodies.count == Tone.allCases.count)
        for content in generics {
            #expect(!content.body.isEmpty)
        }
    }

    @Test("All four tones produce action copy that names the action and project")
    func allTonesActionCopy() {
        for tone in Tone.allCases {
            let content = NotificationContentBuilder.content(
                tone: tone, actionTitle: "Sand the rails", projectTitle: "Deck refresh"
            )
            #expect(content.body.contains("Sand the rails"))
            #expect(content.body.contains("Deck refresh"))
        }
    }

    @Test("Body is capped near the 120-char limit")
    func bodyIsCapped() {
        let longAction = String(repeating: "wide plank sanding ", count: 40)  // ~760 chars
        let content = NotificationContentBuilder.content(
            tone: .cheerleader, actionTitle: longAction, projectTitle: "Deck"
        )
        #expect(content.body.count <= NotificationContentBuilder.bodyCharacterLimit)
        #expect(content.body.hasSuffix("…"))
    }

    @Test("Blank action title falls back to the generic nudge")
    func blankActionFallsBack() {
        let blank = NotificationContentBuilder.content(tone: .coach, actionTitle: "   ", projectTitle: "x")
        let generic = NotificationContentBuilder.content(tone: .coach, actionTitle: nil, projectTitle: nil)
        #expect(blank.body == generic.body)
    }
}
