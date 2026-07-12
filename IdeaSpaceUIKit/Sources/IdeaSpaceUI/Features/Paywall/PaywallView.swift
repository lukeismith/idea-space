import SwiftUI
import IdeaSpaceCore

/// Cross-feature contract: any feature that hits a Basic-tier cap presents
/// this. The signature `PaywallView()` is frozen; the body is not.
public struct PaywallView: View {
    public init() {}
    public var body: some View {
        ContentUnavailableView("idea-space Pro", systemImage: "sparkles", description: Text("Wave C builds this."))
    }
}
