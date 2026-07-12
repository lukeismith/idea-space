import SwiftUI

/// The signature capture control, floating above every tab. Wave B gives it
/// the real physics/haptics treatment; the shell-facing API stays fixed.
public struct CaptureButton: View {
    private let action: () -> Void

    public init(action: @escaping () -> Void) {
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Image(systemName: "plus")
                .font(.title2.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 56, height: 56)
                .background(Theme.accent, in: Circle())
                .shadow(radius: 4, y: 2)
        }
        .accessibilityLabel("Capture an idea")
    }
}
