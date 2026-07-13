import IdeaSpaceCore
import SwiftUI
import UIKit

/// Creates a buddy share for one project and presents the invite: a ShareLink
/// for the URL plus a copyable 8-character code. Presented as a sheet from
/// the project's menu (wired by the tech lead).
public struct ShareProjectSheet: View {
    @Environment(\.dismiss) private var dismiss

    private let project: Project
    private let session: BuddySession
    @State private var phase: Phase = .creating
    @State private var copied = false

    private enum Phase {
        case creating
        case created(CreateShareResponse)
        case failed(RelayError)
    }

    public init(project: Project) {
        self.init(project: project, session: .shared)
    }

    init(project: Project, session: BuddySession) {
        self.project = project
        self.session = session
    }

    public var body: some View {
        if BuddyConfig.isEnabled {
            NavigationStack {
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.background)
                    .navigationTitle("Invite a buddy")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { dismiss() }
                        }
                    }
            }
            .task { await create() }
            .presentationDetents([.medium, .large])
        }
    }

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .creating:
            VStack(spacing: Theme.Spacing.m) {
                ProgressView()
                Text("Creating your invite…")
                    .font(Theme.Font.subheadline)
                    .foregroundStyle(Theme.secondaryText)
            }

        case .created(let response):
            invite(response)

        case .failed(let error):
            VStack(spacing: Theme.Spacing.m) {
                EmptyState(
                    icon: "person.2.slash",
                    title: "Couldn't create the invite",
                    message: friendlyMessage(for: error),
                    actionTitle: error.isShareLimit ? nil : "Try again",
                    action: error.isShareLimit ? nil : { Task { await create() } }
                )
            }
        }
    }

    private func invite(_ response: CreateShareResponse) -> some View {
        VStack(spacing: Theme.Spacing.l) {
            VStack(spacing: Theme.Spacing.s) {
                Image(systemName: "person.2")
                    .font(.system(size: 40))
                    .foregroundStyle(Theme.accent)
                Text("One friend, one project")
                    .font(Theme.Font.title)
                    .foregroundStyle(Theme.primaryText)
                Text("They'll see the checklist for “\(project.title)” and get a quiet ping when you complete a milestone.")
                    .font(Theme.Font.subheadline)
                    .foregroundStyle(Theme.secondaryText)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 320)
            }

            VStack(spacing: Theme.Spacing.s) {
                Text(response.inviteCode)
                    .font(.system(.title2, design: .monospaced).weight(.semibold))
                    .kerning(3)
                    .foregroundStyle(Theme.primaryText)
                    .padding(.horizontal, Theme.Spacing.l)
                    .padding(.vertical, Theme.Spacing.m)
                    .background(Theme.fill, in: RoundedRectangle(cornerRadius: Theme.Radius.medium))

                Button {
                    UIPasteboard.general.string = response.inviteCode
                    copied = true
                    Haptics.tick()
                } label: {
                    Label(copied ? "Copied" : "Copy code", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(Theme.Font.footnote)
                }
                .buttonStyle(.borderless)
                .tint(Theme.accent)
            }

            ShareLink(
                item: response.inviteURL,
                subject: Text("Be my accountability buddy"),
                message: Text("Follow along on “\(project.title)” — tap to join: \(response.inviteURL.absoluteString)")
            ) {
                Label("Send invite", systemImage: "square.and.arrow.up")
                    .font(Theme.Font.headline)
                    .padding(.horizontal, Theme.Spacing.m)
                    .padding(.vertical, Theme.Spacing.s)
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.accent)

            Text("The invite works once and expires in 7 days.")
                .font(Theme.Font.caption)
                .foregroundStyle(Theme.tertiaryText)
        }
        .padding(Theme.Spacing.l)
    }

    private func create() async {
        if case .created = phase { return }
        phase = .creating
        do {
            phase = .created(try await session.createShare(for: project))
        } catch let error as RelayError {
            phase = .failed(error)
        } catch {
            phase = .failed(RelayError(
                code: "network_error",
                message: "Couldn't reach the sharing service.",
                httpStatus: 0
            ))
        }
    }

    private func friendlyMessage(for error: RelayError) -> String {
        if error.isShareLimit {
            return "You already have 10 active shares — revoke one in Settings to make room."
        }
        if error.isUnauthorized {
            return "Sign in with Apple under Settings → Accountability buddy, then try again."
        }
        return error.message
    }
}

#if DEBUG
#Preview("ShareProjectSheet") {
    BuddyConfig.isEnabled = true
    let (container, project) = PreviewSampleData.flatChecklist()
    return ShareProjectSheet(
        project: project,
        session: BuddySession(client: RelayClient(tokenProvider: { nil }))
    )
    .modelContainer(container)
}
#endif
