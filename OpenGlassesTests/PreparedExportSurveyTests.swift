import XCTest
@testable import OpenGlasses

/// Plan NZ P2 — which screen an export file opens: "What's in your export" whenever it held
/// memory or conversations, each with a note for what is missing, and P1's sentence only when it
/// held neither.
final class PreparedExportSurveyTests: XCTestCase {

    private typealias Fixtures = AssistantImportFixtures

    private func prepared(_ data: Data, file: StaticString = #filePath,
                          line: UInt = #line) throws -> PreparedExportSurvey {
        switch PreparedExportSurvey.read(data: data, now: Fixtures.surveyNow, calendar: Fixtures.surveyCalendar) {
        case .success(let prepared): return prepared
        case .failure(let problem):
            XCTFail("expected the survey, got \(problem)", file: file, line: line)
            throw problem
        }
    }

    private func problem(_ data: Data) -> AssistantImportProblem? {
        if case .failure(let problem) = PreparedExportSurvey.read(data: data, now: Fixtures.surveyNow,
                                                                  calendar: Fixtures.surveyCalendar) {
            return problem
        }
        return nil
    }

    func testAnExportWithBoth() throws {
        let survey = try prepared(try Fixtures.chatGPTSurvey())
        XCTAssertEqual(survey.kind, .chatGPT)
        XCTAssertEqual(survey.candidates.map(\.text), [
            "I run a two-person bike repair shop called Spoke & Pedal in Kettle Bay.", "Keep answers short.",
        ])
        XCTAssertNil(survey.memoryNote)
        XCTAssertFalse(survey.conversationsUnreadable)
        XCTAssertEqual(survey.conversations.count, 9)
        XCTAssertEqual(survey.survey.suggestions.count, 4)
    }

    func testP1sExportStillOpensTheSurvey() throws {
        let survey = try prepared(try Fixtures.chatGPTSingle())
        XCTAssertEqual(survey.candidates.map(\.text), Fixtures.chatGPTCandidates)
        XCTAssertEqual(survey.survey.suggestions, [])
        XCTAssertEqual(survey.survey.otherConversations, 3)
    }

    func testConversationsWithoutMemorySaySo() throws {
        let hostile = try prepared(try Fixtures.chatGPTSurvey(hostile: true))
        XCTAssertEqual(hostile.memoryNote, .nothingFoundInExport(.chatGPT))
        XCTAssertTrue(ExportSurveyWording.memoryNote(.nothingFoundInExport(.chatGPT)).contains("go back"),
                      "this screen has no request above it, so the note says where it is")

        let claudeConversations = try prepared(try Fixtures.claudeSurveyConversationsZip())
        XCTAssertEqual(claudeConversations.kind, .claude)
        XCTAssertEqual(claudeConversations.memoryNote, .file(.conversationsOnlyMemoryElsewhere))
        XCTAssertEqual(claudeConversations.survey.suggestions.count, 4)
    }

    func testMemoryWithoutConversations() throws {
        let survey = try prepared(try Fixtures.claudeMemoriesZip())
        XCTAssertEqual(survey.candidates.map(\.text), Fixtures.claudeCandidates)
        XCTAssertEqual(survey.conversations, [])
        XCTAssertFalse(survey.conversationsUnreadable)
        XCTAssertEqual(survey.survey.memoryLines, Fixtures.claudeCandidates.count)
    }

    func testUnreadableConversationsLeaveTheMemory() throws {
        // The Claude zip of zips: its memories zip reads, its conversations file is damaged.
        let data = Fixtures.zip([
            ("memories-000.zip", try Fixtures.claudeMemoriesZip()),
            ("conversations-000.zip", Fixtures.zip([("conversations.json", Fixtures.bytes("[{\"title\": "))])),
        ])
        let survey = try prepared(data)
        XCTAssertTrue(survey.conversationsUnreadable)
        XCTAssertEqual(survey.candidates.count, Fixtures.claudeCandidates.count)
        XCTAssertEqual(survey.survey.conversationCount, 0)
    }

    func testNeitherIsP1sSentence() {
        XCTAssertEqual(problem(Fixtures.bytes("not a zip")), .file(.notAZip))
        XCTAssertEqual(problem(Fixtures.zip([("manifest.json", Fixtures.bytes("{}"))])), .file(.manifestOnly))
        let empty = Fixtures.zip([("conversations.json", Fixtures.bytes("[]")), ("chat.html", Fixtures.bytes(""))])
        XCTAssertEqual(problem(empty), .nothingFoundInExport(.chatGPT))
    }
}
