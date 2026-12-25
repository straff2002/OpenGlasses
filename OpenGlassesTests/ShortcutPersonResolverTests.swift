import XCTest
@testable import OpenGlasses

/// Who a spoken name means is settled before an entry runs, and never by guessing when the entry
/// changes or sends something.
final class ShortcutPersonResolverTests: XCTestCase {

    private struct Directory: ShortcutPersonDirectory {
        var people: [ShortcutPerson] = []
        var relationships: [String: ShortcutPerson] = [:]
        func people(matching spokenName: String) -> [ShortcutPerson] { people }
        func person(forRelationship relationship: String) -> ShortcutPerson? { relationships[relationship] }
    }

    private static let now = Date(timeIntervalSince1970: 100_000_000)
    private static let week: TimeInterval = 7 * 24 * 3600

    private func person(_ name: String, _ handles: [String] = [], ago: TimeInterval? = nil) -> ShortcutPerson {
        ShortcutPerson(fullName: name, handles: handles, lastContact: ago.map { Self.now.addingTimeInterval(-$0) })
    }

    private func resolve(_ spoken: String, _ people: [ShortcutPerson],
                         for effect: ShortcutEntryEffect = .readsPrivateText,
                         relationships: [String: ShortcutPerson] = [:]) -> ShortcutPersonResolution {
        ShortcutPersonResolver.resolve(spoken: spoken, effect: effect,
                                       directory: Directory(people: people, relationships: relationships))
    }

    // MARK: - Nobody, or one

    func testNothingSaidIsUnknown() {
        XCTAssertEqual(resolve(" \n ", [person("Alex Example")]), .unknown(spoken: ""))
    }

    func testANameNobodyHasGoesToTheEntryAsSpoken() {
        XCTAssertEqual(resolve(" Alex ", []), .unknown(spoken: "Alex"))
    }

    func testTheOnlyMatchIsTakenWhateverTheEntryDoes() {
        let alex = person("Alex Example")
        for effect in ShortcutEntryEffect.allCases {
            XCTAssertEqual(resolve("Alex", [alex], for: effect), .person(alex, basis: .onlyMatch))
        }
    }

    // MARK: - Relationships

    func testARelationshipIsFoundWithAndWithoutMyInAnyCase() {
        let jordan = person("Jordan Example")
        for spoken in ["my mum", "My Mum", "mum", " MUM ", "my  mum"] {
            XCTAssertEqual(resolve(spoken, [], relationships: ["mum": jordan]),
                           .person(jordan, basis: .relationship), spoken)
        }
    }

    func testARelationshipBeatsSomeoneWhoseNameIsTheSameWord() {
        let jordan = person("Jordan Example")
        XCTAssertEqual(resolve("mum", [person("Mum")], for: .sends, relationships: ["mum": jordan]),
                       .person(jordan, basis: .relationship))
    }

    // MARK: - Several

    func testAFullNameSaidInFullIsTakenEvenToSend() {
        let alex = person("Alex Example")
        XCTAssertEqual(resolve("alex example", [person("Alex Example Sample", ago: 0), alex], for: .sends),
                       .person(alex, basis: .exactName))
    }

    func testAnEntryThatIsNotAReadNeverPicksEvenWhenOneIsFarMoreRecent() {
        let people = [person("Alex Sample", ago: 100 * Self.week), person("Alex Example", ago: 0)]
        for effect in [ShortcutEntryEffect.changes, .sends, .deletes] {
            XCTAssertEqual(resolve("Alex", people, for: effect), .ask(names: ["Alex Example", "Alex Sample"]))
        }
    }

    func testAReadWithNoDatesIsLeftToTheEntry() {
        let people = [person("Alex Example"), person("Alex Sample")]
        XCTAssertEqual(resolve(" Alex ", people), .leftToEntry(spoken: "Alex", candidates: people))
    }

    func testAReadTakesTheOneWhoIsAWeekAheadExactly() {
        let recent = person("Alex Example", ago: 0)
        XCTAssertEqual(resolve("Alex", [person("Alex Sample", ago: Self.week), recent], for: .readsPhoneState),
                       .person(recent, basis: .mostRecent))
    }

    func testAReadAsksWhenTheOtherIsASecondInsideTheWeek() {
        XCTAssertEqual(resolve("Alex", [person("Alex Sample", ago: Self.week - 1), person("Alex Example", ago: 0)]),
                       .ask(names: ["Alex Example", "Alex Sample"]))
    }

    func testAReadTakesTheOnlyOneWithADate() {
        let known = person("Alex Example", ago: 50 * Self.week)
        XCTAssertEqual(resolve("Alex", [person("Alex Sample"), known]), .person(known, basis: .mostRecent))
    }

    func testOnlyThoseWithinAWeekOfTheNewestAreAskedAbout() {
        let people = [person("Alex Undated"), person("Alex Old", ago: 2 * Self.week),
                      person("Alex Sample", ago: 60), person("Alex Example", ago: 0)]
        XCTAssertEqual(resolve("Alex", people), .ask(names: ["Alex Example", "Alex Sample"]))
    }

    func testAtMostFourPeopleAreNamedNewestFirst() {
        let people = (1...6).map { person("Alex \($0)", ago: TimeInterval(60 - $0)) }
        let expected = ShortcutPersonResolution.ask(names: ["Alex 6", "Alex 5", "Alex 4", "Alex 3"])
        XCTAssertEqual(resolve("Alex", people), expected)
        XCTAssertEqual(resolve("Alex", people, for: .sends), expected)
    }

    func testPeopleOfTheSameNameAreOnePersonWithAllTheirHandles() {
        let people = [person("Alex Example", ["one", "two"], ago: 60), person("alex example", ["two", "three"], ago: 0)]
        XCTAssertEqual(resolve("Alex", people),
                       .person(person("Alex Example", ["one", "two", "three"], ago: 0), basis: .onlyMatch))
        XCTAssertEqual(resolve("Alex", [person("Alex Example", ago: 60), person("Alex Example")]),
                       .person(person("Alex Example", ago: 60), basis: .onlyMatch))
    }

    // MARK: - What is said, and what the entry is handed

    func testAGuessIsSaidInFull() {
        let alex = person("Alex Example")
        for basis in [ShortcutPersonResolution.Basis.relationship, .onlyMatch, .mostRecent] {
            XCTAssertEqual(ShortcutPersonResolver.note(for: .person(alex, basis: basis), spoken: " Alex "),
                           "Took “Alex” to mean Alex Example.")
        }
    }

    func testNothingIsSaidWhenNothingWasGuessed() {
        let alex = person("Alex Example")
        let resolutions: [ShortcutPersonResolution] = [
            .person(alex, basis: .exactName), .leftToEntry(spoken: "Alex", candidates: [alex]),
            .ask(names: ["Alex Example"]), .unknown(spoken: "Alex")
        ]
        for resolution in resolutions {
            XCTAssertNil(ShortcutPersonResolver.note(for: resolution, spoken: "Alex"))
        }
        XCTAssertNil(ShortcutPersonResolver.note(for: .person(alex, basis: .onlyMatch), spoken: "alex example"))
    }

    func testTheQuestionNamesEveryoneInOneSentence() {
        XCTAssertEqual(ShortcutPersonResolver.question(names: ["Alex Example", "Alex Sample"], spoken: "Alex"),
                       "Which “Alex” do you mean: Alex Example or Alex Sample?")
        XCTAssertEqual(ShortcutPersonResolver.question(names: ["Alex A", "Alex B", "Alex C"], spoken: "Alex"),
                       "Which “Alex” do you mean: Alex A, Alex B or Alex C?")
    }

    func testWhatTheEntryIsHanded() throws {
        let alex = person("Alex Example", ["one", "two"])
        let known = try XCTUnwrap(ShortcutPersonResolver.inputValue(for: .person(alex, basis: .onlyMatch)))
        XCTAssertEqual(known as NSDictionary, ["name": "Alex Example", "handles": ["one", "two"]])
        for resolution in [ShortcutPersonResolution.unknown(spoken: "Al"), .leftToEntry(spoken: "Al", candidates: [alex])] {
            let value = try XCTUnwrap(ShortcutPersonResolver.inputValue(for: resolution))
            XCTAssertEqual(value as NSDictionary, ["name": "Al", "handles": [String]()])
        }
        XCTAssertNil(ShortcutPersonResolver.inputValue(for: .ask(names: ["Alex Example"])))
    }
}
