// swift-tools-version: 6.0
import PackageDescription

// IdeaSpaceCore: models, engines, service contracts — cross-platform so unit
// tests run via `swift test` on macOS without a simulator. The UI lives in
// the sibling IdeaSpaceUIKit package (iOS-only) so this package's test build
// never pulls in UIKit.
let package = Package(
    name: "IdeaSpaceKit",
    platforms: [.iOS("26.0"), .macOS("26.0")],
    products: [
        .library(name: "IdeaSpaceCore", targets: ["IdeaSpaceCore"]),
    ],
    targets: [
        .target(
            name: "IdeaSpaceCore",
            resources: [.process("Resources")]
        ),
        .testTarget(name: "IdeaSpaceCoreTests", dependencies: ["IdeaSpaceCore"]),
        // Isolated process: migration tests materialize BOTH schema versions'
        // same-named entities, which corrupts the global entity registry for
        // any other suite sharing the process. Keep this target migration-only.
        .testTarget(name: "IdeaSpaceMigrationTests", dependencies: ["IdeaSpaceCore"]),
    ],
    swiftLanguageModes: [.v6]
)
