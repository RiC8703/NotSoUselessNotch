// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "LockScreenSpike",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "LockScreenSpike",
            path: "Sources/LockScreenSpike",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
