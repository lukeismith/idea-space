import SwiftUI
import IdeaSpaceCore

public struct InboxRootView: View {
    public init() {}
    public var body: some View {
        ContentUnavailableView("Inbox", systemImage: "circle.dashed", description: Text("Wave C builds this."))
    }
}
