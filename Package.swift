// swift-tools-version: 6.2
import PackageDescription

let settings: [SwiftSetting] = [.swiftLanguageMode(.v5)]

let package = Package(
    name: "Hark",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "Hark", targets: ["Hark"]),
        .executable(name: "hark-cli", targets: ["hark-cli"]),
    ],
    targets: [
        .target(name: "HarkCore", swiftSettings: settings),
        .executableTarget(name: "Hark", dependencies: ["HarkCore"], swiftSettings: settings),
        .executableTarget(name: "hark-cli", dependencies: ["HarkCore"], swiftSettings: settings),
    ]
)
