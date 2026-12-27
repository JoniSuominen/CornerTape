// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "CornerTape",
    platforms: [.iOS(.v17)],
    products: [.library(name: "CornerTape", targets: ["CornerTape"])],
    dependencies: [.package(path: "../Core")],
    targets: [
        .target(
            name: "CornerTape",
            dependencies: [.product(name: "CornerCore", package: "Core")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
