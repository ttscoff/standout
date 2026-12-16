// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "StandOut",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "StandOutCore", targets: ["StandOutCore"])
    ],
    targets: [
        .target(name: "StandOutCore"),
        .testTarget(name: "StandOutCoreTests", dependencies: ["StandOutCore"])
    ]
)
