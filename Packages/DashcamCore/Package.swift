// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "DashcamCore",
    platforms: [.macOS(.v26), .iOS(.v26)],
    products: [
        .library(name: "DashcamCore", targets: ["DashcamCore", "DashcamMedia"])
    ],
    targets: [
        .target(name: "DashcamCore"),
        .target(name: "DashcamMedia", dependencies: ["DashcamCore"]),
        .testTarget(name: "DashcamCoreTests", dependencies: ["DashcamCore"]),
        .testTarget(name: "DashcamMediaTests", dependencies: ["DashcamMedia"]),
    ]
)
