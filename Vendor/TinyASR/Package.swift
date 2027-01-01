// swift-tools-version: 5.9
import PackageDescription

// The TinyASR engine for transcribing saved recordings (Plan PX): a dynamic framework that exports
// only the C functions in TinyASR.h. Built by Scripts/build-tinyasr-framework.sh from the pin in
// REVISION and the interface in shim/. The licence is inside the framework, so it ships in the app.
let package = Package(
    name: "TinyASR",
    platforms: [.iOS(.v17)],
    products: [
        .library(name: "TinyASR", targets: ["TinyASR"]),
    ],
    targets: [
        .binaryTarget(name: "TinyASR", path: "Frameworks/TinyASR.xcframework"),
    ]
)
