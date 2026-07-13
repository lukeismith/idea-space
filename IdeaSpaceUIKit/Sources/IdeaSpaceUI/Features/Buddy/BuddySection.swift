import AuthenticationServices
import IdeaSpaceCore
import SwiftUI

/// The buddy area of Settings: designed to sit inside a Form. Renders nothing
/// while `BuddyConfig.isEnabled` is off (the feature ships dark). Signed out
/// it explains the feature and offers Sign in with Apple; signed in it lists
/// owned and joined shares with revoke/leave, plus sign out.
public struct BuddySection: View {
    @Environment(\.colorScheme) private var colorScheme

    private let session: BuddySession
    @State private var isSigningIn = false
    @State private var inlineError: String?

    public init(session: BuddySession = .shared) {
        self.session = session
    }

    public var body: some View {
        if BuddyConfig.isEnabled {
            Section {
                if session.isSignedIn {
                    signedInRows
                } else {
                    signedOutRows
                }
                if let inlineError {
                    Text(inlineError)
                        .font(Theme.Font.footnote)
                        .foregroundStyle(Theme.warning)
                }
            } header: {
                Text("Accountability buddy")
            } footer: {
                Text("Your buddy sees only the project title and checklist — never your photos, notes, or materials.")
            }
            .task(id: session.isSignedIn) {
                await session.refreshShares()
            }
        }
    }

    // MARK: - Signed out

    @ViewBuilder
    private var signedOutRows: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            Label {
                Text("Finish things together")
                    .font(Theme.Font.headline)
                    .foregroundStyle(Theme.primaryText)
            } icon: {
                Image(systemName: "person.2")
                    .foregroundStyle(Theme.accent)
            }
            Text("Invite one friend per project. They see your checklist, get a quiet ping when you hit a milestone, and can send congrats back.")
                .font(Theme.Font.subheadline)
                .foregroundStyle(Theme.secondaryText)
        }
        .padding(.vertical, Theme.Spacing.xs)

        SignInWithAppleButton(.signIn) { request in
            // The relay stores only the token's stable `sub` — no email.
            request.requestedScopes = []
        } onCompletion: { result in
            handleSignIn(result)
        }
        .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
        .frame(height: 44)
        .disabled(isSigningIn)
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets())

        if isSigningIn {
            HStack(spacing: Theme.Spacing.s) {
                ProgressView()
                Text("Signing in…")
                    .font(Theme.Font.subheadline)
                    .foregroundStyle(Theme.secondaryText)
            }
        }
    }

    // MARK: - Signed in

    @ViewBuilder
    private var signedInRows: some View {
        if session.ownedShares.isEmpty && session.joinedShares.isEmpty {
            Text(session.isRefreshing
                 ? "Checking your shares…"
                 : "No shared projects yet. Open a project and choose “Share with a buddy”.")
                .font(Theme.Font.subheadline)
                .foregroundStyle(Theme.secondaryText)
        }

        ForEach(session.ownedShares) { share in
            shareRow(share, isOwned: true)
        }
        ForEach(session.joinedShares) { share in
            shareRow(share, isOwned: false)
        }

        if let refreshError = session.lastRefreshError {
            Text(refreshError.message)
                .font(Theme.Font.footnote)
                .foregroundStyle(Theme.warning)
        }

        Button("Sign out", role: .destructive) {
            session.signOut()
        }
        .font(Theme.Font.body)
    }

    /// Joined rows navigate into the read-only `BuddyProjectView` — the row is
    /// the buddy's only doorway to the shared project.
    @ViewBuilder
    private func shareRow(_ share: BuddyShare, isOwned: Bool) -> some View {
        Group {
            if isOwned {
                rowLabel(share, isOwned: true)
            } else {
                NavigationLink {
                    BuddyProjectView(shareID: share.shareID)
                } label: {
                    rowLabel(share, isOwned: false)
                }
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            removeButton(for: share, isOwned: isOwned)
        }
        .contextMenu {
            removeButton(for: share, isOwned: isOwned)
        }
    }

    private func rowLabel(_ share: BuddyShare, isOwned: Bool) -> some View {
        HStack(spacing: Theme.Spacing.m) {
            Image(systemName: isOwned ? "person.crop.circle.badge.checkmark" : "eyes")
                .foregroundStyle(isOwned && share.buddyJoined ? Theme.success : Theme.secondaryText)
            VStack(alignment: .leading, spacing: 2) {
                Text(share.title)
                    .font(Theme.Font.body)
                    .foregroundStyle(Theme.primaryText)
                    .lineLimit(1)
                Text(subtitle(for: share, isOwned: isOwned))
                    .font(Theme.Font.caption)
                    .foregroundStyle(Theme.secondaryText)
            }
        }
    }

    private func removeButton(for share: BuddyShare, isOwned: Bool) -> some View {
        Button(isOwned ? "Revoke" : "Leave", systemImage: isOwned ? "link.badge.minus" : "figure.walk.departure", role: .destructive) {
            Task { await remove(share, isOwned: isOwned) }
        }
    }

    private func subtitle(for share: BuddyShare, isOwned: Bool) -> String {
        if isOwned {
            return share.buddyJoined ? "Buddy joined" : "Waiting for your buddy"
        }
        return "You're the buddy"
    }

    // MARK: - Actions

    private func handleSignIn(_ result: Result<ASAuthorization, any Error>) {
        switch result {
        case .success(let authorization):
            guard
                let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                let tokenData = credential.identityToken
            else {
                inlineError = "Apple didn't hand back a sign-in token. Please try again."
                return
            }
            Task { await signIn(tokenData) }
        case .failure(let error):
            // A cancelled sheet is not an error worth surfacing.
            if let authError = error as? ASAuthorizationError, authError.code == .canceled {
                return
            }
            inlineError = "Sign in didn't finish. Please try again."
        }
    }

    private func signIn(_ identityToken: Data) async {
        isSigningIn = true
        defer { isSigningIn = false }
        do {
            try await session.signIn(identityToken: identityToken)
            inlineError = nil
        } catch let error as RelayError {
            inlineError = error.message
        } catch {
            inlineError = "Couldn't reach the sharing service. Please try again."
        }
    }

    private func remove(_ share: BuddyShare, isOwned: Bool) async {
        do {
            if isOwned {
                try await session.revoke(shareID: share.shareID)
            } else {
                try await session.leave(shareID: share.shareID)
            }
            inlineError = nil
        } catch let error as RelayError {
            inlineError = error.message
        } catch {
            inlineError = "Couldn't reach the sharing service. Please try again."
        }
    }
}

#if DEBUG
#Preview("BuddySection — signed out") {
    BuddyConfig.isEnabled = true
    return Form {
        BuddySection(session: BuddySession(client: RelayClient(tokenProvider: { nil })))
    }
}
#endif
