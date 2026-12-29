import XCTest
@testable import OpenGlasses

/// Plan NC §7: two seconds between one glasses session stopping and the next starting.
@MainActor
final class DeviceSessionGapTests: XCTestCase {

    private final class FakeSession: DeviceSessionHandle {
        var hasEnded = false
        func stop() {}
    }

    private final class Rig {
        var now = Date(timeIntervalSince1970: 1_000)
        var slept: [TimeInterval] = []
        var sessions: [FakeSession] = []
    }

    private func make() -> (DeviceSessionCoordinator, Rig) {
        let rig = Rig()
        let coordinator = DeviceSessionCoordinator(makeSession: { _ in
            let session = FakeSession()
            rig.sessions.append(session)
            return session
        })
        coordinator.now = { rig.now }
        coordinator.sleep = { rig.slept.append($0); rig.now += $0 }
        return (coordinator, rig)
    }

    func testTheFirstSessionDoesNotWait() async {
        let (coordinator, rig) = make()
        await coordinator.waitForGap()
        XCTAssertEqual(rig.slept, [])
    }

    func testASessionAfterAStopWaitsOutWhatIsLeft() async throws {
        let (coordinator, rig) = make()
        try coordinator.acquire(.display)
        coordinator.release(.display)
        rig.now += 0.5
        await coordinator.waitForGap()
        XCTAssertEqual(rig.slept, [1.5])
        await coordinator.waitForGap()
        XCTAssertEqual(rig.slept, [1.5], "the gap has passed")
    }

    func testTheGapRunsFromWhenTheStopWasSeen() async throws {
        let (coordinator, rig) = make()
        try coordinator.acquire(.camera)
        coordinator.release(.camera)
        rig.now += 3
        coordinator.noteSessionStopped()
        await coordinator.waitForGap()
        XCTAssertEqual(rig.slept, [2])
    }

    func testJoiningALiveSessionDoesNotWait() async throws {
        let (coordinator, rig) = make()
        try coordinator.acquire(.display)
        coordinator.release(.display)
        try coordinator.acquire(.camera)
        await coordinator.waitForGap()
        XCTAssertEqual(rig.slept, [])
    }

    func testASessionTheGlassesEndedIsWaitedAfterToo() async throws {
        let (coordinator, rig) = make()
        try coordinator.acquire(.camera)
        rig.sessions[0].hasEnded = true
        await coordinator.waitForGap()
        XCTAssertEqual(rig.slept, [2])
        try coordinator.acquire(.camera)
        XCTAssertEqual(coordinator.createCount, 2)
    }

    func testAClockSetBackNeverHoldsForLongerThanTheGap() throws {
        let (coordinator, rig) = make()
        try coordinator.acquire(.display)
        coordinator.release(.display)
        rig.now -= 3_600
        XCTAssertEqual(coordinator.gapRemaining, DeviceSessionCoordinator.sessionGap)
    }

    /// `acquire` can't wait, so each borrower must: read from the sources.
    func testEveryBorrowerWaitsOutTheGap() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("OpenGlasses/Sources")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        var borrowers = 0
        for case let url as URL in files where url.pathExtension == "swift" {
            let code = try String(contentsOf: url, encoding: .utf8)
            let borrows = code.contains("DeviceSessionCoordinator.shared.acquire(")
                || code.contains("coordinator.acquire(.")
            guard borrows, url.lastPathComponent != "DeviceSessionCoordinator.swift" else { continue }
            borrowers += 1
            XCTAssertTrue(code.contains(".waitForGap()"), url.lastPathComponent)
        }
        XCTAssertGreaterThanOrEqual(borrowers, 4)
    }
}
