import XCTest
@testable import OpenGlasses

/// The line the wearer is asked about says who and what the entry will really be given.
final class ShortcutEntrySummaryTests: XCTestCase {

    private func input(_ name: String, _ kind: ShortcutEntryInput.Kind, required: Bool = false,
                       choices: [String]? = nil) -> ShortcutEntryInput {
        ShortcutEntryInput(name: name, kind: kind, meaning: "The \(name)", required: required, choices: choices)
    }

    private func summary(_ args: [String: Any], _ inputs: [ShortcutEntryInput],
                         person: ShortcutPersonResolution = .unknown(spoken: "Mira")) -> String? {
        let entry = ShortcutEntry(id: "example_send", shortcutName: "Avenkin Example Send", title: "Send a message",
                                  description: "Example", group: "messages", inputs: inputs, effect: .sends,
                                  touches: "Example", version: 1, minimumOS: "26", source: .file("Example.shortcut"),
                                  runsLocked: true)
        return ShortcutEntryInputCoder.prepare(args: args, entry: entry) { _ in person }.summary
    }

    private let mira = ShortcutPerson(fullName: "Mira Lindqvist", handles: ["+64 21 555 0142"], lastContact: nil)

    func testItNamesTheSettledPersonThenTheWords() {
        XCTAssertEqual(summary(["to": "Mira", "words": " Running ten minutes late "],
                               [input("words", .text), input("to", .person)], person: .person(mira, basis: .onlyMatch)),
                       "Send a message, to Mira Lindqvist: “Running ten minutes late”")
    }

    func testAPersonGivenByNumberIsShownWithIt() {
        XCTAssertEqual(summary(["to": "+64 21 555 0142"], [input("to", .person)], person: .person(mira, basis: .handle)),
                       "Send a message, to Mira Lindqvist (+64 21 555 0142)")
        let stranger = ShortcutPerson(fullName: "mira@example.org", handles: ["mira@example.org"], lastContact: nil)
        XCTAssertEqual(summary(["to": "mira@example.org"], [input("to", .person)], person: .person(stranger, basis: .handle)),
                       "Send a message, to mira@example.org")
    }

    func testANameThatWasNotFoundIsShownAsItWasSaid() {
        XCTAssertEqual(summary(["to": "Mira"], [input("to", .person)]), "Send a message, to Mira")
    }

    func testEveryOtherKindIsItsNameAndValueInTheEntrysOrder() {
        XCTAssertEqual(
            summary(["send_on": "2026-12-27", "note": "b", "copies": "3.0", "words": "a", "read_receipt": true, "by": "MAIL"],
                    [input("words", .text), input("by", .choice, choices: ["mail", "text"]), input("send_on", .date),
                     input("copies", .number), input("read_receipt", .boolean), input("note", .text)]),
            "Send a message, by mail, send on 2026-12-27, copies 3, read receipt yes: “a”, “b”")
    }

    func testOnlyWhatWasGivenIsShown() {
        let inputs = [input("to", .person), input("words", .text)]
        XCTAssertEqual(summary([:], inputs), "Send a message")
        XCTAssertEqual(summary(["to": "Mira", "words": "  "], inputs), "Send a message, to Mira")
        XCTAssertEqual(summary(["words": "Hello"], inputs), "Send a message: “Hello”")
    }

    func testALongTextIsCutWithAnEllipsis() {
        let inputs = [input("words", .text)]
        let limit = ShortcutEntrySummary.maxTextCharacters
        XCTAssertEqual(limit, 140)
        XCTAssertEqual(summary(["words": String(repeating: "a", count: limit)], inputs),
                       "Send a message: “" + String(repeating: "a", count: limit) + "”")
        XCTAssertEqual(summary(["words": String(repeating: "a", count: limit + 1)], inputs),
                       "Send a message: “" + String(repeating: "a", count: limit) + "…”")
    }

    func testTheTrailKeepsThePersonAndDropsTheWords() throws {
        let line = try XCTUnwrap(summary(["to": "Mira", "words": "Running late"], [input("to", .person), input("words", .text)],
                                         person: .person(mira, basis: .onlyMatch)))
        XCTAssertEqual(ActivityTitler.approvedDetail(line), "You approved: Send a message, to Mira Lindqvist")
        let wordsOnly = try XCTUnwrap(summary(["words": "Running late"], [input("words", .text)]))
        XCTAssertEqual(ActivityTitler.approvedDetail(wordsOnly), "You approved: Send a message")
    }

    func testThereIsNothingToAskAboutWhenSomethingIsMissingOrUnclear() {
        XCTAssertNil(summary([:], [input("words", .text, required: true)]))
        XCTAssertNil(summary(["to": "Mira"], [input("to", .person)], person: .ask(names: ["Mira A", "Mira B"])))
        XCTAssertNil(summary(["to": "Mira"], [input("to", .person)], person: .notFound(spoken: "Mira", canLookUp: true)))
    }
}
