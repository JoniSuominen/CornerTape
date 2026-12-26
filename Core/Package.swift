// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Core",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "CornerCore", targets: ["CornerCore"]),
    ],
    targets: [
        .target(
            name: "CornerCore",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "CornerCoreTests",
            dependencies: ["CornerCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
