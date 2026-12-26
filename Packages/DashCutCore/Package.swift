// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "DashCutCore",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "DashCutCore",
            targets: ["DashCutCore"]
        )
    ],
    targets: [
        .target(
            name: "DashCutCore"
        ),
        .testTarget(
            name: "DashCutCoreTests",
            dependencies: ["DashCutCore"]
        )
    ]
)
