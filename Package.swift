// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Helios",
    platforms: [.macOS("27.0")],
    targets: [
        .target(name: "HeliosCore"),
        .executableTarget(name: "HeliosProbe", dependencies: ["HeliosCore"]),
        .testTarget(name: "HeliosCoreTests", dependencies: ["HeliosCore"], path: "tests/HeliosCoreTests"),
    ]
)
