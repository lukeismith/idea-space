import SwiftData
import SwiftUI
import IdeaSpaceCore

/// Shared triage actions so the Inbox rows and the idea detail view behave
/// identically (analytics, haptics, and the Basic-tier project cap all live in
/// one place). The promote flow returns an outcome the caller turns into either
/// a navigation push or a paywall present.
@MainActor
enum InboxTriage {
    enum PromoteOutcome {
        case promoted(Project)
        case capped
        case failed
    }

    static func promote(_ idea: Idea, env: AppEnvironment, context: ModelContext) -> PromoteOutcome {
        // Re-promoting an already-promoted idea (e.g. popping back to a stale
        // detail view) must navigate to the existing project, never create a
        // duplicate or re-fire analytics.
        if idea.status == .promoted {
            if let existing = idea.project { return .promoted(existing) }
            return .failed
        }
        if let limit = env.entitlements.activeProjectLimit,
           ProjectFactory.activeProjectCount(in: context) >= limit {
            Haptics.warning()
            return .capped
        }
        guard let project = try? ProjectFactory.promote(idea, in: context) else {
            return .failed
        }
        env.analytics.track(.ideaTriaged(destination: "project"))
        Haptics.success()
        return .promoted(project)
    }

    /// Moves an idea between the three boards (Idea Space / Priority / Someday).
    /// Clearing the persisted position lets the idea re-scatter fresh on its new
    /// board — a single stored point can't be right for two boards at once, so a
    /// move always starts the card over. `destination` is the analytics label
    /// (the status raw value); pass nil to move silently.
    static func move(_ idea: Idea, to status: IdeaStatus, destination: String?, env: AppEnvironment, context: ModelContext) {
        idea.status = status
        idea.boardX = nil
        idea.boardY = nil
        try? context.save()
        if let destination {
            env.analytics.track(.ideaTriaged(destination: destination))
        }
        Haptics.tick()
    }

    /// The three board destinations other than `status`, in a stable display
    /// order — powers "Move to …" context menus, swipe actions, and VoiceOver
    /// custom actions with full verb parity across boards.
    static func otherBoards(for status: IdeaStatus) -> [IdeaStatus] {
        let boards: [IdeaStatus] = [.inbox, .priority, .someday]
        let current = boards.contains(status) ? status : .someday
        return boards.filter { $0 != current }
    }

    /// User-facing name of a board (the segment label an idea lives under).
    static func boardTitle(for status: IdeaStatus) -> String {
        switch status {
        case .inbox: "Idea Space"
        case .priority: "Priority"
        case .someday: "Someday"
        case .promoted, .archived: "Idea Space"
        }
    }

    /// SF Symbol for a "Move to <board>" action.
    static func moveIcon(for status: IdeaStatus) -> String {
        switch status {
        case .inbox: "tray"
        case .priority: "flag"
        case .someday: "moon.zzz"
        case .promoted, .archived: "tray"
        }
    }

    static func deleteForever(_ idea: Idea, context: ModelContext) {
        // "Delete forever" removes recordings from disk immediately — not via
        // the 30-day orphan sweep.
        for attachment in idea.attachments ?? [] where attachment.type == .audio {
            if let filename = attachment.localFilename {
                try? FileManager.default.removeItem(
                    at: Persistence.audioDirectory().appending(path: filename)
                )
            }
        }
        context.delete(idea)
        try? context.save()
        Haptics.tick()
    }

    /// A voice idea whose transcription is still pending — drives the row's
    /// "transcribing…" shimmer. Resolves once the audio attachment is marked
    /// complete (success or failure) or when it has no transcript-bearing audio.
    static func isTranscribing(_ idea: Idea) -> Bool {
        guard idea.source == .voice, idea.transcript == nil else { return false }
        guard let audio = idea.attachments?.first(where: { $0.type == .audio }) else { return false }
        return !audio.transcriptComplete
    }

    /// First stored photo for an idea, decoded for a thumbnail or full view.
    static func photo(for idea: Idea) -> UIImage? {
        guard let data = idea.attachments?.first(where: { $0.type == .photo })?.data else { return nil }
        return UIImage(data: data)
    }

    /// SF Symbol for a capture source.
    static func icon(for source: IdeaSource) -> String {
        switch source {
        case .text: "text.alignleft"
        case .voice: "waveform"
        case .photo: "photo"
        case .share: "square.and.arrow.up"
        }
    }
}

/// A moving-highlight shimmer for the voice "transcribing…" placeholder. Calm
/// and slow, per the design temperament. Named specifically to avoid colliding
/// with any shimmer another feature/module might add.
struct TranscribingShimmer: ViewModifier {
    @State private var phase: CGFloat = -1

    func body(content: Content) -> some View {
        content
            .overlay {
                GeometryReader { proxy in
                    LinearGradient(
                        colors: [.clear, Theme.primaryText.opacity(0.35), .clear],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: proxy.size.width * 0.6)
                    .offset(x: phase * proxy.size.width * 1.6)
                    .mask(content)
                }
            }
            .onAppear {
                withAnimation(.linear(duration: 1.4).repeatForever(autoreverses: false)) {
                    phase = 1
                }
            }
    }
}

extension View {
    func transcribingShimmer() -> some View { modifier(TranscribingShimmer()) }
}
