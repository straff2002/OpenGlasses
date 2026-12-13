// swift-tools-version: 5.9
import PackageDescription

// Our own code, not a vendored dependency: one Objective-C function that runs a block and turns an
// NSException into an NSError, so Swift can `catch` it. Swift cannot catch an Objective-C
// exception, and some Apple APIs report a refused request only by raising one —
// `AVAudioNode.installTap(onBus:bufferSize:format:block:)` when the tap format no longer matches
// the hardware input (TestFlight builds 581–821 aborted there). It links nothing and sends nothing.
let package = Package(
    name: "ObjCExceptionCatcher",
    platforms: [.iOS(.v15), .watchOS(.v8), .macOS(.v12)],
    products: [
        .library(name: "ObjCExceptionCatcher", targets: ["ObjCExceptionCatcher"]),
    ],
    targets: [
        .target(name: "ObjCExceptionCatcher", path: "Sources/ObjCExceptionCatcher"),
    ]
)
