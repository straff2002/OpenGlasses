import XCTest
@testable import OpenGlasses

/// One watch mode in one live session, run against a scripted engine (Plan OR P1).
final class WatchSessionDriverTests: XCTestCase {

    private typealias Effect = WatchSessionDriver.Effect
    private typealias Session = UnaskedSpeechGate.Session

    /// Two views far apart.
    private let room: UInt64 = 0
    private let street: UInt64 = 0xFFFF_FFFF

    private let open = Session()
    private let nothing = WatchModeInstructions.nothing

    /// The engine's side of a session: one frame and one look a second, and every question
    /// answered half a second later by `engine`. Returns what the session was told to do, by second.
    private func run(_ driver: inout WatchSessionDriver, view: UInt64, from: Int, to: Int,
                     session: Session? = nil,
                     engine: (WatchCue) -> String? = { _ in "NOTHING" }) -> [(at: Int, effect: Effect)] {
        var log: [(at: Int, effect: Effect)] = []
        for second in from...to {
            let now = TimeInterval(second)
            driver.frame(hash: view, at: now)
            for effect in driver.tick(at: now, session: session ?? open) {
                log.append((second, effect))
                guard case .ask(let cue) = effect, let reply = engine(cue) else { continue }
                for answered in driver.cueAnswered(reply, wearerSpeaking: false, at: now + 0.5) {
                    log.append((second, answered))
                }
            }
        }
        return log
    }

    private func asks(_ log: [(at: Int, effect: Effect)]) -> [Int] {
        log.compactMap { entry in
            if case .ask = entry.effect { return entry.at }
            return nil
        }
    }

    private func said(_ log: [(at: Int, effect: Effect)]) -> [String] {
        log.compactMap { entry in
            if case .say(let line) = entry.effect { return line }
            return nil
        }
    }

    private func target(_ raw: String) -> String {
        guard case .thing(let target) = ObjectSearchTarget.screen(raw) else {
            XCTFail("\(raw) should be a thing")
            return raw
        }
        return target
    }

    // MARK: - Observation, asked

    func testASettledViewIsAskedAboutOnceAndNothingIsSaidForNothing() {
        var driver = WatchSessionDriver(mode: .observation, drive: .asked)
        let log = run(&driver, view: room, from: 0, to: 20)
        XCTAssertEqual(asks(log), [1])
        XCTAssertEqual(log.count, 1, "NOTHING is not a line")
        XCTAssertFalse(driver.isAwaitingAnswer)
    }

    func testAChangedViewIsAskedAboutAndTheAnswerIsSaid() {
        var driver = WatchSessionDriver(mode: .observation, drive: .asked)
        _ = run(&driver, view: room, from: 0, to: 20)
        let log = run(&driver, view: street, from: 21, to: 30) { _ in "A door is ahead on your left." }
        XCTAssertEqual(asks(log), [22])
        XCTAssertEqual(log.last?.effect, .speakLine("A door is ahead on your left."))
        XCTAssertTrue(driver.unaskedLinePlaying)
    }

    func testTheQuestionIsTheModesOwn() {
        var observing = WatchSessionDriver(mode: .observation, drive: .asked)
        XCTAssertEqual(run(&observing, view: room, from: 0, to: 2).first?.effect, .ask(.viewChanged))
        var describing = WatchSessionDriver(mode: .audioDescription, drive: .asked)
        XCTAssertEqual(run(&describing, view: room, from: 0, to: 2).first?.effect, .ask(.describeNow))
    }

    func testNoSecondQuestionWhileOneIsUnanswered() {
        var driver = WatchSessionDriver(mode: .observation, drive: .asked)
        let first = run(&driver, view: room, from: 0, to: 4) { _ in nil }
        XCTAssertEqual(asks(first), [1])
        XCTAssertTrue(driver.isAwaitingAnswer)
        let waiting = run(&driver, view: street, from: 5, to: 15) { _ in nil }
        XCTAssertEqual(asks(waiting), [], "the view changed, but a question is still out")
    }

    func testALostAnswerIsGivenUpAfterTheTimeout() {
        var driver = WatchSessionDriver(mode: .observation, drive: .asked)
        _ = run(&driver, view: room, from: 0, to: 4) { _ in nil }
        let log = run(&driver, view: street, from: 5, to: 20) { _ in nil }
        XCTAssertEqual(asks(log), [16], "15 seconds after the question at 1")
    }

    func testAnAnswerNobodyAskedForIsIgnored() {
        var driver = WatchSessionDriver(mode: .observation, drive: .asked)
        XCTAssertEqual(driver.cueAnswered("A door is ahead.", wearerSpeaking: false, at: 1), [])
        XCTAssertFalse(driver.unaskedLinePlaying)
    }

    func testNothingIsAskedWhileTheWearerIsSpeaking() {
        var driver = WatchSessionDriver(mode: .observation, drive: .asked)
        var speaking = open
        speaking.wearerSpeaking = true
        XCTAssertEqual(asks(run(&driver, view: room, from: 0, to: 10, session: speaking)), [])
    }

    // MARK: - Never over the wearer

    func testTheWearerSpeakingCutsALineNobodyAskedFor() {
        var driver = WatchSessionDriver(mode: .observation, drive: .asked)
        _ = run(&driver, view: room, from: 0, to: 2) { _ in "Stairs go down ahead." }
        XCTAssertEqual(driver.wearerBeganSpeaking(at: 2.5), [.cutSpeech])
        XCTAssertEqual(driver.wearerBeganSpeaking(at: 2.6), [], "it is cut once")
    }

    func testTheWearerSpeakingLeavesAnAnswerTheyAskedForAlone() {
        var driver = WatchSessionDriver(mode: .observation, drive: .asked)
        XCTAssertEqual(driver.wearerBeganSpeaking(at: 1), [])
    }

    func testALineThatHasFinishedIsNotCut() {
        var driver = WatchSessionDriver(mode: .observation, drive: .asked)
        _ = run(&driver, view: room, from: 0, to: 2) { _ in "Stairs go down ahead." }
        driver.assistantFinished()
        XCTAssertEqual(driver.wearerBeganSpeaking(at: 6), [])
    }

    /// The wearer asked something while the question was out and the model has begun its answer.
    /// A line sent now would be refused and left in the conversation, so it is dropped.
    func testAnAnswerThatArrivesWhileTheModelAnswersTheWearerIsDropped() {
        var driver = WatchSessionDriver(mode: .observation, drive: .asked)
        _ = run(&driver, view: room, from: 0, to: 2) { _ in nil }
        XCTAssertTrue(driver.isAwaitingAnswer)
        XCTAssertEqual(driver.cueAnswered("Stairs go down ahead.", wearerSpeaking: false, assistantBusy: true, at: 2.5), [])
        XCTAssertFalse(driver.unaskedLinePlaying)
        XCTAssertFalse(driver.isAwaitingAnswer)
    }

    func testAnAnswerThatArrivesWhileTheWearerSpeaksIsDropped() {
        var driver = WatchSessionDriver(mode: .observation, drive: .asked)
        _ = run(&driver, view: room, from: 0, to: 2) { _ in nil }
        XCTAssertEqual(driver.cueAnswered("Stairs go down ahead.", wearerSpeaking: true, at: 2.5), [])
        XCTAssertFalse(driver.unaskedLinePlaying)
        XCTAssertFalse(driver.isAwaitingAnswer)
    }

    // MARK: - Quiet

    func testQuietCutsTheLineHoldsTheQuestionsAndSaysSoOnceBySound() {
        var driver = WatchSessionDriver(mode: .observation, drive: .asked)
        let effects = driver.wearerSaid("quiet", assistantSpeaking: true, at: 0)
        XCTAssertEqual(effects, [.cutSpeech, .noteForModel(WatchModeInstructions.quietNote), .confirmSound])
        XCTAssertEqual(asks(run(&driver, view: room, from: 1, to: 30)), [])
        XCTAssertEqual(asks(run(&driver, view: street, from: 31, to: 60)), [])
    }

    func testQuietWithNothingBeingSaidCutsNothing() {
        var driver = WatchSessionDriver(mode: .audioDescription, drive: .asked)
        let effects = driver.wearerSaid("Stop, please.", assistantSpeaking: false, at: 0)
        XCTAssertEqual(effects, [.noteForModel(WatchModeInstructions.quietNote), .confirmSound])
    }

    func testCarryOnLetsItSpeakAgain() {
        var driver = WatchSessionDriver(mode: .observation, drive: .asked)
        _ = driver.wearerSaid("quiet", assistantSpeaking: false, at: 0)
        _ = run(&driver, view: room, from: 1, to: 29)
        let effects = driver.wearerSaid("carry on", assistantSpeaking: false, at: 30)
        XCTAssertEqual(effects, [.noteForModel(WatchModeInstructions.resumeNote), .confirmSound])
        XCTAssertEqual(asks(run(&driver, view: room, from: 31, to: 40)), [33], "three seconds after they spoke")
    }

    func testAnAnswerThatArrivesAfterQuietIsDropped() {
        var driver = WatchSessionDriver(mode: .observation, drive: .asked)
        _ = run(&driver, view: room, from: 0, to: 1) { _ in nil }
        _ = driver.wearerSaid("stop", assistantSpeaking: false, at: 1.5)
        XCTAssertEqual(driver.cueAnswered("A step down ahead.", wearerSpeaking: false, at: 2), [])
        XCTAssertFalse(driver.unaskedLinePlaying)
    }

    func testASentenceThatOnlyContainsACommandIsForTheModel() {
        var driver = WatchSessionDriver(mode: .observation, drive: .asked)
        XCTAssertEqual(driver.wearerSaid("Why did the music stop?", assistantSpeaking: true, at: 0), [])
        XCTAssertEqual(asks(run(&driver, view: room, from: 1, to: 10)), [3])
    }

    // MARK: - Silent

    func testSilentAsksNothingAndReadsNoCommands() {
        for drive in [WatchDrive.none, .asked, .engine] {
            var driver = WatchSessionDriver(mode: .silent, drive: drive)
            XCTAssertTrue(run(&driver, view: room, from: 0, to: 30).isEmpty, "\(drive)")
            XCTAssertTrue(run(&driver, view: street, from: 31, to: 60).isEmpty, "\(drive)")
            XCTAssertEqual(driver.wearerSaid("quiet", assistantSpeaking: true, at: 61), [], "\(drive)")
            XCTAssertEqual(driver.wearerSaid("carry on", assistantSpeaking: false, at: 62), [], "\(drive)")
        }
    }

    // MARK: - An engine that speaks by itself

    func testAnEngineThatSpeaksByItselfIsNeverAsked() {
        var driver = WatchSessionDriver(mode: .observation, drive: .engine)
        XCTAssertTrue(run(&driver, view: room, from: 0, to: 20).isEmpty)
        XCTAssertTrue(run(&driver, view: street, from: 21, to: 40).isEmpty)
    }

    func testQuietReachesAnEngineThatSpeaksByItselfAsANote() {
        var driver = WatchSessionDriver(mode: .observation, drive: .engine)
        XCTAssertEqual(driver.wearerSaid("be quiet", assistantSpeaking: true, at: 0),
                       [.cutSpeech, .noteForModel(WatchModeInstructions.quietNote), .confirmSound])
        XCTAssertEqual(driver.wearerSaid("keep going", assistantSpeaking: false, at: 9),
                       [.noteForModel(WatchModeInstructions.resumeNote), .confirmSound])
    }

    func testASearchIsHandedToAnEngineThatSpeaksByItself() {
        var driver = WatchSessionDriver(mode: .findSomething, drive: .engine)
        let keys = target("my keys")
        let started = driver.tool(.find("my keys"), at: 1)
        XCTAssertEqual(started.effects, [.noteForModel(WatchModeInstructions.searchNote(keys))])
        XCTAssertEqual(started.result, WatchSessionTool.Result.looking(keys))
        XCTAssertTrue(run(&driver, view: room, from: 2, to: 400).isEmpty,
                      "the model owns the search: no question, no reminder, no time limit from the phone")
        let stopped = driver.tool(.stopLooking, at: 401)
        XCTAssertEqual(stopped.effects, [.noteForModel(WatchModeInstructions.searchEndedNote)])
        XCTAssertEqual(stopped.result, WatchSessionTool.Result.stopped)
    }

    // MARK: - Find Something, asked

    func testNothingIsAskedBeforeAThingIsNamed() {
        var driver = WatchSessionDriver(mode: .findSomething, drive: .asked)
        XCTAssertTrue(run(&driver, view: room, from: 0, to: 30).isEmpty)
    }

    func testANamedThingIsLookedForAtOnceAndThenEveryFewSeconds() {
        var driver = WatchSessionDriver(mode: .findSomething, drive: .asked)
        let keys = target("my keys")
        let started = driver.tool(.find("my keys"), at: 0)
        XCTAssertEqual(started.effects, [], "the model says it is looking, so the app does not")
        XCTAssertEqual(started.result, WatchSessionTool.Result.looking(keys))
        let log = run(&driver, view: room, from: 1, to: 13)
        XCTAssertEqual(asks(log), [1, 5, 9, 13])
        XCTAssertEqual(log.first?.effect, .ask(.lookFor(keys)))
    }

    func testASightingIsSaidAndEndsTheSearch() {
        var driver = WatchSessionDriver(mode: .findSomething, drive: .asked)
        _ = driver.tool(.find("my keys"), at: 0)
        let log = run(&driver, view: room, from: 1, to: 20) { _ in "Your keys are on the table to your left." }
        XCTAssertEqual(asks(log), [1])
        XCTAssertEqual(log.last?.effect, .speakLine("Your keys are on the table to your left."))
        XCTAssertFalse(driver.search.isLooking)
    }

    func testThatsNotItLooksAgainForTheSameThing() {
        var driver = WatchSessionDriver(mode: .findSomething, drive: .asked)
        let keys = target("my keys")
        _ = driver.tool(.find("my keys"), at: 0)
        _ = run(&driver, view: room, from: 1, to: 5) { _ in "A set of keys is on the table. I am not sure they are yours." }
        let effects = driver.wearerSaid("That's not it.", assistantSpeaking: false, at: 10)
        XCTAssertEqual(effects, [.say(ObjectSearch.Line.looking(keys).text)])
        XCTAssertEqual(driver.search.target, keys)
    }

    func testStillLookingIsSaidEvery45SecondsAndTheSearchEndsAfter5Minutes() {
        var driver = WatchSessionDriver(mode: .findSomething, drive: .asked)
        let keys = target("my keys")
        _ = driver.tool(.find("my keys"), at: 0)
        let log = run(&driver, view: room, from: 1, to: 320)
        let reminders = log.filter { $0.effect == .say(ObjectSearch.Line.stillLooking.text) }.map(\.at)
        XCTAssertEqual(reminders, [45, 90, 135, 180, 225, 270])
        XCTAssertEqual(said(log).last, ObjectSearch.Line.notSeen(keys).text)
        XCTAssertEqual(log.last?.at, 300)
        XCTAssertEqual(asks(log).filter { $0 > 300 }, [], "nothing is asked once the search has ended")
    }

    func testStopLookingByVoiceSaysSo() {
        var driver = WatchSessionDriver(mode: .findSomething, drive: .asked)
        _ = driver.tool(.find("my keys"), at: 0)
        XCTAssertEqual(driver.wearerSaid("never mind", assistantSpeaking: false, at: 5),
                       [.say(ObjectSearch.Line.stopped.text)])
        XCTAssertEqual(asks(run(&driver, view: room, from: 6, to: 30)), [])
    }

    func testStopLookingByToolLeavesTheWordsToTheModel() {
        var driver = WatchSessionDriver(mode: .findSomething, drive: .asked)
        _ = driver.tool(.find("my keys"), at: 0)
        let outcome = driver.tool(.stopLooking, at: 5)
        XCTAssertEqual(outcome.effects, [])
        XCTAssertEqual(outcome.result, WatchSessionTool.Result.stopped)
        XCTAssertFalse(driver.search.isLooking)
    }

    func testIveGotItEndsTheSearchWithASound() {
        var driver = WatchSessionDriver(mode: .findSomething, drive: .asked)
        _ = driver.tool(.find("my keys"), at: 0)
        XCTAssertEqual(driver.wearerSaid("I've got it", assistantSpeaking: false, at: 5), [.confirmSound])
        XCTAssertFalse(driver.search.isLooking)
        XCTAssertEqual(driver.wearerSaid("got it", assistantSpeaking: false, at: 9), [],
                       "with nothing sought it is only a word")
    }

    func testAPersonIsNeverLookedFor() {
        var driver = WatchSessionDriver(mode: .findSomething, drive: .asked)
        for raw in ["my brother", "the man in the red coat", "Sarah"] where ObjectSearchTarget.screen(raw) == .person {
            let outcome = driver.tool(.find(raw), at: 0)
            XCTAssertEqual(outcome.effects, [], raw)
            XCTAssertEqual(outcome.result, WatchSessionTool.Result.noPeople, raw)
            XCTAssertFalse(driver.search.isLooking, raw)
        }
        XCTAssertEqual(ObjectSearchTarget.screen("my brother"), .person)
        XCTAssertTrue(run(&driver, view: room, from: 1, to: 20).isEmpty)
    }

    func testAnEmptyNameAsksWhatToLookFor() {
        var driver = WatchSessionDriver(mode: .findSomething, drive: .asked)
        let outcome = driver.tool(.find("  "), at: 0)
        XCTAssertEqual(outcome.effects, [])
        XCTAssertEqual(outcome.result, WatchSessionTool.Result.askWhat)
    }

    func testQuietEndsASearchWithoutAWord() {
        var driver = WatchSessionDriver(mode: .findSomething, drive: .asked)
        _ = driver.tool(.find("my keys"), at: 0)
        let outcome = driver.tool(.quiet, at: 3)
        XCTAssertEqual(outcome.effects, [])
        XCTAssertEqual(outcome.result, WatchSessionTool.Result.quiet)
        XCTAssertFalse(driver.search.isLooking)
        XCTAssertTrue(run(&driver, view: room, from: 4, to: 60).isEmpty)
    }

    func testNamingAThingAfterQuietIsAskingToBeTold() {
        var driver = WatchSessionDriver(mode: .findSomething, drive: .asked)
        _ = driver.tool(.quiet, at: 0)
        _ = driver.tool(.find("my keys"), at: 1)
        XCTAssertEqual(asks(run(&driver, view: room, from: 2, to: 4)), [2])
    }

    func testCarryOnByToolLetsItSpeakAgain() {
        var driver = WatchSessionDriver(mode: .observation, drive: .asked)
        _ = driver.tool(.quiet, at: 0)
        XCTAssertEqual(asks(run(&driver, view: room, from: 1, to: 10)), [])
        let outcome = driver.tool(.resume, at: 11)
        XCTAssertEqual(outcome.effects, [])
        XCTAssertEqual(outcome.result, WatchSessionTool.Result.resumed)
        XCTAssertEqual(asks(run(&driver, view: room, from: 12, to: 14)), [12])
    }

    // MARK: - Words that are only commands in a search

    func testSearchCommandsAreOnlyWordsInTheOtherModes() {
        for mode in [WatchMode.observation, .audioDescription, .silent] {
            var driver = WatchSessionDriver(mode: mode, drive: .asked)
            for line in ["got it", "never mind", "cancel", "keep looking", "that's not it"] {
                XCTAssertEqual(driver.wearerSaid(line, assistantSpeaking: true, at: 0), [], "\(mode): \(line)")
            }
        }
    }

    func testTheAssistantsNameAroundACommandIsAllowed() {
        var driver = WatchSessionDriver(mode: .observation, drive: .asked)
        XCTAssertEqual(driver.wearerSaid("Avenkin, quiet", names: ["Avenkin"], assistantSpeaking: false, at: 0),
                       [.noteForModel(WatchModeInstructions.quietNote), .confirmSound])
    }

    // MARK: - The camera

    func testLosingTheCameraEndsASearchAndSaysWhy() {
        var driver = WatchSessionDriver(mode: .findSomething, drive: .asked)
        _ = driver.tool(.find("my keys"), at: 0)
        _ = run(&driver, view: room, from: 1, to: 3)
        var dark = open
        dark.cameraOn = false
        let log = run(&driver, view: room, from: 4, to: 20, session: dark)
        XCTAssertEqual(said(log), [ObjectSearch.Line.cantSee.text])
        XCTAssertEqual(asks(log), [])
    }

    func testLosingTheCameraWithNoSearchSaysNothing() {
        for drive in [WatchDrive.asked, .engine, .none] {
            var driver = WatchSessionDriver(mode: .observation, drive: drive)
            _ = run(&driver, view: room, from: 0, to: 3)
            var dark = open
            dark.cameraOn = false
            XCTAssertTrue(run(&driver, view: room, from: 4, to: 20, session: dark).isEmpty, "\(drive)")
        }
    }

    func testTheViewAfterTheCameraReturnsIsANewOne() {
        var driver = WatchSessionDriver(mode: .observation, drive: .asked)
        _ = run(&driver, view: room, from: 0, to: 10)
        var dark = open
        dark.cameraOn = false
        _ = driver.tick(at: 11, session: dark)
        XCTAssertEqual(asks(run(&driver, view: room, from: 12, to: 20)), [13], "the same room, seen afresh")
    }

    // MARK: - Battery and heat

    func testPowerPressureStretchesTheGapsAndCutsTheHour() {
        var driver = WatchSessionDriver(mode: .observation, drive: .asked, powerMultiplier: 2)
        XCTAssertEqual(driver.gate.rules, UnaskedSpeechRules.rules(for: .observation).stretched(by: 2))
        driver.setPowerMultiplier(4)
        XCTAssertEqual(driver.gate.rules, UnaskedSpeechRules.rules(for: .observation).stretched(by: 4))
        driver.setPowerMultiplier(1)
        XCTAssertEqual(driver.gate.rules, UnaskedSpeechRules.rules(for: .observation))
        driver.setPowerMultiplier(0.5)
        XCTAssertEqual(driver.gate.rules, UnaskedSpeechRules.rules(for: .observation), "never faster than full")
    }

    func testASearchLooksLessOftenUnderPowerPressure() {
        var driver = WatchSessionDriver(mode: .findSomething, drive: .asked, powerMultiplier: 2)
        _ = driver.tool(.find("my keys"), at: 0)
        XCTAssertEqual(asks(run(&driver, view: room, from: 1, to: 20)), [1, 9, 17])
    }
}
