import XCTest
@testable import OpenGlasses

/// The preview sink runs on the main thread, in order, whichever thread a backend sends from.
/// Build 821 trapped when the llama.cpp loop called it from its own task and `AppState`'s streamed
/// reply asserted the main actor (build 846 too). `LLMService.sendLocal` now also puts
/// `LocalPreviewDelivery.Serial` in front of every local backend.
final class LocalPreviewDeliveryTests: XCTestCase {

    /// Returns once everything that was on the main queue when it was called has run.
    ///
    /// Awaiting a background sender's task is not enough. If the sender has already finished when
    /// the test reaches the `await`, the test carries on without a pause and its queued chunks
    /// have not run. `sendLocal` does not wait that way: it reads the backend's stream, and that
    /// `await` gives the main queue its turn
    /// (`testReadingABackendStreamToItsEndDeliversEveryChunkBeforeTheTailIsFlushed`).
    @MainActor
    private func mainQueueDrained() async {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.async { done.resume() }
        }
    }

    /// Keeps the main thread busy until `signal` fires, so nothing the sender put on the main
    /// queue has run when this returns: the sender has finished before the test waits for it,
    /// every run and not only on a loaded machine. Not `async`, because a semaphore may not be
    /// waited on in an async function.
    private func holdMainThread(until signal: DispatchSemaphore,
                                file: StaticString = #filePath, line: UInt = #line) {
        let outcome: DispatchTimeoutResult = signal.wait(timeout: .now() + 30)
        XCTAssertEqual(outcome, .success, "the sender never finished", file: file, line: line)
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

        let sent = DispatchSemaphore(value: 0)
        let sender = Task.detached {
            XCTAssertFalse(Thread.isMainThread)
            for chunk in chunks { sink(chunk) }
            sent.signal()
        }
        // The order that failed on CI, made to happen every run: the sender is finished before
        // the test waits for it.
        holdMainThread(until: sent)
        await sender.value

        // Every chunk is on the main queue by now, and none has run: a sender that finished first
        // never makes the test wait, so the main queue has had no turn (on CI, nothing received).
        // Give it one, then look.
        await mainQueueDrained()
        XCTAssertEqual(received, chunks)
        XCTAssertTrue(allOnMain)
    }

    @MainActor
    func testChunksSentOnMainKeepTheirOrder() {
        var received: [String] = []
        let sink = LocalPreviewDelivery.onMain { received.append($0) }
        sink("a"); sink("b"); sink("c")
        // Queued even from the main thread: run inline, one of these could pass a chunk that a
        // backend's thread had already queued.
        XCTAssertEqual(received, [])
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

    /// What `sendLocal` relies on when a GGUF model answers. The llama.cpp backend wraps the sink
    /// it is given with `onMain`, and that sink is already `Serial`'s, so `Serial` cannot see a
    /// chunk until its block runs: a tail handed to `run` on the main thread would go ahead of
    /// chunks that are still queued. It does not, because `sendLocal` reaches its flush by reading
    /// the backend's stream to its end, and that `await` comes back through the main queue, behind
    /// every chunk sent before the stream finished. Here the whole generation is over before the
    /// loop starts, the hardest case, and nothing waits between the loop and the look.
    ///
    /// If this fails, reading a stream no longer gives the main queue a turn, and `sendLocal` has
    /// to let it run before it flushes.
    @MainActor
    func testReadingABackendStreamToItsEndDeliversEveryChunkBeforeTheTailIsFlushed() async throws {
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
        // `Serial` from `sendLocal`, then `onMain` in the backend.
        let backendPreview = LocalPreviewDelivery.onMain(delivery.deliver(containedPreview))
        let chunks = (0..<200).map { "word\($0) " } + ["and a trailing <to"]

        let (stream, events) = AsyncThrowingStream<String, Error>.makeStream()
        let finished = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            for chunk in chunks {
                backendPreview(chunk)
                events.yield(chunk)
            }
            events.finish()
            finished.signal()
        }
        holdMainThread(until: finished)

        var text = ""
        for try await chunk in stream { text += chunk }
        delivery.run {
            let tail = filter.flush()
            if !tail.isEmpty { sink(tail) }
        }

        XCTAssertEqual(text, chunks.joined())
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
