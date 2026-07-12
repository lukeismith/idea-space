// swift-tools-version: 6.0
import PackageDescription

// iOS-only UI package: design system + feature views + the composition root.
// Kept separate from IdeaSpaceKit so `swift test` there stays a pure macOS
// build. Verify this package with the iOS-simulator triple build only.
let package = Package(
    name: "IdeaSpaceUIKit",
    platforms: [.iOS("26.0")],
    products: [
        .library(name: "IdeaSpaceUI", targets: ["IdeaSpaceUI"]),
    ],
    dependencies: [
        .package(path: "../IdeaSpaceKit"),
    ],
    targets: [
        .target(
            name: "IdeaSpaceUI",
            dependencies: [
                .product(name: "IdeaSpaceCore", package: "IdeaSpaceKit"),
            ]
        ),
    ],
    swiftLanguageModes: [.v6]
)
