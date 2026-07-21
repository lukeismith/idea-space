import SwiftUI
import IdeaSpaceCore

/// The human-first empty-plan surface (v2 plan §W2). The primary interaction is
/// typing steps directly — return commits and refocuses so a whole checklist
/// can be entered without leaving the keyboard. Templates and AI drafting are
/// deliberately secondary, and the AI action disappears entirely when assist is
/// off or no non-template generator is available.
struct ManualPlanComposer: View {
    enum EntryKind {
        case step, milestone
    }

    /// False while the project has no plan yet; flips the copy and hides the
    /// secondary actions once the composer lingers inline below the tree.
    let hasPlan: Bool
    let showsAIDraft: Bool
    let onAddStep: (String) -> Void
    let onAddMilestone: (String) -> Void
    let onUseTemplate: () -> Void
    let onDraftWithAI: () -> Void
    /// Fired when the field loses focus with nothing typed — the parent hides
    /// the inline composer once a plan exists.
    let onSessionEnd: () -> Void

    @State private var text = ""
    @State private var entryKind: EntryKind = .step
    @FocusState private var fieldFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            if !hasPlan {
                Text("Break it into steps — start with the first one.")
                    .font(Theme.Font.callout)
                    .foregroundStyle(Theme.secondaryText)
            }

            HStack(spacing: Theme.Spacing.s) {
                Image(systemName: entryKind == .milestone ? "flag" : "plus.circle.fill")
                    .foregroundStyle(Theme.accent)
                TextField(placeholder, text: $text)
                    .textInputAutocapitalization(.sentences)
                    .submitLabel(.next)
                    .focused($fieldFocused)
                    .onSubmit(commit)
                    .accessibilityIdentifier("plan.addStepField")
            }
            .padding(.horizontal, Theme.Spacing.m)
            .padding(.vertical, Theme.Spacing.s + 2)
            .background(Theme.fill, in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))

            milestoneRow

            if !hasPlan {
                secondaryActions
            }
        }
        .onChange(of: fieldFocused) { _, focused in
            if !focused, text.isEmpty { onSessionEnd() }
        }
    }

    private var placeholder: String {
        switch entryKind {
        case .milestone: "Name the milestone\u{2026}"
        case .step: hasPlan ? "Add the next step\u{2026}" : "Add the first step\u{2026}"
        }
    }

    @ViewBuilder private var milestoneRow: some View {
        if entryKind == .milestone {
            HStack(spacing: Theme.Spacing.s) {
                Image(systemName: "flag")
                    .font(Theme.Font.footnote)
                    .foregroundStyle(Theme.accent)
                Text("Naming a milestone")
                    .font(Theme.Font.footnote)
                    .foregroundStyle(Theme.secondaryText)
                Button("Cancel") {
                    entryKind = .step
                }
                .font(Theme.Font.footnote.weight(.medium))
                .tint(Theme.accent)
            }
        } else {
            Button {
                entryKind = .milestone
                fieldFocused = true
            } label: {
                Label("Add milestone", systemImage: "flag")
                    .font(Theme.Font.subheadline)
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.accent)
            .accessibilityIdentifier("plan.addMilestone")
        }
    }

    private var secondaryActions: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            Text("Prefer a head start?")
                .font(Theme.Font.footnote)
                .foregroundStyle(Theme.tertiaryText)
            HStack(spacing: Theme.Spacing.s) {
                Button(action: onUseTemplate) {
                    Label("Use a template", systemImage: "square.grid.2x2")
                        .font(Theme.Font.subheadline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, Theme.Spacing.xs)
                }
                .buttonStyle(.bordered)
                .tint(Theme.accent)
                .accessibilityIdentifier("plan.useTemplate")

                if showsAIDraft {
                    Button(action: onDraftWithAI) {
                        Label("Draft with AI", systemImage: "sparkles")
                            .font(Theme.Font.subheadline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, Theme.Spacing.xs)
                    }
                    .buttonStyle(.bordered)
                    .tint(Theme.accent)
                    .accessibilityIdentifier("plan.draftWithAI")
                }
            }
        }
        .padding(.top, Theme.Spacing.xs)
    }

    private func commit() {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            // An empty return quietly exits milestone naming.
            entryKind = .step
            return
        }
        switch entryKind {
        case .step:
            onAddStep(trimmed)
        case .milestone:
            onAddMilestone(trimmed)
            entryKind = .step
        }
        text = ""
        fieldFocused = true
        Haptics.tick()
    }
}

#if DEBUG
#Preview("Composer — empty plan, AI available") {
    ManualPlanComposer(
        hasPlan: false,
        showsAIDraft: true,
        onAddStep: { _ in },
        onAddMilestone: { _ in },
        onUseTemplate: {},
        onDraftWithAI: {},
        onSessionEnd: {}
    )
    .padding(Theme.Spacing.l)
    .background(Theme.surface)
}

#Preview("Composer — empty plan, AI hidden") {
    ManualPlanComposer(
        hasPlan: false,
        showsAIDraft: false,
        onAddStep: { _ in },
        onAddMilestone: { _ in },
        onUseTemplate: {},
        onDraftWithAI: {},
        onSessionEnd: {}
    )
    .padding(Theme.Spacing.l)
    .background(Theme.surface)
}

#Preview("Composer — continuing an existing plan") {
    ManualPlanComposer(
        hasPlan: true,
        showsAIDraft: true,
        onAddStep: { _ in },
        onAddMilestone: { _ in },
        onUseTemplate: {},
        onDraftWithAI: {},
        onSessionEnd: {}
    )
    .padding(Theme.Spacing.l)
    .background(Theme.surface)
}
#endif
