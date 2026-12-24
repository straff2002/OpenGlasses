import XCTest
@testable import OpenGlasses

/// The preview sink runs on the main thread, in order, whichever thread a backend sends from.
/// Build 821 trapped when the llama.cpp loop called it from its own task and `AppState`'s streamed
/// reply asserted the main actor (build 846 too). `LLMService.sendLocal` now also puts
/// `LocalPreviewDelivery.Serial` in front of every local backend.
final class LocalPreviewDeliveryTests: XCTestCase {

    /// Returns once everything that was on the main queue when it was called has run.
    ///
    /// Awaiting a background sender is not enough. If the sender has already finished when the
    /// test reaches the `await`, the test carries on without a pause and its queued chunks have
    /// not run. A real generation takes long enough that its caller always waits.
    @MainActor
    private func mainQueueDrained() async {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.async { done.resume() }
        }
    }

    @MainActor
    func testChunksSentOffMainArriveOnMainInOrder() async {
        var received: [String] = []
        var allOnMain = true
        let sink = LocalPreviewDelivery.onMain { chunk in
            if !Thread.isMainThread { allOnMain = false }
            // The assertion the real caller makes; traps if this is not the main actor.
            MainActor.assumeIsolated { received.append(chunk) }
        }
        let chunks = (0..<200).map { "c\($0)" }

        await Task.detached {
            XCTAssertFalse(Thread.isMainThread)
            for chunk in chunks { sink(chunk) }
        }.value

        // Every chunk is on the main queue by now, but may not have run. A sender that finishes
        // before this test reaches its `await` never makes it wait, so the main queue has had no
        // turn (seen on CI, with nothing received). Give it one, then look.
        await mainQueueDrained()
        XCTAssertEqual(received, chunks)
        XCTAssertTrue(allOnMain)
    }

    @MainActor
    func testChunksSentOnMainKeepTheirOrder() {
        var received: [String] = []
        let sink = LocalPreviewDelivery.onMain { received.append($0) }
        sink("a"); sink("b"); sink("c")
        let done = expectation(description: "delivered")
        DispatchQueue.main.async { done.fulfill() }
        wait(for: [done], timeout: 2)
        XCTAssertEqual(received, ["a", "b", "c"])
    }

    // MARK: - Serial: the hop `LLMService.sendLocal` puts in front of every local backend

    /// Build 846: the llama.cpp loop called `sendLocal`'s preview (the protocol filter, then
    /// `AppState`'s `assumeIsolated` sink) from its own thread. Composed as `sendLocal` composes it,
    /// the chunks now reach the filter and the sink on the main thread, in order, and the tail
    /// flushed afterwards on the main actor comes after them.
    @MainActor
    func testSerialDeliversBackgroundChunksOnMainInOrderAndFlushesTheTailLast() async {
        let delivery = LocalPreviewDelivery.Serial()
        let filter = LocalProtocolStreamFilter()
        var received: [String] = []
        var allOnMain = true
        let sink: (String) -> Void = { chunk in
            if !Thread.isMainThread { allOnMain = false }
            // The assertion the real caller makes; traps if this is not the main actor.
            MainActor.assumeIsolated { received.append(chunk) }
        }
        let containedPreview: (String) -> Void = { chunk in
            if !Thread.isMainThread { allOnMain = false }
            let visible = filter.ingest(chunk)
            if !visible.isEmpty { sink(visible) }
        }
        let backendPreview = delivery.deliver(containedPreview)
        let chunks = (0..<200).map { "word\($0) " } + ["and a trailing <to"]

        await Task.detached {
            XCTAssertFalse(Thread.isMainThread)
            for chunk in chunks { backendPreview(chunk) }
        }.value

        // As `sendLocal` flushes when the generation ends: straight after the await. If the chunks
        // have not run yet (see `mainQueueDrained`), the tail queues behind them.
        delivery.run {
            let tail = filter.flush()
            if !tail.isEmpty { sink(tail) }
        }
        await mainQueueDrained()

        XCTAssertTrue(allOnMain)
        XCTAssertEqual(received.joined(), chunks.joined())
    }

    /// On the main thread with nothing queued, work runs at once, as a main-thread sink always did.
    @MainActor
    func testSerialRunsMainThreadWorkInlineWhenNothingIsQueued() {
        let delivery = LocalPreviewDelivery.Serial()
        var received: [String] = []
        let sink = delivery.deliver { received.append($0) }
        sink("a"); sink("b")
        XCTAssertEqual(received, ["a", "b"])
    }

    /// Main-thread work handed over while a background thread's work is still queued waits its turn.
    @MainActor
    func testSerialQueuesMainThreadWorkBehindEarlierBackgroundWork() {
        let delivery = LocalPreviewDelivery.Serial()
        var received: [String] = []
        let sink = delivery.deliver { chunk in
            MainActor.assumeIsolated { received.append(chunk) }
        }
        let sent = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            XCTAssertFalse(Thread.isMainThread)
            for i in 0..<50 { sink("b\(i)") }
            sent.signal()
        }
        sent.wait()   // the main thread is blocked, so all 50 are still queued

        sink("tail")
        XCTAssertEqual(received, [], "queued behind the background chunks, not run inline")

        let done = expectation(description: "delivered")
        DispatchQueue.main.async { done.fulfill() }
        wait(for: [done], timeout: 2)
        XCTAssertEqual(received, (0..<50).map { "b\($0)" } + ["tail"])
    }
}
