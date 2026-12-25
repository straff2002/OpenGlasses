import XCTest
@testable import OpenGlasses

/// Plan OB P2, P2b: what the source of the screens may not do.
final class AgentScreensGuardTests: XCTestCase {

    private func views() throws -> [(name: String, text: String)] {
        let found = SourceTree.appSources(under: "App/Views/Agents").map { (name: $0.path, text: $0.text) }
        XCTAssertEqual(found.count, 5)
        return found
    }

    /// A one-time code works like a password: it is read where it is drawn and never kept by a screen.
    func testNoScreenKeepsACodeOrASecret() throws {
        for view in try views() {
            for line in view.text.split(separator: "\n") where ["@State", "@AppStorage", "@SceneStorage"].contains(where: line.contains) {
                for banned in ["AgentPairingCode", "pairingCode", "secret", "wireText", "displayText"] {
                    XCTAssertFalse(line.contains(banned), "\(view.name): \(line)")
                }
            }
            XCTAssertFalse(view.text.contains("secretText"), "\(view.name): the read secret is never drawn")
            XCTAssertFalse(view.text.contains("PrivacyLog"), "\(view.name): nothing here is logged")
        }
    }

    /// Only the public address is ever copied or shared. The code is typed.
    func testTheCodeIsNeverCopiedOrShared() throws {
        var writes: [String] = [], puts: [String] = [], shares: [String] = []
        for view in try views() {
            for line in view.text.split(separator: "\n").map({ $0.trimmingCharacters(in: .whitespaces) }) {
                if line.contains("asteboard.") && !line.hasPrefix("static func put") { writes.append(line) }
                if line.contains("AgentAddressClipboard.put(") { puts.append(line) }
                if line.contains("ShareLink(") { shares.append(line) }
            }
        }
        XCTAssertEqual(writes, ["pasteboard.string = publicAddress"])
        XCTAssertEqual(puts, ["AgentAddressClipboard.put(address)"])
        XCTAssertEqual(shares, ["ShareLink(item: commands) { Text(\"Send to your computer\") }"])
        let text = try XCTUnwrap(try views().first { $0.name.hasSuffix("AgentSignInView.swift") }).text
        XCTAssertEqual(text.components(separatedBy: "CopyAgentAddressButton(address: record.publicAddress)").count, 2)
        XCTAssertTrue(text.contains("let commands = guide.commands(address: record.publicAddress)"))
        // The code itself is drawn in one place, without text selection, and read out letter by letter.
        XCTAssertEqual(text.components(separatedBy: "code.displayText").count, 2)
        XCTAssertTrue(text.contains(".privacySensitive()"))
        XCTAssertTrue(text.contains("code.spokenText"))
        let codeView = try XCTUnwrap(text.components(separatedBy: "struct AgentCodeView").last?.components(separatedBy: "\n}").first)
        XCTAssertFalse(codeView.contains("textSelection"))
    }

    /// The wearer is told not to hand the code over, beside the code.
    func testTheWarningIsBesideTheCode() throws {
        let text = try XCTUnwrap(try views().first { $0.name.hasSuffix("AgentSignInView.swift") }).text
        XCTAssertTrue(text.contains("Never give this code to anyone who asks for it"))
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
