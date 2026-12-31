import XCTest
@testable import OpenGlasses

/// The one thing Automation & Agents suggests next (Plan PL).
final class AutomationGuideTests: XCTestCase {

    private func guide(passed: Int = 0, on: Bool = false, shown: Bool = true, locked: Bool = false,
                       paired: Bool = false, permitted: Bool = true) -> AutomationGuide {
        AutomationGuide(passed: passed, switchOn: on, switchShown: shown, switchLocked: locked,
                        computerPaired: paired, computersPermitted: permitted)
    }

    func testANewWearerIsWalkedUpOneThingAtATime() {
        var passed = 0
        XCTAssertEqual(guide(passed: passed).next, .hearWhatNeedsYou)
        passed = guide(passed: passed).passing(.hearWhatNeedsYou)
        XCTAssertEqual(guide(passed: passed).next, .workOnItsOwn)
        XCTAssertEqual(guide(passed: passed, on: true).next, .yourComputer, "turning it on moves the guide on")
        XCTAssertNil(guide(passed: passed, on: true, paired: true).next, "nothing left")
    }

    func testAWearerWithTheSwitchOnIsNotSentBackToTheStart() {
        XCTAssertEqual(guide(on: true).next, .yourComputer)
        XCTAssertNil(guide(on: true, paired: true).next)
    }

    func testNotNowIsRemembered() {
        let first = guide()
        let afterFirst = first.passing(.hearWhatNeedsYou)
        XCTAssertEqual(afterFirst, 1)
        let afterSwitch = guide(passed: afterFirst).passing(.workOnItsOwn)
        XCTAssertEqual(afterSwitch, 2)
        XCTAssertNil(guide(passed: afterSwitch).next, "the computer needs the switch, so it is not suggested with it off")
        XCTAssertEqual(guide(passed: afterSwitch, on: true).next, .yourComputer, "and is once the switch is on")
        let afterComputer = guide(passed: afterSwitch, on: true).passing(.yourComputer)
        XCTAssertNil(guide(passed: afterComputer, on: true).next)
        XCTAssertEqual(guide(passed: afterComputer).passing(.hearWhatNeedsYou), afterComputer, "it never goes down")
    }

    func testNothingThatNeedsTheSwitchIsSuggestedWhereItCannotBeUsed() {
        // Pinned off by an organisation: there is nothing to turn on.
        XCTAssertEqual(guide(locked: true).next, .hearWhatNeedsYou)
        XCTAssertNil(guide(passed: 1, locked: true).next)
        // Hidden by an organisation: the rows that need it are not drawn, on or off.
        for on in [false, true] {
            XCTAssertEqual(guide(on: on, shown: false).next, .hearWhatNeedsYou, "on \(on)")
            XCTAssertNil(guide(passed: 1, on: on, shown: false).next, "on \(on)")
        }
    }

    func testAComputerIsNotSuggestedInMedicalCompliance() {
        XCTAssertNil(guide(on: true, permitted: false).next)
    }

    func testTheStagesAreInTheOrderAWearerWalksUp() {
        XCTAssertEqual(AutomationGuide.Stage.allCases, [.hearWhatNeedsYou, .workOnItsOwn, .yourComputer])
        XCTAssertEqual(AutomationGuide.Stage.allCases.map(\.rawValue), [0, 1, 2], "the saved count depends on these")
    }
}
