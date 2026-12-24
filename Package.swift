// swift-tools-version: 6.0
// SPDX-License-Identifier: GPL-3.0-only
import PackageDescription

let package = Package(
    name: "MicOnDeck",
    platforms: [.macOS(.v15)],
    products: [.executable(name: "MicOnDeck", targets: ["MicOnDeck"])],
    targets: [
        .target(name: "MicCore"),
        .executableTarget(name: "MicOnDeck", dependencies: ["MicCore"]),
        .executableTarget(name: "DeviceCheck", dependencies: ["MicCore"]),
        .testTarget(name: "MicCoreTests", dependencies: ["MicCore"])
    ]
)
