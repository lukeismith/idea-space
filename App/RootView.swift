import SwiftUI
import SwiftData
import IdeaSpaceCore
import IdeaSpaceUI

struct RootView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.modelContext) private var modelContext
    @Query private var profiles: [UserProfile]
    @State private var showCapture = false

    private var needsOnboarding: Bool {
        !(profiles.first?.onboardingComplete ?? false)
    }

    var body: some View {
        Group {
            if needsOnboarding {
                OnboardingRootView {
                    let profile = profiles.first ?? {
                        let new = UserProfile()
                        modelContext.insert(new)
                        return new
                    }()
                    profile.onboardingComplete = true
                    try? modelContext.save()
                }
            } else {
                mainTabs
            }
        }
        .onOpenURL { url in
            if url.host() == "capture" || url.scheme == "ideaspace" && url.absoluteString.contains("capture") {
                showCapture = true
            }
        }
        .sheet(isPresented: $showCapture) {
            CaptureSheetView()
        }
    }

    private var mainTabs: some View {
        TabView {
            Tab("Today", systemImage: "sun.max") { TodayRootView() }
            Tab("Inbox", systemImage: "tray") { InboxRootView() }
            Tab("Projects", systemImage: "hammer") { ProjectsRootView() }
            Tab("Library", systemImage: "books.vertical") { LibraryRootView() }
            Tab("Settings", systemImage: "gearshape") { SettingsRootView() }
        }
        .overlay(alignment: .bottomTrailing) {
            CaptureButton { showCapture = true }
                .padding(.trailing, Theme.Spacing.l)
                .padding(.bottom, 64)
        }
    }
}
