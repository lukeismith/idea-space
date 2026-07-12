import SwiftUI
import IdeaSpaceCore

public struct OnboardingRootView: View {
    public var onComplete: () -> Void

    public init(onComplete: @escaping () -> Void) {
        self.onComplete = onComplete
    }

    public var body: some View {
        VStack(spacing: Theme.Spacing.m) {
            ContentUnavailableView("Welcome", systemImage: "lightbulb", description: Text("Onboarding survey lands in Wave C."))
            Button("Continue") { onComplete() }
                .buttonStyle(.borderedProminent)
        }
    }
}
