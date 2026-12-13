import XCTest
@testable import OpenGlasses

/// The preview sink runs on the main thread, in order, whichever thread a backend sends from.
/// Build 821 trapped when the llama.cpp loop called it from its own task and `AppState`'s streamed
/// reply asserted the main actor.
final class LocalPreviewDeliveryTests: XCTestCase {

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

        // The main-actor code that awaited the sender resumes only after every chunk it sent.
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
}
