// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "MinimalTab",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "MinimalTab", targets: ["MinimalTab"])
    ],
    targets: [
        .executableTarget(
            name: "MinimalTab"
        )
    ]
)
