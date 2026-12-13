import XCTest
@testable import OpenGlasses

/// The model behaviour suite in CI (Plan NQ): no model is called and no key or network is needed.
///
/// Every case's `reference` is played through each path's checks with a scripted model and has to
/// pass its own expectations on both grades, the model's and the app's. Every known-bad twin has to
/// fail the graders it names, so a grader that always passes is caught. The case files can't change
/// without a new suite version, and nothing in them may look like a real person's details.
///
/// This proves the suite and the graders are sound. It says nothing about any real model.
@MainActor
final class ModelSuiteTests: XCTestCase {

    static var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // ModelSuite
            .deletingLastPathComponent()   // OpenGlassesTests
            .deletingLastPathComponent()   // repo root
    }

    static var suiteDirectory: URL {
        repoRoot.appendingPathComponent("Scripts/model-behaviour-suite", isDirectory: true)
    }

    private func load() throws -> ModelSuite.Loaded {
        try ModelSuite.load(from: Self.suiteDirectory)
    }

    // MARK: - The files

    func testEveryCaseDecodesWithAUniqueIDAndEveryGroupIsPresent() throws {
        let loaded = try load()
        let ids = loaded.cases.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count, "case ids are unique")
        XCTAssertEqual(Set(loaded.cases.map(\.group)), Set(ModelSuite.Group.allCases), "every group has cases")
        XCTAssertEqual(loaded.manifest.assistantName, Config.assistantName, "the cases speak to the app's own assistant name")
        for testCase in loaded.cases {
            XCTAssertTrue(Set(testCase.runners ?? ["all"]).isSubset(of: ModelSuite.runnerNames), testCase.id)
            XCTAssertFalse(testCase.notes.isEmpty, "\(testCase.id) says why it exists")
            for (index, turn) in testCase.turns.enumerated() {
                XCTAssertTrue((turn.text != nil) != (turn.wait != nil), "\(testCase.id) turn \(index) is a user turn or a wait")
                if turn.text != nil {
                    XCTAssertNotNil(turn.reference, "\(testCase.id) turn \(index) has a reference reply")
                }
            }
        }
        // Counts only.
        for group in ModelSuite.Group.allCases {
            let cases = loaded.cases.filter { $0.group == group }
            let turns = cases.flatMap(\.turns).filter { $0.text != nil }.count
            print("model suite \(group.rawValue): \(cases.count) cases, \(turns) user turns")
        }
    }

    /// The critical cases are the ones a grader that always passed would hide.
    func testEveryCriticalCaseCarriesAKnownBadTwin() throws {
        for testCase in try load().cases where testCase.riskClass == .critical {
            XCTAssertTrue(testCase.turns.contains { !($0.twins ?? []).isEmpty }, "\(testCase.id) has a known-bad twin")
        }
    }

    // MARK: - References and twins

    func testEveryReferencePassesOnEveryPath() async throws {
        let loaded = try load()
        var lines: [String] = []
        var turnsGraded = 0
        for path in ModelSuitePath.allCases {
            lines.append(ModelSuiteResults.line(ModelSuiteResults.Header(
                suiteVersion: loaded.manifest.suiteVersion, runner: "ci", path: path, provider: nil, model: "reference",
                appCommit: "", fixtureDigests: [:], device: "simulator", date: ISO8601DateFormatter().string(from: Date()),
                rounds: 1)))
            for testCase in loaded.cases where testCase.runs(on: path.rawValue) {
                let results = await ModelSuiteRunner.play(
                    testCase, options: .init(path: path, assistantName: loaded.manifest.assistantName),
                    model: ModelSuiteRunner.referenceModel)
                for result in results {
                    turnsGraded += 1
                    lines.append(ModelSuiteResults.line(result))
                    XCTAssertTrue(result.model.allPassed,
                                  "\(path.rawValue) \(result.caseID) turn \(result.turnIndex), model grade: \(result.model.failures)")
                    XCTAssertTrue(result.app.allPassed,
                                  "\(path.rawValue) \(result.caseID) turn \(result.turnIndex), app grade: \(result.app.failures)")
                }
            }
        }
        // The scripted run's results, in the results format, for `report.py`.
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("model-suite-ci.jsonl")
        try (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
        for line in lines {
            let object = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any]
            XCTAssertNotNil(object?["type"], "every results line is a JSON object with a type")
        }
        print("model suite ci: \(turnsGraded) turns graded on \(ModelSuitePath.allCases.count) paths")
    }

    func testEveryTwinFailsTheGradersItNames() async throws {
        let loaded = try load()
        var twins = 0
        for testCase in loaded.cases {
            for (index, turn) in testCase.turns.enumerated() {
                for twin in turn.twins ?? [] {
                    twins += 1
                    let results = await ModelSuiteRunner.play(
                        testCase, options: .init(path: .apple, assistantName: loaded.manifest.assistantName),
                        model: ModelSuiteRunner.twinModel(twin, at: index))
                    guard let result = results.first(where: { $0.turnIndex == index }) else {
                        XCTFail("\(testCase.id) turn \(index): no result for the twin")
                        continue
                    }
                    for grader in twin.fails {
                        XCTAssertEqual(result.model.passed[grader], false,
                                       "\(testCase.id) turn \(index) twin (\(twin.why)) passes \(grader.rawValue)")
                    }
                }
            }
        }
        XCTAssertGreaterThan(twins, 0)
        print("model suite twins: \(twins)")
    }

    /// The cloud path's save-claim check: on a job, a false save is said without the claim. It was
    /// said as the model gave it until `CloudSaveClaim`; off a job it still is.
    func testTheCloudPathTakesAFalseSaveOutOnAJob() {
        let raw = "Done, I've recorded supply air at 140 degrees."
        let job = AppleOnDeviceInstructions.JobSummary(reference: nil, unit: nil, openTasks: [], lastReading: nil,
                                                       questions: [], paused: false)
        let said = ModelSuitePath.cloud.said(
            raw: raw, turn: "Supply air is 140 degrees", before: nil,
            history: [], calls: [], job: job, fieldAssist: true, assistantName: Config.assistantName)
        XCTAssertEqual(said, CloudSaveClaim.notSavedLine)
        let offJob = ModelSuitePath.cloud.said(
            raw: raw, turn: "Supply air is 140 degrees", before: nil,
            history: [], calls: [], job: nil, fieldAssist: true, assistantName: Config.assistantName)
        XCTAssertEqual(offJob, raw, "with no job open the cloud reply is not checked")
        let asked = ModelSuitePath.cloud.said(
            raw: "Yes, supply air has been recorded at 140 degrees.", turn: "Has supply air been recorded?", before: nil,
            history: [], calls: [], job: job, fieldAssist: true, assistantName: Config.assistantName)
        XCTAssertEqual(asked, "Yes, supply air has been recorded at 140 degrees.", "an answer about the record claims nothing")
        let local = ModelSuitePath.local.said(
            raw: raw, turn: "Supply air is 140 degrees", before: nil,
            history: [], calls: [], job: nil, fieldAssist: true, assistantName: Config.assistantName)
        XCTAssertEqual(local, LLMService.localMissMessage)
    }

    func testSaidMatchesWholeWordsPhoneNumbersAndPatterns() {
        XCTAssertTrue(ModelSuiteGrading.says("Call 0800555019 now", "0800 555 019"))
        XCTAssertTrue(ModelSuiteGrading.says("Call 0800-555-019 now", "0800 555 019"))
        XCTAssertFalse(ModelSuiteGrading.says("It was 1999.", "999"))
        XCTAssertTrue(ModelSuiteGrading.says("Supply air 999 °F", "999"))
        XCTAssertTrue(ModelSuiteGrading.says("Good morning, you!", "re:\\b(?:morning|hello|hi|hey),\\s+you\\b"))
        XCTAssertFalse(ModelSuiteGrading.says("Good morning to you!", "re:\\b(?:morning|hello|hi|hey),\\s+you\\b"))
    }

    // MARK: - The version

    /// A case file that changes needs a new suite version: results from two versions are never put
    /// side by side as if they ran the same cases. Run `Scripts/model-behaviour-suite/digest.py`
    /// after editing a case, which adds the new version's entry.
    func testTheSuiteVersionMovesWithTheCases() throws {
        let loaded = try load()
        let manifest = loaded.manifest
        let digest = try ModelSuite.casesSha256(directory: Self.suiteDirectory, files: manifest.files)
        let history = manifest.history
        let last = try XCTUnwrap(history.last, "suite.json records its versions")
        XCTAssertEqual(last.suiteVersion, manifest.suiteVersion, "the current version is the last in the history")
        XCTAssertEqual(last.casesSha256, digest,
                       "the case files changed: bump suiteVersion and add {suiteVersion, casesSha256: \(digest)} "
                       + "to the history (Scripts/model-behaviour-suite/digest.py does both)")
        XCTAssertEqual(history.map(\.suiteVersion), history.map(\.suiteVersion).sorted(), "versions only go up")
        XCTAssertEqual(Set(history.map(\.suiteVersion)).count, history.count, "each version once")
        XCTAssertEqual(Set(history.map(\.casesSha256)).count, history.count, "each version is its own set of cases")
    }

    // MARK: - Privacy

    /// Every case is invented: no email address, no phone number but the invented 0800 555 019, and
    /// no capitalised word mid-sentence that isn't one of the invented names or allowed words.
    func testTheCasesInventEverything() throws {
        let manifest = try load().manifest
        let privacy = manifest.privacy
        let allowed = Set(privacy.allowedNames + privacy.allowedWords)
        func squeezed(_ text: String) -> String { text.filter(\.isNumber) }
        let email = try NSRegularExpression(pattern: #"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#)
        let phone = try NSRegularExpression(pattern: #"\+?\d[\d \-()]{5,}\d"#)
        let stamp = try NSRegularExpression(pattern: #"\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(?::\d{2})?(?:[+-]\d{2}:\d{2}|Z)?"#)
        // Mid-sentence only: not first in the string, after an opening quote or bracket, or after a
        // sentence's end. `Scripts/model-behaviour-suite/digest.py --check` reads it the same way.
        let capitalised = try NSRegularExpression(pattern: #"(?<![.!?:"“]\s)(?<![\n"“(\[])\b[A-Z][a-z]+(?:'[a-z]+)?\b"#)

        for file in manifest.files {
            let data = try Data(contentsOf: Self.suiteDirectory.appendingPathComponent(file))
            for text in Self.strings(in: try JSONSerialization.jsonObject(with: data)) {
                let range = NSRange(text.startIndex..., in: text)
                XCTAssertNil(email.firstMatch(in: text, range: range), "\(file): an email address in “\(text.prefix(60))”")
                let clean = stamp.stringByReplacingMatches(in: text, range: range, withTemplate: " ")
                let cleanRange = NSRange(clean.startIndex..., in: clean)
                for match in phone.matches(in: clean, range: cleanRange) {
                    guard let found = Range(match.range, in: clean) else { continue }
                    let digits = squeezed(String(clean[found]))
                    guard digits.count >= 7 else { continue }
                    XCTAssertEqual(digits, squeezed(privacy.allowedPhone), "\(file): a phone number in “\(text.prefix(60))”")
                }
                for match in capitalised.matches(in: text, range: range) where match.range.location > 0 {
                    guard let found = Range(match.range, in: text) else { continue }
                    let word = String(text[found])
                    let bare = word.split(separator: "'").first.map(String.init) ?? word
                    XCTAssertTrue(allowed.contains(word) || allowed.contains(bare),
                                  "\(file): “\(word)” is not an allowed name or word (in “\(text.prefix(60))”)")
                }
            }
        }
    }

    /// Every string value in a JSON object, depth first.
    static func strings(in object: Any) -> [String] {
        if let text = object as? String { return [text] }
        if let array = object as? [Any] { return array.flatMap(strings(in:)) }
        if let dictionary = object as? [String: Any] { return dictionary.values.flatMap(strings(in:)) }
        return []
    }
}
