// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Helios",
    platforms: [.macOS("27.0")],
    products: [
        .library(name: "HeliosMenu", targets: ["HeliosMenu"]),
    ],
    targets: [
        .target(name: "HeliosCore"),
        .target(name: "HeliosMenu", dependencies: ["HeliosCore"]),
        .executableTarget(name: "Helios", dependencies: ["HeliosMenu"]),
        .executableTarget(name: "HeliosProbe", dependencies: ["HeliosCore"]),
        .testTarget(name: "HeliosCoreTests", dependencies: ["HeliosCore"], path: "tests/HeliosCoreTests"),
    ]
)
