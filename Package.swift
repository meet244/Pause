// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Pause",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Pause", targets: ["Pause"]),
    ],
    targets: [
        .target(name: "PauseCore"),
        .executableTarget(name: "Pause", dependencies: ["PauseCore"]),
        .testTarget(name: "PauseCoreTests", dependencies: ["PauseCore"]),
    ]
)
