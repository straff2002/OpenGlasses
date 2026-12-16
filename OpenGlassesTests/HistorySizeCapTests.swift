import XCTest
@testable import OpenGlasses

/// The build 846 report: one thread's newest messages held ~815,000 characters, ChatGPT refused
/// the turn and then answered without the conversation, and Gemini was sent 825 KB. The per-message
/// cap, the size-aware compaction, the request ceiling and the counts-only diagnostics.
final class HistorySizeCapTests: XCTestCase {

    private let limit = HistorySizeCap.messageLimitBytes

    private func exchange(_ i: Int, words: Int = 50) -> [[String: Any]] {
        let filler = String(repeating: "word ", count: words)
        return [["role": "user", "content": "question \(i) \(filler)"],
                ["role": "assistant", "content": "answer \(i) \(filler)"]]
    }

    private static let huge = "BEGINNING " + String(repeating: "lorem ipsum ", count: 70_000) + " THE END"

    // MARK: - One text

    func testShortTextIsLeftAlone() {
        XCTAssertNil(HistorySizeCap.shortenedText("hello"))
        let message: [String: Any] = ["role": "user", "content": "hello"]
        let result = HistorySizeCap.capped(message)
        XCTAssertTrue(result.shortened.isEmpty)
        XCTAssertEqual(result.message["content"] as? String, "hello")
    }

    func testHugeTextKeepsItsBeginningAndEndWithAMarker() throws {
        let text = Self.huge
        XCTAssertGreaterThan(text.utf8.count, 800_000)
        let shortened = try XCTUnwrap(HistorySizeCap.shortenedText(text))
        XCTAssertLessThanOrEqual(shortened.utf8.count, limit)
        XCTAssertTrue(shortened.hasPrefix("BEGINNING "))
        XCTAssertTrue(shortened.hasSuffix(" THE END"))
        XCTAssertTrue(shortened.contains("characters left out here"))
    }

    func testMarkerCountsTheCharactersLeftOut() throws {
        let text = String(repeating: "a", count: 100_000)
        let shortened = try XCTUnwrap(HistorySizeCap.shortenedText(text, limitBytes: 1_000))
        // The head and the tail, not the marker's own letters.
        let kept = shortened.prefix { $0 == "a" }.count + shortened.reversed().prefix { $0 == "a" }.count
        XCTAssertGreaterThan(kept, 0)
        XCTAssertTrue(shortened.contains("[… \(100_000 - kept) characters left out here"))
    }

    func testMultibyteTextIsCutOnCharacterBoundariesWithinTheByteLimit() throws {
        // Korean takes three bytes a character; the limit is in bytes, the cut on characters.
        let text = String(repeating: "대화가 너무 깁니다 ", count: 20_000)
        let shortened = try XCTUnwrap(HistorySizeCap.shortenedText(text))
        XCTAssertLessThanOrEqual(shortened.utf8.count, limit)
        XCTAssertTrue(shortened.hasPrefix("대화가"))
        XCTAssertNotNil(shortened.data(using: .utf8))
        XCTAssertFalse(shortened.unicodeScalars.contains("\u{FFFD}"))
    }

    func testInlineImageDataBecomesAPlaceholder() throws {
        let photo = "data:image/jpeg;base64," + String(repeating: "QUJD", count: 50_000)
        let text = "Here is the photo: \(photo) and that's all."
        let shortened = try XCTUnwrap(HistorySizeCap.shortenedText(text))
        XCTAssertEqual(shortened, "Here is the photo: \(HistorySizeCap.inlineDataPlaceholder) and that's all.")
    }

    func testAnUnparsedCaptureMarkerBecomesAPlaceholder() throws {
        let text = "\(ToolResultImage.marker)\(String(repeating: "QUJD\n", count: 20_000))] Photo taken."
        // Line breaks end the run: the first line (4 chars) is too short to be called image data,
        // so the text is shortened by head and tail instead, and stays within the limit.
        let shortened = try XCTUnwrap(HistorySizeCap.shortenedText(text))
        XCTAssertLessThanOrEqual(shortened.utf8.count, limit)

        let clean = "\(ToolResultImage.marker)\(String(repeating: "QUJD", count: 20_000))] Photo taken."
        XCTAssertEqual(HistorySizeCap.shortenedText(clean), "\(HistorySizeCap.inlineDataPlaceholder) Photo taken.")
    }

    func testShortBase64IsNotTakenForAnImage() {
        let text = "token;base64,QUJD " + String(repeating: "x", count: 40_000)
        let shortened = HistorySizeCap.shortenedText(text) ?? ""
        XCTAssertTrue(shortened.hasPrefix("token;base64,QUJD "))
    }

    // MARK: - Every shape the history holds

    func testEveryProviderShapeIsCapped() {
        let history: [[String: Any]] = [
            ["role": "user", "content": Self.huge],
            ["role": "tool", "tool_call_id": "c1", "content": Self.huge],
            ["role": "user", "content": [
                ["type": "tool_result", "tool_use_id": "t1", "content": Self.huge],
                ["type": "tool_result", "tool_use_id": "t2", "content": [["type": "text", "text": Self.huge]]],
            ]],
            ["role": "assistant", "content": [["type": "text", "text": Self.huge]]],
            ["role": "function", "parts": [["functionResponse": ["name": "mcp", "response": ["result": Self.huge]]]]],
            ["role": "model", "parts": [["text": Self.huge]]],
        ]
        let result = HistorySizeCap.capped(history)
        XCTAssertEqual(result.shortened.count, 7)
        XCTAssertEqual(result.shortened.map(\.kind),
                       [.text, .toolResult, .toolResult, .toolResult, .textBlock, .toolResult, .textBlock])
        XCTAssertEqual(result.shortened.first?.role, "user")
        XCTAssertEqual(result.shortened.first?.originalCharacters, Self.huge.count)
        for message in result.history {
            for (_, text) in HistorySizeCap.texts(in: message) {
                XCTAssertLessThanOrEqual(text.utf8.count, limit)
            }
        }
        // Ids and other fields survive.
        XCTAssertEqual(result.history[1]["tool_call_id"] as? String, "c1")
        let blocks = result.history[2]["content"] as? [[String: Any]]
        XCTAssertEqual(blocks?[1]["tool_use_id"] as? String, "t2")
        XCTAssertEqual((result.history[4]["parts"] as? [[String: Any]])?
            .first.flatMap { $0["functionResponse"] as? [String: Any] }?["name"] as? String, "mcp")
    }

    func testImagesAndToolCallsAreNeverTouched() {
        let photo = "data:image/jpeg;base64," + String(repeating: "A", count: 880_000)
        let history: [[String: Any]] = [
            ["role": "user", "content": [["type": "text", "text": "look"],
                                         ["type": "image_url", "image_url": ["url": photo]]]],
            ["role": "assistant", "content": NSNull(),
             "tool_calls": [["id": "c", "type": "function",
                             "function": ["name": "x", "arguments": String(repeating: "a", count: 40_000)]]]],
        ]
        let result = HistorySizeCap.capped(history)
        XCTAssertTrue(result.shortened.isEmpty)
        let url = ((result.history[0]["content"] as? [[String: Any]])?[1]["image_url"] as? [String: Any])?["url"] as? String
        XCTAssertEqual(url?.count, photo.count)
    }

    func testLargestNamesRoleKindAndSizeOnly() {
        var history: [[String: Any]] = []
        for i in 0..<3 { history += exchange(i) }
        history.append(["role": "tool", "tool_call_id": "c", "content": String(repeating: "z", count: 9_000)])
        let largest = HistorySizeCap.largest(in: history)
        XCTAssertEqual(largest, HistorySizeCap.Largest(role: "tool", kind: .toolResult, characters: 9_000, bytes: 9_000))
        XCTAssertNil(HistorySizeCap.largest(in: []))
        XCTAssertEqual(HistorySizeCap.logDetail(role: "tool", kind: .toolResult), "tool-toolResult")
        XCTAssertEqual(HistorySizeCap.logDetail(role: "secret words", kind: .text), "other-text")
        XCTAssertEqual(PrivacyToken(HistorySizeCap.logDetail(role: "user", kind: .textBlock)).description,
                       "user-textBlock")
    }

    // MARK: - Estimator

    func testGeminiToolResultsCountInTheEstimate() {
        let message: [String: Any] = ["role": "function", "parts": [
            ["functionResponse": ["name": "mcp", "response": ["result": String(repeating: "a", count: 40_000)]]],
        ]]
        XCTAssertEqual(HistoryHygiene.estimatedTokens(forMessage: message), 10_000)
    }

    // MARK: - Request ceiling (the Gemini and Chat Completions paths)

    func testCeilingFollowsTheWindowWithinBounds() {
        XCTAssertEqual(HistorySizeCap.requestCeilingTokens(contextWindow: 1_048_576), 64_000)
        XCTAssertEqual(HistorySizeCap.requestCeilingTokens(contextWindow: nil), 32_000)
        XCTAssertEqual(HistorySizeCap.requestCeilingTokens(contextWindow: 32_768), 13_312)
        XCTAssertEqual(HistorySizeCap.requestCeilingTokens(contextWindow: 8_192), 4_000)
    }

    func testAnOversizedCurrentTurnCannotReachGeminiWhole() {
        // The reported shape: older history budgeted, the current turn protected and 825 KB.
        var history: [[String: Any]] = []
        for i in 0..<40 { history += exchange(i) }
        let start = history.count
        history.append(["role": "user", "content": String(repeating: "pasted text ", count: 70_000)])
        let selection = APIHistoryBudget.select(history: history, protectedStart: start, allowance: 14_000)
        XCTAssertGreaterThan(selection.estimatedTokens, 200_000, "the budget never touches the current turn")

        let ceiling = HistorySizeCap.requestCeilingTokens(contextWindow: 1_048_576)
        let fitted = HistorySizeCap.fitting(selection.history, ceilingTokens: ceiling)
        XCTAssertLessThanOrEqual(fitted.tokensAfter, ceiling)
        XCTAssertEqual(fitted.tokensAfter, HistoryHygiene.estimatedTokens(fitted.history))
        XCTAssertEqual(fitted.history.count, selection.history.count, "nothing is dropped, only shortened")
        XCTAssertEqual(fitted.shortened.first?.role, "user")
        let bytes = (try? JSONSerialization.data(withJSONObject: fitted.history))?.count ?? .max
        XCTAssertLessThan(bytes, 300_000)
    }

    func testCeilingShortensTheLargestFirstAndLeavesSmallTextsAlone() {
        let history: [[String: Any]] = [
            ["role": "user", "content": "short question"],
            ["role": "tool", "tool_call_id": "a", "content": String(repeating: "a", count: 30_000)],
            ["role": "tool", "tool_call_id": "b", "content": String(repeating: "b", count: 8_000)],
        ]
        let fitted = HistorySizeCap.fitting(history, ceilingTokens: 6_000)
        XCTAssertLessThanOrEqual(fitted.tokensAfter, 6_000)
        XCTAssertEqual(fitted.history[0]["content"] as? String, "short question")
        XCTAssertEqual((fitted.history[2]["content"] as? String)?.count, 8_000)
        XCTAssertTrue(fitted.shortened.allSatisfy { $0.kind == .toolResult })
    }

    func testACopyWithinTheCeilingIsUnchanged() {
        var history: [[String: Any]] = []
        for i in 0..<5 { history += exchange(i) }
        let fitted = HistorySizeCap.fitting(history, ceilingTokens: 64_000)
        XCTAssertTrue(fitted.shortened.isEmpty)
        XCTAssertEqual(fitted.tokensBefore, fitted.tokensAfter)
    }

    func testCeilingStopsAtTheFloorRatherThanLooping() {
        let history: [[String: Any]] = (0..<200).map {
            ["role": "tool", "tool_call_id": "\($0)", "content": String(repeating: "c", count: 4_000)]
        }
        let fitted = HistorySizeCap.fitting(history, ceilingTokens: 4_000)
        XCTAssertGreaterThan(fitted.tokensAfter, 4_000, "200 texts at the floor still weigh more")
        for message in fitted.history {
            XCTAssertGreaterThanOrEqual((message["content"] as? String)?.utf8.count ?? 0, 1_000)
        }
    }

    // MARK: - ChatGPT: a capped message no longer pushes out the whole conversation

    func testCappedHistoryKeepsLaterExchangesInTheChatGPTBudget() throws {
        // The huge message is in the newest exchange, as in the report: a budget that drops the
        // oldest exchange first has to drop every one of them to get past it.
        var history: [[String: Any]] = []
        for i in 0..<10 { history += exchange(i) }
        history.append(["role": "user", "content": Self.huge])
        history.append(["role": "assistant", "content": "I read it."])
        let start = history.count
        history.append(["role": "user", "content": "current question"])

        // Uncapped: the model is sent the current question and nothing else.
        let uncapped = try RequestContextBudget.build(model: "m", instructions: "policy", history: history,
                                                      tools: nil, protectedStart: start, allowance: 60_000)
        XCTAssertEqual(uncapped.omittedMessages, start)

        let capped = HistorySizeCap.capped(history).history
        let selected = try RequestContextBudget.build(model: "m", instructions: "policy", history: capped,
                                                      tools: nil, protectedStart: start, allowance: 60_000)
        XCTAssertEqual(selected.omittedMessages, 0, "the conversation fits once the message is capped")
    }

    // MARK: - Size-aware compaction

    /// The reported thread: 101 messages, the newest 34 holding ~815,000 characters.
    private func reportedThread() -> [[String: Any]] {
        var history: [[String: Any]] = []
        for i in 0..<33 { history += exchange(i) }    // 66 small messages
        history.append(["role": "user", "content": "short"])
        // 34 newest, ~24,000 characters each (under the per-message cap, as a restored thread is).
        for i in 0..<17 {
            history.append(["role": "user", "content": "q\(i) " + String(repeating: "x", count: 24_000)])
            history.append(["role": "assistant", "content": "a\(i) " + String(repeating: "y", count: 24_000)])
        }
        return history
    }

    func testCompactionHoldsTheKeptPartToHalfTheTrigger() throws {
        let history = reportedThread()
        XCTAssertEqual(history.count, 101)
        let result = try XCTUnwrap(HistoryCompaction.compact(history, maxEstimatedTokens: 80_000))
        XCTAssertGreaterThan(result.tokensBefore, 200_000)
        XCTAssertLessThanOrEqual(result.tokensAfter, 41_000, "kept part ≤ 40k plus the summary message")
        XCTAssertEqual(result.tokensAfter, HistoryHygiene.estimatedTokens(result.history), "one estimator")
        XCTAssertTrue(result.trimmedForSize)
        // The newest exchange is kept, whole.
        XCTAssertEqual(result.history.last?["content"] as? String, history.last?["content"] as? String)
        XCTAssertEqual(result.history.count, history.count - result.compressedMessages + result.insertedSummary)
    }

    func testCompactionKeepsTheNewestExchangeEvenWhenItIsOverTheTarget() throws {
        var history: [[String: Any]] = []
        for i in 0..<10 { history += exchange(i) }
        history.append(["role": "user", "content": String(repeating: "x", count: 31_000)])
        history.append(["role": "assistant", "content": String(repeating: "y", count: 31_000)])
        history.append(["role": "tool", "tool_call_id": "c", "content": String(repeating: "z", count: 31_000)])
        history.append(["role": "assistant", "content": String(repeating: "w", count: 31_000)])
        let result = try XCTUnwrap(HistoryCompaction.compact(history, maxEstimatedTokens: 20_000))
        let kept = result.history.suffix(4)
        XCTAssertEqual(kept.first?["role"] as? String, "user")
        XCTAssertEqual(kept.last?["content"] as? String, history.last?["content"] as? String)
    }

    func testCompactionNeverLeadsWithAnOrphanedToolResult() throws {
        var history: [[String: Any]] = []
        for i in 0..<6 {
            history.append(["role": "user", "content": "use a tool \(i)"])
            history.append(["role": "assistant", "content": NSNull(),
                            "tool_calls": [["id": "c\(i)", "type": "function",
                                            "function": ["name": "t", "arguments": "{}"]]]])
            history.append(["role": "tool", "tool_call_id": "c\(i)", "content": String(repeating: "r", count: 20_000)])
            history.append(["role": "assistant", "content": "done \(i)"])
        }
        let result = try XCTUnwrap(HistoryCompaction.compact(history, maxEstimatedTokens: 20_000))
        let firstKept = result.history[result.insertedSummary]
        XCTAssertTrue(HistoryCompaction.isExchangeStart(firstKept))
    }

    func testCompactionByCountStillAppliesToSmallMessages() throws {
        var history: [[String: Any]] = []
        for i in 0..<60 { history += exchange(i, words: 400) }   // ~500 tokens a message, 60k
        let result = try XCTUnwrap(HistoryCompaction.compact(history, maxEstimatedTokens: 50_000))
        // The count rule keeps a third (40 messages, about 20k), already within half the trigger.
        XCTAssertFalse(result.trimmedForSize)
        XCTAssertEqual(result.history.count - result.insertedSummary, 40)
    }

    func testCompactionLeavesAHistoryWithinTheTriggerAlone() {
        var history: [[String: Any]] = []
        for i in 0..<10 { history += exchange(i) }
        XCTAssertNil(HistoryCompaction.compact(history, maxEstimatedTokens: 80_000))
    }
}
