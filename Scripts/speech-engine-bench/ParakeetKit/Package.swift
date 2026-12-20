// swift-tools-version: 6.2
import PackageDescription

// A thin wrapper so the bench links only FluidAudio's speech recognition. XcodeGen cannot name a
// package's traits; SwiftPM can. `traits: []` leaves out its text-to-speech, its speaker separation
// and its prebuilt text-normalisation library (SwiftPM may still download that archive, 94 MB).
// Pinned to the release whose source was read for licence and network use (README.md).
let package = Package(
    name: "ParakeetKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "ParakeetKit", targets: ["ParakeetKit"])],
    dependencies: [
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.7", traits: []),
    ],
    targets: [
        .target(name: "ParakeetKit", dependencies: [.product(name: "FluidAudio", package: "FluidAudio")]),
    ]
)
