import XCTest
@testable import OpenGlasses

/// When walking guidance tells the wearer it can no longer warn them, and which callouts repeat.
final class HazardAlertWatchTests: XCTestCase {

    private func advice(_ text: String, _ urgency: AssistiveAdvice.Urgency = .medium) -> AssistiveAdvice {
        AssistiveAdvice(advice: text, urgency: urgency, followup: nil)
    }

    /// Ticks every 2.5 s from `start`, missing each time, for `seconds`.
    private func miss(_ watch: inout HazardAlertWatch, _ reason: HazardAlertWatch.Reason,
                      from start: TimeInterval, for seconds: TimeInterval) -> TimeInterval {
        var now = start
        watch.advance(to: now, counting: true)
        while now < start + seconds {
            now += 2.5
            watch.advance(to: now, counting: true)
            watch.noteMiss(reason)
        }
        return now
    }

    // MARK: - Stopping

    func testAShortGapIsNotAnnounced() {
        var watch = HazardAlertWatch()
        _ = miss(&watch, .noAnswer, from: 0, for: 7.5)
        XCTAssertNil(watch.due)
    }

    func testAnOutageIsAnnouncedWithItsReason() {
        for reason in [HazardAlertWatch.Reason.noAnswer, .noView] {
            var watch = HazardAlertWatch()
            _ = miss(&watch, reason, from: 0, for: 10)
            XCTAssertEqual(watch.due, .stopped(reason))
        }
    }

    /// A model that hangs reports nothing at all; time alone has to be enough.
    func testAHangingModelIsAnnouncedWithoutAnyMiss() {
        var watch = HazardAlertWatch()
        for second in stride(from: 0.0, through: 10, by: 2.5) { watch.advance(to: second, counting: true) }
        XCTAssertEqual(watch.due, .stopped(.noAnswer))
    }

    func testAnAnswerStartsTheCountAgain() {
        var watch = HazardAlertWatch()
        let now = miss(&watch, .noAnswer, from: 0, for: 7.5)
        watch.noteAnswer()
        _ = miss(&watch, .noAnswer, from: now, for: 7.5)
        XCTAssertNil(watch.due)
    }

    func testTimeSpentSpeakingIsNotCounted() {
        var watch = HazardAlertWatch()
        for second in stride(from: 0.0, through: 60, by: 2.5) { watch.advance(to: second, counting: false) }
        XCTAssertNil(watch.due)
    }

    func testASuspendedAppIsNotALongOutage() {
        var watch = HazardAlertWatch()
        watch.advance(to: 0, counting: true)
        watch.advance(to: 3_600, counting: true)
        XCTAssertNil(watch.due)
    }

    func testACameraThatWontStartIsAnnouncedAtOnce() {
        var watch = HazardAlertWatch()
        watch.noteMiss(.cameraFailed)
        XCTAssertEqual(watch.due, .stopped(.cameraFailed))
    }

    // MARK: - Being heard

    func testANoticeHeardIsRepeatedOnlyAfterAMinute() {
        var watch = HazardAlertWatch()
        var now = miss(&watch, .noAnswer, from: 0, for: 10)
        watch.noteSaid(.stopped(.noAnswer), completed: true)
        XCTAssertTrue(watch.isDown)
        now = miss(&watch, .noAnswer, from: now, for: 57.5)
        XCTAssertNil(watch.due)
        _ = miss(&watch, .noAnswer, from: now, for: 2.5)
        XCTAssertEqual(watch.due, .stopped(.noAnswer))
    }

    func testANoticeCutOffIsSaidAgainSoon() {
        var watch = HazardAlertWatch()
        let now = miss(&watch, .noAnswer, from: 0, for: 10)
        watch.noteSaid(.stopped(.noAnswer), completed: false)
        XCTAssertFalse(watch.isDown)
        XCTAssertNil(watch.due)
        _ = miss(&watch, .noAnswer, from: now, for: 10)
        XCTAssertEqual(watch.due, .stopped(.noAnswer))
    }

    // MARK: - Coming back

    func testResumingTakesTwoAnswersAndIsSaidOnce() {
        var watch = HazardAlertWatch()
        _ = miss(&watch, .noAnswer, from: 0, for: 10)
        watch.noteSaid(.stopped(.noAnswer), completed: true)
        watch.noteAnswer()
        XCTAssertNil(watch.due, "one answer in a bad patch is not a recovery")
        watch.noteAnswer()
        XCTAssertEqual(watch.due, .resumed)
        watch.noteSaid(.resumed, completed: false)
        XCTAssertNil(watch.due, "an unheard recovery must not hold up the loop")
        XCTAssertFalse(watch.isDown)
    }

    func testNoResumeLineWithoutAStopLineHeard() {
        var watch = HazardAlertWatch()
        _ = miss(&watch, .noAnswer, from: 0, for: 7.5)
        watch.noteAnswer()
        watch.noteAnswer()
        XCTAssertNil(watch.due)
    }

    /// No line may say or imply the way is clear: the app's own reply check has to pass them.
    func testNoLineAssuresTheWearer() {
        for notice in [HazardAlertWatch.Notice.stopped(.noAnswer), .stopped(.noView), .stopped(.cameraFailed), .resumed] {
            XCTAssertEqual(BlindAssistanceResponseAudit.bannedPhrases(inPrompt: notice.line), [], notice.line)
        }
    }

    // MARK: - Repeats

    func testARepeatIsHeldOnlyOnceSaid() {
        var rule = HazardRepeatRule()
        let step = advice("Step down, two o'clock, one meter")
        XCTAssertFalse(rule.isRepeat(step, now: 0))
        rule.noteSaid(step, now: 0)
        XCTAssertTrue(rule.isRepeat(step, now: 5))
    }

    func testAMoreUrgentRepeatIsSaid() {
        var rule = HazardRepeatRule()
        rule.noteSaid(advice("Car approaching, ten o'clock", .medium), now: 0)
        XCTAssertFalse(rule.isRepeat(advice("Car approaching, ten o'clock", .high), now: 3))
        XCTAssertTrue(rule.isRepeat(advice("Car approaching, ten o'clock", .low), now: 3))
    }

    func testTheSameWordsLaterMayBeAnotherStep() {
        var rule = HazardRepeatRule()
        let step = advice("Step down, twelve o'clock, one meter")
        rule.noteSaid(step, now: 0)
        XCTAssertTrue(rule.isRepeat(step, now: 44.9))
        XCTAssertFalse(rule.isRepeat(step, now: 45))
    }

    func testForgettingLetsItBeSaidAgain() {
        var rule = HazardRepeatRule()
        let step = advice("Step down, twelve o'clock")
        rule.noteSaid(step, now: 0)
        rule.forget()
        XCTAssertFalse(rule.isRepeat(step, now: 1))
    }
}

/// The loop itself, driven tick by tick with a fake camera, model, voice and clock.
@MainActor
final class NavigationAssistLoopTests: XCTestCase {

    private final class Camera: FilteredStillProviding {
        var image: UIImage?
        func filteredStill(for scope: PrivacyFilterScope, source: FilteredStillSource) async -> FilteredStillResult {
            guard let image else { return .unavailable(.noStill) }
            return .still(FilteredStill(image: image, scope: scope))
        }
    }

    @MainActor
    private final class Rig {
        let service = NavigationAssistService()
        let camera = Camera()
        var now: TimeInterval = 1_000
        var reply: String? = #"{"advice":"Step down, two o'clock, about one meter","urgency":"medium"}"#
        var outcome: SpeechDeliveryOutcome = .completed
        var said: [String] = []
        var saidOnDevice: [Bool] = []

        init() {
            camera.image = Rig.scene()
            service.interval = 3_600   // the tests tick, not the timer
            service.camera = camera
            service.clock = { [unowned self] in self.now }
            service.askModel = { [unowned self] _ in self.reply }
            service.say = { [unowned self] text, _, onDevice in
                self.said.append(text)
                self.saidOnDevice.append(onDevice)
                return self.outcome
            }
        }

        func run(_ ticks: Int) async {
            for _ in 0..<ticks {
                now += 2.5
                await service.tick()
            }
        }

        /// Half black, half white, so it passes the dark/flat frame check.
        static func scene() -> UIImage {
            UIGraphicsImageRenderer(size: CGSize(width: 32, height: 32)).image { context in
                UIColor.white.setFill(); context.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
                UIColor.black.setFill(); context.fill(CGRect(x: 0, y: 0, width: 16, height: 32))
            }
        }
    }

    func testACalloutCutOffIsSaidAgain() async {
        let rig = Rig()
        rig.service.start()
        rig.outcome = .interrupted(by: .newUtterance)
        await rig.run(1)
        rig.outcome = .completed
        await rig.run(1)
        XCTAssertEqual(rig.said.count, 2, "a warning that was cut off was never given")
        await rig.run(1)
        XCTAssertEqual(rig.said.count, 2, "and once heard, it is not repeated")
        rig.service.stop()
    }

    func testAModelThatStopsAnsweringIsSaidThenItsReturn() async {
        let rig = Rig()
        rig.service.start()
        rig.reply = nil
        await rig.run(6)
        XCTAssertEqual(rig.said, [HazardAlertWatch.Notice.stopped(.noAnswer).line])
        XCTAssertEqual(rig.saidOnDevice, [true], "a cloud voice would fail with the connection")
        rig.reply = #"{"advice":"view unclear","urgency":"low"}"#
        await rig.run(2)
        XCTAssertEqual(rig.said.count, 1, "an unclear view is not a recovery")
        rig.reply = #"{"advice":"Door ahead, twelve o'clock","urgency":"low"}"#
        await rig.run(3)
        XCTAssertEqual(rig.said.last, HazardAlertWatch.Notice.resumed.line)
        XCTAssertTrue(rig.said.contains("Door ahead, twelve o'clock"))
        rig.service.stop()
    }

    func testACameraWithNoPictureIsSaid() async {
        let rig = Rig()
        rig.camera.image = nil
        rig.service.start()
        await rig.run(6)
        XCTAssertEqual(rig.said, [HazardAlertWatch.Notice.stopped(.noView).line])
        rig.service.stop()
    }

    // MARK: - The camera

    func testStartingTakesTheCameraAndStoppingGivesItBack() async {
        let rig = Rig()
        var events: [String] = []
        let released = expectation(description: "released")
        rig.service.claimCamera = { events.append("claim"); return true }
        rig.service.releaseCamera = { events.append("release"); released.fulfill() }
        rig.service.start()
        await waitUntil { !rig.service.isStartingCamera }
        rig.service.stop()
        await fulfillment(of: [released], timeout: 2)
        XCTAssertEqual(events, ["claim", "release"])
    }

    /// Stopped while the camera is still coming up: the stream it opens is still given back.
    func testStoppingDuringTheCameraStartStillGivesItBack() async {
        let rig = Rig()
        let released = expectation(description: "released")
        var finishClaim: CheckedContinuation<Void, Never>?
        rig.service.claimCamera = {
            await withCheckedContinuation { finishClaim = $0 }
            return true
        }
        rig.service.releaseCamera = { released.fulfill() }
        rig.service.start()
        await waitUntil { finishClaim != nil }
        rig.service.stop()
        finishClaim?.resume()
        await fulfillment(of: [released], timeout: 2)
    }

    func testACameraThatWontStartIsSaidAndTurnsGuidanceOff() async {
        let rig = Rig()
        rig.service.claimCamera = { false }
        rig.service.start()
        await waitUntil { !rig.service.isStartingCamera }
        await rig.run(1)
        XCTAssertEqual(rig.said, [HazardAlertWatch.Notice.stopped(.cameraFailed).line])
        XCTAssertFalse(rig.service.isActive)
    }

    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<200 where !condition() { try? await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertTrue(condition())
    }
}
