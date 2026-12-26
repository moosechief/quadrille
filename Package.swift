// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Quadrille",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "SketchCore", swiftSettings: [.enableUpcomingFeature("BareSlashRegexLiterals")]),
        .target(name: "SketchUI", dependencies: ["SketchCore"]),
        .executableTarget(name: "Quadrille", dependencies: ["SketchUI"]),
        .testTarget(name: "SketchCoreTests", dependencies: ["SketchCore"]),
        .testTarget(name: "SketchUITests", dependencies: ["SketchUI", "SketchCore"]),
    ]
)
