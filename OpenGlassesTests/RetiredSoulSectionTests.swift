import XCTest
@testable import OpenGlasses

/// The default soul once told the agent to write its reasoning in `<think>` tags. Anthropic's models
/// decline a request that asks for that, and the soul goes with every scheduled run: on build 858 a
/// scheduled task failed 26 times in a row. The section is gone from the default, and taken out of
/// a soul an earlier build saved.
@MainActor
final class RetiredSoulSectionTests: XCTestCase {

    /// The section exactly as it shipped; `reader` is the one word that changed between builds.
    private func section(reader: String = "user") -> String {
        """
        ## Structured Reasoning
        Before taking any action or calling any tool, output your reasoning inside <think>...</think> tags.
        This is your private scratchpad — it will NOT be spoken aloud to the \(reader).

        Use it to:
        - Analyze what the user is actually asking for (not just the literal words)
        - Consider which tools or approach to use and why
        - Evaluate whether you have enough information or need to ask
        - For multi-step tasks: plan the sequence before starting
        - Check if your planned action matches the safety level (free/confirm/never/yield)

        Example:
        <think>User said "call mom". I should use phone_call with contact name "Mom".
        This is a confirm-first action, so I'll repeat it back before calling.</think>
        Sure, I'll call Mom for you. Shall I go ahead?

        Keep <think> blocks brief — a few sentences, not paragraphs.
        Never put user-facing content inside <think> tags. Everything outside the tags is spoken aloud.

        """
    }

    private let before = "# My Agent\n\n## Memory\n- Use it to: remember things\n\n"
    private let after = "## Channels\n- Voice: Primary channel."

    func testNoDefaultDocumentAsksForReasoningInTheReply() {
        for type in AgentDocumentStore.DocumentType.allCases {
            let text = type.defaultContent.lowercased()
            for phrase in ["<think", "scratchpad", "output your reasoning", "show your reasoning"] {
                XCTAssertFalse(text.contains(phrase), "\(type.rawValue) has \"\(phrase)\"")
            }
        }
        XCTAssertTrue(AgentDocumentStore.defaultSoul.contains("## Memory"))
        XCTAssertTrue(AgentDocumentStore.defaultSoul.contains("## Channels"))
    }

    func testTheShippedSectionGoesAndTheRestStays() {
        for reader in ["user", "wearer"] {
            let cleaned = AgentDocumentStore.removingRetiredSoulSection(from: before + section(reader: reader) + after)
            XCTAssertEqual(cleaned, before + after, reader)
            XCTAssertEqual(AgentDocumentStore.removingRetiredSoulSection(from: cleaned), cleaned, "idempotent")
        }
        let last = AgentDocumentStore.removingRetiredSoulSection(from: before + section())
        XCTAssertEqual(last.trimmingCharacters(in: .newlines), before.trimmingCharacters(in: .newlines),
                       "the last section of the document")
    }

    func testALineAddedToTheSectionStaysUnderItsHeading() {
        let edited = before + section() + "- Always check the van first\n\n" + after
        let cleaned = AgentDocumentStore.removingRetiredSoulSection(from: edited)
        XCTAssertTrue(cleaned.contains("## Structured Reasoning"))
        XCTAssertTrue(cleaned.contains("- Always check the van first"))
        XCTAssertFalse(cleaned.contains("<think>"))
        XCTAssertTrue(cleaned.hasPrefix(before))
        XCTAssertTrue(cleaned.hasSuffix(after))
    }

    func testASoulWithoutTheSectionIsUntouched() {
        let own = "# Mine\n\n## Structured Reasoning\n- Keep it short\n\nExample:\nUse it to:"
        XCTAssertEqual(AgentDocumentStore.removingRetiredSoulSection(from: before + after), before + after)
        XCTAssertEqual(AgentDocumentStore.removingRetiredSoulSection(from: "Use it to:\nExample:"), "Use it to:\nExample:")
        XCTAssertTrue(AgentDocumentStore.removingRetiredSoulSection(from: own).contains("- Keep it short"))
    }

    func testASavedSoulIsCleanedOnDiskAndInTheAgentContext() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("RetiredSoul-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent(AgentDocumentStore.DocumentType.soul.filename)
        try (before + section() + after).write(to: file, atomically: true, encoding: .utf8)

        let store = AgentDocumentStore(directory: directory)
        XCTAssertEqual(store.soul, before + after)
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), before + after)
        XCTAssertFalse(try XCTUnwrap(store.agentContext()).contains("<think>"))
    }
}
