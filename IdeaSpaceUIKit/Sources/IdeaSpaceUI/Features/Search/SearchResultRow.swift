import SwiftUI
import IdeaSpaceCore

/// One row in the universal-search results list: the entity's title, a snippet
/// of the matched text, and a quiet provenance caption naming the field the
/// match landed in ("Matched text in a photo"). Presentation only — it never
/// touches the store; the parent resolves the tap into a navigation push.
struct SearchResultRow: View {
    let hit: SearchHit

    var body: some View {
        HStack(alignment: .center, spacing: Theme.Spacing.m) {
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                Text(hit.title)
                    .font(Theme.Font.headline)
                    .foregroundStyle(Theme.primaryText)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                if !hit.snippet.isEmpty {
                    Text(hit.snippet)
                        .font(Theme.Font.subheadline)
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }

                Label(hit.provenanceCaption, systemImage: Self.icon(for: hit.field))
                    .font(Theme.Font.caption)
                    .foregroundStyle(Theme.tertiaryText)
                    .labelStyle(.titleAndIcon)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Image(systemName: "chevron.forward")
                .font(Theme.Font.footnote.weight(.semibold))
                .foregroundStyle(Theme.tertiaryText)
        }
        .padding(.vertical, Theme.Spacing.xs)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(hit.title). \(hit.snippet). \(hit.provenanceCaption).")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("search.resultRow")
    }

    /// A small glyph echoing where the match landed — a photo for OCR/label
    /// hits, so the founder's "text inside a photo" results read at a glance.
    private static func icon(for field: SearchField) -> String {
        switch field {
        case .title: "textformat"
        case .body, .notes: "text.alignleft"
        case .transcript: "waveform"
        case .tag: "tag"
        case .planStep: "checklist"
        case .material: "shippingbox"
        case .photoText, .photoLabel, .photoOverview: "photo"
        default: "magnifyingglass"
        }
    }
}
