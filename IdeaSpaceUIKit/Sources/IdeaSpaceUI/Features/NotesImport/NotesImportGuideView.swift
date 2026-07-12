import SwiftUI

/// Guided Apple Notes import (charter §4, design §4). There is NO public Notes
/// API — the share extension is the whole mechanism, so this screen only teaches
/// the share-sheet gesture. No screenshots, no fake API promises: SF Symbols and
/// plain steps.
struct NotesImportGuideView: View {
    private struct Step: Identifiable {
        var id: Int { number }
        let number: Int
        let icon: String
        let title: String
        let detail: String
    }

    private let steps: [Step] = [
        Step(
            number: 1,
            icon: "note.text",
            title: "Open a note in Apple Notes",
            detail: "Find the note you want to bring over. You can select just part of its text too — even across several notes at once."
        ),
        Step(
            number: 2,
            icon: "square.and.arrow.up",
            title: "Tap Share, then choose idea-space",
            detail: "Use the Share button and pick idea-space from the share sheet. Text, links, and images all come across."
        ),
        Step(
            number: 3,
            icon: "tray.and.arrow.down",
            title: "It lands in your Inbox",
            detail: "Your note arrives as a new idea, ready to triage and promote into a project whenever you like."
        ),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.l) {
                header

                VStack(spacing: Theme.Spacing.m) {
                    ForEach(steps) { step in
                        stepCard(step)
                    }
                }

                footerTip
            }
            .padding(Theme.Spacing.l)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Theme.background)
        .navigationTitle("Import from Apple Notes")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            Image(systemName: "square.and.arrow.down.on.square")
                .font(.system(size: 40, weight: .semibold))
                .foregroundStyle(Theme.accent)
            Text("Bring your notes across")
                .font(Theme.Font.title)
                .foregroundStyle(Theme.primaryText)
            Text("Apple doesn't offer a way for apps to read your notes directly, so idea-space uses the share sheet instead. It takes three taps.")
                .font(Theme.Font.callout)
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func stepCard(_ step: Step) -> some View {
        HStack(alignment: .top, spacing: Theme.Spacing.m) {
            ZStack {
                Circle()
                    .fill(Theme.accentSoft)
                    .frame(width: 44, height: 44)
                Image(systemName: step.icon)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Theme.accent)
            }
            .overlay(alignment: .topLeading) {
                Text("\(step.number)")
                    .font(.system(.caption2, design: .rounded).weight(.bold))
                    .foregroundStyle(.white)
                    .frame(width: 18, height: 18)
                    .background(Theme.accent, in: Circle())
                    .offset(x: -4, y: -4)
            }

            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                Text(step.title)
                    .font(Theme.Font.headline)
                    .foregroundStyle(Theme.primaryText)
                Text(step.detail)
                    .font(Theme.Font.subheadline)
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(Theme.Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
                .strokeBorder(Theme.separator, lineWidth: 1)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Step \(step.number): \(step.title). \(step.detail)")
    }

    private var footerTip: some View {
        Label {
            Text("Tip: to move several notes at once, open a note, select all the text, and share the selection.")
                .font(Theme.Font.footnote)
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "lightbulb")
                .foregroundStyle(Theme.warning)
        }
        .padding(Theme.Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.fill, in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
    }
}

#if DEBUG
#Preview("Notes import — light") {
    NavigationStack { NotesImportGuideView() }
}

#Preview("Notes import — dark") {
    NavigationStack { NotesImportGuideView() }
        .preferredColorScheme(.dark)
}
#endif
