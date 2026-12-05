// swift-tools-version: 5.9
import PackageDescription

// ScoreFlow is split in two:
//  * `ScoreFlow` (this package): the engine. Pure Swift + Apple frameworks
//    (Foundation, Accelerate). No UI, so every piece can be unit-tested on a Mac
//    with `swift test`, without a device or simulator.
//  * `App/` (Xcode project): the SwiftUI + SwiftData app that links this package.
let package = Package(
    name: "ScoreFlow",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "ScoreFlow", targets: ["ScoreFlow"]),
        .executable(name: "scoreflow-bench", targets: ["ScoreFlowBench"]),
    ],
    targets: [
        .target(name: "ScoreFlow", resources: [.copy("Resources")]),
        // Offline benchmark: renders piano audio, adds room noise, runs the full
        // pipeline and measures alignment accuracy + detection-to-turn latency.
        .executableTarget(name: "ScoreFlowBench", dependencies: ["ScoreFlow"]),
        .testTarget(name: "ScoreFlowTests", dependencies: ["ScoreFlow"]),
    ]
)
