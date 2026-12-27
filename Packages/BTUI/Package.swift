// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "BTUI",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "BTUI", targets: ["BTUI"]),
    ],
    targets: [
        .target(name: "BTUI"),
    ]
)
