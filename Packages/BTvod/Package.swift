// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "BTvod",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "BTvod", targets: ["BTvod"]),
    ],
    targets: [
        .target(name: "BTvod"),
        .testTarget(
            name: "BTvodTests",
            dependencies: ["BTvod"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
