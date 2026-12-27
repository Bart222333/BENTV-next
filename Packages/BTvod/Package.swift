// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "BTvod",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "BTvod", targets: ["BTvod"]),
    ],
    targets: [
        // quickjs-ng v0.17.0（MIT）引擎源码 + Swift 桥接 shim（参考源码/tvbox-silicon/Vendor/QuickJS）
        .target(name: "CQuickJS", publicHeadersPath: "."),
        .target(
            name: "BTvod",
            dependencies: ["CQuickJS"],
            resources: [.copy("Resources")]
        ),
        .testTarget(
            name: "BTvodTests",
            dependencies: ["BTvod"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
