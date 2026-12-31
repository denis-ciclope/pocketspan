// swift-tools-version:6.0
import PackageDescription

let v5: [SwiftSetting] = [.swiftLanguageMode(.v5)]
let package = Package(
    name: "PocketSpan",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "PocketSpanCore", swiftSettings: v5),
        .executableTarget(name: "PocketSpan", dependencies: ["PocketSpanCore"], swiftSettings: v5),
        // Сервер без окна, только для автоматических проверок. В приложение не входит.
        .executableTarget(name: "pocketspan-testserver", dependencies: ["PocketSpanCore"], swiftSettings: v5),
        .testTarget(name: "PocketSpanCoreTests", dependencies: ["PocketSpanCore"], swiftSettings: v5),
    ]
)
