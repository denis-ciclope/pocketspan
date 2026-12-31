// swift-tools-version:6.0
import PackageDescription

let v5: [SwiftSetting] = [.swiftLanguageMode(.v5)]
let package = Package(
    name: "Most",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "MostCore", swiftSettings: v5),
        .executableTarget(name: "Most", dependencies: ["MostCore"], swiftSettings: v5),
        // Сервер без окна, только для автоматических проверок. В приложение не входит.
        .executableTarget(name: "most-testserver", dependencies: ["MostCore"], swiftSettings: v5),
        .testTarget(name: "MostCoreTests", dependencies: ["MostCore"], swiftSettings: v5),
    ]
)
