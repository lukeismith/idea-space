import SwiftUI
import IdeaSpaceCore

/// Cross-feature contract: Today, Inbox, and Library all navigate here.
/// The signature `ProjectDetailView(project:)` is frozen; the body is not.
public struct ProjectDetailView: View {
    private let project: Project

    public init(project: Project) {
        self.project = project
    }

    public var body: some View {
        ContentUnavailableView(project.title, systemImage: "hammer", description: Text("Wave C builds this."))
    }
}
