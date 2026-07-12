import SwiftUI
import IdeaSpaceCore

public struct SettingsRootView: View {
    public init() {}
    public var body: some View {
        ContentUnavailableView("Settings", systemImage: "circle.dashed", description: Text("Wave C builds this."))
    }
}
