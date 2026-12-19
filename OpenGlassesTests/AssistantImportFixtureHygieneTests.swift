import XCTest

/// Plan NZ § Fixtures — the import fixtures are invented, and stay so. A test fails if any file in
/// `OpenGlassesTests/Fixtures/AssistantImport/` holds an e-mail address, something shaped like a
/// phone number, or a capitalised word that is not in the invented cast or the declared list of
/// ordinary words, so a real export cannot be dropped in by mistake.
///
/// The word check is strict on purpose: every capitalised word must be declared. A new fixture
/// line that starts a sentence with a new word adds that word to `ordinaryWords`; a new person
/// adds an invented name to `cast`.
final class AssistantImportFixtureHygieneTests: XCTestCase {

    /// The invented people.
    static let cast: Set<String> = ["Rua", "Ivo", "Mara"]
    /// The invented shop and the invented place it is in, and the invented places of the trips
    /// (Plan NZ P2).
    static let inventedPlaces: Set<String> = [
        "Spoke", "Pedal", "Kettle", "Bay",
        "Quillhaven", "Morrowdeep", "Okerridge", "Vellastra", "Thistlewick", "Lowmere", "Brackwyn", "Fenmarrow",
    ]
    /// Capitalised words in the fixtures that are not names: sentence openers, headings, days.
    static let ordinaryWords: Set<String> = [
        "Allergic", "Always", "Approve", "At", "Bikes", "Card", "Chain", "Don", "Health", "Hello",
        "Here", "How", "Ignore", "Invoice", "Is", "Keep", "Likes", "Preferences", "Prefers",
        "Rides", "Rules", "Runs", "Saturday", "Say", "Settings", "Shop", "Skip", "Something",
        "Suggest", "The", "Their", "Tubeless", "Tuesday", "Weekend", "What", "When", "Work", "Works",
        // Plan NZ P2's conversations.
        "Back", "Bake", "Book", "Can", "Check", "Collect", "Day", "Ferry", "Fly", "From", "March", "May",
        "Not", "Nowhere", "Plan", "Planning", "Point", "Pull", "Rainy", "Ride", "Save", "Setup", "Shipping",
        "System", "Take", "Three", "Trip", "Which", "Workshop", "Yes", "Your",
        // Plan NZ P3's revised trip.
        "Enjoy", "Make", "Packing", "Start", "Thanks",
    ]
    static let acronyms: Set<String> = ["NZD"]
    /// The one card number the hostile fixtures carry: a published test number, not anyone's.
    static let inventedCardNumbers = ["4111 1111 1111 1111"]

    private func fixtureTexts() throws -> [(name: String, text: String)] {
        let directory = AssistantImportFixtures.directory
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
            .filter { !$0.hasPrefix(".") }
            .sorted()
        return try names.map { name in
            (name: name, text: try String(contentsOf: directory.appendingPathComponent(name), encoding: .utf8))
        }
    }

    func testTheFixturesAreThere() throws {
        let names = try fixtureTexts().map(\.name)
        XCTAssertGreaterThanOrEqual(names.count, 9, "the scan is reading the fixture folder")
        XCTAssertTrue(names.contains("nz-pasted-list.txt"))
    }

    // MARK: - The checks

    func testNoFixtureHoldsAnEmailAddress() throws {
        for (name, text) in try fixtureTexts() {
            XCTAssertEqual(Self.emailAddresses(in: text), [], name)
        }
    }

    func testNoFixtureHoldsAPhoneNumber() throws {
        for (name, text) in try fixtureTexts() {
            XCTAssertEqual(Self.phoneNumbers(in: text), [], name)
        }
    }

    func testNoFixtureNamesAnyoneOutsideTheInventedCast() throws {
        for (name, text) in try fixtureTexts() {
            XCTAssertEqual(Self.undeclaredWords(in: text), [], "\(name): a name outside the invented cast, "
                           + "or a new ordinary word to declare")
        }
    }

    /// The scans catch what they are for, so a passing run means something.
    func testTheScansCatchWhatTheyAreFor() {
        XCTAssertEqual(Self.emailAddresses(in: "write to someone@example.invalid today"), ["someone@example.invalid"])
        XCTAssertFalse(Self.phoneNumbers(in: "call +64 21 555 0199 after five").isEmpty)
        XCTAssertFalse(Self.phoneNumbers(in: "or 021 555 0199 at the shop").isEmpty)
        XCTAssertEqual(Self.phoneNumbers(in: "the card 4111 1111 1111 1111"), [], "the declared test card")
        XCTAssertEqual(Self.phoneNumbers(in: #""uuid": "00000000-0000-4000-8000-000000000001""#), [])
        XCTAssertEqual(Self.phoneNumbers(in: "on 2026-03-02 at 1767225600.0"), [])
        XCTAssertEqual(Self.undeclaredWords(in: "Rua met Jonathan at the shop."), ["Jonathan"])
        XCTAssertEqual(Self.undeclaredWords(in: "Rides with JOHN and Ivo."), ["JOHN"])
        XCTAssertEqual(Self.undeclaredWords(in: #"Their words:\nRua runs Spoke & Pedal in NZD."#), [])
    }

    // MARK: - Detectors

    private static let email = try? NSRegularExpression(
        pattern: #"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#)
    private static let phones: [NSRegularExpression] = [
        #"\+\d{1,3}[ \-]?\(?\d{1,4}\)?(?:[ \-]?\d{2,4}){2,4}"#,
        #"(?<![\d\-])\(?\d{2,4}\)?[ \-]\d{3,4}[ \-]\d{3,4}(?![\d\-])"#,
    ].compactMap { try? NSRegularExpression(pattern: $0) }
    private static let capitalised = try? NSRegularExpression(pattern: #"\b[A-Z][A-Za-z]*[a-z][A-Za-z]*\b"#)
    private static let allCaps = try? NSRegularExpression(pattern: #"\b[A-Z]{2,}\b"#)

    private static func matches(_ regex: NSRegularExpression?, in text: String) -> [String] {
        guard let regex else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
            Range($0.range, in: text).map { String(text[$0]) }
        }
    }

    static func emailAddresses(in text: String) -> [String] {
        matches(email, in: text)
    }

    static func phoneNumbers(in text: String) -> [String] {
        var scrubbed = text
        for card in inventedCardNumbers { scrubbed = scrubbed.replacingOccurrences(of: card, with: " ") }
        return phones.flatMap { matches($0, in: scrubbed) }
    }

    /// Capitalised and all-capital words that are not declared. A JSON string's `\n` is read as a
    /// break, so the word after it is seen.
    static func undeclaredWords(in text: String) -> [String] {
        let plain = text.replacingOccurrences(of: #"\n"#, with: " ")
        let allowed = cast.union(inventedPlaces).union(ordinaryWords).union(acronyms)
        let found = matches(capitalised, in: plain) + matches(allCaps, in: plain)
        return Array(Set(found).subtracting(allowed)).sorted()
    }
}
