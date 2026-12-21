import XCTest
@testable import OpenGlasses

/// Plan NZ P2 — every conversation out of a ChatGPT or Claude export, in one shape: the thread the
/// wearer saw (never a regenerated-away reply), text only, both layouts read alike, within the
/// limits, and a named reason, never a crash, for anything else. Zips are built from the invented
/// fixtures at run time (`AssistantImportFixtures`).
final class ExportConversationReaderTests: XCTestCase {

    private typealias Fixtures = AssistantImportFixtures
    private typealias Reader = ExportConversationReader

    private func readOK(_ data: Data, limits: Reader.Limits = .standard,
                        file: StaticString = #filePath, line: UInt = #line) throws -> Reader.Reading {
        switch Reader.read(data: data, limits: limits) {
        case .success(let reading): return reading
        case .failure(let reason):
            XCTFail("expected a reading, got \(reason)", file: file, line: line)
            throw reason
        }
    }

    private func failure(_ data: Data, limits: Reader.Limits = .standard) -> Reader.FailureReason? {
        if case .failure(let reason) = Reader.read(data: data, limits: limits) { return reason }
        return nil
    }

    private func date(_ iso: String) -> Date? { Reader.isoDate(iso) }

    private func array(_ objects: [Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: objects)
    }

    // MARK: - ChatGPT

    func testChatGPTConversationsInOneShape() throws {
        let reading = try readOK(try Fixtures.chatGPTSurvey())
        XCTAssertEqual(reading.kind, .chatGPT)
        XCTAssertEqual(reading.skipped, 1, "the object of no known shape is skipped and counted")
        XCTAssertEqual(reading.cutTurns, 0)
        XCTAssertEqual(reading.conversations.map(\.title), [
            "Invoice wording", "Quillhaven coast ride", "Vellastra rail week", "Workshop layout",
            "Tubeless setup", "Tubeless Setup 2", "Chain wear", "Rainy day ideas", "Shipping a frame",
        ])
        XCTAssertEqual(reading.conversations.map(\.id), Array(0..<9))

        let trip = reading.conversations[1]
        XCTAssertEqual(trip.created, date("2026-12-01T09:00:00Z"))
        XCTAssertEqual(trip.updated, date("2026-12-01T09:20:00Z"))
        XCTAssertEqual(trip.turns.map(\.role), [.wearer, .assistant, .wearer, .assistant])
        XCTAssertEqual(trip.turns[0].text,
                       "Plan three days riding from Kettle Bay to Quillhaven in March, with the train back.",
                       "a multimodal message's string part only, not its image")
        XCTAssertTrue(trip.turns[1].text.hasPrefix("Here is an itinerary for the ride."))
        XCTAssertEqual(trip.turns[1].time, date("2026-12-01T09:00:40Z"))
        XCTAssertEqual(trip.lastActivity, date("2026-12-01T09:20:00Z"))
    }

    func testOnlyTextIsATurn() throws {
        let conversations = try readOK(try Fixtures.chatGPTSurvey()).conversations
        let everything = conversations.flatMap(\.turns).map(\.text).joined(separator: "\n")
        XCTAssertFalse(everything.contains("Nowhere"), "tool output is not a turn")
        XCTAssertFalse(everything.contains("coast road\")"), "code is not a turn")
        XCTAssertFalse(everything.contains("Three days."), "reasoning is not a turn")
        XCTAssertFalse(everything.contains("Their words"), "custom instructions are not a turn")
        XCTAssertEqual(conversations[0].turns.count, 2, "the custom instructions' message is left out")
    }

    func testTheThreadIsTheOneTheWearerSaw() throws {
        let rainy = try readOK(try Fixtures.chatGPTSurvey()).conversations[7]
        XCTAssertEqual(rainy.turns.map(\.text), ["Something to do on a wet Saturday?", "Bake bread and tune the bikes."],
                       "the walk from current_node, not the regenerated-away reply beside it")
        XCTAssertFalse(rainy.turns.contains { $0.text.contains("Lowmere") })
    }

    func testWithoutCurrentNodeTheWalkStartsAtTheLatestMessage() {
        let mapping: [String: Any] = [
            "a": ["parent": NSNull(), "message": ["create_time": 10.0]],
            "b": ["parent": "a", "message": ["create_time": 20.0]],
            "c": ["parent": "a", "message": ["create_time": 30.0]],
        ]
        XCTAssertEqual(Reader.visiblePath(mapping, current: nil), ["a", "c"])
        XCTAssertEqual(Reader.visiblePath(mapping, current: "missing"), ["a", "c"])
        XCTAssertEqual(Reader.visiblePath(mapping, current: "b"), ["a", "b"])
        let loop: [String: Any] = ["x": ["parent": "y"], "y": ["parent": "x"]]
        XCTAssertEqual(Reader.visiblePath(loop, current: "x"), ["y", "x"], "a cycle stops the walk")
        XCTAssertEqual(Reader.visiblePath([:], current: nil), [])
    }

    func testNumberedFilesAreReadInOrder() throws {
        let data = Fixtures.zip([
            ("conversations-000.json", try Fixtures.data("nz-chatgpt-conversations-000.json")),
            ("conversations-001.json", try Fixtures.data("nz-chatgpt-conversations-001.json")),
            ("export_manifest.json", Fixtures.bytes("{}")),
        ])
        let reading = try readOK(data)
        XCTAssertEqual(reading.kind, .chatGPT)
        XCTAssertEqual(reading.conversations.count, 4)
        XCTAssertEqual(reading.conversations.map(\.id), [0, 1, 2, 3])
    }

    // MARK: - Claude

    func testClaudeReadsAsTheSameConversations() throws {
        let chatGPT = try readOK(try Fixtures.chatGPTSurvey())
        let claude = try readOK(try Fixtures.claudeSurveySingle())
        XCTAssertEqual(claude.kind, .claude)
        XCTAssertEqual(claude.skipped, 1)
        // Each layout keeps its own id (ChatGPT's conversation_id, Claude's uuid); the rest is the same.
        func withoutIds(_ conversations: [ExportConversation]) -> [ExportConversation] {
            conversations.map { var copy = $0; copy.exportId = nil; return copy }
        }
        XCTAssertEqual(withoutIds(claude.conversations), withoutIds(chatGPT.conversations),
                       "the same planted conversations, titles, times and turns, whichever layout")
        XCTAssertEqual(claude.conversations.compactMap(\.exportId).count, claude.conversations.count, "a Claude conversation lost its uuid")
        XCTAssertEqual(chatGPT.conversations.compactMap(\.exportId).count, chatGPT.conversations.count, "a ChatGPT conversation lost its id")
    }

    func testClaudeTextComesFromItsTextBlocks() throws {
        let trip = try readOK(try Fixtures.claudeSurveySingle()).conversations[1]
        XCTAssertFalse(trip.turns.contains { $0.text.contains("Nowhere") || $0.text.contains("Three days.") },
                       "thinking, tool use and tool results are not what was said")
    }

    func testClaudeConversationsZipPickedOnItsOwn() throws {
        let reading = try readOK(try Fixtures.claudeSurveyConversationsZip())
        XCTAssertEqual(reading.kind, .claude)
        XCTAssertEqual(reading.conversations.count, 9)
    }

    func testClaudeEveryCategoryInOneZip() throws {
        let reading = try readOK(try Fixtures.claudeSurveyAllCategories())
        XCTAssertEqual(reading.kind, .claude)
        XCTAssertEqual(reading.conversations.count, 9)
    }

    func testAMemoriesZipHasNoConversations() throws {
        let reading = try readOK(try Fixtures.claudeMemoriesZip())
        XCTAssertEqual(reading.kind, .claude)
        XCTAssertEqual(reading.conversations, [])
    }

    func testClaudeMessageWithoutContentUsesItsText() throws {
        let data = Fixtures.zip([("conversations.json", try array([[
            "name": "Plain", "created_at": "2026-01-01T00:00:00Z",
            "chat_messages": [["sender": "human", "text": "Just text.", "created_at": "2026-01-01T00:00:00Z"],
                              ["sender": "system", "text": "Not a turn."]],
        ]]))])
        let conversation = try XCTUnwrap(try readOK(data).conversations.first)
        XCTAssertEqual(conversation.turns.map(\.text), ["Just text."])
    }

    func testISODates() {
        let base = Date(timeIntervalSince1970: 1_767_225_600) // 2026-01-01T00:00:00Z
        XCTAssertEqual(Reader.isoDate("2026-01-01T00:00:00Z"), base)
        XCTAssertEqual(Reader.isoDate("2026-01-01T00:00:00.000000Z"), base, "six fractional digits")
        XCTAssertEqual(Reader.isoDate("2026-01-01T00:00:00.5Z"), base.addingTimeInterval(0.5))
        XCTAssertEqual(Reader.isoDate("2026-01-01T02:00:00+02:00"), base)
        XCTAssertEqual(Reader.isoDate("2025-12-31T19:00:00-0500"), base)
        XCTAssertEqual(Reader.isoDate("2026-01-01T00:00:00"), base, "no zone is UTC")
        XCTAssertNil(Reader.isoDate("2026-02-30T00:00:00Z"))
        XCTAssertNil(Reader.isoDate("yesterday"))
        XCTAssertNil(Reader.isoDate(1_767_225_600))
        XCTAssertNil(Reader.isoDate(nil))
    }

    // MARK: - Limits

    func testATurnPastItsLimitIsCut() throws {
        var limits = Reader.Limits.standard
        limits.turnCharacters = 20
        let reading = try readOK(try Fixtures.chatGPTSurvey(), limits: limits)
        let trip = reading.conversations[1]
        XCTAssertEqual(trip.turns[0].text, "Plan three days ridi")
        XCTAssertTrue(trip.turns[0].wasCut)
        XCTAssertGreaterThan(reading.cutTurns, 0)
    }

    func testAConversationPastItsAllowanceKeepsItsTurnsWithoutText() throws {
        var limits = Reader.Limits.standard
        limits.conversationCharacters = 100
        let workshop = try readOK(try Fixtures.chatGPTSurvey(), limits: limits).conversations[3]
        XCTAssertEqual(workshop.turns.count, 12, "every turn kept, for its role and time")
        XCTAssertEqual(workshop.turns.reduce(0) { $0 + $1.text.count }, 100)
        XCTAssertEqual(workshop.turns.last?.text, "")
        XCTAssertEqual(workshop.turns.last?.wasCut, true)
    }

    func testAConversationsFilePastItsLimit() throws {
        var limits = Reader.Limits.standard
        limits.archive.conversationEntryBytes = 100
        XCTAssertEqual(failure(try Fixtures.chatGPTSurvey(), limits: limits), .entryTooLarge)
    }

    func testEveryConversationsFileTogetherPastTheLimit() throws {
        let data = Fixtures.zip([
            ("conversations-000.json", try Fixtures.data("nz-chatgpt-survey-conversations.json")),
            ("conversations-001.json", try Fixtures.data("nz-chatgpt-survey-conversations.json")),
        ])
        var limits = Reader.Limits.standard
        limits.archive.conversationTotalBytes = try Fixtures.data("nz-chatgpt-survey-conversations.json").count + 1
        XCTAssertEqual(failure(data, limits: limits), .entryTooLarge)
    }

    func testANestedConversationsZipPastItsLimit() throws {
        var limits = Reader.Limits.standard
        limits.archive.nestedConversationZipBytes = 100
        XCTAssertEqual(failure(try Fixtures.claudeSurveyAllCategories(), limits: limits), .entryTooLarge)
    }

    // MARK: - Named failures, never a crash

    func testUnknownShapesAreSkippedNotCrashed() throws {
        let objects: [Any] = [
            42, "text", NSNull(), ["nested": ["array"]],
            ["title": "Mapping is text", "mapping": "nope"],
            ["name": "Messages is text", "chat_messages": "nope"],
            ["title": "Odd nodes", "current_node": "c", "mapping": [
                "a": "not a node",
                "b": ["parent": 7, "message": "not a message"],
                "c": ["parent": "b", "message": ["author": "nobody", "content": ["content_type": "text", "parts": 5]]],
            ]],
            ["title": "Odd parts", "current_node": "a", "create_time": "yesterday", "mapping": [
                "a": ["parent": NSNull(), "message": ["author": ["role": "user"], "create_time": true,
                                                       "content": ["content_type": "text", "parts": [1, ["x": 1], "Kept."]]]],
            ]],
            ["name": "Odd messages", "created_at": 5, "chat_messages": [7, ["sender": "human", "content": [3, ["type": "text"]]],
                                                                       ["sender": "human", "content": "nope", "text": 9]]],
        ]
        let reading = try readOK(Fixtures.zip([("conversations.json", try array(objects)), ("chat.html", Fixtures.bytes(""))]))
        XCTAssertEqual(reading.skipped, 3, "a dictionary of neither shape, and a mapping or messages of the wrong "
                       + "type; values that are not objects are not conversations at all")
        XCTAssertEqual(reading.conversations.map(\.title), ["Odd nodes", "Odd parts", "Odd messages"])
        let parts = reading.conversations.first { $0.title == "Odd parts" }
        XCTAssertEqual(parts?.turns.map(\.text), ["Kept."])
        XCTAssertNil(parts?.created)
        XCTAssertNil(parts?.turns.first?.time, "a boolean is no time")
        XCTAssertEqual(reading.conversations.first { $0.title == "Odd nodes" }?.turns, [])
        XCTAssertEqual(reading.conversations.first { $0.title == "Odd messages" }?.turns, [])
    }

    func testMalformedJSON() {
        let data = Fixtures.zip([("conversations.json", Fixtures.bytes("[{\"title\": ")), ("chat.html", Fixtures.bytes(""))])
        XCTAssertEqual(failure(data), .malformedJSON)
    }

    func testNotAZipAManifestAndAnUnknownLayout() {
        XCTAssertEqual(failure(Fixtures.bytes("not a zip")), .notAZip)
        XCTAssertEqual(failure(Fixtures.zip([("manifest.json", Fixtures.bytes("{}"))])), .manifestOnly)
        XCTAssertEqual(failure(Fixtures.zip([("notes.txt", Fixtures.bytes("hello"))])), .unknownLayout)
    }

    func testAFileThatCannotBeOpened() {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        guard case .failure(let reason) = Reader.read(fileAt: missing) else { return XCTFail("read a missing file") }
        XCTAssertEqual(reason, .unreadableFile)
    }
}
