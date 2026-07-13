import IdeaSpaceCore
import SwiftUI

/// The buddy's side of an invite link: accepts the code on appear and shows
/// progress → joined / friendly failure. Routed here by the tech lead from
/// universal links and `ideaspace://invite/<code>`.
public struct AcceptInviteView: View {
    @Environment(\.dismiss) private var dismiss

    private let code: String
    private let session: BuddySession
    @State private var phase: Phase = .accepting

    private enum Phase {
        case accepting
        case accepted(BuddyShare)
        case failed(RelayError)
    }

    public init(code: String) {
        self.init(code: code, session: .shared)
    }

    init(code: String, session: BuddySession) {
        self.code = code
        self.session = session
    }

    public var body: some View {
        if BuddyConfig.isEnabled {
            NavigationStack {
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.background)
                    .navigationTitle("Buddy invite")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { dismiss() }
                        }
                    }
            }
            .task { await accept() }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .accepting:
            VStack(spacing: Theme.Spacing.m) {
                ProgressView()
                Text("Joining as buddy…")
                    .font(Theme.Font.subheadline)
                    .foregroundStyle(Theme.secondaryText)
            }

        case .accepted(let share):
            VStack(spacing: Theme.Spacing.m) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 44))
                    .foregroundStyle(Theme.success)
                Text("You're in")
                    .font(Theme.Font.title)
                    .foregroundStyle(Theme.primaryText)
                Text("You're now the buddy for “\(share.title)”. You'll get a quiet ping when a milestone lands — and you can send congrats back.")
                    .font(Theme.Font.callout)
                    .foregroundStyle(Theme.secondaryText)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 320)
                Button {
                    dismiss()
                } label: {
                    Text("Done")
                        .font(Theme.Font.headline)
                        .padding(.horizontal, Theme.Spacing.m)
                        .padding(.vertical, Theme.Spacing.s)
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
            }
            .padding(Theme.Spacing.l)
            .onAppear { Haptics.success() }

        case .failed(let error):
            EmptyState(
                icon: failureIcon(for: error),
                title: failureTitle(for: error),
                message: failureMessage(for: error),
                actionTitle: isRetryable(error) ? "Try again" : nil,
                action: isRetryable(error) ? { Task { await accept() } } : nil
            )
        }
    }

    private func accept() async {
        if case .accepted = phase { return }
        phase = .accepting
        do {
            phase = .accepted(try await session.accept(code: code))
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

    // Expired/used invites are dead ends — no retry button, just honest copy.
    private func isRetryable(_ error: RelayError) -> Bool {
        !(error.isInviteExpired || error.isInviteUsed || error.code == RelayErrorCode.invalidInput)
    }

    private func failureIcon(for error: RelayError) -> String {
        if error.isInviteExpired { return "clock.badge.xmark" }
        if error.isInviteUsed { return "person.2.slash" }
        return "wifi.exclamationmark"
    }

    private func failureTitle(for error: RelayError) -> String {
        if error.isInviteExpired { return "This invite has expired" }
        if error.isInviteUsed { return "This invite was already used" }
        if error.code == RelayErrorCode.invalidInput { return "This invite can't be used" }
        if error.isUnauthorized { return "Sign in first" }
        return "Couldn't join"
    }

    private func failureMessage(for error: RelayError) -> String {
        if error.isInviteExpired {
            return "Invites last 7 days. Ask your friend to send a fresh one — it only takes a moment."
        }
        if error.isInviteUsed {
            return "Each invite works exactly once. Ask your friend for a new link."
        }
        if error.code == RelayErrorCode.invalidInput {
            return "Double-check the link — and note you can't be your own buddy."
        }
        if error.isUnauthorized {
            return "Sign in with Apple under Settings → Accountability buddy, then tap the invite again."
        }
        return error.message
    }
}

#if DEBUG
#Preview("AcceptInviteView") {
    BuddyConfig.isEnabled = true
    return AcceptInviteView(
        code: "AB12CD34",
        session: BuddySession(client: RelayClient(tokenProvider: { nil }))
    )
}
#endif
