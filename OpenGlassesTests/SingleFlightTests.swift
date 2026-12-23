import XCTest
@testable import OpenGlasses

/// The schedule timer and the background wake fire in the same second. One of them runs the due
/// task; the other waits for it.
@MainActor
final class SingleFlightTests: XCTestCase {

    /// Holds the work open until the test lets it finish.
    private final class Gate {
        private var continuation: CheckedContinuation<Void, Never>?
        private var isOpen = false
        func wait() async {
            if isOpen { return }
            await withCheckedContinuation { continuation = $0 }
        }
        func open() {
            isOpen = true
            continuation?.resume()
            continuation = nil
        }
    }

    private func settle() async {
        for _ in 0..<20 { await Task.yield() }
    }

    func testASecondCallerWaitsForTheRunAndSharesItsResult() async {
        let flight = SingleFlight<Int>()
        let gate = Gate()
        var runs = 0
        let work: @MainActor () async -> Int = { runs += 1; await gate.wait(); return runs }
        let first = Task { @MainActor in await flight.run(work) }
        await settle()
        var secondReturned = false
        let second = Task { @MainActor () -> Int in
            let value = await flight.run(work)
            secondReturned = true
            return value
        }
        await settle()
        XCTAssertEqual(runs, 1)
        XCTAssertFalse(secondReturned, "returning early would end a background wake under the run")

        gate.open()
        let values = [await first.value, await second.value]
        XCTAssertEqual(values, [1, 1])
        let next = await flight.run(work)
        XCTAssertEqual(next, 2, "a finished run does not block the next")
    }

    func testCancellingAWaitingCallerStopsTheRun() async {
        let flight = SingleFlight<Bool>()
        let work: @MainActor () async -> Bool = {
            try? await Task.sleep(nanoseconds: 30_000_000_000)
            return Task.isCancelled
        }
        let first = Task { @MainActor in await flight.run(work) }
        await settle()
        let second = Task { @MainActor in await flight.run(work) }
        await settle()
        second.cancel()
        let cancelled = await first.value
        XCTAssertTrue(cancelled, "a wake at its deadline stops the run whoever started it")
    }
}
