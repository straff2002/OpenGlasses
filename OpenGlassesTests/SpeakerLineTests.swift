import XCTest
@testable import OpenGlasses

/// Plan NP P0: the one speaker line. Apple's on-device model read *Address them directly as "you"*
/// as a name ("Good morning, you"). Without a name the line asks for the second person and never
/// mentions the word "you"; with one, the name is a quoted value used only now and then.
final class SpeakerLineTests: XCTestCase {

    func testWithoutANameTheWordYouIsNeverMentioned() {
        for device in AssistantIdentity.Device.allCases {
            let line = SpeakerLine.text(name: nil, device: device, assistantName: "Avenkin")
            XCTAssertTrue(line.contains("Speak to them in the second person."), line)
            XCTAssertFalse(line.contains("\"you\""), line)
            XCTAssertFalse(line.lowercased().contains("as you"), line)
            XCTAssertFalse(line.contains("\"you"), line)
            XCTAssertTrue(line.hasSuffix("Never address Avenkin — that is your own name."), line)
        }
    }

    func testEmptyNameIsNoName() {
        XCTAssertEqual(SpeakerLine.text(name: "", device: .phone, assistantName: "Avenkin"),
                       SpeakerLine.text(name: nil, device: .phone, assistantName: "Avenkin"))
    }

    func testGlassesSayWhoIsWearingThem() {
        XCTAssertTrue(SpeakerLine.text(name: nil, device: .glasses, assistantName: "Avenkin")
            .hasPrefix("The person speaking to you is the user wearing the glasses."))
        XCTAssertTrue(SpeakerLine.text(name: nil, device: .phone, assistantName: "Avenkin")
            .hasPrefix("The person speaking to you is the user."))
    }

    func testANameIsQuotedAndUsedRarely() {
        let line = SpeakerLine.text(name: "Sam", device: .phone, assistantName: "Aria")
        XCTAssertEqual(line, "The person speaking to you is the user, whose name is \"Sam\". "
                       + "Speak to them in the second person. Use their name rarely: at most once in a conversation, "
                       + "for example when greeting them. Most replies should not include it. "
                       + "Never address Aria — that is your own name.")
        XCTAssertFalse(line.contains("\"you\""))
    }

    func testMedicalComplianceKeepsTheNameOffCloudRoutesOnly() {
        XCTAssertEqual(SpeakerLine.name(stored: "Sam", route: .onDevice, medicalCompliance: false), "Sam")
        XCTAssertEqual(SpeakerLine.name(stored: "Sam", route: .cloud, medicalCompliance: false), "Sam")
        XCTAssertEqual(SpeakerLine.name(stored: "Sam", route: .onDevice, medicalCompliance: true), "Sam")
        XCTAssertNil(SpeakerLine.name(stored: "Sam", route: .cloud, medicalCompliance: true))
        XCTAssertNil(SpeakerLine.name(stored: nil, route: .onDevice, medicalCompliance: false))
    }

    func testCurrentReadsTheStoredName() {
        let key = Config.preferredNameKey
        let saved = UserDefaults.standard.object(forKey: key)
        defer {
            if let saved { UserDefaults.standard.set(saved, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        }
        UserDefaults.standard.removeObject(forKey: key)
        XCTAssertFalse(SpeakerLine.current(device: .phone, route: .onDevice).contains("whose name is"))
        UserDefaults.standard.set("Sam", forKey: key)
        XCTAssertTrue(SpeakerLine.current(device: .phone, route: .onDevice).contains("whose name is \"Sam\""))
    }

    // MARK: - Guard

    private static let sources = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("OpenGlasses/Sources")

    /// No other file builds a speaker line, and the old "you" wording is gone. Comments are skipped.
    func testNoOtherSpeakerLineInSources() throws {
        let enumerator = try XCTUnwrap(FileManager.default.enumerator(at: Self.sources, includingPropertiesForKeys: nil))
        var offenders: [String] = []
        var scanned = 0
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            scanned += 1
            guard url.lastPathComponent != "SpeakerLine.swift" else { continue }
            let code = try String(contentsOf: url, encoding: .utf8)
                .components(separatedBy: "\n")
                .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
                .joined(separator: "\n")
            if code.contains("Address them directly as") || code.contains("The person speaking to you is") {
                offenders.append(url.lastPathComponent)
            }
        }
        XCTAssertGreaterThan(scanned, 100, "the scan must reach the sources")
        XCTAssertEqual(offenders, [], "build the speaker line with SpeakerLine")
    }

    /// The three prompts that had a speaker line use the builder, each on its own route.
    func testThePromptBuildersUseIt() throws {
        let llm = try String(contentsOf: Self.sources.appendingPathComponent("Services/LLMService.swift"), encoding: .utf8)
        XCTAssertEqual(llm.components(separatedBy: "SpeakerLine.current(device: device, route: .onDevice)").count - 1, 2,
                       "the lean on-device prompt and Apple's")
        XCTAssertEqual(llm.components(separatedBy: "SpeakerLine.current(device: device, route: .cloud)").count - 1, 1,
                       "the condensed cloud prompt")
    }
}
