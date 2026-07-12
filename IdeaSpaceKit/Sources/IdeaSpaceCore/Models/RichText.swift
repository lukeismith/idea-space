import Foundation

/// Shared rich-text codec for the restricted formatting palette (bold, italic,
/// headings, ordered/unordered lists) stored in `Idea.body`, `Project.notes`,
/// and `PlanNode.detail`. Foundation-only so it is usable from every target and
/// unit-testable on macOS.
///
/// Storage is a Codable-encoded `AttributedString`; the default Foundation
/// attribute scope covers `inlinePresentationIntent` and `presentationIntent`,
/// which is exactly the restricted palette. Attributes outside that scope are
/// dropped on encode and, for Markdown, degrade to their plain text.
public enum RichText {

    // MARK: Codec

    public static func encode(_ attributed: AttributedString) -> Data? {
        try? JSONEncoder().encode(attributed)
    }

    public static func decode(_ data: Data?) -> AttributedString {
        guard let data, !data.isEmpty else { return AttributedString() }
        return (try? JSONDecoder().decode(AttributedString.self, from: data)) ?? AttributedString()
    }

    public static func plainText(from data: Data?) -> String {
        String(decode(data).characters)
    }

    // MARK: Markdown

    /// Converts stored rich text to Markdown using presentation intents.
    /// Unknown attributes degrade to plain text. Returns "" for nil/empty input.
    public static func markdown(from data: Data?) -> String {
        markdown(from: decode(data))
    }

    static func markdown(from attributed: AttributedString) -> String {
        let blocks = groupIntoBlocks(attributed)
        guard !blocks.isEmpty else { return "" }

        var out = ""
        for (index, block) in blocks.enumerated() {
            if index > 0 {
                let joiner = (block.isListItem && blocks[index - 1].isListItem) ? "\n" : "\n\n"
                out += joiner
            }
            out += render(block)
        }
        return out
    }

    // MARK: - Block model

    private struct InlineSpan {
        var text: String
        var intent: InlinePresentationIntent
    }

    private struct Block {
        var intent: PresentationIntent?
        var spans: [InlineSpan]

        var isListItem: Bool {
            intent?.components.contains { component in
                switch component.kind {
                case .orderedList, .unorderedList: return true
                default: return false
                }
            } ?? false
        }
    }

    private static func groupIntoBlocks(_ attributed: AttributedString) -> [Block] {
        var blocks: [Block] = []
        for run in attributed.runs {
            let text = String(attributed[run.range].characters)
            guard !text.isEmpty else { continue }
            let span = InlineSpan(text: text, intent: run.inlinePresentationIntent ?? [])
            let intent = run.presentationIntent
            if !blocks.isEmpty, blocks[blocks.count - 1].intent == intent {
                blocks[blocks.count - 1].spans.append(span)
            } else {
                blocks.append(Block(intent: intent, spans: [span]))
            }
        }
        return blocks
    }

    private static func render(_ block: Block) -> String {
        let inline = block.spans.map(renderSpan).joined()
        guard let components = block.intent?.components else { return inline }

        for component in components {
            if case .header(let level) = component.kind {
                let hashes = String(repeating: "#", count: min(6, max(1, level)))
                return "\(hashes) \(inline)"
            }
        }

        let listComponents = components.filter { component in
            switch component.kind {
            case .orderedList, .unorderedList: return true
            default: return false
            }
        }
        if let innermost = listComponents.first {
            // components run innermost -> outermost, so nesting depth is the
            // total number of list markers on this item.
            let indent = String(repeating: "  ", count: listComponents.count - 1)
            let marker: String
            if case .orderedList = innermost.kind {
                let ordinal = components.compactMap { component -> Int? in
                    if case .listItem(let n) = component.kind { return n }
                    return nil
                }.first ?? 1
                marker = "\(ordinal)."
            } else {
                marker = "-"
            }
            return "\(indent)\(marker) \(inline)"
        }

        for component in components {
            switch component.kind {
            case .codeBlock: return "```\n\(inline)\n```"
            case .blockQuote: return "> \(inline)"
            case .thematicBreak: return "---"
            default: continue
            }
        }
        return inline
    }

    private static func renderSpan(_ span: InlineSpan) -> String {
        let bold = span.intent.contains(.stronglyEmphasized)
        let italic = span.intent.contains(.emphasized)
        let code = span.intent.contains(.code)
        guard bold || italic || code else { return span.text }
        guard !span.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return span.text }

        // Hoist surrounding whitespace outside the emphasis markers so the
        // Markdown stays valid (no "** bold **").
        var start = span.text.startIndex
        var leading = ""
        while start < span.text.endIndex, span.text[start].isWhitespace {
            leading.append(span.text[start])
            start = span.text.index(after: start)
        }
        var end = span.text.endIndex
        var trailing = ""
        while end > start {
            let prev = span.text.index(before: end)
            guard span.text[prev].isWhitespace else { break }
            trailing.insert(span.text[prev], at: trailing.startIndex)
            end = prev
        }

        var core = String(span.text[start..<end])
        if code { core = "`\(core)`" }
        var marker = ""
        if bold { marker += "**" }
        if italic { marker += "*" }
        return "\(leading)\(marker)\(core)\(marker)\(trailing)"
    }
}
