import XCTest
@testable import OpenGlasses

/// Plan MV P1: a reading against the one range printed for it, or nothing.
final class ReadingComparisonTests: XCTestCase {

    private func compare(_ said: String, quantity: String = "manifold pressure", value: String = "0.6",
                         unit: String? = "in. w.c.", on model: String = "090XV60C") throws -> String? {
        ReadingComparison.comparison(said: said, quantity: quantity, value: value, unit: unit,
                                     equipment: try ManualFactSupport.lennoxUnit(model),
                                     book: try ManualFactSupport.lennoxBook())?.text
    }

    private func turn(_ value: String) -> String {
        "log manifold pressure \(value) inches of water column on low fire, natural gas"
    }

    private func place(_ value: String, on model: String = "090XV60C") throws -> String? {
        try compare(turn(value), value: value, on: model).map { String($0.prefix { $0 != "." }) }
    }

    /// Both ends are in the range, and each unit has its own.
    func testInsideBelowAndAbove() throws {
        let inside = "That's inside the manual's printed range"
        let below = "That's below the manual's printed range"
        let above = "That's above the manual's printed range"
        for value in ["0.30", "0.3", ".3", "0.6", "0.85"] { XCTAssertEqual(try place(value), inside, value) }
        for value in ["0.29", "0", "0.299"] { XCTAssertEqual(try place(value), below, value) }
        for value in ["0.86", "3.5", "85"] { XCTAssertEqual(try place(value), above, value) }
        XCTAssertEqual(try place("0.35", on: "070XV36B"), below)
        XCTAssertEqual(try place("0.35", on: "090XV60C"), inside)
        XCTAssertEqual(try place("0.9", on: "070XV36B"), inside)
        XCTAssertEqual(try place("0.9", on: "090XV60C"), above)
    }

    /// It says which range and where, with its limits and safety notes, and nothing of its own.
    func testItSaysTheRangeAndNoOpinion() throws {
        let said = try XCTUnwrap(try compare(turn("0.2"), value: "0.2"))
        XCTAssertTrue(said.contains("0.30 to 0.85 inches of water column. Table 39"), said)
        XCTAssertTrue(said.contains("Valid 0\u{2013}7,500"), said)
        XCTAssertTrue(said.contains("Safety notes."), said)
        let own = try XCTUnwrap(said.components(separatedBy: "The manual also says:").first).lowercased()
        for word in ["ok", "good", "fine", "safe", "should", "adjust", "normal", "fault", "problem"] {
            XCTAssertFalse(own.split { !$0.isLetter }.map(String.init).contains(word), word)
        }
    }

    func testAnythingLessThanCertainGetsNothing() throws {
        let turns = [
            // A condition, the unit of measure or the quantity wasn't said.
            "log manifold pressure 0.6 inches of water column on low fire",
            "log manifold pressure 0.6 inches of water column on natural gas",
            "log manifold pressure 0.6 on low fire, natural gas",
            "log 0.6 inches of water column on low fire, natural gas", "log it",
            // Another unit, and nothing is converted.
            "log manifold pressure 0.6 psi on low fire, natural gas",
            // More than one number, or one that isn't exact.
            "log manifold pressure 0.6 to 0.7 inches of water column on low fire, natural gas",
            "log manifold pressure about 0.6 inches of water column on low fire, natural gas",
            "log manifold pressure nearly 0.6 inches of water column on low fire, natural gas",
            "log manifold pressure minus 0.6 inches of water column on low fire, natural gas",
            // Something more to it.
            "log manifold pressure 0.6 inches of water column on low fire, natural gas, after the new regulator",
            "log manifold pressure 0.6 inches of water column on the low side, natural gas",
            "log manifold pressure 0.6 inches of water column on low fire and high fire, natural gas",
            "don't log manifold pressure 0.6 inches of water column on low fire, natural gas",
            // Another model's.
            "log manifold pressure 0.6 inches of water column on low fire, natural gas on the 070XV36B",
            // Not a range.
            "log expected VAC 0.6 volts on power on, idle",
        ]
        for said in turns { XCTAssertNil(try compare(said), said) }
        XCTAssertNil(try compare(turn("0.6"), on: "SLP99UH090XV60DK"), "not certainly any listed model")
        XCTAssertNil(try compare(turn("0.6"), on: "58MVB080"), "nor one the vault covers")
    }

    /// The model's arguments have to be what was said.
    func testArgumentsThatDisagreeGetNothing() throws {
        XCTAssertNotNil(try compare(turn("0.6")))
        XCTAssertNotNil(try compare(turn("0.6"), value: "0.60"))
        XCTAssertNotNil(try compare(turn("0.6"), quantity: "manifold pressure, low fire"))
        XCTAssertNotNil(try compare(turn("0.6"), unit: nil))
        XCTAssertNil(try compare(turn("0.6"), value: "0.5"))
        XCTAssertNil(try compare(turn("0.6"), value: "six tenths"))
        XCTAssertNil(try compare(turn("0.6"), unit: "psi"))
        XCTAssertNil(try compare(turn("0.6"), quantity: "line pressure"))
        XCTAssertNil(try compare(turn("0.6"), quantity: "pressure"))
        XCTAssertNil(try compare(turn("0.6"), quantity: "manifold pressure, high fire"))
    }
}
