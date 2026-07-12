import SwiftUI
import SwiftData
import IdeaSpaceCore
import IdeaSpaceUI

@main
struct IdeaSpaceApp: App {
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
