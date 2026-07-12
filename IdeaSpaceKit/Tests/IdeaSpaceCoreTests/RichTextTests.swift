import Foundation
import Testing
@testable import IdeaSpaceCore

@Suite("RichText codec")
struct RichTextTests {

    @Test("Bold + list attributed string survives encode/decode")
    func roundTrip() throws {
        let source = try AttributedString(
            markdown: "- **bold** item\n- second",
            options: .init(interpretedSyntax: .full)
        )

        let data = RichText.encode(source)
        #expect(data != nil)

        let restored = RichText.decode(data)
        #expect(String(restored.characters) == String(source.characters))

        let hasBold = restored.runs.contains {
            $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true
        }
        #expect(hasBold)
    }

    @Test("Markdown output carries bold and list markers")
    func markdownMarkers() throws {
        let source = try AttributedString(
            markdown: "- **bold** item\n- second",
            options: .init(interpretedSyntax: .full)
        )
        let markdown = RichText.markdown(from: RichText.encode(source))

        #expect(markdown.contains("**"))
        #expect(markdown.contains("- "))
        #expect(markdown == "- **bold** item\n- second")
    }

    @Test("Headings, italics, and ordered lists convert")
    func mixedPalette() throws {
        let source = try AttributedString(
            markdown: "# Title\n\n*soft* note\n\n1. first\n2. second",
            options: .init(interpretedSyntax: .full)
        )
        let markdown = RichText.markdown(from: RichText.encode(source))

        #expect(markdown.contains("# Title"))
        #expect(markdown.contains("*soft* note"))
        #expect(markdown.contains("1. first"))
        #expect(markdown.contains("2. second"))
    }

    @Test("plainText strips all formatting")
    func plainText() throws {
        let source = try AttributedString(
            markdown: "This is **bold** text.",
            options: .init(interpretedSyntax: .full)
        )
        #expect(RichText.plainText(from: RichText.encode(source)) == "This is bold text.")
    }

    @Test("nil-safe on every entry point")
    func nilSafety() {
        #expect(RichText.decode(nil).characters.isEmpty)
        #expect(RichText.decode(Data()).characters.isEmpty)
        #expect(RichText.plainText(from: nil).isEmpty)
        #expect(RichText.markdown(from: nil).isEmpty)
    }
}
