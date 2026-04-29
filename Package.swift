// swift-tools-version: 5.9

import PackageDescription

let package = Package(
    name: "DSPMenuBarApp",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "DSPMenuBarApp", targets: ["DSPMenuBarApp"])
    ],
    targets: [
        .executableTarget(
            name: "DSPMenuBarApp",
            path: "Sources/DSPMenuBarApp"
        )
    ]
)
