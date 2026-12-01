// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "airvol",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "AirvolCore"),
        .executableTarget(name: "airvol", dependencies: ["AirvolCore"]),
        .testTarget(name: "AirvolCoreTests", dependencies: ["AirvolCore"]),
    ]
)
