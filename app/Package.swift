// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "amusic",
    platforms: [.macOS("27.0")],
    products: [
        .executable(name: "amusic", targets: ["AmusicApp"]),
    ],
    targets: [
        // Models, helper bridge, download queue and persistence. No UI.
        .target(name: "AmusicCore"),
        // SwiftUI views and the app entry point.
        .executableTarget(name: "AmusicApp", dependencies: ["AmusicCore"]),
        .testTarget(name: "AmusicCoreTests", dependencies: ["AmusicCore"], resources: [.copy("Fixtures")]),
    ]
)
