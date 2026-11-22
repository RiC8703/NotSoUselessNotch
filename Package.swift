// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "NotSoUselessNotch",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "NotSoUselessNotch",
            path: "Sources/NotSoUselessNotch",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
