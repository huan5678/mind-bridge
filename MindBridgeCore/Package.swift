// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MindBridgeCore",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "MindBridgeCore", targets: ["MindBridgeCore"])
    ],
    targets: [
        .target(name: "MindBridgeCore"),
        .testTarget(name: "MindBridgeCoreTests", dependencies: ["MindBridgeCore"])
    ]
)
