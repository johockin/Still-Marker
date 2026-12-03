// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "StillMarkerCore",
    platforms: [.macOS(.v13)],
    products: [.library(name: "StillMarkerCore", targets: ["StillMarkerCore"])],
    targets: [
        .target(name: "StillMarkerCore"),
        .testTarget(name: "StillMarkerCoreTests", dependencies: ["StillMarkerCore"])
    ]
)
