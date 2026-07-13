import SwiftUI

/// Guided Apple Notes import (charter §4, v2 plan §W3). There is NO public
/// Notes API — the share sheet is the whole mechanism, and the one trap in it
/// is Notes' "Collaborate" mode, which shares a private link instead of the
/// note. This screen teaches the reliable path: switch the share to
/// **Send Copy**, which hands over the note's actual text.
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
            title: "Open the note in Apple Notes",
            detail: "Find the note you want to bring over. You can also select just part of its text and share the selection."
        ),
        Step(
            number: 2,
            icon: "square.and.arrow.up",
            title: "Tap the Share button",
            detail: "The share sheet opens with the note ready to send."
        ),
        Step(
            number: 3,
            icon: "doc.on.doc",
            title: "If it says \u{201C}Collaborate\u{201D}, switch to \u{201C}Send Copy\u{201D}",
            detail: "Tap the dropdown under the note's name at the top of the share sheet and choose Send Copy. Collaborate sends a private link instead of the note itself."
        ),
        Step(
            number: 4,
            icon: "tray.and.arrow.down",
            title: "Choose idea-space",
            detail: "Your note arrives in your Idea Space as a new idea — text, links, and images all come across — ready to triage and promote into a project."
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

                whyNote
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
            Text("Apple doesn't offer a way for apps to read your notes directly, so idea-space uses the share sheet instead. One thing to watch for: use Send Copy, not Collaborate.")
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

    private var whyNote: some View {
        Label {
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                Text("Why Send Copy?")
                    .font(Theme.Font.headline)
                    .foregroundStyle(Theme.primaryText)
                Text("Invite-only shared-note links are private to your iCloud account — no app can read what's behind them, including this one. Send Copy shares the note's actual text.")
                    .font(Theme.Font.footnote)
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } icon: {
            Image(systemName: "lock")
                .foregroundStyle(Theme.accent)
        }
        .padding(Theme.Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.fill, in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
        .accessibilityElement(children: .combine)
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
