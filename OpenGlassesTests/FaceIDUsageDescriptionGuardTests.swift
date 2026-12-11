import XCTest

/// iOS kills an app outright (TCC, SIGABRT) the moment it asks for Face ID without
/// `NSFaceIDUsageDescription` in its Info.plist — no prompt, no error. Build 821 did exactly that on
/// every launch with Medical mode on: `BiometricLockView` evaluates its policy from `onAppear`, so
/// the wearer could never get past the lock screen. The key had never been in the plist, and
/// nothing failed until an iPhone with Face ID turned the lock on.
///
/// This reads the authored sources and plist, so any `LAContext` use without the key fails here.
final class FaceIDUsageDescriptionGuardTests: XCTestCase {

    private static var repoRoot: URL {
        URL(fileURLWithPath: #filePath)   // <repo>/OpenGlassesTests/<thisfile>.swift
            .deletingLastPathComponent()  // <repo>/OpenGlassesTests
            .deletingLastPathComponent()  // <repo>
    }

    private func swiftFilesUsingLocalAuthentication(under folder: String) throws -> [String] {
        let root = Self.repoRoot.appendingPathComponent(folder)
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else {
            return []
        }
        var hits: [String] = []
        for case let url as URL in walker where url.pathExtension == "swift" {
            let source = try String(contentsOf: url, encoding: .utf8)
            if source.contains("import LocalAuthentication") || source.contains("LAContext(") {
                hits.append(url.path.replacingOccurrences(of: Self.repoRoot.path + "/", with: ""))
            }
        }
        return hits.sorted()
    }

    func testTheAppCarriesAFaceIDReasonWhereverItUsesLocalAuthentication() throws {
        let users = try swiftFilesUsingLocalAuthentication(under: "OpenGlasses/Sources")
        XCTAssertFalse(users.isEmpty, "The scan found no LocalAuthentication use; check the path")

        let data = try Data(contentsOf: Self.repoRoot.appendingPathComponent("OpenGlasses/Info.plist"))
        let plist = try XCTUnwrap(
            PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        let reason = plist["NSFaceIDUsageDescription"] as? String ?? ""
        XCTAssertFalse(reason.isEmpty,
                       "OpenGlasses/Info.plist lacks NSFaceIDUsageDescription, and iOS aborts the app " +
                       "on the first Face ID request. Used by: \(users.joined(separator: ", "))")
    }
}
