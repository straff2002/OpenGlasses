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
