import XCTest
@testable import OpenGlasses

/// Plan NZ P0 — the key each imported line is stored under: stable across launches, and never
/// one that already holds something else.
final class ImportCandidateKeyerTests: XCTestCase {

    private func candidate(_ text: String, category: String? = nil) -> ImportCandidate {
        ImportCandidate(text: text, category: category, savedOn: nil, lineNumber: 1, source: .pasted,
                        wasCut: false)
    }

    func testALabelledLineKeepsItsLabel() {
        let fact = ImportCandidateKeyer.fact(for: candidate("Shop hours: Tuesday to Saturday", category: "Work"))
        XCTAssertEqual(fact, .init(key: "shop hours", value: "Tuesday to Saturday"))
    }

    func testWhatIsNotALabel() {
        for text in ["Meet at 10:30 for coffee", "See https://spoke.invalid/hours",
                     "The thing I always tell people: be early", "Note:", "12 volts: the battery",
                     "Ratio: ..."] {
            XCTAssertNil(ImportCandidateKeyer.label(in: text), text)
        }
    }

    func testAnUnlabelledLineIsFiledUnderItsCategoryAndADigest() {
        let fact = ImportCandidateKeyer.fact(for: candidate("Runs a shop.", category: "Spoke Work"))
        XCTAssertEqual(fact.key, "spoke work (a36f446d)")
        XCTAssertEqual(fact.value, "Runs a shop.")
        XCTAssertEqual(ImportCandidateKeyer.fact(for: candidate("Runs a shop.")).key, "imported (a36f446d)")
    }

    /// The digest is SHA-256 of the normalised words, pinned to a value, so it is the same on every
    /// launch (a `hashValue` would not be) and ignores case and punctuation.
    func testTheDigestIsStable() {
        XCTAssertEqual(ImportCandidateKeyer.digest("Runs a shop."), "a36f446d")
        XCTAssertEqual(ImportCandidateKeyer.digest("runs a SHOP"), "a36f446d")
        XCTAssertNotEqual(ImportCandidateKeyer.digest("Runs a café."), "a36f446d")
    }

    func testTheSameListKeysTheSameTwice() throws {
        let text = try AssistantImportFixtures.text("nz-pasted-list.txt")
        let first = PastedMemoryParser.parse(text).candidates.map(ImportCandidateKeyer.fact(for:))
        let second = PastedMemoryParser.parse(text).candidates.map(ImportCandidateKeyer.fact(for:))
        XCTAssertEqual(first, second)
        XCTAssertEqual(Set(first.map(\.key)).count, first.count, "every line of the fixture has its own key")
    }

    func testAKeyHoldingAnotherValueGetsADistinctKey() {
        let fact = ImportCandidateKeyer.Fact(key: "shop hours", value: "Tuesday to Saturday")
        XCTAssertEqual(ImportCandidateKeyer.distinctKey(for: fact, taken: [:]), "shop hours")
        XCTAssertEqual(ImportCandidateKeyer.distinctKey(for: fact, taken: ["shop hours": "Tuesday to Saturday"]),
                       "shop hours", "the same value is the same fact")
        let digest = ImportCandidateKeyer.digest("Tuesday to Saturday")
        XCTAssertEqual(ImportCandidateKeyer.distinctKey(for: fact, taken: ["shop hours": "Monday only"]),
                       "shop hours (\(digest))")
        XCTAssertEqual(ImportCandidateKeyer.distinctKey(for: fact, taken: [
            "shop hours": "Monday only", "shop hours (\(digest))": "Sunday only",
        ]), "shop hours (\(digest) 2)")
    }

    func testKeysAreInTheStoresForm() {
        XCTAssertEqual(ImportCandidateKeyer.keyForm("  Shop   Hours "), "shop hours")
        XCTAssertEqual(ImportCandidateKeyer.label(in: "SHOP  Hours: eight till five")?.label, "shop hours")
    }
}
