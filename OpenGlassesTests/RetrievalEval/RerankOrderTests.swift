import XCTest

/// Plan NY P3's rerank rules (`RerankOrder`), eval only. Pure: ids and numbers, every one invented.
final class RerankOrderTests: XCTestCase {

    private func pool(_ ids: String...) -> [RerankOrder.Candidate] { ids.map { .init(id: $0) } }

    func testARefusalStaysARefusal() {
        XCTAssertNil(RerankOrder.order(firstStage: nil, pinned: [], pool: pool("a", "b"), scores: ["a": 9, "b": 8], limit: 4),
                     "the gate is judged on the first stage: no score turns a refusal into an answer")
    }

    func testTheScoreOrdersTheUnpinnedPassages() {
        let order = RerankOrder.order(firstStage: ["a", "b", "c", "d"], pinned: [], pool: pool("a", "b", "c", "d", "e", "f"),
                                      scores: ["a": 0.1, "b": 0.2, "c": 0.3, "d": 0.4, "e": 0.9, "f": 0.05], limit: 4)
        XCTAssertEqual(order, ["e", "d", "c", "b"], "a deeper candidate can take a place; the weakest leaves")
    }

    func testPinnedPassagesKeepTheHeadInTheFirstStagesOrder() {
        let order = RerankOrder.order(firstStage: ["t", "c", "x", "y"], pinned: ["t", "c"], pool: pool("t", "c", "x", "y", "z"),
                                      scores: ["t": 0, "c": 0, "x": 0.1, "y": 0.2, "z": 0.9], limit: 4)
        XCTAssertEqual(order, ["t", "c", "z", "y"], "a named table, clause or leading code is never displaced")
    }

    func testAPinnedIdTheFirstStageDidNotSendIsNotAdded() {
        let order = RerankOrder.order(firstStage: ["a", "b"], pinned: ["q"], pool: pool("q", "a", "b"),
                                      scores: ["q": 0.1, "a": 0.5, "b": 0.6], limit: 2)
        XCTAssertEqual(order, ["b", "a"], "pinning keeps what the first stage sent; it never brings a passage in")
    }

    func testAPenalisedPassageStaysBelowTheUnitsOwn() {
        let candidates: [RerankOrder.Candidate] = [.init(id: "a"), .init(id: "other", penalised: true), .init(id: "b")]
        let order = RerankOrder.order(firstStage: ["a", "b"], pinned: [], pool: candidates,
                                      scores: ["a": 0.2, "other": 0.99, "b": 0.3], limit: 2)
        XCTAssertEqual(order, ["b", "a"], "the job's unit is applied before the rerank and the rerank never undoes it")
    }

    func testNeverMoreThanTheFirstStageSent() {
        let order = RerankOrder.order(firstStage: ["a", "b"], pinned: [], pool: pool("a", "b", "c", "d"),
                                      scores: ["c": 1, "d": 0.9, "a": 0.1, "b": 0.2], limit: 6)
        XCTAssertEqual(order, ["c", "d"])
    }

    func testUnscoredCandidatesFollowInTheFirstStagesOrder() {
        let order = RerankOrder.order(firstStage: ["a", "b", "c"], pinned: [], pool: pool("a", "b", "c"), scores: ["c": 0.5], limit: 3)
        XCTAssertEqual(order, ["c", "a", "b"])
        XCTAssertEqual(RerankOrder.order(firstStage: ["a", "b", "c"], pinned: [], pool: pool("a", "b", "c"), scores: [:], limit: 3),
                       ["a", "b", "c"], "no scores is the first stage")
    }

    func testAFirstStagePassageMissingFromThePoolStaysEligible() {
        let order = RerankOrder.order(firstStage: ["a", "b"], pinned: [], pool: pool("c"), scores: ["b": 0.9, "c": 0.5], limit: 2)
        XCTAssertEqual(order, ["b", "c"])
    }

    func testNoPassageIsSentTwice() {
        let order = RerankOrder.order(firstStage: ["a", "b", "c"], pinned: ["a"], pool: pool("a", "b", "b", "c"),
                                      scores: ["a": 1, "b": 0.5, "c": 0.4], limit: 3)
        XCTAssertEqual(order, ["a", "b", "c"])
    }

    func testTheBlend() {
        let rerank = ["a": 0.0, "b": 10.0, "c": 5.0]
        let order = ["a", "b", "c"]
        let pure = RerankOrder.fused(rerank: rerank, firstStageOrder: order, weight: 1)
        XCTAssertEqual(pure["b"] ?? 0, 1, accuracy: 1e-9)
        XCTAssertEqual(pure["a"] ?? 1, 0, accuracy: 1e-9)
        let first = RerankOrder.fused(rerank: rerank, firstStageOrder: order, weight: 0)
        XCTAssertGreaterThan(first["a"] ?? 0, first["b"] ?? 1, "weight 0 keeps the first stage's order")
        XCTAssertGreaterThan(first["b"] ?? 0, first["c"] ?? 1)
        XCTAssertEqual(RerankOrder.normalised(["x": 3, "y": 3]), ["x": 0.5, "y": 0.5])
    }
}
