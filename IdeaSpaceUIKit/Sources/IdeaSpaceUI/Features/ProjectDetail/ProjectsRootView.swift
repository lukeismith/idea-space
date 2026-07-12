import SwiftUI
import IdeaSpaceCore

public struct ProjectsRootView: View {
    public init() {}
    public var body: some View {
        ContentUnavailableView("Projects", systemImage: "circle.dashed", description: Text("Wave C builds this."))
    }
}
