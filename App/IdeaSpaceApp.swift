import SwiftUI
import SwiftData
import UIKit
import IdeaSpaceCore
import IdeaSpaceUI

@main
struct IdeaSpaceApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var appEnvironment: AppEnvironment

    init() {
        do {
            _appEnvironment = State(initialValue: try AppEnvironment.live())
        } catch {
            fatalError("Failed to build the model container: \(error)")
        }
        NotificationRouter.shared.install()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(appEnvironment)
                .modelContainer(appEnvironment.modelContainer)
                .tint(Theme.accent)
        }
    }
}

/// Receives the APNs device token for the buddy relay (v2 plan §W5).
/// Registration is only requested when the buddy flag is on and the user is
/// signed in (see RootView's scene-phase handler), so this stays dormant in v1.x.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
    ) {
        guard BuddyConfig.isEnabled else { return }
        #if DEBUG
        let environment = APNSEnvironment.sandbox
        #else
        let environment = APNSEnvironment.production
        #endif
        Task { @MainActor in
            await BuddySession.shared.registerDevice(apnsToken: deviceToken, environment: environment)
        }
    }

    func application(
        _ application: UIApplication,
        didFailToRegisterForRemoteNotificationsWithError error: Error
    ) {
        // Best-effort: pushes are gravy, never a gate (design §8 temperament).
    }
}
