// swift-tools-version:6.0
import PackageDescription

// Swift 5 language mode avoids strict-concurrency friction with CoreAudio C callbacks.
// All runtime work happens on one serial DispatchQueue, so data races are prevented by design.
let swift5: [SwiftSetting] = [.swiftLanguageMode(.v5)]

let package = Package(
    name: "airvol",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "AirvolCore", swiftSettings: swift5),
        .executableTarget(name: "airvol", dependencies: ["AirvolCore"], swiftSettings: swift5),
        .testTarget(name: "AirvolCoreTests", dependencies: ["AirvolCore"], swiftSettings: swift5),
    ]
)
