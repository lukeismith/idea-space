import SwiftUI
import IdeaSpaceCore

public struct TodayRootView: View {
    public init() {}
    public var body: some View {
        ContentUnavailableView("Today", systemImage: "circle.dashed", description: Text("Wave C builds this."))
    }
}
