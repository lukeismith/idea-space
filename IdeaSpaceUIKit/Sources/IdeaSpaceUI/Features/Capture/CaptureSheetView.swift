import SwiftUI
import IdeaSpaceCore

/// The capture sheet — reachable from every tab via the floating capture button.
public struct CaptureSheetView: View {
    public init() {}
    public var body: some View {
        ContentUnavailableView("Capture", systemImage: "plus.circle", description: Text("Wave C builds this."))
    }
}
