import XCTest
@testable import OpenGlasses

/// Plan NZ P1 — when the import screen refuses, and the one sentence each refusal and each
/// unreadable input gets; the organisation key that may pin the import off and never on; and the
/// words the review's button and result lines say.
@MainActor
final class AssistantImportAvailabilityTests: XCTestCase {

    // MARK: - Availability

    func testAvailableWhenNothingRefuses() {
        XCTAssertEqual(AssistantImportAvailability.decide(memoryEnabled: true, medicalCompliance: false,
                                                          organisationAllows: true), .available)
    }

    func testEachRefusalOnItsOwn() {
        XCTAssertEqual(AssistantImportAvailability.decide(memoryEnabled: false, medicalCompliance: false,
                                                          organisationAllows: true), .refused(.memoryOff))
        XCTAssertEqual(AssistantImportAvailability.decide(memoryEnabled: true, medicalCompliance: true,
                                                          organisationAllows: true), .refused(.medicalCompliance))
        XCTAssertEqual(AssistantImportAvailability.decide(memoryEnabled: true, medicalCompliance: false,
                                                          organisationAllows: false), .refused(.organisationPinnedOff))
    }

    /// Medical Compliance first: nothing lifts it. Then the organisation, then the wearer's switch.
    func testTheWeightiestReasonIsSaid() {
        XCTAssertEqual(AssistantImportAvailability.decide(memoryEnabled: false, medicalCompliance: true,
                                                          organisationAllows: false), .refused(.medicalCompliance))
        XCTAssertEqual(AssistantImportAvailability.decide(memoryEnabled: false, medicalCompliance: false,
                                                          organisationAllows: false), .refused(.organisationPinnedOff))
    }

    func testEveryRefusalHasItsOwnSentence() {
        let sentences = AssistantImportAvailability.Refusal.allCases.map(\.sentence)
        XCTAssertEqual(Set(sentences).count, sentences.count)
        XCTAssertTrue(AssistantImportAvailability.Refusal.medicalCompliance.sentence.contains("Medical Compliance"))
        XCTAssertTrue(AssistantImportAvailability.Refusal.organisationPinnedOff.sentence.contains("organisation"))
    }

    // MARK: - The organisation's pin (decision 4)

    func testTheOrganisationMayPinItOffAndNeverOn() {
        XCTAssertEqual(SettingKey.memoryImportAllowed.kind, .ceiling(pinnedTo: false))
        XCTAssertEqual(SettingKey.memoryImportAllowed.rawValue, "memoryImportAllowed")
        XCTAssertNotEqual(SettingKey.memoryImportAllowed.ceilingDescription, "memoryImportAllowed",
                          "the profile summary words it")
    }

    // MARK: - Inputs

    func testAnEmptyPasteAndAPasteWithNothingInIt() {
        XCTAssertEqual(AssistantImportProblem.paste("  \n ", parsed: PastedMemoryParser.parse("  \n ")), .emptyPaste)
        let rules = "---\n```\n```"
        XCTAssertEqual(AssistantImportProblem.paste(rules, parsed: PastedMemoryParser.parse(rules)), .nothingFoundInPaste)
        let list = "- Likes short answers."
        XCTAssertNil(AssistantImportProblem.paste(list, parsed: PastedMemoryParser.parse(list)))
    }

    func testEveryFileFailureHasASentenceAndTooLargeIsOne() {
        for reason in ExportArchiveReader.FailureReason.allCases {
            let problem = AssistantImportProblem.reading(.failure(reason))
            XCTAssertNotNil(problem, reason.rawValue)
            XCTAssertFalse(problem?.sentence.isEmpty ?? true, reason.rawValue)
        }
        XCTAssertEqual(AssistantImportProblem.reading(.failure(.entryTooLarge)), .fileTooLarge)
        XCTAssertEqual(AssistantImportProblem.reading(.failure(.notAZip)), .file(.notAZip))
    }

    func testTheMemoryElsewhereSentencesNameTheMemoriesFile() {
        XCTAssertTrue(AssistantImportProblem.file(.conversationsOnlyMemoryElsewhere).sentence.contains("\"memories\""))
        XCTAssertTrue(AssistantImportProblem.file(.manifestOnly).sentence.contains("\"memories\""))
    }

    func testAnExportWithNothingToBringIsSaidPerKind() throws {
        let empty = ExportArchiveReader.Reading(kind: .chatGPT, layout: .chatGPTSingleFile, candidates: [],
                                                leftOut: 0, conversationCount: 3)
        XCTAssertEqual(AssistantImportProblem.reading(.success(empty)), .nothingFoundInExport(.chatGPT))
        XCTAssertTrue(AssistantImportProblem.nothingFoundInExport(.chatGPT).sentence.contains("paste"),
                      "a ChatGPT export with nothing in it points at the paste route")

        let reading = try ExportArchiveReader.read(data: AssistantImportFixtures.claudeSingle()).get()
        XCTAssertFalse(reading.candidates.isEmpty)
        XCTAssertNil(AssistantImportProblem.reading(.success(reading)))
    }

    func testAFileOverFourGigabytesIsTooLarge() {
        XCTAssertEqual(AssistantImportProblem.maximumFileBytes, 4_294_967_295)
    }

    /// A sparse file, so the test takes no space; and a folder holding it, whose size is not the
    /// size of anything the reader opens.
    func testOnlyAFileCanBeTooLargeBeforeItIsRead() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("nz-size-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let small = folder.appendingPathComponent("small.zip")
        try Data([1, 2, 3]).write(to: small)
        XCTAssertFalse(AssistantImportProblem.isTooLarge(fileAt: small))
        let file = folder.appendingPathComponent("large.zip")
        try Data().write(to: file)
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: UInt64(AssistantImportProblem.maximumFileBytes) + 1)
        try handle.close()
        XCTAssertTrue(AssistantImportProblem.isTooLarge(fileAt: file))
        XCTAssertFalse(AssistantImportProblem.isTooLarge(fileAt: folder))
    }

    /// Each reason that can be a folder's is true of a folder, and no sentence but the one that
    /// asks for the zip calls the choice one.
    func testTheSentencesFitAFileOrAFolder() {
        XCTAssertTrue(AssistantImportProblem.file(.notAZip).sentence.contains("folder"))
        XCTAssertTrue(AssistantImportProblem.file(.unreadableFile).sentence.contains("folder"))
        XCTAssertTrue(AssistantImportProblem.file(.severalExports).sentence.contains("more than one export"))
        XCTAssertTrue(AssistantImportProblem.file(.folderFileUnavailable).sentence.contains("iCloud Drive"))
        for reason in ExportArchiveReader.FailureReason.allCases where reason != .notAZip {
            XCTAssertFalse(AssistantImportProblem.file(reason).sentence.contains("zip"), reason.rawValue)
        }
        XCTAssertEqual(AssistantImportProblem.file(.entryTooLarge).sentence, AssistantImportProblem.fileTooLarge.sentence)
    }

    // MARK: - Wording

    func testTheRequestAsksForTheShapeTheParserReads() {
        let request = AssistantImportWording.request
        XCTAssertTrue(request.contains("[2026-03-02]"))
        XCTAssertTrue(request.contains("[unknown]"))
        XCTAssertTrue(request.contains("one fact per line"))
    }

    func testTheCountLineSaysWhatWontFitOnlyWhenSomethingWont() {
        XCTAssertEqual(AssistantImportWording.countLine(keeping: 8, notFitting: 0), "8 facts will be kept.")
        XCTAssertEqual(AssistantImportWording.countLine(keeping: 2, notFitting: 6),
                       "2 facts will be kept. 6 more won't fit in memory.")
        XCTAssertEqual(AssistantImportWording.keepButton(8), "Keep 8 facts")
    }

    func testTheResultSaysEachOutcomeThatHappened() {
        XCTAssertEqual(AssistantImportWording.resultLines(.init(kept: 8, keptLocalOnly: 1, didNotFit: 2)),
                       ["Kept 8 facts.", "Kept 1 on this phone only.", "2 didn't fit in memory."])
        XCTAssertEqual(AssistantImportWording.resultLines(.init(refused: 2, forgotten: 1)), ["3 weren't kept."])
        XCTAssertEqual(AssistantImportWording.resultLines(.init()), ["Nothing was kept."])
    }

    func testEveryNotKeptCategoryHasAPlainReason() {
        let reasons = MemorySensitivity.Category.allCases.map(AssistantImportWording.notKeptReason)
        XCTAssertTrue(reasons.allSatisfy { !$0.isEmpty })
        XCTAssertEqual(Set(reasons).count, reasons.count, "each category says its own reason")
    }
}
