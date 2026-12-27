// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "BTPlayer",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "BTPlayer", targets: ["BTPlayer"]),
    ],
    dependencies: [
        // APTV 同款播放内核：双内核自动切换（KSAVPlayer/KSMEPlayer），见技术方案 §6.4
        .package(url: "https://github.com/kingslay/KSPlayer.git", branch: "main"),
        // 测试用：站源运行时（HLS 代理探针需要真实 m3u8）
        .package(path: "../BTvod"),
    ],
    targets: [
        .target(
            name: "BTPlayer",
            dependencies: [
                .product(name: "KSPlayer", package: "KSPlayer"),
                .product(name: "KSPlayerUI", package: "KSPlayer"),
            ],
            // Resources：内置中文字幕字体（Noto Sans CJK SC，参照 Arcane SubtitleFonts）
            resources: [.copy("Resources")]
        ),
        .testTarget(
            name: "BTPlayerTests",
            dependencies: ["BTPlayer", "BTvod"]
        ),
    ]
)
