// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "BTCore",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "BTCore", targets: ["BTCore"]),
    ],
    targets: [
        .target(name: "BTCore"),
        .testTarget(name: "BTCoreTests", dependencies: ["BTCore"]),
    ]
)
