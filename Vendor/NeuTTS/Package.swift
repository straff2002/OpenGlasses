// swift-tools-version: 5.9
import PackageDescription

// The NeuTTS library for the on-device NeuTTS voice (Plan PP): a dynamic framework, so its own copy
// of ggml stays apart from llama.cpp's. It exports only the C functions in neutts.h. Built without
// usage reporting by Scripts/build-neutts-framework.sh from the pins in REVISION. The licence and
// the notices of what it includes are inside each framework, so they ship in the app.
let package = Package(
    name: "NeuTTS",
    platforms: [.iOS(.v16)],
    products: [
        .library(name: "NeuTTS", targets: ["NeuTTS"]),
    ],
    targets: [
        .binaryTarget(name: "NeuTTS", path: "Frameworks/NeuTTS.xcframework"),
    ]
)
