// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ScoreFlow",
    platforms: [
        .macOS(.v14),
        .iOS(.v17)
    ],
    products: [
        .library(
            name: "ScoreFlow",
            targets: ["ScoreFlow"]),
    ],
    dependencies: [
        .package(url: "https://github.com/AudioKit/AudioKit.git", from: "5.6.0"),
        .package(url: "https://github.com/AudioKit/SoundpipeAudioKit.git", from: "5.6.0")
    ],
    targets: [
        .target(
            name: "ScoreFlow",
            dependencies: [
                .product(name: "AudioKit", package: "AudioKit"),
                .product(name: "SoundpipeAudioKit", package: "SoundpipeAudioKit")
            ],
            path: "Sources/ScoreFlow"
        ),
        .testTarget(
            name: "ScoreFlowTests",
            dependencies: ["ScoreFlow"],
            path: "Tests/ScoreFlowTests"
        ),
    ]
)
