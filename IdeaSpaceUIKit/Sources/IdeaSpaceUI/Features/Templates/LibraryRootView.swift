import SwiftUI
import IdeaSpaceCore

public struct LibraryRootView: View {
    public init() {}
    public var body: some View {
        ContentUnavailableView("Library", systemImage: "circle.dashed", description: Text("Wave C builds this."))
    }
}
