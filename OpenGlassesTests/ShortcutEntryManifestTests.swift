import XCTest
@testable import OpenGlasses

/// The manifest is the only thing the app knows about a ready-made Shortcut, so an entry that breaks
/// a rule is left out and named, and the others still load.
final class ShortcutEntryManifestTests: XCTestCase {

    private typealias Kind = ShortcutEntryManifestReader.Problem.Kind
    private typealias Problem = ShortcutEntryManifestReader.Problem

    private let valid = """
    {"id": "example_read", "shortcutName": "Avenkin Example Read", "title": "Example read",
     "description": "Reads the example.", "group": "messages",
     "inputs": [{"name": "who", "kind": "person", "meaning": "Who wrote it", "required": true},
                {"name": "span", "kind": "choice", "meaning": "How far back", "choices": ["today", "week"]}],
     "effect": "readsPrivateText", "touches": "Reads the example.", "version": 20260103, "minimumOS": "26.1",
     "source": {"link": "https://example.com/read"}, "runsLocked": true}
    """

    private let other = """
    {"id": "example_switch", "shortcutName": "Avenkin Example Switch", "title": "Example switch",
     "description": "Turns the example on.", "group": "switches", "inputs": [], "effect": "changes",
     "touches": "Turns the example on or off.", "version": 20260101, "minimumOS": "26",
     "source": {"file": "Example Switch.shortcut"}, "runsLocked": false}
    """

    private func read(_ entries: String...) -> ShortcutEntryManifestReader.Loaded {
        ShortcutEntryManifestReader.read(Data(
            "{\"formatVersion\": 1, \"entries\": [\(entries.joined(separator: ","))]}".utf8))
    }

    /// The valid entry with one piece of its text swapped, having checked the piece is there.
    private func changed(_ old: String, _ new: String,
                         file: StaticString = #filePath, line: UInt = #line) -> String {
        XCTAssertEqual(valid.components(separatedBy: old).count, 2, "\(old) is not there once", file: file, line: line)
        return valid.replacingOccurrences(of: old, with: new)
    }

    // MARK: - Valid entries

    func testAFullEntryIsReadAsWritten() throws {
        let loaded = read(valid, other)
        XCTAssertEqual(loaded.problems, [])
        XCTAssertEqual(loaded.entries.map(\.id), ["example_read", "example_switch"])
        XCTAssertEqual(loaded.entries.first, ShortcutEntry(
            id: "example_read", shortcutName: "Avenkin Example Read", title: "Example read",
            description: "Reads the example.", group: "messages",
            inputs: [.init(name: "who", kind: .person, meaning: "Who wrote it", required: true, choices: nil),
                     .init(name: "span", kind: .choice, meaning: "How far back", required: false,
                           choices: ["today", "week"])],
            effect: .readsPrivateText, touches: "Reads the example.", version: 20260103, minimumOS: "26.1",
            source: .link(try XCTUnwrap(URL(string: "https://example.com/read"))), runsLocked: true))
        XCTAssertEqual(loaded.entries.last?.source, .file("Example Switch.shortcut"))
    }

    func testAFullEntryRoundTrips() throws {
        for entry in read(valid, other).entries {
            let again = try JSONDecoder().decode(ShortcutEntry.self, from: JSONEncoder().encode(entry))
            XCTAssertEqual(again, entry)
        }
    }

    func testRequiredAndChoicesMayBeLeftOut() throws {
        let inputs = try XCTUnwrap(read(valid).entries.first?.inputs)
        XCTAssertNil(inputs[0].choices)
        XCTAssertFalse(inputs[1].required)
    }

    func testLengthsAtTheLimitAreAccepted() {
        let atLimit = changed("\"title\": \"Example read\"", "\"title\": \"\(String(repeating: "a", count: 60))\"")
            .replacingOccurrences(of: "\"description\": \"Reads the example.\"",
                                  with: "\"description\": \"\(String(repeating: "a", count: 400))\"")
            .replacingOccurrences(of: "example_read", with: String(repeating: "a", count: 40))
        XCTAssertEqual(read(atLimit).problems, [])
    }

    // MARK: - Every problem

    func testEveryKindOfProblemIsFoundByAnEntryWrongInOnlyThatWay() {
        let long = { (count: Int) in String(repeating: "a", count: count) }
        let nineInputs = (1...9).map { "{\"name\": \"n\($0)\", \"kind\": \"text\", \"meaning\": \"Text\"}" }
            .joined(separator: ",")
        let whoInput = "{\"name\": \"who\", \"kind\": \"person\", \"meaning\": \"Who wrote it\", \"required\": true}"
        let spanInput = "{\"name\": \"span\", \"kind\": \"choice\", \"meaning\": \"How far back\", \"choices\": [\"today\", \"week\"]}"
        let cases: [(Kind, String)] = [
            (.badID, changed("\"example_read\"", "\"ab\"")),
            (.badID, changed("\"example_read\"", "\"\(long(41))\"")),
            (.badID, changed("\"example_read\"", "\"1example\"")),
            (.badID, changed("\"example_read\"", "\"Example\"")),
            (.badID, changed("\"example_read\"", "\"example-read\"")),
            (.badShortcutName, changed("Avenkin Example Read", "Example Read")),
            (.badShortcutName, changed("Avenkin Example Read", "Avenkin ")),
            (.badShortcutName, changed("Avenkin Example Read", "Avenkin  Example")),
            (.badShortcutName, changed("Avenkin Example Read", "Avenkin \(long(53))")),
            (.emptyTitle, changed("\"title\": \"Example read\"", "\"title\": \" \"")),
            (.badTitle, changed("\"title\": \"Example read\"", "\"title\": \"\(long(61))\"")),
            (.emptyDescription, changed("\"description\": \"Reads the example.\"", "\"description\": \"\"")),
            (.descriptionTooLong, changed("\"description\": \"Reads the example.\"",
                                          "\"description\": \"\(long(401))\"")),
            (.badGroup, changed("\"group\": \"messages\"", "\"group\": \"Messages\"")),
            (.badGroup, changed("\"group\": \"messages\"", "\"group\": \"\"")),
            (.tooManyInputs, changed(whoInput, nineInputs).replacingOccurrences(of: ",\n                " + spanInput, with: "")),
            (.badInputName, changed("\"name\": \"who\"", "\"name\": \"Who\"")),
            (.badInputName, changed("\"name\": \"who\"", "\"name\": \"\(long(31))\"")),
            (.duplicateInputName, changed("\"name\": \"span\"", "\"name\": \"who\"")),
            (.emptyMeaning, changed("Who wrote it", "")),
            (.badMeaning, changed("Who wrote it", long(161))),
            (.badMeaning, changed("Who wrote it", "Who\\nwrote it")),
            (.badChoices, changed(", \"choices\": [\"today\", \"week\"]", "")),
            (.badChoices, changed("[\"today\", \"week\"]", "[\"today\"]")),
            (.badChoices, changed("[\"today\", \"week\"]", "[\"today\", \"Today\"]")),
            (.badChoices, changed("[\"today\", \"week\"]", "[\"today\", \"\"]")),
            (.badChoices, changed("\"kind\": \"choice\"", "\"kind\": \"text\"")),
            (.deletes, changed("readsPrivateText", "deletes")),
            (.emptyTouches, changed("\"touches\": \"Reads the example.\"", "\"touches\": \"\"")),
            (.badTouches, changed("\"touches\": \"Reads the example.\"", "\"touches\": \"\(long(201))\"")),
            (.badVersion, changed("\"version\": 20260103", "\"version\": 0")),
            (.badVersion, changed("\"version\": 20260103", "\"version\": 3")),
            (.badVersion, changed("\"version\": 20260103", "\"version\": 20260230")),
            (.badVersion, changed("\"version\": 20260103", "\"version\": 20261301")),
            (.badVersion, changed("\"version\": 20260103", "\"version\": 202601030")),
            (.badMinimumOS, changed("\"26.1\"", "\"26.1.2\"")),
            (.badSource, changed("https://example.com/read", "http://example.com/read")),
            (.badSource, changed("https://example.com/read", "https:///read")),
            (.badSource, changed("\"link\": \"https://example.com/read\"", "\"file\": \"folder/Read.shortcut\"")),
            (.badSource, changed("\"link\": \"https://example.com/read\"", "\"file\": \"Read.zip\"")),
            (.badSource, changed("\"link\": \"https://example.com/read\"", "\"file\": \".shortcut\"")),
            (.unreadable, changed("readsPrivateText", "explodes")),
            (.unreadable, changed("\"kind\": \"person\"", "\"kind\": \"colour\"")),
            (.unreadable, changed("\"runsLocked\": true", "\"spare\": true")),
            (.unreadable, changed("\"link\": \"https://example.com/read\"", "\"page\": \"x\"")),
            (.unreadable, changed("\"link\": \"https://example.com/read\"",
                                  "\"link\": \"https://example.com/read\", \"file\": \"Read.shortcut\""))
        ]
        for (kind, entry) in cases {
            let loaded = read(entry)
            XCTAssertEqual(loaded.entries, [], "\(kind)")
            XCTAssertEqual(loaded.problems.map(\.kind), [kind], entry)
        }
        // The rest need more than one entry, or no entry at all, and have tests of their own.
        let elsewhere: Set<Kind> = [.unsupportedFormat, .duplicateID, .duplicateShortcutName]
        XCTAssertEqual(Set(cases.map(\.0)).union(elsewhere), Set(Kind.allCases))
    }

    func testAnEntryThatDeletesIsRefusedAndNamed() {
        XCTAssertEqual(read(changed("readsPrivateText", "deletes")).problems,
                       [Problem(subject: .entry(index: 0, id: "example_read"), kind: .deletes)])
    }

    func testOneBadEntryDoesNotTakeTheOthersWithIt() {
        let loaded = read(changed("readsPrivateText", "explodes"), "7", other)
        XCTAssertEqual(loaded.entries.map(\.id), ["example_switch"])
        XCTAssertEqual(loaded.problems, [
            Problem(subject: .entry(index: 0, id: "example_read"), kind: .unreadable),
            Problem(subject: .entry(index: 1, id: nil), kind: .unreadable)
        ])
    }

    func testAnIDUsedTwiceInDifferentCaseStaysWithTheFirst() {
        let second = other.replacingOccurrences(of: "example_switch", with: "EXAMPLE_read")
        let loaded = read(valid, second)
        XCTAssertEqual(loaded.entries.map(\.id), ["example_read"])
        XCTAssertEqual(loaded.problems, [
            Problem(subject: .entry(index: 1, id: "EXAMPLE_read"), kind: .badID),
            Problem(subject: .entry(index: 1, id: "EXAMPLE_read"), kind: .duplicateID)
        ])
        XCTAssertEqual(read(valid, other.replacingOccurrences(of: "example_switch", with: "example_read"))
            .problems.map(\.kind), [.duplicateID])
    }

    func testAShortcutNameUsedAgainInDifferentCaseStaysWithTheFirst() {
        let again = other.replacingOccurrences(of: "Avenkin Example Switch", with: "Avenkin EXAMPLE read")
        let loaded = read(valid, again, again.replacingOccurrences(of: "example_switch", with: "example_third"))
        XCTAssertEqual(loaded.entries.map(\.id), ["example_read"])
        XCTAssertEqual(loaded.problems, [
            Problem(subject: .entry(index: 1, id: "example_switch"), kind: .duplicateShortcutName),
            Problem(subject: .entry(index: 2, id: "example_third"), kind: .duplicateShortcutName)
        ])
    }

    // MARK: - The whole file

    func testAnotherFormatIsRefusedWhateverItsEntriesLookLike() {
        for text in ["{\"formatVersion\": 2, \"entries\": [\(valid)]}", "{\"formatVersion\": 2, \"entries\": {}}"] {
            let loaded = ShortcutEntryManifestReader.read(Data(text.utf8))
            XCTAssertEqual(loaded.entries, [])
            XCTAssertEqual(loaded.problems, [Problem(subject: .manifest, kind: .unsupportedFormat)])
        }
    }

    func testDataThatIsNotTheManifestIsOneProblem() {
        for text in ["", "not json", "[]", "{}", "{\"formatVersion\": 1}", "{\"formatVersion\": 1, \"entries\": {}}"] {
            let loaded = ShortcutEntryManifestReader.read(Data(text.utf8))
            XCTAssertEqual(loaded.entries, [], text)
            XCTAssertEqual(loaded.problems, [Problem(subject: .manifest, kind: .unreadable)], text)
        }
    }

    // MARK: - The lowest iOS

    private func entry(minimumOS: String) -> ShortcutEntry {
        ShortcutEntry(id: "example_read", shortcutName: "Avenkin Example Read", title: "Example",
                      description: "Example", group: "messages", inputs: [], effect: .changes, touches: "Example",
                      version: 1, minimumOS: minimumOS, source: .file("Example.shortcut"), runsLocked: false)
    }

    func testTheLowestSystemIsReadAsMajorAndMinor() throws {
        let whole = try XCTUnwrap(entry(minimumOS: "26").minimumOSVersion)
        XCTAssertTrue(whole == (26, 0))
        let point = try XCTUnwrap(entry(minimumOS: "26.1").minimumOSVersion)
        XCTAssertTrue(point == (26, 1))
        for text in ["x", "26.1.2", "", "26.", ".1", "+26", "-26", "26.x", " 26", "0"] {
            XCTAssertNil(entry(minimumOS: text).minimumOSVersion, text)
        }
    }

    func testAnEntryIsSupportedFromItsLowestSystemUp() {
        let needs = entry(minimumOS: "26.1")
        XCTAssertFalse(needs.isSupported(onMajor: 25, minor: 9))
        XCTAssertFalse(needs.isSupported(onMajor: 26, minor: 0))
        XCTAssertTrue(needs.isSupported(onMajor: 26, minor: 1))
        XCTAssertTrue(needs.isSupported(onMajor: 27, minor: 0))
        XCTAssertFalse(entry(minimumOS: "x").isSupported(onMajor: 99, minor: 0))
    }

    // MARK: - Effects

    func testWhatEachEffectMeans() {
        XCTAssertEqual(ShortcutEntryEffect.allCases.filter { !$0.isCarried }, [.deletes])
        XCTAssertEqual(ShortcutEntryEffect.allCases.filter(\.isRead), [.readsPhoneState, .readsPrivateText])
        XCTAssertEqual(ShortcutEntryEffect.allCases.filter(\.returnsOthersWords), [.readsPrivateText])
    }
}
