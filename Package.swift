// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "nordpiano",
    platforms: [.macOS(.v13), .iOS(.v16)],
    products: [
        // Shared wire protocol for remote companion apps (iOS Xcode project in ios/).
        .library(name: "NordRemoteKit", targets: ["NordRemoteKit"]),
    ],
    targets: [
        .target(name: "NordPianoCore"),
        .target(name: "NordRemoteKit"),
        .target(name: "NordMoog"),
        .target(name: "NordTonewheel"),
        .target(
            name: "NordPianoEngine",
            dependencies: ["NordPianoCore", "NordMoog", "NordTonewheel"]
        ),
        .executableTarget(
            name: "nordpiano",
            dependencies: ["NordPianoCore", "NordPianoEngine"]
        ),
        .executableTarget(
            name: "NordPianoApp",
            dependencies: ["NordPianoCore", "NordPianoEngine", "NordRemoteKit"]
        ),
        .testTarget(
            name: "NordPianoCoreTests",
            dependencies: ["NordPianoCore", "NordPianoEngine", "NordTonewheel"]
        ),
        .testTarget(
            name: "NordMoogTests",
            dependencies: ["NordMoog"]
        ),
        .testTarget(
            name: "NordTonewheelTests",
            dependencies: ["NordTonewheel"]
        ),
        .testTarget(
            name: "NordRemoteKitTests",
            dependencies: ["NordRemoteKit"]
        ),
    ]
)
