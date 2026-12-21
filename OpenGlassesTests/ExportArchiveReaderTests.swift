import XCTest
@testable import OpenGlasses

/// Plan NZ P0 — reading a ChatGPT or Claude export zip: every layout the plan describes, and a
/// named reason for every file that is not one. The zips are built from the invented fixtures at
/// run time (`AssistantImportFixtures`).
final class ExportArchiveReaderTests: XCTestCase {

    private typealias Fixtures = AssistantImportFixtures

    private func readOK(_ data: Data, limits: ExportArchiveReader.Limits = .standard,
                         file: StaticString = #filePath, line: UInt = #line) throws -> ExportArchiveReader.Reading {
        switch ExportArchiveReader.read(data: data, limits: limits) {
        case .success(let reading): return reading
        case .failure(let reason):
            XCTFail("expected a reading, got \(reason)", file: file, line: line)
            throw reason
        }
    }

    private func failure(_ data: Data, limits: ExportArchiveReader.Limits = .standard) -> ExportArchiveReader.FailureReason? {
        if case .failure(let reason) = ExportArchiveReader.read(data: data, limits: limits) { return reason }
        return nil
    }

    // MARK: - ChatGPT

    func testChatGPTSingleFile() throws {
        let reading = try readOK(try Fixtures.chatGPTSingle())
        XCTAssertEqual(reading.kind, .chatGPT)
        XCTAssertEqual(reading.layout, .chatGPTSingleFile)
        XCTAssertEqual(reading.conversationCount, 3)
        XCTAssertEqual(reading.candidates.map(\.text), Fixtures.chatGPTCandidates,
                       "custom instructions once each, though two conversations repeat them")
        XCTAssertEqual(reading.candidates.map(\.category), [
            ExportArchiveReader.profileCategory, ExportArchiveReader.profileCategory,
            ExportArchiveReader.instructionsCategory, ExportArchiveReader.instructionsCategory,
        ])
        XCTAssertTrue(reading.candidates.allSatisfy { $0.source == .chatGPTCustomInstructions })
        XCTAssertFalse(reading.candidates.contains { $0.text.contains("The person") || $0.text.contains("Their words") },
                       "the provider's framing around the fenced words is not the wearer's")
        XCTAssertEqual(reading.leftOut, 0)
    }

    func testChatGPTRecognisedByShapeWithoutItsViewerPage() throws {
        let data = Fixtures.zip([("conversations.json", try Fixtures.data("nz-chatgpt-conversations.json"))])
        let reading = try readOK(data)
        XCTAssertEqual(reading.kind, .chatGPT)
        XCTAssertEqual(reading.candidates.map(\.text), Fixtures.chatGPTCandidates)
    }

    func testChatGPTNumberedFiles() throws {
        let reading = try readOK(try Fixtures.chatGPTNumbered())
        XCTAssertEqual(reading.kind, .chatGPT)
        XCTAssertEqual(reading.layout, .chatGPTNumberedFiles)
        XCTAssertEqual(reading.conversationCount, 4)
        XCTAssertEqual(reading.candidates.map(\.text), [
            "I run a two-person bike repair shop called Spoke & Pedal in Kettle Bay.",
            "Keep answers short.",
        ], "the same instructions in both files are read once")
    }

    func testAFolderInsideTheZipAndMacOSCopiesAreIgnored() throws {
        let data = Fixtures.zip([
            ("Export/conversations.json", try Fixtures.data("nz-chatgpt-conversations.json")),
            ("Export/chat.html", Fixtures.bytes("<html></html>")),
            ("__MACOSX/Export/._conversations.json", Data([0, 1, 2, 3])),
        ])
        let reading = try readOK(data)
        XCTAssertEqual(reading.layout, .chatGPTSingleFile)
        XCTAssertEqual(reading.conversationCount, 3)
    }

    func testTheWearersWordsAreTheFencedOnes() {
        XCTAssertEqual(ExportArchiveReader.wearersWords("Framing.\n```\nKeep it short.\n```"), "Keep it short.")
        XCTAssertEqual(ExportArchiveReader.wearersWords("```Keep it short.```"), "Keep it short.")
        XCTAssertEqual(ExportArchiveReader.wearersWords("  Keep it short.  "), "Keep it short.")
        XCTAssertNil(ExportArchiveReader.wearersWords("```\n```"))
        XCTAssertNil(ExportArchiveReader.wearersWords(42))
        XCTAssertNil(ExportArchiveReader.wearersWords(nil))
    }

    // MARK: - ChatGPT: the newest custom instructions only

    /// One conversation carrying custom instructions, framed and fenced the way ChatGPT stores
    /// them. A nil field is left out; a nil time is left out.
    private func conversation(created: Double? = nil, updated: Double? = nil,
                              profile: String? = nil, instructions: String? = nil) -> [String: Any] {
        var content: [String: Any] = ["content_type": "user_editable_context"]
        if let profile {
            content["user_profile"] = "The person wrote this about themselves.\n```\n\(profile)\n```"
        }
        if let instructions {
            content["user_instructions"] = "The person asked for answers like this.\n```\n\(instructions)\n```"
        }
        var conversation: [String: Any] = [
            "title": "Settings",
            "mapping": ["n1": ["id": "n1", "message": ["content": content], "children": [String]()]],
        ]
        if let created { conversation["create_time"] = created }
        if let updated { conversation["update_time"] = updated }
        return conversation
    }

    private func readConversations(_ conversations: [[String: Any]]) throws -> ExportArchiveReader.Reading {
        let json = try JSONSerialization.data(withJSONObject: conversations)
        return try readOK(Fixtures.zip([("conversations.json", json), ("chat.html", Fixtures.bytes("<html></html>"))]))
    }

    func testOnlyTheNewestCustomInstructionsAreRead() throws {
        let reading = try readConversations([
            conversation(created: 300, instructions: "Answer in short paragraphs."),
            conversation(created: 100, instructions: "Answer in French."),
            conversation(created: 500, instructions: "Use metric units.\nKeep answers short."),
            conversation(created: 200, instructions: "Answer like a pirate."),
            conversation(created: 400, instructions: "Answer with bullet points."),
        ])
        XCTAssertEqual(reading.candidates.map(\.text), ["Use metric units.", "Keep answers short."],
                       "the newest version by create_time, wherever it sits in the file")
        XCTAssertEqual(reading.conversationCount, 5)
        XCTAssertTrue(reading.candidates.allSatisfy { $0.category == ExportArchiveReader.instructionsCategory })
    }

    func testAnEmptyNewerFieldDoesNotBlankAnOlderOne() throws {
        let reading = try readConversations([
            conversation(created: 100, instructions: "Answer in French."),
            conversation(created: 200, instructions: "Keep answers short."),
            conversation(created: 300, instructions: ""),
            conversation(created: 400, profile: "", instructions: "   "),
            conversation(created: 500),
        ])
        XCTAssertEqual(reading.candidates.map(\.text), ["Keep answers short."])
    }

    func testProfileAndInstructionsAreChosenOnTheirOwn() throws {
        let reading = try readConversations([
            conversation(created: 200, profile: "I run a two-person bike repair shop in Kettle Bay.",
                         instructions: "Answer in French."),
            conversation(created: 300, profile: "", instructions: "Keep answers short."),
            conversation(created: 100, profile: "I work with Ivo on wheel builds.",
                         instructions: "Answer like a pirate."),
        ])
        XCTAssertEqual(reading.candidates.map(\.text), [
            "I run a two-person bike repair shop in Kettle Bay.",
            "Keep answers short.",
        ])
        XCTAssertEqual(reading.candidates.map(\.category), [
            ExportArchiveReader.profileCategory, ExportArchiveReader.instructionsCategory,
        ])
        XCTAssertEqual(reading.candidates.map(\.pieceIndex), [0, 1], "one piece each, profile first")
    }

    func testNewestFallsBackToUpdateTimeAndTiesKeepTheLaterInTheFile() throws {
        let fallback = try readConversations([
            conversation(created: 50, updated: 5_000, instructions: "Answer in French."),
            conversation(updated: 60, instructions: "Keep answers short."),
            conversation(instructions: "Answer like a pirate."),
        ])
        XCTAssertEqual(fallback.candidates.map(\.text), ["Keep answers short."],
                       "create_time first, then update_time; a conversation with neither is the oldest")

        let tie = try readConversations([
            conversation(created: 100, instructions: "Answer in French."),
            conversation(created: 100, instructions: "Keep answers short."),
        ])
        XCTAssertEqual(tie.candidates.map(\.text), ["Keep answers short."], "a tie keeps the later one")

        let undated = try readConversations([
            conversation(instructions: "Answer in French."),
            conversation(instructions: "Keep answers short."),
        ])
        XCTAssertEqual(undated.candidates.map(\.text), ["Keep answers short."])
    }

    // MARK: - Claude

    func testClaudeSingleZip() throws {
        let reading = try readOK(try Fixtures.claudeSingle())
        XCTAssertEqual(reading.kind, .claude)
        XCTAssertEqual(reading.layout, .claudeSingleZip)
        XCTAssertEqual(reading.conversationCount, 3)
        XCTAssertEqual(reading.candidates.map(\.text), Fixtures.claudeCandidates)
        XCTAssertEqual(reading.candidates.map(\.category), [nil, nil, nil, nil, "Shop", "Shop"],
                       "the memory file's own heading files its lines")
        XCTAssertTrue(reading.candidates.allSatisfy { $0.source == .claudeMemory })
    }

    func testClaudeMemoriesZipPickedOnItsOwn() throws {
        let reading = try readOK(try Fixtures.claudeMemoriesZip())
        XCTAssertEqual(reading.kind, .claude)
        XCTAssertEqual(reading.layout, .claudeMemoriesZip)
        XCTAssertNil(reading.conversationCount, "the conversations are in another file")
        XCTAssertEqual(reading.candidates.map(\.text), Fixtures.claudeCandidates)
    }

    func testClaudeEveryCategoryInOneZip() throws {
        let reading = try readOK(try Fixtures.claudeAllCategories())
        XCTAssertEqual(reading.kind, .claude)
        XCTAssertEqual(reading.layout, .claudeMemoriesZip)
        XCTAssertNil(reading.conversationCount)
        XCTAssertEqual(reading.candidates.map(\.text), Fixtures.claudeCandidates)
    }

    func testClaudeConversationsWithoutTheMemoryFileSaySoByName() throws {
        XCTAssertEqual(failure(try Fixtures.claudeConversationsZip()), .conversationsOnlyMemoryElsewhere)
        let outer = Fixtures.zip([("manifest.json", Fixtures.bytes("{}")),
                                  ("conversations-000.zip", try Fixtures.claudeConversationsZip())])
        XCTAssertEqual(failure(outer), .conversationsOnlyMemoryElsewhere)
    }

    func testAnOldClaudeZipFromAnAccountWithNoMemory() throws {
        let data = Fixtures.zip([("conversations.json", try Fixtures.data("nz-claude-conversations.json")),
                                 ("users.json", Fixtures.bytes("[]"))])
        let reading = try readOK(data)
        XCTAssertEqual(reading.kind, .claude)
        XCTAssertEqual(reading.layout, .claudeSingleZip)
        XCTAssertEqual(reading.candidates, [])
        XCTAssertEqual(reading.conversationCount, 3)
    }

    func testAMemoryFileThatIsOneObject() throws {
        let object = #"{ "conversations_memory": "Rides a cargo bike on Sundays.", "unknown_field": [1, 2] }"#
        let reading = try readOK(Fixtures.zip([("memories.json", Fixtures.bytes(object))]))
        XCTAssertEqual(reading.candidates.map(\.text), ["Rides a cargo bike on Sundays."])
    }

    func testAClaudeMemoryPastTheLimitIsCounted() throws {
        let prose = (1...250).map { "Fact number \($0) about the shop." }.joined(separator: " ")
        let json = try JSONSerialization.data(withJSONObject: [["conversations_memory": prose]])
        let reading = try readOK(Fixtures.zip([("memories.json", json)]))
        XCTAssertEqual(reading.candidates.count, ImportCandidate.maximumPerImport)
        XCTAssertEqual(reading.leftOut, 50)
    }

    // MARK: - Named reasons

    func testNotAZip() {
        XCTAssertEqual(failure(Fixtures.bytes("Runs a shop.")), .notAZip)
        XCTAssertEqual(failure(Data()), .notAZip)
    }

    func testAFileThatCannotBeOpened() {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("nz-missing-\(UUID().uuidString).zip")
        guard case .failure(let reason) = ExportArchiveReader.read(fileAt: missing) else {
            return XCTFail("a missing file is not a reading")
        }
        XCTAssertEqual(reason, .unreadableFile)
    }

    func testReadingFromAFile() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("nz-\(UUID().uuidString).zip")
        try Fixtures.claudeSingle().write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        guard case .success(let reading) = ExportArchiveReader.read(fileAt: url) else {
            return XCTFail("the file reads like its bytes")
        }
        XCTAssertEqual(reading.candidates.map(\.text), Fixtures.claudeCandidates)
    }

    func testAManifestOnly() {
        XCTAssertEqual(failure(Fixtures.zip([("manifest.json", Fixtures.bytes("{}"))])), .manifestOnly)
    }

    func testAnUnknownLayout() {
        XCTAssertEqual(failure(Fixtures.zip([("notes.txt", Fixtures.bytes("Runs a shop."))])), .unknownLayout)
        let neither = #"[{ "id": "x", "messages": [] }]"#
        XCTAssertEqual(failure(Fixtures.zip([("conversations.json", Fixtures.bytes(neither))])), .unknownLayout,
                       "conversations of neither shape are not guessed at")
    }

    func testAnEntryPastItsLimit() throws {
        var small = ExportArchiveReader.Limits.standard
        small.memoryEntryBytes = 16
        XCTAssertEqual(failure(try Fixtures.claudeMemoriesZip(), limits: small), .entryTooLarge)

        var nested = ExportArchiveReader.Limits.standard
        nested.nestedZipBytes = 16
        XCTAssertEqual(failure(try Fixtures.claudeAllCategories(), limits: nested), .entryTooLarge)

        var conversations = ExportArchiveReader.Limits.standard
        conversations.conversationEntryBytes = 16
        XCTAssertEqual(failure(try Fixtures.chatGPTSingle(), limits: conversations), .entryTooLarge)

        var total = ExportArchiveReader.Limits.standard
        total.conversationTotalBytes = 16
        XCTAssertEqual(failure(try Fixtures.chatGPTNumbered(), limits: total), .entryTooLarge)
    }

    func testTooManyConversationsToCountStillBringsTheMemory() throws {
        var limits = ExportArchiveReader.Limits.standard
        limits.conversationEntryBytes = 16
        let reading = try readOK(try Fixtures.claudeSingle(), limits: limits)
        XCTAssertNil(reading.conversationCount)
        XCTAssertEqual(reading.candidates.map(\.text), Fixtures.claudeCandidates)
    }

    func testMalformedJSON() {
        XCTAssertEqual(failure(Fixtures.zip([("memories.json", Fixtures.bytes("not json {"))])), .malformedJSON)
        XCTAssertEqual(failure(Fixtures.zip([("memories.json", Fixtures.bytes(#""a string""#))])), .malformedJSON)
        XCTAssertEqual(failure(Fixtures.zip([("conversations.json", Fixtures.bytes(#"{"x": 1}"#)),
                                             ("chat.html", Fixtures.bytes("<html></html>"))])), .malformedJSON)
    }

    func testADamagedEntry() throws {
        let name = "memories.json"
        var data = Fixtures.zip([(name, try Fixtures.data("nz-claude-memories.json"))])
        // The first entry's bytes start after its 30-byte local header and its name.
        let payload = data.startIndex + 30 + name.utf8.count
        data[payload] ^= 0xFF
        XCTAssertEqual(failure(data), .unreadableEntry)
    }

    func testEveryReasonIsReachable() {
        // Each case above is one of these; a new reason needs a test here too.
        XCTAssertEqual(Set(ExportArchiveReader.FailureReason.allCases), [
            .notAZip, .unreadableFile, .unknownLayout, .manifestOnly, .conversationsOnlyMemoryElsewhere,
            .entryTooLarge, .unreadableEntry, .malformedJSON,
            // A folder's own, in `ExportFolderSourceTests`.
            .severalExports, .folderFileUnavailable,
        ])
    }
}
