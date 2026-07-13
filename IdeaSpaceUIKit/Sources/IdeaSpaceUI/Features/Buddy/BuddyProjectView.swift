import IdeaSpaceCore
import SwiftUI

/// The buddy's read-only window into a shared project: the snapshot's
/// milestones and steps, overall progress, and a "Send congrats" action.
/// Pushed from wherever the tech lead routes shares and buddy pushes.
public struct BuddyProjectView: View {
    private let shareID: String
    private let session: BuddySession

    @State private var detail: ShareDetailResponse?
    @State private var loadError: RelayError?
    @State private var isLoading = false
    @State private var congrats: CongratsPhase = .idle

    private enum CongratsPhase: Equatable {
        case idle, sending, sent
        case failed(String)
    }

    public init(shareID: String) {
        self.init(shareID: shareID, session: .shared, preloaded: nil)
    }

    init(shareID: String, session: BuddySession, preloaded: ShareDetailResponse?) {
        self.shareID = shareID
        self.session = session
        self._detail = State(initialValue: preloaded)
    }

    public var body: some View {
        if BuddyConfig.isEnabled {
            content
                .navigationTitle(detail?.share.title ?? "Shared project")
                .navigationBarTitleDisplayMode(.inline)
                .task {
                    if detail == nil { await load() }
                }
        }
    }

    @ViewBuilder
    private var content: some View {
        if let detail {
            snapshotList(detail)
        } else if isLoading {
            VStack(spacing: Theme.Spacing.m) {
                ProgressView()
                Text("Fetching the latest…")
                    .font(Theme.Font.subheadline)
                    .foregroundStyle(Theme.secondaryText)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.background)
        } else {
            EmptyState(
                icon: "wifi.exclamationmark",
                title: "Couldn't load this project",
                message: loadError?.message ?? "Please try again in a moment.",
                actionTitle: "Try again",
                action: { Task { await load() } }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.background)
        }
    }

    @ViewBuilder
    private func snapshotList(_ detail: ShareDetailResponse) -> some View {
        if let snapshot = detail.snapshot {
            List {
                Section {
                    header(snapshot)
                }

                ForEach(snapshot.milestones) { milestone in
                    milestoneSection(milestone)
                }

                Section {
                    congratsRow
                } footer: {
                    Text("You're the buddy — this view is read-only, but cheering is allowed.")
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .refreshable { await load() }
        } else {
            List {
                Section {
                    Text("Nothing shared yet — your friend hasn't pushed their plan. Pull to check again.")
                        .font(Theme.Font.subheadline)
                        .foregroundStyle(Theme.secondaryText)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .refreshable { await load() }
        }
    }

    private func header(_ snapshot: ShareSnapshot) -> some View {
        HStack(spacing: Theme.Spacing.m) {
            ProgressRing(progress: progress(of: snapshot), size: 52, lineWidth: 6)
            VStack(alignment: .leading, spacing: 2) {
                Text(snapshot.title)
                    .font(Theme.Font.headline)
                    .foregroundStyle(Theme.primaryText)
                Text("\(completedSteps(of: snapshot)) of \(totalSteps(of: snapshot)) steps · updated \(snapshot.updatedAt.formatted(.relative(presentation: .named)))")
                    .font(Theme.Font.caption)
                    .foregroundStyle(Theme.secondaryText)
            }
        }
        .padding(.vertical, Theme.Spacing.xs)
    }

    private func milestoneSection(_ milestone: SnapshotMilestone) -> some View {
        Section {
            ForEach(milestone.steps) { step in
                stepRow(step)
            }
        } header: {
            // The empty-title milestone is the flat-checklist container.
            if !milestone.title.isEmpty {
                HStack(spacing: Theme.Spacing.s) {
                    Text(milestone.title)
                    if isComplete(milestone) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(Theme.success)
                    }
                }
            }
        }
    }

    private func stepRow(_ step: SnapshotStep) -> some View {
        HStack(spacing: Theme.Spacing.m) {
            Image(systemName: step.isComplete ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(step.isComplete ? Theme.success : Theme.tertiaryText)
            Text(step.title)
                .font(Theme.Font.body)
                .foregroundStyle(step.isComplete ? Theme.secondaryText : Theme.primaryText)
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(step.isComplete ? "Complete" : "Not complete")
    }

    @ViewBuilder
    private var congratsRow: some View {
        Button {
            Task { await sendCongrats() }
        } label: {
            HStack {
                Label("Send congrats", systemImage: "hands.clap")
                    .font(Theme.Font.headline)
                    .foregroundStyle(congrats == .sent ? Theme.secondaryText : Theme.accent)
                Spacer()
                switch congrats {
                case .sending:
                    ProgressView()
                case .sent:
                    Image(systemName: "checkmark")
                        .foregroundStyle(Theme.success)
                default:
                    EmptyView()
                }
            }
        }
        .disabled(congrats == .sending || congrats == .sent)

        if case .failed(let message) = congrats {
            Text(message)
                .font(Theme.Font.footnote)
                .foregroundStyle(Theme.warning)
        }
    }

    // MARK: - Actions

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            detail = try await session.shareDetail(shareID: shareID)
            loadError = nil
        } catch let error as RelayError {
            loadError = error
        } catch {
            loadError = RelayError(
                code: "network_error",
                message: "Couldn't reach the sharing service.",
                httpStatus: 0
            )
        }
    }

    private func sendCongrats() async {
        congrats = .sending
        do {
            try await session.sendCongrats(shareID: shareID, milestoneID: nil)
            congrats = .sent
            Haptics.success()
        } catch let error as RelayError {
            congrats = .failed(error.isRateLimited
                ? "You've cheered plenty today — congrats are capped at 20 a day."
                : error.message)
        } catch {
            congrats = .failed("Couldn't reach the sharing service. Please try again.")
        }
    }

    // MARK: - Derivations

    private func allSteps(of snapshot: ShareSnapshot) -> [SnapshotStep] {
        snapshot.milestones.flatMap(\.steps)
    }

    private func totalSteps(of snapshot: ShareSnapshot) -> Int {
        allSteps(of: snapshot).count
    }

    private func completedSteps(of snapshot: ShareSnapshot) -> Int {
        allSteps(of: snapshot).count(where: \.isComplete)
    }

    private func progress(of snapshot: ShareSnapshot) -> Double {
        let total = totalSteps(of: snapshot)
        guard total > 0 else { return 0 }
        return Double(completedSteps(of: snapshot)) / Double(total)
    }

    private func isComplete(_ milestone: SnapshotMilestone) -> Bool {
        !milestone.steps.isEmpty && milestone.steps.allSatisfy(\.isComplete)
    }
}

#if DEBUG
#Preview("BuddyProjectView — milestones") {
    BuddyConfig.isEnabled = true
    return NavigationStack {
        BuddyProjectView(
            shareID: "share-1",
            session: BuddySession(client: RelayClient(tokenProvider: { nil })),
            preloaded: BuddyPreviewData.milestoneDetail
        )
    }
}

#Preview("BuddyProjectView — flat, nothing shared") {
    BuddyConfig.isEnabled = true
    return NavigationStack {
        BuddyProjectView(
            shareID: "share-2",
            session: BuddySession(client: RelayClient(tokenProvider: { nil })),
            preloaded: BuddyPreviewData.emptyDetail
        )
    }
}

enum BuddyPreviewData {
    static let milestoneDetail = ShareDetailResponse(
        share: BuddyShare(
            shareID: "share-1",
            projectID: "aaaaaaaa-0000-0000-0000-000000000001",
            title: "Build raised garden beds",
            role: .buddy,
            createdAt: .now,
            buddyJoined: true
        ),
        snapshot: ShareSnapshot(
            projectID: "aaaaaaaa-0000-0000-0000-000000000001",
            title: "Build raised garden beds",
            updatedAt: .now.addingTimeInterval(-3600),
            milestones: [
                SnapshotMilestone(id: "m-1", title: "Build", steps: [
                    SnapshotStep(id: "s-1", title: "Cut the boards", isComplete: true, completedAt: .now),
                    SnapshotStep(id: "s-2", title: "Assemble the frame", isComplete: true, completedAt: .now),
                ]),
                SnapshotMilestone(id: "m-2", title: "Finish", steps: [
                    SnapshotStep(id: "s-3", title: "Fill with soil", isComplete: false, completedAt: nil),
                    SnapshotStep(id: "s-4", title: "Plant the tomatoes", isComplete: false, completedAt: nil),
                ]),
            ]
        )
    )

    static let emptyDetail = ShareDetailResponse(
        share: BuddyShare(
            shareID: "share-2",
            projectID: "aaaaaaaa-0000-0000-0000-000000000002",
            title: "Learn the banjo",
            role: .buddy,
            createdAt: .now,
            buddyJoined: true
        ),
        snapshot: nil
    )
}
#endif
