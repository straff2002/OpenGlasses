import XCTest

/// Plan OP rule 5: this app speaks to consumer glasses only. Nothing of the vendor's enterprise side
/// (its service, its characteristics, its licence bundle) may appear in the app's source.
final class EvenEnterpriseGuardTests: XCTestCase {

    /// Joined here so that this file does not hold them.
    private static let needles: [String] = [
        "E" + "8450", "E" + "8401", "E" + "8402", "E" + "8403",
        "e" + "8450", "e" + "8401", "e" + "8402", "e" + "8403",
        "Enterprise" + "License", "enterprise" + "License", "enterprise" + "-licenses",
    ]
    private static let needleBytes: [Data] = needles.map { Data($0.utf8) }

    private func hits(in contents: Data) -> [String] {
        zip(Self.needles, Self.needleBytes).filter { contents.range(of: $0.1) != nil }.map(\.0)
    }

    func testNothingOfTheEnterpriseSideIsInTheApp() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("OpenGlasses/Sources")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        var read = 0
        for case let file as URL in files where ["swift", "json", "plist", "h", "m"].contains(file.pathExtension) {
            guard let contents = try? Data(contentsOf: file) else { continue }
            read += 1
            XCTAssertEqual(hits(in: contents), [], file.lastPathComponent)
        }
        XCTAssertGreaterThan(read, 100, "the scan did not find the app's source")
    }

    func testTheGuardFindsWhatItLooksFor() {
        XCTAssertEqual(hits(in: Data(("00002760-08C2-11E1-9073-0E8AC72E" + "8401").utf8)).count, 1)
        XCTAssertEqual(hits(in: Data(("00002760-08c2-11e1-9073-0e8ac72e" + "8450").utf8)).count, 1)
        XCTAssertEqual(hits(in: Data("00002760-08C2-11E1-9073-0E8AC72E5401".utf8)), [])
    }
}
