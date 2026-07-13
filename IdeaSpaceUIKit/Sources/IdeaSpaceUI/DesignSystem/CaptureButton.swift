import SwiftUI

/// The signature capture control — a 56pt accent circle that floats above every
/// tab. Press physics: a spring scale-down with a soft haptic on touch-down so
/// the app's core gesture feels physical (charter §9).
public struct CaptureButton: View {
    private let action: () -> Void

    public init(action: @escaping () -> Void) {
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Image(systemName: "plus")
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 56, height: 56)
                .background(Theme.accent, in: Circle())
        }
        .buttonStyle(CapturePressStyle())
        .accessibilityLabel("Capture an idea")
        .accessibilityAddTraits(.isButton)
    }
}

/// Spring press-down + touch-down haptic, shared shadow that eases with the press.
private struct CapturePressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .themeShadow(Theme.Shadows.floating)
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.55), value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, pressed in
                if pressed { Haptics.press() }
            }
    }
}

#if DEBUG
#Preview("CaptureButton") {
    CaptureButton {}
        .padding(Theme.Spacing.xl)
}
#endif
