import XCTest
@testable import OpenGlasses

/// Builds 802 and 858 were ended by the system while the main thread waited for the Music app to say
/// what was playing. The read is now made elsewhere and given up on.
@MainActor
final class MusicPlayerFreezeTests: XCTestCase {

    /// Holds a read open until the test lets it go, and counts how many were started.
    private final class Gate: @unchecked Sendable {
        private let semaphore = DispatchSemaphore(value: 0)
        private let lock = NSLock()
        private var startedCount = 0
        private var onMain = false

        var started: Int { lock.withLock { startedCount } }
        var ranOnMain: Bool { lock.withLock { onMain } }

        func block() {
            lock.withLock {
                startedCount += 1
                onMain = onMain || Thread.isMainThread
            }
            semaphore.wait()
        }
        func open() { semaphore.signal() }
    }

    private func eventually(_ what: String, _ condition: () -> Bool) async {
        for _ in 0..<500 {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("never happened: \(what)")
    }

    func testAnAnswerComesBackAndNotFromTheMainThread() async {
        let gate = Gate()
        gate.open()
        let read = BoundedBlockingRead(label: "test", limit: .seconds(30)) { () -> Int in
            gate.block()
            return 7
        }
        let value = await read.value()
        XCTAssertEqual(value, 7)
        XCTAssertFalse(read.isStuck)
        XCTAssertFalse(gate.ranOnMain)
    }

    func testAReadThatNeverAnswersIsGivenUpOnAndNotStartedAgainUntilItReturns() async {
        let gate = Gate()
        var stuckReports = 0
        let read = BoundedBlockingRead(label: "test", limit: .milliseconds(50), onStuck: { stuckReports += 1 }) { () -> Int in
            gate.block()
            return 7
        }
        let first = await read.value()
        XCTAssertNil(first)
        XCTAssertTrue(read.isStuck)

        let second = await read.value()
        XCTAssertNil(second)
        XCTAssertEqual(gate.started, 1, "one parked thread, however often it is asked")
        XCTAssertEqual(stuckReports, 1)

        gate.open()
        await eventually("the late answer clears the state") { !read.isStuck }
        gate.open()
        let third = await read.value()
        // Under load the 50 ms limit can pass first; what matters is that a fresh read was made.
        XCTAssertTrue(third == 7 || third == nil)
        await eventually("a fresh read") { gate.started == 2 }
    }

    func testCallersWhoAskWhileAReadIsOutShareItsAnswer() async {
        let gate = Gate()
        let read = BoundedBlockingRead(label: "test", limit: .seconds(30)) { () -> Int in
            gate.block()
            return 7
        }
        async let one = read.value()
        async let two = read.value()
        await eventually("the read starts") { gate.started == 1 }
        for _ in 0..<20 { await Task.yield() }
        gate.open()
        let answers = await [one, two]
        XCTAssertEqual(answers, [7, 7])
        XCTAssertEqual(gate.started, 1)
    }

    func testOnlyWhatCanBeACatalogueIdIsTakenAsOne() {
        XCTAssertEqual(MusicNowPlayingReader.catalogID("1488408568"), "1488408568")
        for raw in ["", "0", "i.ABC123", "p.9", "-3344556677", "7313485632155443210"] {
            XCTAssertNil(MusicNowPlayingReader.catalogID(raw), raw)
        }
    }

    /// `MPMusicPlayerController.nowPlayingItem` and `.playbackState` wait on Apple's music service
    /// with no limit, and the class may only be used on the main thread. Read
    /// `MusicNowPlayingReader.shared` instead (through `MusicLibraryPlaying.nowPlaying()`).
    func testNothingInTheAppReadsTheMusicPlayersStateOnTheMainThread() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("OpenGlasses/Sources")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        let forbidden = ["nowPlayingItem", "playbackState"]
        var scanned = 0
        for case let file as URL in files where file.pathExtension == "swift" {
            scanned += 1
            let text = try String(contentsOf: file, encoding: .utf8)
            guard forbidden.contains(where: text.contains) else { continue }
            for (number, line) in text.components(separatedBy: "\n").enumerated()
            where !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") {
                for name in forbidden where line.contains(name) {
                    XCTFail("\(file.lastPathComponent):\(number + 1) reads \(name), which can freeze the app")
                }
            }
        }
        XCTAssertGreaterThan(scanned, 100, "the sources were found")
    }
}
