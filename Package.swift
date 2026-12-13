// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "NASBox",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(
            name: "NASBox",
            path: "Sources/NASBox",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "NASBoxTests",
            dependencies: ["NASBox"],
            path: "Tests/NASBoxTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
