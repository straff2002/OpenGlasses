import XCTest
@testable import OpenGlasses

/// Who a spoken name means is settled before an entry runs, and never by guessing when the entry
/// changes or sends something.
final class ShortcutPersonResolverTests: XCTestCase {

    private struct Directory: ShortcutPersonDirectory {
        var people: [ShortcutPerson] = []
        var relationships: [String: ShortcutPerson] = [:]
        var owners: [String: ShortcutPerson] = [:]
        var canLookUp = true
        func people(matching spokenName: String) -> [ShortcutPerson] { people }
        func person(forRelationship relationship: String) -> ShortcutPerson? { relationships[relationship] }
        func person(withHandle handle: String) -> ShortcutPerson? { owners[handle] }
    }

    private static let now = Date(timeIntervalSince1970: 100_000_000)
    private static let week: TimeInterval = 7 * 24 * 3600

    private func person(_ name: String, _ handles: [String] = [], ago: TimeInterval? = nil,
                        id: String? = nil) -> ShortcutPerson {
        ShortcutPerson(fullName: name, handles: handles,
                       lastContact: ago.map { Self.now.addingTimeInterval(-$0) }, contactID: id)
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

    func testANameNobodyHasGoesToAReadAsSpoken() {
        for effect in [ShortcutEntryEffect.readsPrivateText, .readsPhoneState] {
            XCTAssertEqual(resolve(" Alex ", [], for: effect), .unknown(spoken: "Alex"))
        }
    }

    func testANameNobodyHasIsRefusedForAChangeOrASend() {
        for effect in [ShortcutEntryEffect.changes, .sends] {
            for allowed in [true, false] {
                let found = ShortcutPersonResolver.resolve(spoken: " Mira ", effect: effect,
                                                           directory: Directory(canLookUp: allowed))
                XCTAssertEqual(found, .notFound(spoken: "Mira", canLookUp: allowed))
                XCTAssertNil(ShortcutPersonResolver.inputValue(for: found), "nothing may run on it")
                XCTAssertNil(ShortcutPersonResolver.shownName(for: found))
            }
        }
        XCTAssertEqual(ShortcutPersonResolver.notFoundMessage(spoken: "Mira", canLookUp: true),
                       "Nobody called “Mira” in your contacts has a number or address. Say the name as it is in Contacts, or give the number or address.")
        XCTAssertEqual(ShortcutPersonResolver.notFoundMessage(spoken: "Mira", canLookUp: false),
                       "This can't look “Mira” up because Avenkin isn't allowed to read Contacts. "
                        + "Give the number or address, or allow Contacts in Settings.")
    }

    // MARK: - A number or an address

    func testANumberOrAddressIsItsOwnersAndNeverTheirOthers() {
        let mira = person("Mira Lindqvist", ["+64 21 555 0142", "mira@example.org"], id: "1")
        for handle in ["+64 21 555 0142", "mira@example.org"] {
            for effect in [ShortcutEntryEffect.readsPrivateText, .changes, .sends] {
                let found = ShortcutPersonResolver.resolve(spoken: " \(handle) ", effect: effect,
                                                           directory: Directory(owners: [handle: mira]))
                XCTAssertEqual(found, .person(person("Mira Lindqvist", [handle], id: "1"), basis: .handle))
                XCTAssertEqual(ShortcutPersonResolver.shownName(for: found), "Mira Lindqvist (\(handle))")
            }
        }
    }

    func testANumberOrAddressNobodyHasIsUsedAsItIs() {
        for handle in ["+64 21 555 0142", "mira@example.org"] {
            let found = ShortcutPersonResolver.resolve(spoken: handle, effect: .sends,
                                                       directory: Directory(canLookUp: false))
            XCTAssertEqual(found, .person(person(handle, [handle]), basis: .handle))
            XCTAssertEqual(ShortcutPersonResolver.shownName(for: found), handle)
            XCTAssertNil(ShortcutPersonResolver.note(for: found, spoken: handle))
        }
    }

    func testWordsWithAnAtSignInThemAreAName() {
        XCTAssertEqual(resolve("mira @ work", [], for: .sends), .notFound(spoken: "mira @ work", canLookUp: true))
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

    // MARK: - Two people with one name

    private var namesakes: [ShortcutPerson] {
        [person("Mira Lindqvist", ["+64 21 555 0142", "+64 21 555 0143"], id: "1"),
         person("mira lindqvist", ["mira@example.org"], id: "2")]
    }

    func testNamesakesAreAskedAboutByNumberOrAddressForAChangeOrASend() {
        for effect in [ShortcutEntryEffect.changes, .sends] {
            for spoken in ["Mira Lindqvist", "Mira"] {
                XCTAssertEqual(resolve(spoken, namesakes, for: effect),
                               .ask(names: ["Mira Lindqvist (+64 21 555 0142)", "mira lindqvist (mira@example.org)"],
                                    byHandle: true))
            }
        }
        XCTAssertEqual(
            ShortcutPersonResolver.question(names: ["Mira Lindqvist (+64 21 555 0142)", "Mira Lindqvist (mira@example.org)"],
                                            spoken: "Mira Lindqvist", byHandle: true),
            "Which “Mira Lindqvist” do you mean: Mira Lindqvist (+64 21 555 0142) or Mira Lindqvist (mira@example.org)? "
                + "To pick one, give that number or address as the person.")
    }

    func testOnlyTheRepeatedNameCarriesANumber() {
        XCTAssertEqual(resolve("Mira", namesakes + [person("Mira Example", ["mira.e@example.org"], id: "3")], for: .sends),
                       .ask(names: ["Mira Lindqvist (+64 21 555 0142)", "mira lindqvist (mira@example.org)", "Mira Example"],
                            byHandle: true))
    }

    func testAReadLooksAtEveryNamesakeAndSaysSo() {
        let both = resolve("Mira Lindqvist", namesakes)
        XCTAssertEqual(both, .person(person("Mira Lindqvist", ["+64 21 555 0142", "+64 21 555 0143", "mira@example.org"], id: "1"),
                                     basis: .sharedName(count: 2)))
        XCTAssertEqual(ShortcutPersonResolver.note(for: both, spoken: "Mira Lindqvist"),
                       "Two of your contacts are called Mira Lindqvist; this looked at both.")
        let mira = person("Mira Lindqvist")
        for (count, said) in [(3, "Three"), (4, "Four"), (5, "5")] {
            XCTAssertEqual(ShortcutPersonResolver.note(for: .person(mira, basis: .sharedName(count: count)), spoken: "x"),
                           "\(said) of your contacts are called Mira Lindqvist; this looked at all of them.")
        }
    }

    func testCardsThatShareANumberOrAddressAreOnePerson() {
        let cards = [person("Mira Lindqvist", ["+64 21 555 0142"], id: "1"),
                     person("Mira Lindqvist", ["+64 (21) 555-0142", "Mira@Example.org"], id: "2"),
                     person("Mira Lindqvist", ["mira@example.org", "+64 21 555 0143"], id: "3")]
        XCTAssertEqual(resolve("Mira Lindqvist", cards, for: .sends),
                       .person(person("Mira Lindqvist", ["+64 21 555 0142", "Mira@Example.org", "+64 21 555 0143"], id: "1"),
                               basis: .onlyMatch))
    }

    func testACardThatLinksTwoOthersMakesThemAllOnePerson() {
        let cards = [person("Mira Lindqvist", ["a@example.org"], id: "1"),
                     person("Mira Example", ["x@example.org"], id: "9"),
                     person("Mira Lindqvist", ["b@example.org"], id: "2"),
                     person("Mira Lindqvist", ["b@example.org", "a@example.org"], id: "3")]
        XCTAssertEqual(ShortcutPersonResolver.merged(cards),
                       [person("Mira Lindqvist", ["a@example.org", "b@example.org"], id: "1"), cards[1]])
    }

    func testASharedNumberUnderTwoNamesIsStillTwoPeople() {
        let cards = [person("Mira Lindqvist", ["+64 21 555 0142"], id: "1"),
                     person("Tove Lindqvist", ["+64 21 555 0142"], id: "2")]
        XCTAssertEqual(ShortcutPersonResolver.merged(cards), cards)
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
