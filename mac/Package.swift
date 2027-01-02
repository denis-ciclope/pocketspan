// swift-tools-version:6.0
import PackageDescription

let v5: [SwiftSetting] = [.swiftLanguageMode(.v5)]
let package = Package(
    name: "PocketSpan",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "PocketSpanCore", swiftSettings: v5),
        .executableTarget(name: "PocketSpan", dependencies: ["PocketSpanCore"], swiftSettings: v5),
        // The server without a window, for automatic tests only. Not part of the app.
        .executableTarget(name: "pocketspan-testserver", dependencies: ["PocketSpanCore"], swiftSettings: v5),
        .testTarget(name: "PocketSpanCoreTests", dependencies: ["PocketSpanCore", "PocketSpan"], swiftSettings: v5),
    ]
)
