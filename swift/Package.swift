// swift-tools-version: 5.9
import PackageDescription

/// RufusCore — portable flash-planning library for macos-rufus.
///
/// Platform UI (SwiftUI), ServiceManagement, and DiskArbitration live under
/// `Apps/` and are opened via the Xcode project on macOS. This package is
/// deliberately free of those frameworks so `swift test` runs on Linux CI.
let package = Package(
    name: "MacosRufus",
    products: [
        .library(name: "RufusCore", targets: ["RufusCore"]),
    ],
    targets: [
        .target(
            name: "RufusCore",
            path: "Sources/RufusCore"
        ),
        .testTarget(
            name: "RufusCoreTests",
            dependencies: ["RufusCore"],
            path: "Tests/RufusCoreTests",
            resources: [
                .copy("Fixtures"),
            ]
        ),
    ]
)
