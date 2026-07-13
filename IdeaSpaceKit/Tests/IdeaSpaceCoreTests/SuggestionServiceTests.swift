import Testing
@testable import IdeaSpaceCore

@Suite("HeuristicSuggestionService")
struct SuggestionServiceTests {
    private let service = HeuristicSuggestionService()

    @Test("Titles a plain idea in light sentence case")
    func plainTitle() async {
        let result = await service.suggestions(for: IdeaContext(text: "paint the bedroom wall"))
        #expect(result.title == "Paint the bedroom wall")
    }

    @Test("Title uses the first sentence of a run-on")
    func firstSentenceTitle() async {
        let text = "fix the kitchen faucet. it drips all night and wastes water"
        let result = await service.suggestions(for: IdeaContext(text: text))
        #expect(result.title == "Fix the kitchen faucet")
    }

    @Test("Title uses the first non-empty line of a multi-line capture")
    func firstLineTitle() async {
        let text = "\nBuild raised garden beds\nthree of them along the fence"
        let result = await service.suggestions(for: IdeaContext(text: text))
        #expect(result.title == "Build raised garden beds")
    }

    @Test("Long titles truncate to about 60 characters with an ellipsis")
    func truncatedTitle() async {
        let text = "organize the entire garage with wall shelving and clear out every last box so I can finally park inside"
        let result = await service.suggestions(for: IdeaContext(text: text))
        let title = try! #require(result.title)
        #expect(title.count <= 61)          // 60 chars + ellipsis
        #expect(title.hasSuffix("…"))
    }

    @Test("Empty idea yields no title")
    func emptyTitle() async {
        let result = await service.suggestions(for: IdeaContext(text: "   "))
        #expect(result.title == nil)
    }

    @Test("Tags match the DIY vocabulary, capped at three")
    func tagMatching() async {
        let paint = await service.suggestions(for: IdeaContext(text: "paint the bedroom wall"))
        #expect(paint.tags.contains("paint"))

        let garden = await service.suggestions(for: IdeaContext(text: "build some raised garden beds for the backyard"))
        #expect(garden.tags.contains("garden"))

        let fence = await service.suggestions(for: IdeaContext(text: "the back fence is leaning, replace two posts"))
        #expect(fence.tags.contains("fence"))
        #expect(fence.tags.contains("repair"))

        // Cap at three even when many keywords match.
        let busy = await service.suggestions(for: IdeaContext(
            text: "paint and retile the bathroom, fix the leaky faucet, rewire the outlet, sand the wood shelf"
        ))
        #expect(busy.tags.count == 3)
        #expect(Set(busy.tags).count == busy.tags.count)   // distinct
    }

    @Test("Unknown vocabulary yields no tags but still a title")
    func noTags() async {
        let result = await service.suggestions(for: IdeaContext(text: "call the insurance company back"))
        #expect(result.tags.isEmpty)
        #expect(result.title == "Call the insurance company back")
    }

    @Test("Tags draw from transcript and caption, not just the primary text")
    func tagsFromAllSources() async {
        let idea = IdeaContext(text: "weekend project", transcript: "regrout the shower tile", photoCaption: "cracked grout")
        let result = await service.suggestions(for: idea)
        #expect(result.tags.contains("tile"))
    }
}
