// swift-tools-version: 6.0
import PackageDescription

// IdeaSpaceCore: models, engines, service contracts — cross-platform so unit
// tests run via `swift test` on macOS without a simulator.
// IdeaSpaceUI: design system + feature views + platform services — iOS only;
// build it (and the app) with xcodebuild against an iOS destination.
let package = Package(
    name: "IdeaSpaceKit",
    platforms: [.iOS("26.0"), .macOS("26.0")],
    products: [
        .library(name: "IdeaSpaceCore", targets: ["IdeaSpaceCore"]),
        .library(name: "IdeaSpaceUI", targets: ["IdeaSpaceUI"]),
    ],
    targets: [
        .target(
            name: "IdeaSpaceCore",
            resources: [.process("Resources")]
        ),
        .target(name: "IdeaSpaceUI", dependencies: ["IdeaSpaceCore"]),
        .testTarget(name: "IdeaSpaceCoreTests", dependencies: ["IdeaSpaceCore"]),
    ],
    swiftLanguageModes: [.v6]
)
