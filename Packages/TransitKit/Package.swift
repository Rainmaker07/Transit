// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "TransitKit",
    platforms: [.iOS(.v17), .macOS(.v14), .watchOS(.v10)],
    products: [
        .library(name: "TransitKit", targets: ["TransitKit"]),
    ],
    targets: [
        .target(name: "TransitKit", swiftSettings: [.swiftLanguageMode(.v6)]),
        // The tests stay in Swift 5 mode for now: they share fixtures and mutable test doubles.
        .testTarget(
            name: "TransitKitTests",
            dependencies: ["TransitKit"],
            resources: [.copy("Fixtures")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
