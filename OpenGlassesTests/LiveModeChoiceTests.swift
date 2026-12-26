import XCTest
@testable import OpenGlasses

/// The Live Mode picker: which live modes it lists, and what choosing one asks for.
final class LiveModeChoiceTests: XCTestCase {

    private let blind = BlindAssistanceContract.presetID

    func testEveryLiveModeButTheInterpreterIsListedInTheShippedOrder() {
        let listed = LiveModeChoice.listed(selectedID: "standard").map(\.id)
        XCTAssertEqual(listed, LiveAIMode.builtIn.map(\.id).filter { $0 != LiveAIMode.interpreterID })
        XCTAssertEqual(listed.first, "standard")
        XCTAssertTrue(listed.contains(blind))
    }

    /// A Shortcut can select the Interpreter, and a picker needs a row for its selection.
    func testTheInterpreterIsListedOnlyWhileItIsSelected() {
        XCTAssertEqual(LiveModeChoice.listed(selectedID: LiveAIMode.interpreterID), LiveAIMode.builtIn)
        XCTAssertFalse(LiveModeChoice.listed(selectedID: blind).contains { $0.id == LiveAIMode.interpreterID })
    }

    func testTheSelectedOneIsTheStoredOneElseStandard() {
        XCTAssertEqual(LiveModeChoice.selected(storedID: blind).id, blind)
        XCTAssertEqual(LiveModeChoice.selected(storedID: "gone").id, "standard")
    }

    // MARK: - The watch modes

    private let speaks = LiveModeOffer.Engine(sees: true, drive: .engine)
    private let seesOnly = LiveModeOffer.Engine(sees: true, drive: .none)

    func testAWatchModeIsListedOnlyWhereTheLiveModelIsOfferedIt() {
        func listed(_ engine: LiveModeOffer.Engine) -> [String] {
            LiveModeChoice.listed(selectedID: "standard", from: LiveModeOffer.modes(engine: engine)).map(\.id)
        }
        let shipped = LiveAIMode.builtIn.map(\.id).filter { $0 != LiveAIMode.interpreterID }
        XCTAssertEqual(listed(.none), shipped)
        XCTAssertEqual(listed(seesOnly), shipped + ["silent"])
        XCTAssertEqual(listed(speaks), shipped + WatchMode.allCases.map(\.id))
    }

    func testAStoredWatchModeIsTheSelectedOneOnlyWhereItIsOffered() {
        XCTAssertEqual(LiveModeChoice.selected(storedID: "observation", engine: speaks).id, "observation")
        XCTAssertEqual(LiveModeChoice.selected(storedID: "observation", engine: seesOnly).id, "standard")
        XCTAssertEqual(LiveModeChoice.selected(storedID: "silent", engine: seesOnly).id, "silent")
    }

    /// Finding the live model reads the Keychain, and no shipped mode depends on it.
    func testTheLiveModelIsReadOnlyForAWatchMode() {
        var reads = 0
        func engine() -> LiveModeOffer.Engine {
            reads += 1
            return speaks
        }
        _ = LiveModeChoice.selected(storedID: blind, engine: engine())
        _ = LiveModeChoice.statusName(storedID: "gone", engine: engine())
        XCTAssertEqual(reads, 0)
        _ = LiveModeChoice.statusName(storedID: "silent", engine: engine())
        XCTAssertEqual(reads, 1)
    }

    func testTheStatusLineNamesAWatchModeWhereItIsOffered() {
        XCTAssertEqual(LiveModeChoice.statusName(storedID: "findSomething", engine: speaks),
                       LiveAIMode.watchModes.first { $0.id == "findSomething" }?.displayName)
        XCTAssertNil(LiveModeChoice.statusName(storedID: "findSomething", engine: seesOnly))
    }

    func testChoosingWithNothingRunningOnlySelects() {
        XCTAssertEqual(LiveModeChoice.step(choosing: blind, selectedID: "standard", runningEngine: nil), .select)
    }

    func testChoosingWhileASessionRunsRestartsTheEngineThatIsRunning() {
        for engine in AppMode.allCases where engine.isRealtime {
            XCTAssertEqual(LiveModeChoice.step(choosing: blind, selectedID: "standard", runningEngine: engine),
                           .selectAndRestart(engine))
        }
    }

    func testChoosingTheSelectedOneDoesNothing() {
        XCTAssertEqual(LiveModeChoice.step(choosing: blind, selectedID: blind, runningEngine: nil), .nothing)
        XCTAssertEqual(LiveModeChoice.step(choosing: blind, selectedID: blind, runningEngine: .geminiLive), .nothing)
    }

    func testTheStatusLineNamesEveryLiveModeButStandard() {
        XCTAssertNil(LiveModeChoice.statusName(storedID: "standard"))
        XCTAssertNil(LiveModeChoice.statusName(storedID: "gone"))
        XCTAssertEqual(LiveModeChoice.statusName(storedID: blind),
                       LiveModeChoice.selected(storedID: blind).displayName)
    }
}
