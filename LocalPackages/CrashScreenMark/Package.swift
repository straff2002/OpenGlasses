// swift-tools-version: 5.9
import PackageDescription

// Spells the names of the open screens as function names on a parked thread's stack, so an Apple
// crash log (Organizer, TestFlight) names them (Plan MB P4). It is C, in its own package, because
// every letter has to stay a separate, named function in a Release build: Swift's optimiser may
// merge functions that differ only by a constant, and the app has no bridging header.
let package = Package(
    name: "CrashScreenMark",
    platforms: [.iOS(.v17)],
    products: [
        .library(name: "CrashScreenMark", targets: ["CrashScreenMark"]),
    ],
    targets: [
        .target(name: "CrashScreenMark"),
    ]
)
