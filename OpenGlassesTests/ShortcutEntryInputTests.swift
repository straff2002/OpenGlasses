import XCTest
@testable import OpenGlasses

/// The tool's schema comes from the entry's inputs, and what the model fills in becomes one bounded
/// JSON text or a plain refusal.
final class ShortcutEntryInputTests: XCTestCase {

    private typealias Coder = ShortcutEntryInputCoder

    /// What a preparation comes to, without its summary (`ShortcutEntrySummaryTests`).
    private enum Encoded: Equatable {
        case input(text: String, notes: [String])
        case refused(message: String)
    }

    private func input(_ name: String, _ kind: ShortcutEntryInput.Kind, required: Bool = false,
                       choices: [String]? = nil) -> ShortcutEntryInput {
        ShortcutEntryInput(name: name, kind: kind, meaning: "The \(name)", required: required, choices: choices)
    }

    private func entry(_ inputs: ShortcutEntryInput...) -> ShortcutEntry {
        ShortcutEntry(id: "example_read", shortcutName: "Avenkin Example Read", title: "Example",
                      description: "Example", group: "messages", inputs: inputs, effect: .readsPrivateText,
                      touches: "Example", version: 1, minimumOS: "26", source: .file("Example.shortcut"),
                      runsLocked: true)
    }

    private func encode(_ args: [String: Any], _ entry: ShortcutEntry,
                        person: ShortcutPersonResolution? = nil) -> Encoded {
        switch Coder.prepare(args: args, entry: entry, resolvePerson: { person ?? .unknown(spoken: $0) }) {
        case .ready(let input, let notes, _): return .input(text: input, notes: notes)
        case .answer(let message): return .refused(message: message)
        }
    }

    private func text(_ expected: String) -> Encoded { .input(text: expected, notes: []) }

    /// Arguments as they arrive from a model: decoded from JSON, not built in Swift.
    private func decoded(_ json: String) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    }

    // MARK: - The schema

    func testTheSchemaForEachKind() {
        let schema = entry(input("words", .text, required: true), input("who", .person, required: true),
                           input("count", .number), input("unread", .boolean), input("since", .date),
                           input("order", .choice, choices: ["newest", "oldest"])).parametersSchema
        XCTAssertEqual(schema as NSDictionary, [
            "type": "object",
            "required": ["who", "words"],
            "properties": [
                "words": ["type": "string", "description": "The words", "maxLength": 500] as [String: Any],
                "who": ["type": "string", "description":
                    "The who (a name as the user said it, a relationship such as 'my mum', or a phone number or email address)"],
                "count": ["type": "number", "description": "The count"],
                "unread": ["type": "boolean", "description": "The unread"],
                "since": ["type": "string", "description": "The since (a date or time, ISO 8601)"],
                "order": ["type": "string", "description": "The order", "enum": ["newest", "oldest"]] as [String: Any]
            ] as [String: Any]
        ] as NSDictionary)
    }

    func testAnEntryWithNoInputsHasAnEmptySchemaAndAnEmptyInput() {
        XCTAssertEqual(entry().parametersSchema as NSDictionary,
                       ["type": "object", "properties": [String: Any](), "required": [String]()] as NSDictionary)
        XCTAssertEqual(encode([:], entry()), text("{}"))
        XCTAssertEqual(encode(["anything": "words"], entry()), text("{}"))
    }

    // MARK: - Forgiving input

    func testABareWordUnderAnyNameIsTheFirstInput() {
        let entry = entry(input("words", .text, required: true), input("count", .number))
        XCTAssertEqual(encode(["query": " milk "], entry), text(#"{"words":"milk"}"#))
        XCTAssertEqual(encode(["query": "milk", "limit": 5], entry), text(#"{"words":"milk"}"#))
        XCTAssertEqual(encode(["words": " ", "query": "milk"], entry), text(#"{"words":"milk"}"#))
    }

    func testTwoBareWordsAreNotGuessedBetween() {
        XCTAssertEqual(encode(["a": "milk", "b": "bread"], entry(input("words", .text, required: true))),
                       .refused(message: "This needs words: The words."))
    }

    func testABareWordIsNotUsedWhenANamedInputIsThere() {
        XCTAssertEqual(encode(["count": 2, "query": "milk"], entry(input("words", .text), input("count", .number))),
                       text(#"{"count":2}"#))
    }

    func testArgumentsTheEntryDoesNotNameAreDropped() {
        XCTAssertEqual(encode(["words": "milk", "delete": true, "other": "x"], entry(input("words", .text))),
                       text(#"{"words":"milk"}"#))
    }

    // MARK: - Each kind

    func testTextIsTrimmedAndCut() {
        let words = entry(input("words", .text))
        XCTAssertEqual(encode(["words": "  a/b \n"], words), text(#"{"words":"a/b"}"#))
        XCTAssertEqual(encode(["words": String(repeating: "a", count: 501)], words),
                       text(#"{"words":""# + String(repeating: "a", count: 500) + #""}"#))
    }

    /// Cutting what will be written or sent would change what the wearer said.
    func testTextToWriteOrSendIsRefusedRatherThanCut() throws {
        for effect in ["changes", "sends"] {
            let entry = try ShortcutEntryFixtures.entry(effect: effect, inputs: [ShortcutEntryFixtures.textInput])
            XCTAssertEqual(encode(["words": String(repeating: "a", count: 500)], entry),
                           text(#"{"words":""# + String(repeating: "a", count: 500) + #""}"#), effect)
            guard case .refused(let message) = encode(["words": String(repeating: "a", count: 501)], entry) else {
                XCTFail(effect); continue
            }
            XCTAssertTrue(message.contains("nothing was done"), message)
        }
    }

    func testANumberMayBeWrittenAsText() throws {
        let count = entry(input("count", .number))
        for args: [String: Any] in [["count": 3], ["count": 3.0], ["count": " 3 "], ["count": "3.0"],
                                    try decoded(#"{"count": 3}"#)] {
            XCTAssertEqual(encode(args, count), text(#"{"count":3}"#), "\(args)")
        }
        XCTAssertEqual(encode(["count": "2.5"], count), text(#"{"count":2.5}"#))
        for wrong: Any in ["three", "nan", "inf", "0x10", "1,000", true, Double.nan, [3]] {
            XCTAssertEqual(encode(["count": wrong], count), .refused(message: "count has to be a number."), "\(wrong)")
        }
    }

    func testABooleanMayBeWrittenAsYesOrNo() throws {
        let unread = entry(input("unread", .boolean))
        for yes: Any in [true, "true", "YES", " Yes "] {
            XCTAssertEqual(encode(["unread": yes], unread), text(#"{"unread":true}"#), "\(yes)")
        }
        for no: Any in [false, "False", "no"] {
            XCTAssertEqual(encode(["unread": no], unread), text(#"{"unread":false}"#), "\(no)")
        }
        XCTAssertEqual(encode(try decoded(#"{"unread": true}"#), unread), text(#"{"unread":true}"#))
        for wrong: Any in [1, "maybe", try XCTUnwrap(decoded(#"{"n": 1}"#)["n"])] {
            XCTAssertEqual(encode(["unread": wrong], unread),
                           .refused(message: "unread has to be true or false."), "\(wrong)")
        }
    }

    func testAChoiceIsWrittenAsTheManifestSpellsIt() {
        let order = entry(input("order", .choice, choices: ["Newest", "Oldest"]))
        XCTAssertEqual(encode(["order": " newest "], order), text(#"{"order":"Newest"}"#))
        XCTAssertEqual(encode(["order": "longest"], order),
                       .refused(message: "order has to be one of: Newest, Oldest."))
    }

    func testADateIsPassedThroughAsText() {
        let since = entry(input("since", .date))
        XCTAssertEqual(encode(["since": " 2026-12-25T10:00 "], since), text(#"{"since":"2026-12-25T10:00"}"#))
        XCTAssertEqual(encode(["since": 5], since),
                       .refused(message: "since has to be a date or time, written as text."))
    }

    func testAPersonBecomesANameAndHandlesWithTheGuessNoted() {
        let alex = ShortcutPerson(fullName: "Alex Example", handles: ["alex@example.com", "555/1"], lastContact: nil)
        let who = entry(input("who", .person))
        XCTAssertEqual(encode(["who": "Alex"], who, person: .person(alex, basis: .onlyMatch)),
                       .input(text: #"{"who":{"handles":["alex@example.com","555/1"],"name":"Alex Example"}}"#,
                              notes: ["Took “Alex” to mean Alex Example."]))
        XCTAssertEqual(encode(["who": " Alex "], who), text(#"{"who":{"handles":[],"name":"Alex"}}"#))
        XCTAssertEqual(encode(["who": 5], who), .refused(message: "who has to be a person's name."))
    }

    // MARK: - Refusals

    func testAMissingRequiredInputIsNamed() {
        let needs = entry(input("words", .text, required: true))
        for args: [String: Any] in [[:], ["words": ""], ["words": " \n"], ["words": NSNull()]] {
            XCTAssertEqual(encode(args, needs), .refused(message: "This needs words: The words."), "\(args)")
        }
    }

    func testAValueThatIsNotTextIsRefusedForText() {
        XCTAssertEqual(encode(["words": ["a"]], entry(input("words", .text))),
                       .refused(message: "words has to be text."))
    }

    func testAPersonWhoIsNotClearIsAskedAbout() {
        XCTAssertEqual(encode(["who": "Alex"], entry(input("who", .person)),
                              person: .ask(names: ["Alex Example", "Alex Sample"])),
                       .refused(message: "Which “Alex” do you mean: Alex Example or Alex Sample?"))
    }

    func testAPersonNobodyHasIsRefusedWithWhatToGiveInstead() {
        for allowed in [true, false] {
            XCTAssertEqual(encode(["who": "Mira"], entry(input("who", .person)),
                                  person: .notFound(spoken: "Mira", canLookUp: allowed)),
                           .refused(message: ShortcutPersonResolver.notFoundMessage(spoken: "Mira", canLookUp: allowed)))
        }
    }

    func testTheWholeInputIsHeldToTwoThousandBytesNotCharacters() {
        let entry = entry(input("a", .text), input("b", .text))
        // {"a":"","b":""} is 15 bytes and each 🙂 is four: 15 + 496 × 4 = 1,999, so one more byte
        // fits and two do not.
        let emoji = String(repeating: "🙂", count: 496)
        let full = #"{"a":""# + emoji + #"","b":"x"}"#
        XCTAssertEqual(full.utf8.count, Coder.maxInputBytes)
        XCTAssertEqual(encode(["a": emoji, "b": "x"], entry), text(full))
        XCTAssertEqual(encode(["a": emoji, "b": "é"], entry),
                       .refused(message: "That is too much to hand to the Shortcut at once. Try again with less."))
    }

    func testTheSameArgumentsAlwaysGiveTheSameText() {
        let entry = entry(input("zeta", .text), input("alpha", .number), input("mid", .boolean))
        for _ in 0..<20 {
            XCTAssertEqual(encode(["mid": true, "zeta": "z", "alpha": 1], entry),
                           text(#"{"alpha":1,"mid":true,"zeta":"z"}"#))
        }
    }

    // MARK: - The reply

    func testAShortReplyIsPassedOnWithTheNotesInFront() {
        XCTAssertEqual(ShortcutEntryReply.forModel(output: " Two messages.\n", notes: []), "Two messages.")
        XCTAssertEqual(ShortcutEntryReply.forModel(output: "Two messages.", notes: ["One.", "Two."]),
                       "One.\nTwo.\nTwo messages.")
    }

    func testAnEmptyReplySaysSo() {
        XCTAssertEqual(ShortcutEntryReply.forModel(output: " \n", notes: []),
                       "The Shortcut finished and returned nothing.")
        XCTAssertEqual(ShortcutEntryReply.forModel(output: "", notes: ["One."]),
                       "One.\nThe Shortcut finished and returned nothing.")
    }

    func testALongReplyIsCutAndTheNotesAreKept() {
        let limit = ShortcutReplyLimit.entryOutputCharacters
        XCTAssertEqual(ShortcutEntryReply.forModel(output: String(repeating: "a", count: limit + 1), notes: ["One."]),
                       "One.\n" + String(repeating: "a", count: limit) + ShortcutReplyLimit.cutNote)
        XCTAssertEqual(ShortcutEntryReply.forModel(output: String(repeating: "a", count: limit), notes: []),
                       String(repeating: "a", count: limit))
    }

    func testDatedLinesArePutNewestFirstUnderTheirHeader() {
        let output = """
        From the last 2 days.
        2026-01-02 09:00 | A | one
        2026-01-03 08:00 | B | two
        2026-01-02 09:00 | C | three

        2026-01-03 18:30 | D | four
        """
        XCTAssertEqual(ShortcutEntryReply.newestFirst(output), """
        From the last 2 days.
        2026-01-03 18:30 | D | four
        2026-01-03 08:00 | B | two
        2026-01-02 09:00 | A | one
        2026-01-02 09:00 | C | three
        """)
        XCTAssertEqual(ShortcutEntryReply.newestFirst("No message fits."), "No message fits.")
        XCTAssertEqual(ShortcutEntryReply.newestFirst(""), "")
    }
}
