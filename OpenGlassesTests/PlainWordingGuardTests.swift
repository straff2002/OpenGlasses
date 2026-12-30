import XCTest

/// The app's text says what a feature does, never how finished or how tested it is (owner decision,
/// 2026-12-20). A line of source that puts one of these phrases in a string fails here.
final class PlainWordingGuardTests: XCTestCase {

    private static let phrases = ["early support", "not yet tested", "untested", "coming soon", "sign-in is coming",
                                  "risk of instability", "supposed to work", "designed to work",
                                  "hasn't been confirmed on", "hasn't been validated", "is for testing:", "still being tested",
                                  "hasn't been tested", "not been tested", "hasn't been tried", "not been tried on",
                                  "not tried on a", "not tested on",
                                  "less tested", "invite-only", "coming in v"]

    static func offences(in text: String) -> [(line: Int, phrase: String)] {
        let lowered = text.lowercased()
        guard phrases.contains(where: lowered.contains) else { return [] }
        return lowered.components(separatedBy: "\n").enumerated().flatMap { index, line -> [(line: Int, phrase: String)] in
            guard !line.trimmingCharacters(in: .whitespaces).hasPrefix("//"), let quote = line.firstIndex(of: "\"")
            else { return [] }
            return phrases.filter(line[quote...].contains).map { (line: index + 1, phrase: $0) }
        }
    }

    func testNoScreenSaysAFeatureIsUnfinishedOrUntested() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let folders = ["OpenGlasses/Sources", "OpenGlassesWatch", "OpenGlassesWatchWidget", "GlassesActivityWidget",
                       "OpenGlassesNotificationExtension", "OpenGlassesShareExtension"]
        let paths = try folders.flatMap { folder in
            try FileManager.default.subpathsOfDirectory(atPath: root.appendingPathComponent(folder).path)
                .filter { $0.hasSuffix(".swift") }.map { "\(folder)/\($0)" }
        }
        XCTAssertGreaterThan(paths.count, 500, "sanity: the scan should be reading the app's sources")
        for path in paths {
            let text = try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
            for offence in Self.offences(in: text) {
                XCTFail("\(path):\(offence.line) says \"\(offence.phrase)\". Say what the feature does instead.")
            }
        }
    }

    func testTheScanReadsStringsAndNotComments() {
        XCTAssertEqual(Self.offences(in: "Text(\"Coming Soon\")").map(\.phrase), ["coming soon"])
        XCTAssertTrue(Self.offences(in: "/// The \"early support\" line went.").isEmpty)
        XCTAssertTrue(Self.offences(in: "let untested = [\"a\"]").isEmpty)
    }
}
