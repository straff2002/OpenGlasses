import XCTest
@testable import OpenGlasses

/// Plan MV P0: the trade's words, a vault's `facts.json`, and the rule that a layer only adds.
final class FactVocabularyTests: XCTestCase {

    private func decode(_ json: String) -> Result<VaultFactWords, VaultFactWords.Refusal> {
        VaultFactWords.decode(Data(json.utf8))
    }

    private func meaning(_ phrase: String, in vocabulary: FactVocabulary) -> FactVocabulary.Meaning? {
        vocabulary.meanings[FactText.phraseKey(phrase)]
    }

    private let lowFire = FactVocabulary.Meaning.value(condition: "firing rate", value: "low fire")
    private let highFire = FactVocabulary.Meaning.value(condition: "firing rate", value: "high fire")

    // MARK: - facts.json

    func testVersionsThisBuildReads() throws {
        for (written, minor) in [("\"1.0\"", 0), ("\"1\"", 0), ("1", 0), ("\"1.7\"", 7)] {
            let words = try decode("{\"schema_version\": \(written), \"something_new\": [1]}").get()
            XCTAssertEqual(words.version, .init(major: 1, minor: minor), written)
            XCTAssertEqual(words.quantities, [])
        }
    }

    func testANewerMajorVersionIsRefusedWhateverItsShape() {
        XCTAssertEqual(decode(#"{"schema_version": "2.0", "quantities": "another shape"}"#), .failure(.newerVersion(2)))
        XCTAssertEqual(decode(#"{"schema_version": 3}"#), .failure(.newerVersion(3)))
    }

    func testWhatCannotBeReadIsRefused() {
        let unreadable = ["", "[]", "{}", #"{"schema_version": "new"}"#, #"{"schema_version": "1.x"}"#,
                          #"{"schema_version": "1.0.0"}"#, #"{"schema_version": 0}"#,
                          #"{"schema_version": 1, "quantities": [{"words": ["no name"]}]}"#]
        for json in unreadable { XCTAssertEqual(decode(json), .failure(.unreadable), json) }
        let large = Data(repeating: 0x20, count: VaultFactWords.maximumBytes + 1)
        XCTAssertEqual(VaultFactWords.decode(large), .failure(.tooLarge))
    }

    func testTheExampleVaultsWordsAllApply() throws {
        let set = try ManualFactSupport.lennox()
        XCTAssertEqual(set.vocabulary.issues, [])
        XCTAssertEqual(set.vocabulary.quantityUnits[FactText.phraseKey("manifold pressure")], "in. w.c.")
        XCTAssertEqual(meaning("Delta P", in: set.vocabulary), .quantity("operating pressure signal"))
        XCTAssertEqual(meaning("high heat", in: set.vocabulary), highFire)
        XCTAssertEqual(set.vocabulary.abbreviations["SM"], "Service Manual")
        XCTAssertEqual(set.vocabulary.abbreviations["II"], "Installation Instructions")
    }

    /// The manifest has no `facts` key in this build. One that names the file still decodes, and
    /// the file stays out of the core files the prompt is built from.
    func testAManifestThatNamesTheFileStillDecodes() throws {
        let json = #"{"id": "v", "name": "V", "version": "1.0.0", "files": ["values.md"], "facts": "facts.json"}"#
        let manifest = try JSONDecoder().decode(VaultManifest.self, from: Data(json.utf8))
        XCTAssertEqual(manifest.files, ["values.md"])
        XCTAssertFalse(try ManualFactSupport.lennoxFiles().contains { $0.filename == VaultFactWords.fileName })
    }

    // MARK: - The trade's words

    func testTheTradesWords() {
        let vocabulary = FactVocabulary(template: .hvacR)
        XCTAssertEqual(meaning("gas valve outlet", in: vocabulary), .quantity("manifold pressure"))
        XCTAssertEqual(meaning("propane", in: vocabulary), .value(condition: "fuel", value: "LP"))
        XCTAssertEqual(meaning("inches of water", in: vocabulary), .unit("in. w.c."))
        XCTAssertEqual(vocabulary.terms(in: "what does the board do"), ["integrated control"])
        XCTAssertEqual(meaning("CO2", in: vocabulary), .quantity("carbon dioxide"))
        XCTAssertEqual(meaning("CO", in: vocabulary), .quantity("carbon monoxide"))
        XCTAssertTrue(FactVocabulary(template: .general).conditions.isEmpty)
    }

    func testLowSideIsNeverLowFire() throws {
        for vocabulary in [FactVocabulary(template: .hvacR), try ManualFactSupport.lennox().vocabulary] {
            for phrase in ["low side", "high side"] { XCTAssertEqual(meaning(phrase, in: vocabulary), .held, phrase) }
            XCTAssertNil(meaning("low", in: vocabulary), "low means low fire only under its heading")
            XCTAssertNil(vocabulary.keyedValue("low side"))
            XCTAssertEqual(vocabulary.keyedValue("low")?.value, "low fire")
        }
    }

    // MARK: - Layers

    func testAVaultMayGiveAHeldPhraseAMeaning() throws {
        let words = try ManualFactSupport.words("""
        {"schema_version": "1.0", "conditions": [{"name": "firing rate", "values": [
          {"name": "high fire", "words": ["second stage"], "table_words": ["hi"]}]}]}
        """)
        let vocabulary = FactVocabulary(template: .hvacR, vault: words)
        XCTAssertEqual(vocabulary.issues, [])
        XCTAssertEqual(meaning("second stage", in: vocabulary), highFire)
        XCTAssertEqual(vocabulary.keyedValue("hi")?.value, "high fire")

        let company = FactVocabulary(template: .hvacR, company: words)
        XCTAssertEqual(company.issues, [.alreadyMeans(.company, phrase: "second stage")])
        XCTAssertEqual(meaning("second stage", in: company), .held)
    }

    func testACompanyAddsAndNeverRedefines() throws {
        let company = try ManualFactSupport.words("""
        {"schema_version": "1.0",
         "quantities": [
           {"name": "manifold pressure", "words": ["outlet tap pressure", "line pressure"], "unit": "psi"},
           {"name": "draft", "words": ["flue draft"], "unit": "in. w.c."}],
         "conditions": [{"name": "firing rate", "values": [
           {"name": "high fire", "words": ["full rate", "low fire", "low fire manifold", "low"], "table_words": ["low"]}]}],
         "abbreviations": [{"short": "SM", "long": "Sheet Metal"}]}
        """)
        let vault = try ManualFactSupport.words("""
        {"schema_version": "1.0", "quantities": [{"name": "manifold pressure", "unit": "in. w.c."}],
         "abbreviations": [{"short": "SM", "long": "Service Manual"}]}
        """)
        let vocabulary = FactVocabulary(template: .hvacR, vault: vault, company: company)
        // Added.
        XCTAssertEqual(meaning("outlet tap pressure", in: vocabulary), .quantity("manifold pressure"))
        XCTAssertEqual(meaning("flue draft", in: vocabulary), .quantity("draft"))
        XCTAssertEqual(vocabulary.quantityUnits[FactText.phraseKey("draft")], "in. w.c.")
        XCTAssertEqual(meaning("full rate", in: vocabulary), highFire)
        // Never redefined.
        XCTAssertEqual(meaning("line pressure", in: vocabulary), .quantity("line pressure"))
        XCTAssertEqual(meaning("low fire", in: vocabulary), lowFire)
        XCTAssertNil(meaning("low fire manifold", in: vocabulary))
        XCTAssertNil(meaning("low", in: vocabulary))
        XCTAssertEqual(vocabulary.keyedValue("low")?.value, "low fire")
        XCTAssertEqual(vocabulary.quantityUnits[FactText.phraseKey("manifold pressure")], "in. w.c.")
        XCTAssertEqual(vocabulary.abbreviations["SM"], "Service Manual")
        XCTAssertEqual(vocabulary.issues, [
            .alreadyMeans(.company, phrase: "line pressure"),
            .unitNotAdded(.company, quantity: "manifold pressure"),
            .alreadyMeans(.company, phrase: "low fire"),
            .containsAnotherMeaning(.company, phrase: "low fire manifold"),
            .alreadyMeans(.company, phrase: "low"),
            .alreadyMeans(.company, phrase: "low"),
            .abbreviationAlreadySet(.company, short: "SM"),
        ])
    }

    /// "Low" can't be made low fire in a sentence by any layer, even though that's what it means
    /// under its heading.
    func testAWordFromUnderAHeadingNeverMeansItInASentence() throws {
        let words = try ManualFactSupport.words("""
        {"schema_version": "1.0", "conditions": [{"name": "firing rate", "values": [{"name": "low fire", "words": ["low"]}]}]}
        """)
        for vocabulary in [FactVocabulary(template: .hvacR, vault: words), FactVocabulary(template: .hvacR, company: words)] {
            XCTAssertNil(meaning("low", in: vocabulary))
            XCTAssertEqual(vocabulary.issues.count, 1)
        }
    }

    /// A company may not say what a base quantity is printed in, even when the vault doesn't.
    func testACompanyCannotSetABaseQuantitysUnit() throws {
        let company = try ManualFactSupport.words("""
        {"schema_version": "1.0", "quantities": [{"name": "manifold pressure", "unit": "psi"}]}
        """)
        let vocabulary = FactVocabulary(template: .hvacR, company: company)
        XCTAssertEqual(vocabulary.quantityUnits, [:])
        XCTAssertEqual(vocabulary.issues, [.unitNotAdded(.company, quantity: "manifold pressure")])
    }

    func testAVaultMayNameAMoreExactQuantityButNotSwallowACondition() throws {
        let words = try ManualFactSupport.words("""
        {"schema_version": "1.0", "quantities": [
          {"name": "nameplate manifold pressure"}, {"name": "low fire signal"}, {"name": "all models pressure"}]}
        """)
        let vocabulary = FactVocabulary(template: .hvacR, vault: words)
        XCTAssertEqual(meaning("nameplate manifold pressure", in: vocabulary), .quantity("nameplate manifold pressure"))
        XCTAssertNil(meaning("low fire signal", in: vocabulary))
        XCTAssertNil(meaning("all models pressure", in: vocabulary))
        XCTAssertEqual(vocabulary.issues, [.containsAnotherMeaning(.vault, phrase: "low fire signal"),
                                           .unusable(.vault, phrase: "all models pressure")])
    }

    func testAnAbbreviationTheTextGivesTwoMeaningsIsLearntFromNeither() {
        var vocabulary = FactVocabulary(template: .hvacR)
        vocabulary.learnAbbreviations(from: ["See the Service Manual (SM).", "The Sales Memo (SM), the fan (ON)."])
        XCTAssertNil(vocabulary.abbreviations["SM"])
        XCTAssertNil(vocabulary.abbreviations["ON"])
    }

    // MARK: - Units

    func testUnitsInAHeading() {
        let vocabulary = FactVocabulary(template: .hvacR)
        let expected: [(String, [String])] = [
            ("Line pressure, in. w.c.", ["in. w.c."]),
            ("High fire CO2 % natural", ["%"]),
            ("Expected VAC", ["VAC"]),
            ("Manifold (psig)", ["psig"]),
            ("Rating (A)", ["A"]),
            // The number a unit follows is part of what the heading says.
            ("Low heat (35%)", []),
            ("Manifold at 35 %", []),
            ("HVAC system", []),
            ("Signal (Delta P)", []),
        ]
        for (heading, units) in expected { XCTAssertEqual(vocabulary.takingUnits(from: heading).units, units, heading) }
        XCTAssertEqual(Set(vocabulary.takingUnits(from: "Pressure, psi (kPa)").units), ["psi", "kPa"])
    }

    func testUnitsAreTheSameOnlyWhenTheyMeasureTheSame() {
        let vocabulary = FactVocabulary(template: .hvacR)
        XCTAssertTrue(vocabulary.isSameUnit("in. w.c.", "inWC"))
        XCTAssertTrue(vocabulary.isSameUnit("in. w.c.", "in. w.g."))
        XCTAssertFalse(vocabulary.isSameUnit("in. w.c.", "psi"))
        XCTAssertFalse(vocabulary.isSameUnit("in. w.c.", "mbar"))
        XCTAssertFalse(vocabulary.isSameUnit("\u{00B0}F", "\u{00B0}C"))
    }

    func testWritingOutChangesNoNumber() throws {
        let vocabulary = try ManualFactSupport.lennox().vocabulary
        let expected: [(String, String)] = [
            ("3.5 in. w.g. natural / 10.0 LP (SM p.2).",
             "3.5 inches of water gauge natural / 10.0 LP (Service Manual page 2)."),
            ("Valid 0\u{2013}7,500 ft.", "Valid 0\u{2013}7,500 feet."),
            ("Within 150 s (II p.65\u{2013}66).", "Within 150 seconds (Installation Instructions pages 65\u{2013}66)."),
            ("Service Manual (SM) and Stage II", "Service Manual (SM) and Stage II"),
            ("Measure in. w.c. across it", "Measure inches of water column across it"),
            ("10 x 9 in. wheel, 1 hp, 15 A", "10 x 9 inches wheel, 1 hp, 15 A"),
            ("1000 Btu/cu ft", "1000 Btu/cu ft"),
        ]
        for (text, written) in expected { XCTAssertEqual(vocabulary.spelledOut(text), written) }
    }
}
