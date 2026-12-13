import XCTest
@testable import OpenGlasses

/// Plan IH P0 — what was said finds one line, several, or none; it never picks.
final class VanStockMatcherTests: XCTestCase {

    private func item(_ id: String, number: String? = nil, _ description: String,
                      codes: [String] = [], bin: String? = nil) -> VanStockItem {
        VanStockItem(id: id, number: number, description: description, bin: bin, codes: codes,
                     createdBatch: "b0")
    }

    private lazy var sensor = item("sensor", number: "62-23543-01", "Flame sensor", codes: ["0123456789012"])
    private lazy var dualRun = item("dual", "Capacitor, dual run, 45/5 µF 440 V")
    private lazy var singleRun = item("single", "Capacitor, run, 5 µF 440 V")
    private lazy var igniter = item("igniter", number: "22B22", "Igniter")
    private lazy var oldIgniter = item("old-igniter", number: "21B21", "Igniter, old pattern")

    private var index: VaultPartsIndex {
        VaultPartsIndex(files: [("parts.md", """
        | Part | Description | Fits | Supersedes |
        |---|---|---|---|
        | 22B22 | Igniter | RTU-500 | 21B21 |
        """)])
    }

    func testAScannedCodeAlreadyOnALineWins() {
        let matcher = VanStockMatcher(items: [dualRun, sensor])
        XCTAssertEqual(matcher.match(code: "0123456789012"), .one(sensor))
        XCTAssertEqual(matcher.match(code: "9999999999999"), .none)
    }

    func testTheNumberMatchesExactlyHoweverItWasSaid() {
        let matcher = VanStockMatcher(items: [dualRun, sensor])
        XCTAssertEqual(matcher.match(number: "62-23543-01"), .one(sensor))
        XCTAssertEqual(matcher.match(number: " #62-23543-01. "), .one(sensor))
        XCTAssertEqual(matcher.match(number: "62-23543-02"), .none)
    }

    func testASupersededNumberFindsTheStockOfItsReplacement() {
        let matcher = VanStockMatcher(items: [sensor, igniter], partsIndex: index)
        XCTAssertEqual(matcher.match(number: "21B21"), .one(igniter))
    }

    func testTheNewNumberFindsOldStock() {
        let matcher = VanStockMatcher(items: [sensor, oldIgniter], partsIndex: index)
        XCTAssertEqual(matcher.match(number: "22B22"), .one(oldIgniter))
    }

    func testWithoutAVaultASupersededNumberMatchesNothing() {
        XCTAssertEqual(VanStockMatcher(items: [igniter]).match(number: "21B21"), .none)
    }

    func testDescriptionWordsFindALine() {
        let matcher = VanStockMatcher(items: [sensor, dualRun, singleRun])
        XCTAssertEqual(matcher.match(description: "45/5 capacitors"), .one(dualRun))
        XCTAssertEqual(matcher.match(description: "a flame sensor"), .one(sensor))
        XCTAssertEqual(matcher.match(description: "thermostat"), .none)
    }

    func testWordsGivenAsANumberAreStillWords() {
        let matcher = VanStockMatcher(items: [sensor, dualRun, singleRun])
        XCTAssertEqual(matcher.match(number: "45/5 capacitor"), .one(dualRun))
        XCTAssertEqual(matcher.match(number: "flame sensor"), .one(sensor))
    }

    func testSeveralCandidatesAreReturnedNeverChosen() {
        let matcher = VanStockMatcher(items: [sensor, dualRun, singleRun])
        XCTAssertEqual(matcher.match(description: "capacitor"), .several([dualRun, singleRun]))
        XCTAssertEqual(VanStockMatcher(items: [igniter, oldIgniter]).match(description: "igniter"),
                       .several([igniter, oldIgniter]))
    }

    func testADifferentNumberIsADifferentPartHoweverAlikeTheWords() {
        let matcher = VanStockMatcher(items: [sensor])
        XCTAssertEqual(matcher.match(number: "62-99999-01", description: "flame sensor"), .none)
    }

    func testANumberCanJoinALineThatHasNone() {
        let unnumbered = item("plain", "Flame sensor")
        XCTAssertEqual(VanStockMatcher(items: [unnumbered]).match(number: "62-23543-01", description: "flame sensor"),
                       .one(unnumbered))
    }

    func testNothingSaidMatchesNothing() {
        let matcher = VanStockMatcher(items: [sensor])
        XCTAssertEqual(matcher.match(), .none)
        XCTAssertEqual(matcher.match(number: " ", description: "the", code: ""), .none)
    }

    func testTokensDropPluralsAndFiller() {
        XCTAssertEqual(VanStockMatcher.tokens("some 45/5 Capacitors for the glass"), ["45", "5", "capacitor", "glass"])
    }

    // MARK: A tester's build-728 report — a brand heard as a common word, a number heard in pieces

    // Invented names and numbers throughout.
    private lazy var couplings = item("couplings", number: "71234", "Kwartz Coupling 6 x 250 mm")
    private lazy var lookalike = item("lookalike", "Kwarts Coupling 6 x 250 mm")
    private lazy var bracket = item("bracket", "Bracket 6250")
    private lazy var stud = item("stud", "Stud 2 x 4")
    private lazy var transformer = item("transformer", "Transformer 24 V")

    func testANumberHeardInPiecesIsAnExactMatch() {
        let matcher = VanStockMatcher(items: [sensor, couplings])
        XCTAssertEqual(matcher.match(description: "kwartz coupling 6 x 2 50"), .one(couplings))
        XCTAssertEqual(VanStockMatcher(items: [transformer]).match(description: "transformer 2 4 v"), .one(transformer))
    }

    func testAnXKeepsTheNumbersEitherSideApart() {
        XCTAssertEqual(VanStockMatcher(items: [bracket]).match(description: "bracket 6 x 2 50"), .none,
                       "6 is never joined to 250 across the x")
    }

    func testTheNumbersAsHeardAreAlwaysTriedToo() {
        XCTAssertEqual(VanStockMatcher(items: [stud]).match(description: "stud 2 4"), .one(stud))
        XCTAssertEqual(VanStockMatcher.saidTokens("6 x 2 50"), [["6", "x", "2", "50"], ["6", "x", "250"]])
    }

    func testABrandHeardAsTheWordItSoundsLikeIsANearMissNotAMatch() {
        let matcher = VanStockMatcher(items: [sensor, couplings, dualRun])
        XCTAssertEqual(matcher.match(description: "quartz coupling 6 x 2 50"), .near([couplings]))
        XCTAssertEqual(matcher.match(number: "quartz coupling 6 x 250"), .near([couplings]),
                       "words given where a number goes are near-matched the same way")
    }

    func testTwoLinesThatBothSoundLikeItAreBothGiven() {
        let matcher = VanStockMatcher(items: [couplings, sensor, lookalike])
        XCTAssertEqual(matcher.match(description: "quartz coupling 6 x 250"), .near([couplings, lookalike]))
    }

    func testANearMissIsNeverOnANumber() {
        let matcher = VanStockMatcher(items: [couplings])
        XCTAssertEqual(matcher.match(description: "kwartz coupling 6 x 251"), .none)
        XCTAssertEqual(matcher.match(description: "kwartz coupling 8 x 250"), .none)
    }

    func testAOneWordQueryNeverNearMisses() {
        let matcher = VanStockMatcher(items: [couplings, sensor])
        XCTAssertEqual(matcher.match(description: "quartz"), .none)
        XCTAssertEqual(matcher.match(description: "flame senser"), .none, "one word matched is not enough")
    }

    func testTwoWordsMisheardIsNotANearMiss() {
        XCTAssertEqual(VanStockMatcher(items: [couplings]).match(description: "quartz bracket 6 x 250"), .none)
    }

    func testAWordForWordMatchWinsOverANearOne() {
        let matcher = VanStockMatcher(items: [couplings, lookalike])
        XCTAssertEqual(matcher.match(description: "kwarts coupling 6 x 250"), .one(lookalike))
    }

    // MARK: A tester's report of 2026-11-28 — cable under its supplier's description, answered "none"

    private func cable(_ id: String, number: String?, _ description: String, bin: String? = nil) -> VanStockItem {
        VanStockItem(id: id, number: number, description: description, unit: .m, bin: bin, createdBatch: "b0")
    }

    private lazy var twoCore = cable("14-2", number: "NMD90-14-2", "NMD90 14/2C", bin: "Stand 2")
    private lazy var threeCore = cable("14-3", number: "NMD90-14-3", "NMD90 14/3C", bin: "Stand 3")
    private lazy var cables = VanStockMatcher(items: [twoCore, threeCore, igniter])

    func testACableIsFoundByItsSupplierDescriptionHoweverItIsSaid() {
        for said in ["NMD90 14/2", "Nmd90 14/2C", "NMD 90 14/2", "NMD 90 14/2 wire", "NMD90-14-2 cable",
                     "metres of NMD90 14/2", "NMD 90 14 2", "NMD90 14/2 wire stock"] {
            XCTAssertEqual(cables.match(description: said), .one(twoCore), said)
        }
        XCTAssertEqual(cables.match(description: "NMD 90 14/3 wire"), .one(threeCore))
    }

    func testASpokenCableSizeFindsTheRightNumberOfConductors() {
        for said in ["NMD 90 14 x 2", "NMD-90 14 × 2 wire", "NMD90 14x2C"] {
            XCTAssertEqual(cables.match(description: said), .one(twoCore), said)
            XCTAssertEqual(cables.match(number: said), .one(twoCore), said)
        }
        XCTAssertEqual(cables.match(number: "NMD90", description: "14 x 2"), .one(twoCore))
        XCTAssertEqual(cables.match(description: "NMD 90 14 x 3"), .one(threeCore))
        XCTAssertEqual(cables.match(description: "NMD 90 14 x 4"), .none)
        XCTAssertEqual(cables.match(description: "NMD 90 4"), .none)

        let plain = cable("plain", number: nil, "NMD90 14/2C")
        XCTAssertEqual(VanStockMatcher(items: [plain, threeCore])
            .match(number: "NMD 90 14 x 2", description: "wire"), .one(plain))
    }

    func testANameSplitOverBothFieldsIsOneName() {
        for (number, description) in [("NMD90", "14/2"), ("NMD90", "14/2 wire"), ("NMD90 14/2", "wire"),
                                      ("NMD90-14/2", "NMD90 14/2 wire"), ("14/2", "NMD90"),
                                      ("NMD90-14/2C", "cable")] {
            XCTAssertEqual(cables.match(number: number, description: description), .one(twoCore),
                           "\(number) + \(description)")
        }
    }

    func testACableWithNoPartNumberIsFoundTheSameWay() {
        let plain = cable("plain", number: nil, "NMD90 14/2C")
        let matcher = VanStockMatcher(items: [plain, cable("plain-3", number: nil, "NMD90 14/3C")])
        XCTAssertEqual(matcher.match(description: "NMD 90 14/2 wire"), .one(plain))
        XCTAssertEqual(matcher.match(number: "NMD90-14-2"), .one(plain))
    }

    func testSeveralVariantsAreAllHandedBack() {
        XCTAssertEqual(cables.match(description: "NMD 90"), .several([twoCore, threeCore]))
        XCTAssertEqual(cables.match(description: "NMD 90 14"), .several([twoCore, threeCore]))
        XCTAssertEqual(cables.match(description: "NMD90 wire"), .none)
        XCTAssertEqual(cables.suggestions(description: "NMD90 wire"), [twoCore, threeCore])
    }

    func testAnotherSizeIsNeverMatchedOrSuggested() {
        for said in ["NMD90 12/2", "NMD 90 14/4 wire", "NMD90 12 wire"] {
            XCTAssertEqual(cables.match(description: said), .none, said)
            XCTAssertEqual(cables.suggestions(description: said), [], said)
        }
        XCTAssertEqual(cables.match(number: "NMD90-12-2", description: "NMD90 wire"), .none)
        XCTAssertEqual(cables.suggestions(number: "NMD90-12-2", description: "NMD90 wire"), [])
    }

    func testTheBinsNumberIsNotTheSize() {
        let moved = cable("14-3", number: "NMD90-14-3", "NMD90 14/3C", bin: "Stand 2")
        let matcher = VanStockMatcher(items: [moved])
        XCTAssertEqual(matcher.match(description: "NMD90 14/2"), .none, "the 2 of the stand is not the 2 of 14/2")
        XCTAssertEqual(matcher.suggestions(description: "NMD90 14/2"), [])
        XCTAssertEqual(matcher.match(description: "the NMD90 stand"), .one(moved))
    }

    func testAGapHeardInTheWrongPlaceIsSuggestedNeverMatched() {
        XCTAssertEqual(cables.match(description: "NMD 9014 2"), .none)
        XCTAssertEqual(cables.suggestions(description: "NMD 9014 2"), [twoCore])
        XCTAssertEqual(cables.suggestions(description: "NMD 9014"), [twoCore, threeCore])
    }

    func testAnUnrelatedNumberInTheDescriptionIsOnlySuggested() {
        let supplied = cable("supplied", number: "55012342", "NMD90 14/2C")
        let matcher = VanStockMatcher(items: [supplied])
        XCTAssertEqual(matcher.match(number: "NMD90-14-2", description: "NMD90 14/2 wire"), .none)
        XCTAssertEqual(matcher.suggestions(number: "NMD90-14-2", description: "NMD90 14/2 wire"), [supplied])
        let bracket = item("bracket", number: "77X10", "Bracket for 22B22 igniter")
        XCTAssertEqual(VanStockMatcher(items: [bracket]).match(number: "22B22", description: "igniter"), .none)
    }

    func testAWordForCableOnlyGoesSpareOnALineCountedByLength() {
        XCTAssertEqual(cables.match(description: "22B22 wire"), .none, "a wire for the igniter is not the igniter")
        XCTAssertEqual(cables.match(description: "NMD90 14/2 connector"), .none)
        XCTAssertEqual(VanStockMatcher(items: [cable("pipe", number: nil, "Copper pipe 15 mm")])
            .match(description: "copper 15 wire"), .none)
    }

    func testANumberSpacedOrPunctuatedAnotherWayIsTheSameNumber() {
        let valve = item("valve", number: "72W34", "Gas valve")
        let matcher = VanStockMatcher(items: [valve, sensor])
        XCTAssertEqual(matcher.match(number: "72 W 34"), .one(valve))
        XCTAssertEqual(matcher.match(number: "72-W-34", description: "valve"), .one(valve))
        XCTAssertEqual(matcher.match(number: "62 23543 01", description: "sensor"), .one(sensor))
        XCTAssertEqual(matcher.match(number: "7-2W34"), .none, "the groups of digits must be the same")
        XCTAssertEqual(VanStockMatcher(items: [item("c", number: "62-2C", "Clip")]).match(number: "62-2"), .none,
                       "the C goes unsaid only in a size like 14/2C")
    }

    func testSoundsAlike() {
        XCTAssertEqual(VanStockMatcher.soundKey("quartz"), VanStockMatcher.soundKey("kwartz"))
        XCTAssertEqual(VanStockMatcher.soundKey("phlint"), VanStockMatcher.soundKey("flint"))
        XCTAssertTrue(VanStockMatcher.soundsAlike("senser", "sensor"))
        XCTAssertTrue(VanStockMatcher.soundsAlike("thermistor", "thermostor"))
        XCTAssertFalse(VanStockMatcher.soundsAlike("cap", "cat"), "under four letters it must sound the same")
        XCTAssertFalse(VanStockMatcher.soundsAlike("valve", "motor"))
        XCTAssertEqual(VanStockMatcher.distance("kitten", "sitting"), 3)
    }

    // MARK: A size in inches, said or heard another way

    // Invented numbers throughout.
    private lazy var box = item("box", number: "QX-5510", "Handy junction box 1-7/8 in")
    private lazy var deepBox = item("deep", number: "QX-5520", "Handy junction box 2-1/8 in")
    private lazy var squareBox = item("square", number: "QX-5530", "Square junction box 4 in")
    private lazy var plainBox = item("plain", "Junction box")
    private lazy var strap = item("strap", number: "QX-5540", "Conduit strap 178")
    private lazy var lamp = item("lamp", number: "LM-178", "Panel lamp")
    private lazy var boxes = VanStockMatcher(items: [deepBox, plainBox, squareBox, strap, lamp, box])

    /// What a check or a write is asked about: near lines, or failing a match, the suggestions.
    private func asked(_ matcher: VanStockMatcher, number: String? = nil, description: String? = nil) -> [VanStockItem]? {
        switch matcher.match(number: number, description: description) {
        case .near(let items): return items
        case .none: return matcher.suggestions(number: number, description: description)
        case .one, .several: return nil
        }
    }

    func testASizeIsTheSameHoweverItsFractionIsWritten() {
        for size in ["1-7/8", "1 7/8", "1 and 7/8", "1⅞", "1 ⅞", "1-7⁄8", "1-7/8 in", "1⅞ in"] {
            for (number, description) in [(nil, "\(size) junction box"), (nil, "junction box \(size)"),
                                          (size, "junction box"), ("junction box", size),
                                          ("\(size) junction box", nil)] as [(String?, String?)] {
                XCTAssertEqual(boxes.match(number: number, description: description), .one(box),
                               "\(number ?? "-") + \(description ?? "-")")
            }
            XCTAssertEqual(asked(boxes, description: "\(size) junction boxes"), [box], "a plural is asked about: \(size)")
            XCTAssertEqual(asked(boxes, number: size, description: "junction boxes"), [box], size)
        }
        for size in ["1-7/8 inch", "1 7/8 inch", "1⅞ inch"] {
            XCTAssertEqual(boxes.match(number: size, description: "junction box"), .one(box), size)
            XCTAssertEqual(asked(boxes, number: size, description: "junction boxes"), [box], size)
            for noun in ["junction box", "junction boxes"] {
                for (number, description) in [(nil, "\(size) \(noun)"), (noun, size)] as [(String?, String?)] {
                    XCTAssertEqual(asked(boxes, number: number, description: description), [box],
                                   "\(number ?? "-") + \(description ?? "-")")
                }
            }
        }
        let written = item("written", "Handy junction box 1⅞ in")
        XCTAssertEqual(VanStockMatcher(items: [plainBox, written]).match(description: "junction box 1-7/8"), .one(written))
    }

    func testASizeHeardAsOneNumberIsAskedAboutNeverMatched() {
        for noun in ["junction box", "junction boxes", "handy junction boxes"] {
            for said in ["178 \(noun)", "\(noun) 178", "178 in \(noun)", "\(noun) 178 inch"] {
                XCTAssertEqual(boxes.match(description: said), .near([box]), said)
                XCTAssertEqual(boxes.match(number: said), .near([box]), said)
            }
            XCTAssertEqual(boxes.match(number: "178 inch", description: noun),
                           .near(noun == "junction box" ? [plainBox, box] : [box]), noun)
        }
        XCTAssertEqual(boxes.match(number: "178", description: "junction box"), .near([plainBox, box]),
                       "178 could be the plain box's number, so it is not given to it without asking")
        XCTAssertEqual(boxes.match(number: "junction box", description: "178"), .near([strap, lamp, box]),
                       "nor is what holds 178 but is no junction box taken for it")
        XCTAssertEqual(boxes.match(description: "218 junction box"), .near([deepBox]))
        XCTAssertEqual(boxes.suggestions(number: "178", description: "junction boxes"), [box],
                       "a list that answers by number first is asked about the same line")
    }

    func testANumberThatFitsAsItIsIsNeverReadAsASize() {
        let relay = item("relay", number: "178", "Relay")
        let withRelay = VanStockMatcher(items: [relay, box, strap])
        XCTAssertEqual(withRelay.match(number: "178"), .one(relay))
        XCTAssertEqual(withRelay.match(number: "178", description: "junction box"), .one(relay))
        XCTAssertEqual(asked(withRelay, description: "178 junction box"), [], "178 is a part number on the list")
        XCTAssertEqual(boxes.match(number: "LM-178"), .one(lamp))
        XCTAssertEqual(boxes.match(description: "strap 178"), .one(strap))
        XCTAssertEqual(boxes.match(description: "178"), .several([strap, lamp]), "a number alone names no box")

        let lid = item("lid", number: "QX-5550", "Junction box lid 178")
        let withLid = VanStockMatcher(items: [box, lid])
        XCTAssertEqual(withLid.match(description: "178 junction box"), .one(lid))
        XCTAssertEqual(asked(withLid, description: "178 junction boxes"), [lid])
        XCTAssertEqual(asked(withLid, description: "178 inch junction box"), [lid])

        let book = VaultPartsIndex(files: [("parts.md", """
        | Part | Description | Fits | Supersedes |
        |---|---|---|---|
        | 178 | Relay | RTU-500 | |
        """)])
        XCTAssertEqual(asked(VanStockMatcher(items: [box], partsIndex: book), description: "178 junction box"), [],
                       "178 is a part number in the book")
    }

    func testASizeHeardAsOneNumberNeedsTheSizeAndEveryOtherWord() {
        for said in ["178 junction box cover", "178 valve", "118 junction box", "1178 junction box", "78 junction box",
                     "17 8 junction box", "178 square box"] {
            XCTAssertEqual(asked(VanStockMatcher(items: [deepBox, squareBox, box]), description: said), [], said)
        }
        XCTAssertEqual(asked(VanStockMatcher(items: [deepBox, squareBox, plainBox]), description: "178 junction box"), [],
                       "no line says 1-7/8")
        let cable = cable("cable", number: nil, "Control cable 1 14/2")
        XCTAssertEqual(asked(VanStockMatcher(items: [cable]), description: "1142 control cable"), [],
                       "a cable's 14/2 is not a fraction of an inch")
    }

    func testADifferentSizeIsNeverMatched() {
        let matcher = VanStockMatcher(items: [item("numbered", number: "QX-5500", "Junction box"), squareBox, box])
        for size in ["2-1/8", "1-1/8", "1-7/16", "8-7/8", "7-1/8", "1⅛", "2 1/8", "1/8", "17/8"] {
            for (number, description) in [(nil, "\(size) junction box"), (nil, "junction boxes \(size) inch"),
                                          (size, "junction box"), ("\(size) in", "junction boxes"),
                                          ("junction box", size)] as [(String?, String?)] {
                let match = matcher.match(number: number, description: description)
                XCTAssertNotEqual(match, .one(box), "\(number ?? "-") + \(description ?? "-")")
                XCTAssertFalse((asked(matcher, number: number, description: description) ?? []).contains(box),
                               "\(number ?? "-") + \(description ?? "-")")
            }
        }
        XCTAssertEqual(matcher.match(description: "7/8 junction box"), .near([box]), "the whole number may have been lost")
        XCTAssertEqual(matcher.match(number: "7/8", description: "junction box"), .near([box]))
        XCTAssertEqual(VanStockMatcher(items: [box, deepBox]).match(description: "2-1/8 junction box"), .one(deepBox))
    }

    func testASizeThatIsNotAFractionIsFoundAsBefore() {
        let reducer = item("reducer", "Reducer 1 x 3/4")
        let elbow = item("elbow", "Elbow 3/4 in")
        let matcher = VanStockMatcher(items: [reducer, elbow, dualRun])
        XCTAssertEqual(matcher.match(description: "reducer 1 3/4"), .one(reducer), "the x between two sizes goes unsaid")
        XCTAssertEqual(matcher.match(description: "3/4 elbow"), .one(elbow))
        XCTAssertEqual(matcher.match(description: "elbow"), .one(elbow))
        XCTAssertEqual(matcher.match(number: "45/5", description: "capacitor"), .one(dualRun))
        XCTAssertEqual(VanStockMatcher(items: [plainBox]).match(description: "junction box"), .one(plainBox))
    }
}
