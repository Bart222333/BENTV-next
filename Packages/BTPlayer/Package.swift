// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "BTPlayer",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "BTPlayer", targets: ["BTPlayer"]),
    ],
    targets: [
        .target(name: "BTPlayer"),
    ]
)
