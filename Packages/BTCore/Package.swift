// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "BTCore",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "BTCore", targets: ["BTCore"]),
    ],
    targets: [
        // Resources：webhome-sdk.js（FongMi 桥）/ HLS 默认规则 / Rex 官方模块（.copy 保留目录结构）
        .target(
            name: "BTCore",
            resources: [.copy("Resources")]
        ),
        .testTarget(
            name: "BTCoreTests",
            dependencies: ["BTCore"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
