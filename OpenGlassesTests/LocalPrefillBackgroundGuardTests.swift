import XCTest
import UIKit
@testable import OpenGlasses

/// Build 821 aborted inside an MLX prefill: the app went to the background while a long prompt
/// was being prefilled chunk by chunk, the next chunk's GPU work was refused, and MLX's C++
/// exception ended the process. `LocalPrefillBackgroundGuard` runs the prefill in a task that the
/// background notification cancels, so mlx-swift-lm's per-chunk `Task.checkCancellation()` stops
/// it. Driven here with a fake chunk loop and a private notification center (no MLX, no GPU).
@MainActor
final class LocalPrefillBackgroundGuardTests: XCTestCase {

    /// Counts chunks from whichever thread the work runs on.
    private final class ChunkCounter: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        func add() { lock.lock(); value += 1; lock.unlock() }
        var count: Int { lock.lock(); defer { lock.unlock() }; return value }
    }

    private struct Refused: Error, Equatable {}

    /// The shape of `PrefillParameters.forEachChunk`: check for cancellation, run a chunk, repeat.
    /// Never finishes on its own, so only a cancellation ends it.
    nonisolated private static func endlessPrefill(_ counter: ChunkCounter, started: XCTestExpectation) async throws -> Int {
        while true {
            try Task.checkCancellation()
            counter.add()
            if counter.count == 3 { started.fulfill() }
            await Task.yield()
        }
    }

    private func postBackground(on center: NotificationCenter) {
        center.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
    }

    private func assertBackgrounded(_ result: Result<Int, Error>, file: StaticString = #filePath, line: UInt = #line) {
        switch result {
        case .success(let value):
            XCTFail("expected .backgrounded, got \(value)", file: file, line: line)
        case .failure(let error as LocalLLMError):
            guard case .backgrounded = error else {
                return XCTFail("expected .backgrounded, got \(error)", file: file, line: line)
            }
        case .failure(let error):
            XCTFail("expected LocalLLMError.backgrounded, got \(error)", file: file, line: line)
        }
    }

    // MARK: - Foreground

    func testReturnsTheResultWhenTheAppStaysInFront() async throws {
        let center = NotificationCenter()
        let value = try await LocalPrefillBackgroundGuard.run(
            notificationCenter: center, isBackgrounded: { false }
        ) { 42 }
        XCTAssertEqual(value, 42)
    }

    func testPassesTheOperationsOwnErrorThrough() async {
        let center = NotificationCenter()
        do {
            _ = try await LocalPrefillBackgroundGuard.run(
                notificationCenter: center, isBackgrounded: { false }
            ) { () async throws -> Int in throw Refused() }
            XCTFail("expected the operation's error")
        } catch {
            XCTAssertEqual(error as? Refused, Refused())
        }
    }

    // MARK: - Background

    func testAlreadyInTheBackgroundStartsNothing() async {
        let center = NotificationCenter()
        let counter = ChunkCounter()
        do {
            _ = try await LocalPrefillBackgroundGuard.run(
                notificationCenter: center, isBackgrounded: { true }
            ) { () async throws -> Int in counter.add(); return 1 }
            XCTFail("expected .backgrounded")
        } catch let error as LocalLLMError {
            guard case .backgrounded = error else { return XCTFail("expected .backgrounded, got \(error)") }
        } catch {
            XCTFail("expected LocalLLMError.backgrounded, got \(error)")
        }
        XCTAssertEqual(counter.count, 0, "no GPU work may start while the app is in the background")
    }

    func testGoingToTheBackgroundStopsThePrefillBetweenChunks() async {
        let center = NotificationCenter()
        let counter = ChunkCounter()
        let started = expectation(description: "prefill under way")
        let run = Task { @MainActor in
            try await LocalPrefillBackgroundGuard.run(
                notificationCenter: center, isBackgrounded: { false }
            ) { try await Self.endlessPrefill(counter, started: started) }
        }
        await fulfillment(of: [started], timeout: 5)
        postBackground(on: center)
        let atNotification = counter.count
        assertBackgrounded(await run.result)
        // The chunk in flight may finish; the loop must not carry on past it.
        XCTAssertLessThanOrEqual(counter.count, atNotification + 1)
    }

    func testOnceTokensAreFlowingTheGuardLeavesTheCallerToStop() async throws {
        let center = NotificationCenter()
        let released = expectation(description: "operation reached the notification")
        let gate = AsyncStream<Void>.makeStream()
        let run = Task { @MainActor in
            try await LocalPrefillBackgroundGuard.run(
                notificationCenter: center, isBackgrounded: { false }, stillPrefilling: { false }
            ) { () async throws -> Int in
                released.fulfill()
                for await _ in gate.stream {}
                try Task.checkCancellation()
                return 7
            }
        }
        await fulfillment(of: [released], timeout: 5)
        postBackground(on: center)
        gate.continuation.finish()
        let value = try await run.value
        XCTAssertEqual(value, 7, "past the prefill the caller's token loop decides, and keeps a partial reply")
    }

    // MARK: - The caller's own cancellation

    func testACallersCancellationStillReachesThePrefill() async {
        let center = NotificationCenter()
        let counter = ChunkCounter()
        let started = expectation(description: "prefill under way")
        let run = Task { @MainActor in
            try await LocalPrefillBackgroundGuard.run(
                notificationCenter: center, isBackgrounded: { false }
            ) { try await Self.endlessPrefill(counter, started: started) }
        }
        await fulfillment(of: [started], timeout: 5)
        run.cancel()
        switch await run.result {
        case .success(let value): XCTFail("expected CancellationError, got \(value)")
        case .failure(let error):
            XCTAssertTrue(error is CancellationError, "a barge-in stays a cancellation, got \(error)")
        }
    }

    func testACallersCancellationIsNotReportedAsBackgroundedEvenIfTheAppLeavesToo() async {
        let center = NotificationCenter()
        let counter = ChunkCounter()
        let started = expectation(description: "prefill under way")
        let run = Task { @MainActor in
            try await LocalPrefillBackgroundGuard.run(
                notificationCenter: center, isBackgrounded: { false }
            ) { try await Self.endlessPrefill(counter, started: started) }
        }
        await fulfillment(of: [started], timeout: 5)
        run.cancel()
        postBackground(on: center)
        switch await run.result {
        case .success(let value): XCTFail("expected CancellationError, got \(value)")
        case .failure(let error):
            XCTAssertTrue(error is CancellationError, "the wearer's stop wins, got \(error)")
        }
    }

    func testTheObserverIsGoneAfterwards() async throws {
        let center = NotificationCenter()
        _ = try await LocalPrefillBackgroundGuard.run(
            notificationCenter: center, isBackgrounded: { false }
        ) { 1 }
        // Nothing left registered to cancel or set anything; posting must be a no-op.
        postBackground(on: center)
        let again = try await LocalPrefillBackgroundGuard.run(
            notificationCenter: center, isBackgrounded: { false }
        ) { 2 }
        XCTAssertEqual(again, 2)
    }
}
