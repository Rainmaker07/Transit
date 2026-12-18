// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "TransitKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "TransitKit", targets: ["TransitKit"]),
    ],
    targets: [
        .target(name: "TransitKit", swiftSettings: [.enableExperimentalFeature("StrictConcurrency")]),
        .testTarget(
            name: "TransitKitTests",
            dependencies: ["TransitKit"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
