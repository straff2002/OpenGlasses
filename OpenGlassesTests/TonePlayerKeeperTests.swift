import AVFoundation
import XCTest
@testable import OpenGlasses

/// When a tone's player can be released, and that tones stay out of speech.
///
/// Most tests drive the keeper by hand: `work` is the off-main queue and `timers` is the clock, so
/// a start or a stop is in progress for as long as the test leaves it unrun. The rest use the real
/// queue, where the threads matter. None of this proves a crash in iOS's own player is gone.
@MainActor
final class TonePlayerKeeperTests: XCTestCase {

    // MARK: - Fakes

    /// What happened to every tone, in order, from any thread.
    private final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var entries: [String] = []
        func add(_ entry: String) { lock.withLock { entries.append(entry) } }
        var all: [String] { lock.withLock { entries } }
    }

    private final class FakeSound: ToneSound, @unchecked Sendable {
        let name: String
        let log: Log
        let duration: TimeInterval = 0.1
        var startResult = true
        /// Runs inside `start()`, on the worker.
        var whileStarting: (() -> Void)?
        @MainActor var onEnd: (@MainActor (TonePlayerKeeper.End) -> Void)?

        init(_ name: String, _ log: Log) { self.name = name; self.log = log }

        func start() -> Bool {
            log.add("\(name) start")
            whileStarting?()
            log.add("\(name) start returned")
            return startResult
        }

        func stop() { log.add("\(name) stop") }

        deinit { log.add("\(name) released \(Thread.isMainThread ? "on main" : "off main")") }
    }

    private let log = Log()
    private var work: [@MainActor () -> Void] = []
    private var timers: [(delay: TimeInterval, action: @MainActor () -> Void)] = []

    private func makeKeeper() -> TonePlayerKeeper {
        TonePlayerKeeper(
            worker: { [weak self] job, done in self?.work.append { done(job()) } },
            timer: { [weak self] delay, action in self?.timers.append((delay, action)) })
    }

    private func runNextWork() { work.removeFirst()() }
    private func runAllWork() { while !work.isEmpty { runNextWork() } }

    /// Fire every timer due `delay` seconds after it was set, oldest first.
    private func fireTimers(_ delay: TimeInterval) {
        let due = timers.filter { $0.delay == delay }
        timers.removeAll { $0.delay == delay }
        due.forEach { $0.action() }
    }

    private let settle = TonePlayerKeeper.settle
    private var overdue: TimeInterval { 0.1 + TonePlayerKeeper.overdueGrace }

    /// Play a fake tone and keep only a weak reference, so the keeper alone decides its life.
    private func play(_ name: String, on keeper: TonePlayerKeeper,
                      startResult: Bool = true) -> () -> FakeSound? {
        let sound = FakeSound(name, log)
        sound.startResult = startResult
        keeper.play(sound)
        return { [weak sound] in sound }
    }

    private func waitUntil(_ seconds: TimeInterval = 5, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition() {
            guard Date() < deadline else { return false }
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        return true
    }

    // MARK: - One tone

    func testAFinishedToneIsStoppedThenHeldForTheSettleTimeThenReleased() {
        let keeper = makeKeeper()
        let tone = play("a", on: keeper)
        runAllWork()
        XCTAssertEqual(keeper.heldCount, 1, "a playing tone is held")

        tone()?.onEnd?(.finished)
        XCTAssertNotNil(tone(), "held until it has been stopped")
        runAllWork()
        XCTAssertNotNil(tone(), "held for the settle time after the stop")
        XCTAssertEqual(keeper.heldCount, 1)

        fireTimers(settle)
        XCTAssertEqual(keeper.heldCount, 0)
        XCTAssertEqual(log.all, ["a start", "a start returned", "a stop", "a released on main"])
    }

    func testAToneThatDidNotStartIsStoppedAndReleased() {
        let keeper = makeKeeper()
        let tone = play("a", on: keeper, startResult: false)
        runAllWork()
        XCTAssertTrue(log.all.contains("a stop"), "preparing it opened an audio queue")
        XCTAssertNotNil(tone(), "held for the settle time after the stop")
        XCTAssertFalse(timers.contains { $0.delay == overdue }, "nothing is playing to be overdue")

        fireTimers(settle)
        XCTAssertNil(tone())
        XCTAssertEqual(keeper.heldCount, 0)
    }

    func testADecodeErrorEndsTheToneAndALaterFinishChangesNothing() {
        let keeper = makeKeeper()
        let tone = play("a", on: keeper)
        runAllWork()
        tone()?.onEnd?(.decodeFailed)
        tone()?.onEnd?(.finished)
        XCTAssertEqual(work.count, 1, "stopped once")
        runAllWork()
        XCTAssertNotNil(tone())

        fireTimers(settle)
        XCTAssertNil(tone())
        XCTAssertEqual(log.all.filter { $0 == "a stop" }.count, 1)
    }

    /// Covers an interruption too: iOS pauses the player and may never report an end.
    func testAToneThatNeverReportsAnEndIsStoppedBeforeItIsReleased() {
        let keeper = makeKeeper()
        let tone = play("a", on: keeper)
        runAllWork()
        XCTAssertEqual(timers.map(\.delay), [overdue])

        fireTimers(overdue)
        XCTAssertNotNil(tone(), "not released until it has been stopped")
        XCTAssertFalse(log.all.contains("a stop"), "the stop runs off the main thread")
        runAllWork()
        XCTAssertNotNil(tone())

        fireTimers(settle)
        XCTAssertNil(tone())
        XCTAssertEqual(keeper.heldCount, 0)
    }

    func testTheOverdueTimerDoesNothingToAToneThatFinished() {
        let keeper = makeKeeper()
        let tone = play("a", on: keeper)
        runAllWork()
        tone()?.onEnd?(.finished)
        runAllWork()
        fireTimers(settle)

        let next = play("b", on: keeper)
        runAllWork()
        timers.removeFirst().action()   // a's
        XCTAssertTrue(work.isEmpty)
        XCTAssertNotNil(next())
    }

    func testAFinishReportedBeforeTheStartReturnsWaitsForIt() {
        let keeper = makeKeeper()
        let tone = play("a", on: keeper)
        tone()?.whileStarting = { [unowned self] in
            MainActor.assumeIsolated {
                tone()?.onEnd?(.finished)
                XCTAssertEqual(self.work.count, 1, "the stop is queued behind the start")
            }
        }
        runNextWork()
        XCTAssertFalse(timers.contains { $0.delay == overdue }, "it has already ended")
        XCTAssertNotNil(tone())
        runAllWork()
        fireTimers(settle)
        XCTAssertEqual(log.all, ["a start", "a start returned", "a stop", "a released on main"])
    }

    // MARK: - More than one tone

    func testANewToneCutsOffTheOneBeforeItBeforeItStarts() {
        let keeper = makeKeeper()
        let first = play("a", on: keeper)
        runAllWork()
        let second = play("b", on: keeper)
        XCTAssertNotNil(first(), "replacing a tone doesn't release it")
        runAllWork()
        XCTAssertEqual(log.all, ["a start", "a start returned", "a stop", "b start", "b start returned"])

        fireTimers(settle)
        XCTAssertNil(first())
        XCTAssertNotNil(second(), "only the replaced tone goes")
    }

    func testAToneReplacedBeforeItsStartBeginsNeverStarts() {
        let keeper = makeKeeper()
        let first = play("a", on: keeper)
        _ = play("b", on: keeper)
        XCTAssertNil(first(), "it never touched the audio system, so there is nothing to wait for")
        runAllWork()
        XCTAssertEqual(log.all, ["a released on main", "b start", "b start returned"])
    }

    func testToneEndsArrivingOutOfOrderEachReleaseOnlyTheirOwnTone() {
        let keeper = makeKeeper()
        let first = play("a", on: keeper)
        runAllWork()
        let second = play("b", on: keeper)
        runAllWork()

        // b's end comes first, then the finish a had on its way when it was stopped.
        second()?.onEnd?(.finished)
        first()?.onEnd?(.finished)
        XCTAssertEqual(work.count, 1, "a was already stopped")
        runAllWork()
        XCTAssertNotNil(first())
        XCTAssertNotNil(second())

        // Their settle times run out in the other order as well.
        timers.removeAll { $0.delay == overdue }
        XCTAssertEqual(timers.count, 2)
        timers.removeLast().action()
        XCTAssertNil(second())
        XCTAssertNotNil(first(), "b's release leaves a alone")
        fireTimers(settle)
        XCTAssertNil(first())
        XCTAssertEqual(keeper.heldCount, 0)
    }

    func testAStartThatNeverReturnsHoldsOnlyItselfAndTheNewestTone() async {
        let keeper = TonePlayerKeeper(timer: { [weak self] in self?.timers.append(($0, $1)) })
        let stuck = DispatchSemaphore(value: 0)
        let sound = FakeSound("stuck", log)
        sound.whileStarting = { stuck.wait() }
        keeper.play(sound)
        let began = await waitUntil { log.all.contains("stuck start") }
        XCTAssertTrue(began)

        for index in 0..<200 { _ = play("\(index)", on: keeper) }
        XCTAssertEqual(keeper.heldCount, 2)

        stuck.signal()
        let caughtUp = await waitUntil { log.all.contains("199 start returned") }
        XCTAssertTrue(caughtUp)
        XCTAssertEqual(log.all.filter { $0.hasSuffix(" start") }, ["stuck start", "199 start"])
        XCTAssertEqual(keeper.heldCount, 2)
    }

    // MARK: - On the real queue

    /// A keeper on its real queue, with the waits cut to a fiftieth.
    private func makeRealQueueKeeper() -> TonePlayerKeeper {
        TonePlayerKeeper(timer: { delay, action in TonePlayerKeeper.mainTimer(delay / 50, action) })
    }

    func testAToneReplacedWhileItIsStartingOutlivesTheStartAndIsReleasedOnMain() async {
        let keeper = makeRealQueueKeeper()
        let letStartReturn = DispatchSemaphore(value: 0)
        weak var first: FakeSound?
        do {
            let sound = FakeSound("a", log)
            sound.whileStarting = { letStartReturn.wait() }
            first = sound
            keeper.play(sound)
        }
        let began = await waitUntil { log.all.contains("a start") }
        XCTAssertTrue(began)

        _ = play("b", on: keeper)
        try? await Task.sleep(nanoseconds: 100_000_000)   // well past the shortened settle time
        XCTAssertNotNil(first, "released while its start was still running")
        XCTAssertEqual(log.all, ["a start"], "b starts after a's start returns and a is stopped")

        letStartReturn.signal()
        let released = await waitUntil { keeper.heldCount == 0 }
        XCTAssertTrue(released)
        XCTAssertEqual(Array(log.all.prefix(4)), ["a start", "a start returned", "a stop", "b start"])
        XCTAssertTrue(log.all.contains("a released on main"))
        XCTAssertTrue(log.all.contains("b released on main"))
    }

    func testRapidTonesStartOneAtATimeAndAreAllReleasedOnMain() async {
        let keeper = makeRealQueueKeeper()
        let offMain = Log()
        for index in 0..<60 {
            let sound = FakeSound("\(index)", log)
            sound.startResult = index % 7 != 0
            sound.whileStarting = {
                if Thread.isMainThread { offMain.add("started on main") }
                usleep(1_000)
            }
            keeper.play(sound)
            if index % 3 == 0 { try? await Task.sleep(nanoseconds: 2_000_000) }
        }
        let released = await waitUntil { keeper.heldCount == 0 && log.all.filter { $0.contains("released") }.count == 60 }
        XCTAssertTrue(released, "\(keeper.heldCount) still held")
        XCTAssertEqual(offMain.all, [])
        XCTAssertFalse(log.all.contains { $0.hasSuffix("off main") })

        let calls = log.all.filter { !$0.contains("released") }
        for (index, call) in calls.enumerated() where call.hasSuffix(" start") {
            XCTAssertEqual(calls[index + 1], call + " returned", "another call ran during this start")
        }
        XCTAssertTrue(calls.contains("59 start"), "the newest tone always starts")
    }

    /// Short tones on the real player, over each other and around their own ends. A pass doesn't
    /// prove the crash is fixed: it needs a callback to land in a window a few instructions wide.
    func testRealPlayersOverlappingAndEndingAreAllReleased() async throws {
        func silence(_ seconds: Double) -> Data {
            TextToSpeechService.wavData(samples: .init(repeating: 0, count: Int(44_100 * seconds)),
                                        sampleRate: 44_100)
        }
        let probe = try TonePlayer(data: silence(0.02), volume: 0)
        let keeper = TonePlayerKeeper()
        keeper.play(probe)
        let reportEnd = probe.onEnd
        var finished = false
        probe.onEnd = { finished = finished || $0 == .finished; reportEnd?($0) }
        let hasAudio = await waitUntil(4) { finished }
        try XCTSkipUnless(hasAudio, "this simulator plays no audio")

        for index in 0..<120 {
            keeper.play(try TonePlayer(data: silence([0.005, 0.02, 0.045][index % 3]), volume: 0))
            try await Task.sleep(nanoseconds: UInt64([0, 5, 20, 60][index % 4]) * 1_000_000)
        }
        let released = await waitUntil(15) { keeper.heldCount == 0 }
        XCTAssertTrue(released, "\(keeper.heldCount) still held")
    }

    // MARK: - The service

    private final class HeldSynthesizer: SpeechSynthesizing {
        weak var delegate: (any AVSpeechSynthesizerDelegate)?
        var utterance: AVSpeechUtterance?
        var stops = 0
        func speak(_ utterance: AVSpeechUtterance) { self.utterance = utterance }
        func stopSpeaking(at boundary: AVSpeechBoundary) -> Bool { stops += 1; return true }
    }

    func testToneCallbacksNeverEndOrResumeSpeech() async throws {
        let synthesizer = HeldSynthesizer()
        let service = TextToSpeechService(synthesizerFactory: { synthesizer })
        service.synthesizerHealthTiming = .init(startTimeout: 60, boundarySilence: 60, slack: 60, pollInterval: 1)
        var tones: [TonePlayer] = []
        service.makeTone = { data, _ in
            let tone = try TonePlayer(data: data, volume: 0)
            tones.append(tone)
            return tone
        }
        service.isSpeaking = true
        var outcome: SpeechDeliveryOutcome?
        let speaking = Task { outcome = await service.speakWithSystemVoiceForTesting("Checking the flame sensor.") }
        let spoke = await waitUntil { synthesizer.utterance != nil }
        XCTAssertTrue(spoke)

        service.playPhotoTone()
        service.playAcknowledgmentTone()
        service.playDisconnectTone()
        service.playTone(frequency: 440, duration: 0.02)
        XCTAssertEqual(tones.count, 4)
        let player = try AVAudioPlayer(data: TextToSpeechService.wavData(samples: [0], sampleRate: 8_000))
        for tone in tones {
            tone.audioPlayerDidFinishPlaying(player, successfully: true)
            tone.audioPlayerDidFinishPlaying(player, successfully: false)
            tone.audioPlayerDecodeErrorDidOccur(player, error: nil)
        }
        try await Task.sleep(nanoseconds: 100_000_000)

        XCTAssertNil(outcome, "a tone ended the reply")
        XCTAssertTrue(service.isSpeaking)
        XCTAssertEqual(synthesizer.stops, 0)

        let utterance = try XCTUnwrap(synthesizer.utterance)
        service.speechSynthesizer(AVSpeechSynthesizer(), didFinish: utterance)
        await speaking.value
        XCTAssertEqual(outcome, .completed, "only the reply's own callback ends it")
    }

    func testStoppingSpeechLeavesTonesAlone() async {
        let service = TextToSpeechService()
        let log = self.log
        service.makeTone = { _, _ in FakeSound("tone", log) }
        service.playTone(frequency: 440, duration: 0.1)
        let started = await waitUntil { log.all.contains("tone start returned") }
        XCTAssertTrue(started)
        service.stopSpeaking()
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(log.all, ["tone start", "tone start returned"])
    }

    func testEachCueKeepsItsLengthVolumeAndFallback() throws {
        struct Broken: Error {}
        let service = TextToSpeechService()
        let log = self.log
        var made: [(seconds: Double, volume: Float)] = []
        var failures = 0
        service.makeTone = { data, volume in
            if failures > 0 { failures -= 1; throw Broken() }
            made.append((Double(data.count - 44) / 2 / 44_100, volume))
            return FakeSound("tone", log)
        }

        service.playPhotoTone()
        service.playDisconnectTone()
        service.playTone(frequency: 440, duration: 0.3)
        service.playAcknowledgmentTone()
        service.playLifecycleEarcon(.done)
        failures = 1
        service.playDisconnectTone()          // falls back to a single note
        failures = 1
        service.playAcknowledgmentTone()      // falls back to its first note

        let start = ListeningCuePolicy.start
        let expected: [(seconds: Double, volume: Float)] = [
            (0.12, 0.45), (0.24, 0.7), (0.3, 0.7), (start.map(\.end).max() ?? 0, 0.7),
            (QuietDoneCue.notes.map(\.end).max() ?? 0, QuietDoneCue.volume),
            (0.15, 0.7), (start[0].duration, 0.7),
        ]
        XCTAssertEqual(made.count, expected.count)
        for (cue, want) in zip(made, expected) {
            XCTAssertEqual(cue.seconds, want.seconds, accuracy: 0.001)
            XCTAssertEqual(cue.volume, want.volume)
        }
    }
}
