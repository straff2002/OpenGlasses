import XCTest
@testable import OpenGlasses

/// CXR-L needs no ExternalAccessory declaration.
final class RokidAccessoryProtocolGuardTests: XCTestCase {

    // `#filePath` is baked in at compile time, so it resolves the same on a developer machine and
    // in CI, and the simulator shares the host filesystem.
    private static var repoRoot: URL {
        URL(fileURLWithPath: #filePath)   // <repo>/OpenGlassesTests/<thisfile>.swift
            .deletingLastPathComponent()  // <repo>/OpenGlassesTests
            .deletingLastPathComponent()  // <repo>
    }

    private func authoredAccessoryProtocols() throws -> [String] {
        let url = Self.repoRoot.appendingPathComponent("OpenGlasses/Info.plist")
        let data = try Data(contentsOf: url)
        let parsed = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        let info = try XCTUnwrap(parsed as? [String: Any], "OpenGlasses/Info.plist is not a dictionary")
        return info["UISupportedExternalAccessoryProtocols"] as? [String] ?? []
    }

    func testCommittedInfoPlistDeclaresNoRokidProtocol() throws {
        let declared = try authoredAccessoryProtocols()
        for rokid in ["com.rokid.global.aiglasses", "com.rokid.aiglasses"] {
            XCTAssertFalse(
                declared.contains(rokid),
                "\(rokid) must stay out of the app."
            )
        }
    }

    /// The positive control: the guard reads the real key, so the Meta protocol it sits beside
    /// is found. Without this, a renamed key would make the test above pass vacuously.
    func testGuardReadsTheAccessoryProtocolList() throws {
        XCTAssertTrue(try authoredAccessoryProtocols().contains("com.meta.ar.wearable"))
    }
}
