// swift-tools-version: 6.2
import PackageDescription

// The deployment target (macOS 27) also appears in packaging/macos/Info.plist.
let package = Package(
    name: "Skala",
    platforms: [.macOS("27.0")],
    targets: [
        .executableTarget(
            name: "Skala",
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
        .testTarget(
            name: "SkalaTests",
            dependencies: ["Skala"]
        ),
    ]
)
