// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "RetroCore",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "AudioKit", targets: ["AudioKit"]),
        .library(name: "BandcampKit", targets: ["BandcampKit"]),
        .library(name: "PlayerDomain", targets: ["PlayerDomain"]),
        .library(name: "ThemeKit", targets: ["ThemeKit"]),
        .library(name: "StorageKit", targets: ["StorageKit"])
    ],
    dependencies: [
        .package(url: "https://github.com/weichsel/ZIPFoundation.git", exact: "0.9.20"),
        .package(url: "https://github.com/CreatureSurvive/SwiftCast.git", exact: "1.0.1")
    ],
    targets: [
        .target(name: "AudioMeter"),
        .target(name: "AudioKit", dependencies: ["PlayerDomain", "AudioMeter", "SwiftCast"]),
        .target(name: "PlayerDomain"),
        .target(name: "BandcampKit"),
        .target(name: "ThemeKit", dependencies: [.product(name: "ZIPFoundation", package: "ZIPFoundation")]),
        .target(name: "StorageKit", dependencies: ["AudioKit", "PlayerDomain"]),
        .testTarget(name: "StorageKitTests", dependencies: ["StorageKit", "PlayerDomain"]),
        .testTarget(name: "ThemeKitTests", dependencies: ["ThemeKit", .product(name: "ZIPFoundation", package: "ZIPFoundation")]),
        .testTarget(name: "PlayerDomainTests", dependencies: ["PlayerDomain"]),
        .testTarget(name: "BandcampKitTests", dependencies: ["BandcampKit"]),
        .testTarget(
            name: "AudioKitTests", dependencies: ["AudioKit", "PlayerDomain"], path: "Tests/AudioKit",
            resources: [.copy("Fixtures")]
        )
    ]
)
