import SwiftUI
import IdeaSpaceCore

// Stable entry points the app shell mounts. Wave C replaces each body with
// the real feature; the shell and these type names never change.

public struct TodayRootView: View {
    public init() {}
    public var body: some View {
        ContentUnavailableView("Today", systemImage: "sun.max", description: Text("Wave C builds this."))
    }
}

public struct InboxRootView: View {
    public init() {}
    public var body: some View {
        ContentUnavailableView("Inbox", systemImage: "tray", description: Text("Wave C builds this."))
    }
}

public struct ProjectsRootView: View {
    public init() {}
    public var body: some View {
        ContentUnavailableView("Projects", systemImage: "hammer", description: Text("Wave C builds this."))
    }
}

public struct LibraryRootView: View {
    public init() {}
    public var body: some View {
        ContentUnavailableView("Library", systemImage: "books.vertical", description: Text("Wave C builds this."))
    }
}

public struct SettingsRootView: View {
    public init() {}
    public var body: some View {
        ContentUnavailableView("Settings", systemImage: "gearshape", description: Text("Wave C builds this."))
    }
}

public struct OnboardingRootView: View {
    public var onComplete: () -> Void
    public init(onComplete: @escaping () -> Void) {
        self.onComplete = onComplete
    }
    public var body: some View {
        VStack(spacing: 16) {
            ContentUnavailableView("Welcome", systemImage: "lightbulb", description: Text("Onboarding survey lands in Wave C."))
            Button("Continue") { onComplete() }
                .buttonStyle(.borderedProminent)
        }
    }
}

/// The capture sheet — reachable from every tab via the floating capture button.
public struct CaptureSheetView: View {
    public init() {}
    public var body: some View {
        ContentUnavailableView("Capture", systemImage: "plus.circle", description: Text("Wave C builds this."))
    }
}
