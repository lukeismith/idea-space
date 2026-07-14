import SwiftUI
import SwiftData
import UIKit
import WidgetKit
import IdeaSpaceCore
import IdeaSpaceUI

enum AppTab: Hashable {
    case today, ideas, projects, library, settings
}

/// Boxes an invite code for `.sheet(item:)` presentation.
private struct PendingInvite: Identifiable {
    let code: String
    var id: String { code }
}

struct RootView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @Query private var profiles: [UserProfile]
    @State private var selectedTab: AppTab = .today
    @State private var showCapture = false
    @State private var pendingInvite: PendingInvite?

    private var needsOnboarding: Bool {
        !(profiles.first?.onboardingComplete ?? false)
    }

    var body: some View {
        Group {
            if needsOnboarding {
                // Onboarding persists the profile itself; this closure is only
                // a safety net and must fetch fresh — the @Query snapshot can
                // be stale here, and writing through it would insert a second,
                // empty profile over the survey answers.
                OnboardingRootView {
                    let existing = try? modelContext.fetch(FetchDescriptor<UserProfile>())
                    if let profile = existing?.first {
                        if !profile.onboardingComplete {
                            profile.onboardingComplete = true
                            try? modelContext.save()
                        }
                    } else {
                        let profile = UserProfile()
                        profile.onboardingComplete = true
                        modelContext.insert(profile)
                        try? modelContext.save()
                    }
                }
            } else {
                mainTabs
            }
        }
        .onOpenURL(perform: route(_:))
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            Task { await env.entitlements.refresh() }
            try? AudioCleanup.sweep(context: modelContext)
            LinkEnrichmentService.sweep(context: modelContext)
            NotificationScheduler.reschedule(context: modelContext)
            WidgetCenter.shared.reloadAllTimelines()
            if BuddyConfig.isEnabled, BuddySession.shared.isSignedIn {
                UIApplication.shared.registerForRemoteNotifications()
                Task { await BuddySession.shared.syncSnapshots(context: modelContext) }
            }
        }
        .onReceive(NotificationRouter.shared.openToday) { _ in
            selectedTab = .today
        }
        // Universal links (https://<domain>/invite/<code>) arrive as browsing
        // activities; the custom scheme goes through onOpenURL below.
        .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
            if let url = activity.webpageURL { routeInvite(url) }
        }
        .sheet(isPresented: $showCapture) {
            CaptureSheetView()
        }
        .sheet(item: $pendingInvite) { invite in
            AcceptInviteView(code: invite.code)
        }
    }

    private func route(_ url: URL) {
        guard url.scheme == "ideaspace" else { return }
        switch url.host() {
        case "capture": if !needsOnboarding { showCapture = true }
        case "today": selectedTab = .today
        case "invite": routeInvite(url)
        default: break
        }
    }

    private func routeInvite(_ url: URL) {
        guard BuddyConfig.isEnabled, !needsOnboarding,
              let code = InviteLink.code(from: url) else { return }
        pendingInvite = PendingInvite(code: code)
    }

    private var mainTabs: some View {
        TabView(selection: $selectedTab) {
            Tab("Today", systemImage: "sun.max", value: AppTab.today) { TodayRootView() }
            Tab("Idea Space", systemImage: "lightbulb", value: AppTab.ideas) { IdeaSpaceRootView() }
            Tab("Projects", systemImage: "hammer", value: AppTab.projects) { ProjectsRootView() }
            Tab("Library", systemImage: "books.vertical", value: AppTab.library) { LibraryRootView() }
            Tab("Settings", systemImage: "gearshape", value: AppTab.settings) { SettingsRootView() }
        }
        .overlay(alignment: .bottomTrailing) {
            CaptureButton { showCapture = true }
                .padding(.trailing, Theme.Spacing.l)
                .padding(.bottom, 64)
        }
    }
}
