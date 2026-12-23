import XCTest
@testable import OpenGlasses

/// A turn's model is borrowed in memory and the wearer's choice is stored (`BorrowedModels`).
///
/// Turns used to write their model to the saved setting and write the old value back. Each test
/// here is a way that went wrong: the pairs nested, overlapped, were cut short, or met a pick.
final class BorrowedModelsTests: XCTestCase {

    private let chosen = "chatgpt"

    private func inUse(_ borrows: BorrowedModels) -> String {
        borrows.modelInUse(chosen: chosen)
    }

    func testWithNothingBorrowedTheChoiceIsInUse() {
        let borrows = BorrowedModels()
        XCTAssertNil(borrows.modelId)
        XCTAssertTrue(borrows.isEmpty)
        XCTAssertEqual(inUse(borrows), chosen)
    }

    func testABorrowIsInUseUntilItIsHandedBack() {
        var borrows = BorrowedModels()
        let token = borrows.borrow("apple-intelligence")
        XCTAssertEqual(inUse(borrows), "apple-intelligence")
        XCTAssertTrue(borrows.handBack(token))
        XCTAssertEqual(inUse(borrows), chosen)
    }

    // MARK: - Nesting

    /// A scheduled task on its own model, whose turn falls back to a second model, whose job turn
    /// is routed to a third. Each layer ends on the one outside it, and the last on the choice.
    func testSchedulerThenCascadeThenJobRouteUnwindToTheChoice() {
        var borrows = BorrowedModels()
        let scheduler = borrows.borrow("task-model")
        XCTAssertEqual(inUse(borrows), "task-model")
        let cascade = borrows.borrow("fallback")
        XCTAssertEqual(inUse(borrows), "fallback")
        let jobRoute = borrows.borrow("job-model")
        XCTAssertEqual(inUse(borrows), "job-model")

        borrows.handBack(jobRoute)
        XCTAssertEqual(inUse(borrows), "fallback")
        borrows.handBack(cascade)
        XCTAssertEqual(inUse(borrows), "task-model")
        borrows.handBack(scheduler)
        XCTAssertEqual(inUse(borrows), chosen)
        XCTAssertTrue(borrows.isEmpty)
    }

    /// A cascade borrows afresh for every candidate it tries.
    func testEachCascadeAttemptReplacesTheOneBefore() {
        var borrows = BorrowedModels()
        var attempt = borrows.borrow("lead")
        for candidate in ["second", "third"] {
            borrows.handBack(attempt)
            attempt = borrows.borrow(candidate)
            XCTAssertEqual(inUse(borrows), candidate)
        }
        borrows.handBack(attempt)
        XCTAssertEqual(inUse(borrows), chosen)
    }

    // MARK: - Overlapping

    /// A turn on the on-phone model is still running when a scheduled run starts and ends.
    /// Stored, the run's "model before" was the turn's borrowed one, and it was put back last.
    func testASecondBorrowerThatStartsAndEndsInsideTheFirstLeavesTheChoice() {
        var borrows = BorrowedModels()
        let turn = borrows.borrow("apple-intelligence")
        let run = borrows.borrow("task-model")
        XCTAssertEqual(inUse(borrows), "task-model")
        borrows.handBack(run)
        XCTAssertEqual(inUse(borrows), "apple-intelligence", "the turn still has its model")
        borrows.handBack(turn)
        XCTAssertEqual(inUse(borrows), chosen)
    }

    /// The same two, with the first to start the first to end.
    func testASecondBorrowerThatOutlastsTheFirstLeavesTheChoice() {
        var borrows = BorrowedModels()
        let turn = borrows.borrow("apple-intelligence")
        let run = borrows.borrow("task-model")
        borrows.handBack(turn)
        XCTAssertEqual(inUse(borrows), "task-model", "the run still has its model")
        borrows.handBack(run)
        XCTAssertEqual(inUse(borrows), chosen, "Apple Intelligence was put back here when it was stored")
        XCTAssertTrue(borrows.isEmpty)
    }

    /// Three borrowers, every order of ending: always the choice, and never a model whose borrower
    /// has already ended.
    func testEveryOrderOfEndingLeavesTheChoice() {
        let orders = [[0, 1, 2], [0, 2, 1], [1, 0, 2], [1, 2, 0], [2, 0, 1], [2, 1, 0]]
        let models = ["a", "b", "c"]
        for order in orders {
            var borrows = BorrowedModels()
            let tokens = models.map { borrows.borrow($0) }
            var live = Set(models)
            for index in order {
                borrows.handBack(tokens[index])
                live.remove(models[index])
                let now = inUse(borrows)
                XCTAssertTrue(live.contains(now) || (live.isEmpty && now == chosen),
                              "\(now) in use after ending \(order)")
            }
            XCTAssertEqual(inUse(borrows), chosen, "order \(order)")
        }
    }

    /// A job started by voice starts inside a turn, under that turn's fallback attempt. The vault's
    /// model outlasts the turn, and the choice is back when the job ends.
    func testAJobStartedMidTurnKeepsItsModelAfterTheTurn() {
        var borrows = BorrowedModels()
        let attempt = borrows.borrow(chosen)
        let job = borrows.borrow("vault-model")
        borrows.handBack(attempt)
        XCTAssertEqual(inUse(borrows), "vault-model")
        borrows.handBack(job)
        XCTAssertEqual(inUse(borrows), chosen)
    }

    // MARK: - A pick during a borrow

    /// The wearer picks a model while a turn is on a borrowed one. The pick is in use at once and
    /// the turn ending does not undo it.
    func testAPickDuringABorrowIsNotUndoneWhenTheTurnEnds() {
        var borrows = BorrowedModels()
        var stored = chosen
        let turn = borrows.borrow("apple-intelligence")

        stored = "claude"
        borrows.picked()
        XCTAssertEqual(borrows.modelInUse(chosen: stored), "claude")

        XCTAssertFalse(borrows.handBack(turn), "the pick ended the borrow")
        XCTAssertEqual(borrows.modelInUse(chosen: stored), "claude")
    }

    func testAPickEndsEveryBorrowAndLaterOnesStillWork() {
        var borrows = BorrowedModels()
        let outer = borrows.borrow("task-model")
        let inner = borrows.borrow("fallback")
        borrows.picked()
        XCTAssertTrue(borrows.isEmpty)

        let next = borrows.borrow("apple-intelligence")
        XCTAssertFalse(borrows.handBack(inner))
        XCTAssertFalse(borrows.handBack(outer))
        XCTAssertEqual(inUse(borrows), "apple-intelligence", "an ended token never ends a later borrow")
        borrows.handBack(next)
        XCTAssertEqual(inUse(borrows), chosen)
    }

    // MARK: - Cut short

    /// A turn that borrows and then leaves before it runs (routing passed to another turn) hands
    /// its token back on the way out.
    func testAnEarlyReturnHandsTheModelBack() {
        var borrows = BorrowedModels()

        func routeTurn(ownsRouting: Bool) -> Bool {
            let token = borrows.borrow("apple-intelligence")
            guard ownsRouting else {
                borrows.handBack(token)
                return false
            }
            borrows.handBack(token)   // the turn's `finish`
            return true
        }

        XCTAssertFalse(routeTurn(ownsRouting: false))
        XCTAssertEqual(inUse(borrows), chosen)
        XCTAssertTrue(borrows.isEmpty)
    }

    func testHandingBackTwiceDoesNothingTheSecondTime() {
        var borrows = BorrowedModels()
        let first = borrows.borrow("a")
        let second = borrows.borrow("b")
        XCTAssertTrue(borrows.handBack(first))
        XCTAssertFalse(borrows.handBack(first))
        XCTAssertEqual(inUse(borrows), "b")
        borrows.handBack(second)
        XCTAssertEqual(inUse(borrows), chosen)
    }

    /// Nothing borrowed is stored, so the app killed mid-turn starts on the choice.
    func testNothingBorrowedOutlivesTheValue() {
        var before = BorrowedModels()
        _ = before.borrow("apple-intelligence")
        let afterRelaunch = BorrowedModels()
        XCTAssertEqual(inUse(afterRelaunch), chosen)
    }

    // MARK: - A model that has gone

    func testABorrowedModelThatWasDeletedGivesWayToTheChoice() {
        var borrows = BorrowedModels()
        _ = borrows.borrow("deleted")
        XCTAssertEqual(borrows.modelInUse(chosen: chosen, isSaved: { $0 != "deleted" }), chosen)
        XCTAssertEqual(BorrowedModels.modelInUse(borrowed: nil, chosen: chosen, isSaved: { _ in false }), chosen)
    }

    // MARK: - The shared store

    func testTheStoreAnswersAsTheValueDoes() {
        let store = BorrowedModels.Store()
        XCTAssertNil(store.modelId)
        let outer = store.borrow("a")
        let inner = store.borrow("b")
        XCTAssertEqual(store.modelId, "b")
        XCTAssertTrue(store.handBack(outer))
        XCTAssertEqual(store.modelId, "b")
        store.picked()
        XCTAssertNil(store.modelId)
        XCTAssertFalse(store.handBack(inner))
    }

    func testTheStoreTakesBorrowsFromManyThreads() {
        let store = BorrowedModels.Store()
        DispatchQueue.concurrentPerform(iterations: 200) { index in
            let token = store.borrow("model-\(index)")
            _ = store.modelId
            store.handBack(token)
        }
        XCTAssertNil(store.modelId)
    }

    // MARK: - Through the settings

    private let key = "activeModelId"
    private var storedBefore: Any?

    override func setUp() {
        super.setUp()
        storedBefore = UserDefaults.standard.object(forKey: key)
    }

    override func tearDown() {
        if let storedBefore {
            UserDefaults.standard.set(storedBefore, forKey: key)
        } else {
            UserDefaults.standard.removeObject(forKey: key)
        }
        storedBefore = nil
        super.tearDown()
    }

    /// Only the stored value is read here: whether an id names a saved model is the Keychain's to say.
    func testABorrowThroughConfigStoresNothing() {
        Config.setActiveModelId("borrow-test-chosen")

        let token = Config.borrowModel("borrow-test-borrowed")
        XCTAssertEqual(Config.borrowedModelId, "borrow-test-borrowed")
        XCTAssertEqual(UserDefaults.standard.string(forKey: key), "borrow-test-chosen")

        Config.returnModel(token)
        XCTAssertNotEqual(Config.borrowedModelId, "borrow-test-borrowed")
        XCTAssertEqual(UserDefaults.standard.string(forKey: key), "borrow-test-chosen")
    }

    func testAPickThroughConfigEndsTheBorrowAndIsStored() {
        Config.setActiveModelId("borrow-test-chosen")
        let token = Config.borrowModel("borrow-test-borrowed")

        Config.setActiveModelId("borrow-test-picked")
        XCTAssertNotEqual(Config.borrowedModelId, "borrow-test-borrowed")

        Config.returnModel(token)
        Config.returnModel(nil)
        XCTAssertEqual(UserDefaults.standard.string(forKey: key), "borrow-test-picked",
                       "the turn ending puts nothing back")
    }
}
