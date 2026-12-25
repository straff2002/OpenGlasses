import XCTest
@testable import OpenGlasses

/// Plan OB P2: what the source of the screens may not do.
final class AgentScreensGuardTests: XCTestCase {

    private func views() throws -> [(name: String, text: String)] {
        let found = SourceTree.appSources(under: "App/Views/Agents").map { (name: $0.path, text: $0.text) }
        XCTAssertEqual(found.count, 4)
        return found
    }

    /// An address is a password: it is read where it is used and never held by a screen.
    func testNoScreenKeepsAnAddress() throws {
        for view in try views() {
            for line in view.text.split(separator: "\n") where line.contains("@State") {
                XCTAssertFalse(line.contains("addressToCopy") || line.contains("secret"), "\(view.name): \(line)")
            }
            XCTAssertFalse(view.text.contains("PrivacyLog"), "\(view.name): nothing here is logged")
        }
    }

    func testTheClipboardCopyIsLocalAndExpires() throws {
        let text = try XCTUnwrap(try views().first { $0.name.hasSuffix("YourAgentsView.swift") }).text
        XCTAssertTrue(text.contains(".localOnly: true"))
        XCTAssertTrue(text.contains(".expirationDate:"))
        for view in try views() { XCTAssertFalse(view.text.contains("UIPasteboard.general.string"), view.name) }
        XCTAssertEqual(AgentAddressClipboard.lifetime, 120)
    }

    /// What an agent sent is text to read: no link, no markdown, no way to run it again.
    func testAnAgentsWordsAreOnlyText() throws {
        let text = try XCTUnwrap(try views().first { $0.name.hasSuffix("AgentActivityView.swift") }).text
        XCTAssertTrue(text.contains("Text(verbatim: input)"))
        for banned in ["Link(", "openURL", "markdown", "LocalizedStringKey", "Run again"] {
            XCTAssertFalse(text.contains(banned), banned)
        }
    }
}
