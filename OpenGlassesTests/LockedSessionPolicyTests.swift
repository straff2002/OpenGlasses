import XCTest
@testable import OpenGlasses

/// Plan OT P0: what a live conversation does about its pictures while the app is not in front, and
/// what the wearer, the model and the support report are told.
@MainActor
final class LockedSessionPolicyTests: XCTestCase {

    private typealias Policy = LockedSessionPolicy
    private typealias Presence = StreamEndRecoveryPolicy.Presence
    private let start = Date(timeIntervalSince1970: 1_000)

    private func reading(_ presence: Presence = .locked, _ phase: CameraReadiness.Phase? = .ready,
                         wanted: Bool = true, blurOn: Bool = false, blurCanRun: Bool = true) -> Policy.Reading {
        Policy.Reading(presence: presence, phase: phase, cameraWanted: wanted, blurOn: blurOn, blurCanRun: blurCanRun)
    }

    private var parked: Policy.Reading { reading(.locked, .stopped) }
    private var blurred: Policy.Reading { reading(.locked, .ready, blurOn: true, blurCanRun: false) }

    /// Follow `reading` until it has lasted long enough to count, from `offset` seconds in.
    private func settle(_ watch: inout LockedSessionWatch, _ reading: Policy.Reading, at offset: TimeInterval = 0) {
        watch.follow(reading, now: start.addingTimeInterval(offset))
        watch.follow(reading, now: start.addingTimeInterval(offset + LiveCameraWatch.settle))
    }

    // MARK: - The policy

    /// Every app state, camera phase and blur state, against the rule written out.
    func testTheCauseForEveryCombination() {
        let presences: [Presence] = [.foreground, .background, .locked]
        var checked = 0
        for presence in presences {
            for phase in CameraReadiness.Phase.allCases {
                for blurOn in [false, true] {
                    for blurCanRun in [false, true] {
                        let blurStops = blurOn && !blurCanRun
                        let expected: Policy.Cause?
                        switch phase {
                        case .paused, .stopping:
                            expected = nil
                        case .stopped:
                            if presence == .foreground {
                                expected = nil
                            } else {
                                expected = blurStops ? .blurUnavailable : .cameraParked
                            }
                        case .connecting, .awaitingFirstFrame, .ready, .framesUnavailable, .decodingStalled:
                            expected = blurStops ? .blurUnavailable : nil
                        }
                        let asked = reading(presence, phase, blurOn: blurOn, blurCanRun: blurCanRun)
                        XCTAssertEqual(Policy.cause(for: asked), expected, "\(asked)")
                        XCTAssertNil(Policy.cause(for: reading(presence, phase, wanted: false, blurOn: blurOn,
                                                               blurCanRun: blurCanRun)), "\(asked)")
                        checked += 1
                    }
                }
            }
        }
        XCTAssertEqual(checked, 3 * 8 * 4)
        XCTAssertNil(Policy.cause(for: reading(.locked, nil, blurOn: true, blurCanRun: false)))
    }

    func testNoPictureIsOfferedWhileTheBlurIsOnAndCannotRun() {
        XCTAssertFalse(Policy.sendsFrames(blurOn: true, blurCanRun: false))
        XCTAssertTrue(Policy.sendsFrames(blurOn: true, blurCanRun: true))
        XCTAssertTrue(Policy.sendsFrames(blurOn: false, blurCanRun: false))
        XCTAssertTrue(Policy.sendsFrames(blurOn: false, blurCanRun: true))
    }

    func testALineWaitsForQuietAndIsDroppedOnceUntrue() {
        XCTAssertEqual(Policy.delivery(stillOwed: true, route: .init(), sessionQuiet: true), .play)
        XCTAssertEqual(Policy.delivery(stillOwed: true, route: .init(), sessionQuiet: false), .wait)
        XCTAssertEqual(Policy.delivery(stillOwed: true, route: .init(assistantSpeaking: true), sessionQuiet: true), .wait)
        XCTAssertEqual(Policy.delivery(stillOwed: true, route: .init(voiceOverAnnouncing: true), sessionQuiet: true), .wait)
        XCTAssertEqual(Policy.delivery(stillOwed: false, route: .init(), sessionQuiet: false), .drop)
    }

    // MARK: - What one session says

    func testAShortAbsenceSaysNothing() {
        var watch = LockedSessionWatch()
        watch.follow(blurred, now: start)
        watch.follow(blurred, now: start.addingTimeInterval(2))
        XCTAssertNil(watch.cause)
        watch.follow(reading(.foreground), now: start.addingTimeInterval(2.5))
        watch.follow(blurred, now: start.addingTimeInterval(4))
        XCTAssertNil(watch.cause, "each absence is timed from its own start")
        watch.notePicture()
        XCTAssertNil(watch.owed)
    }

    func testEachCauseIsSaidOncePerSession() {
        for (asked, cause) in [(parked, Policy.Cause.cameraParked), (blurred, Policy.Cause.blurUnavailable)] {
            var watch = LockedSessionWatch()
            settle(&watch, asked)
            XCTAssertEqual(watch.cause, cause)
            XCTAssertEqual(watch.takeNewlyOwed(), .lost(cause))
            XCTAssertNil(watch.takeNewlyOwed(), "handed over once")
            XCTAssertEqual(watch.owed, .lost(cause), "still owed until it is heard")
            watch.noteSpoken(.lost(cause), heard: true)
            XCTAssertNil(watch.owed)

            watch.notePicture()
            XCTAssertNil(watch.cause)
            watch.noteSpoken(.back, heard: true)

            settle(&watch, asked, at: 60)
            XCTAssertEqual(watch.cause, cause, "the model is still told")
            XCTAssertNil(watch.owed, "the wearer already was")
        }
    }

    func testTheOtherCauseIsStillSaid() {
        var watch = LockedSessionWatch()
        settle(&watch, parked)
        watch.noteSpoken(.lost(.cameraParked), heard: true)
        settle(&watch, blurred, at: 10)
        XCTAssertEqual(watch.takeNewlyOwed(), .lost(.blurUnavailable))
    }

    func testTheReturnIsSaidOnceAndOnlyAfterSomethingWasHeard() {
        var watch = LockedSessionWatch()
        settle(&watch, parked)
        watch.noteSpoken(.lost(.cameraParked), heard: true)
        watch.follow(reading(.foreground, .connecting), now: start.addingTimeInterval(10))
        XCTAssertNil(watch.owed, "the camera is only on its way")
        XCTAssertEqual(watch.cause, .cameraParked)
        watch.notePicture()
        XCTAssertEqual(watch.takeNewlyOwed(), .back)
        watch.notePicture()
        XCTAssertNil(watch.takeNewlyOwed(), "not again for the next picture")
        watch.noteSpoken(.back, heard: true)
        watch.notePicture()
        XCTAssertNil(watch.owed)

        // The second time nothing was said on the way out.
        settle(&watch, parked, at: 60)
        watch.notePicture()
        XCTAssertNil(watch.owed)
    }

    func testALineNobodyHeardIsNotUndoneAndCanBeSaidNextTime() {
        var watch = LockedSessionWatch()
        settle(&watch, parked)
        watch.noteSpoken(.lost(.cameraParked), heard: false)
        XCTAssertNil(watch.owed)
        watch.notePicture()
        XCTAssertNil(watch.owed)
        settle(&watch, parked, at: 60)
        XCTAssertEqual(watch.owed, .lost(.cameraParked))
    }

    func testOpeningTheAppDropsALineStillWaiting() {
        var watch = LockedSessionWatch()
        settle(&watch, parked)
        watch.follow(reading(.foreground, .connecting), now: start.addingTimeInterval(4))
        XCTAssertNil(watch.owed)
        watch.follow(parked, now: start.addingTimeInterval(5))
        XCTAssertEqual(watch.takeNewlyOwed(), .lost(.cameraParked), "locked again before the camera came back")
    }

    func testACameraThatDoesNotComeBackBecomesAnOrdinaryStop() {
        var watch = LockedSessionWatch()
        settle(&watch, parked)
        settle(&watch, reading(.foreground, .stopped), at: 10)
        XCTAssertNil(watch.cause)
    }

    // MARK: - The session

    private func liveSession() -> RealtimeSessionManager {
        let manager = RealtimeSessionManager()
        manager.useModelForTesting(RealtimeModelConfig(
            id: "test", name: "Test", providerID: "test", profileID: RealtimeProtocolProfile.openAIRealtimeV1.rawValue,
            endpoint: "wss://gateway.example/realtime", apiKey: "k", model: "m", voice: "v"))
        return manager
    }

    func testTheInstructionsNameTheCause() {
        let savedAudioOnly = Config.audioOnlyMode
        Config.setAudioOnlyMode(false)
        defer { Config.setAudioOnlyMode(savedAudioOnly) }
        for (asked, cause) in [(parked, Policy.Cause.cameraParked), (blurred, Policy.Cause.blurUnavailable)] {
            let session = liveSession()
            var lines: [LockedSessionWatch.Line] = []
            session.lockedSession = { asked }
            session.onLockedLine = { lines.append($0) }

            session.followLockedSession(now: start)
            session.followLockedSession(now: start.addingTimeInterval(3))
            XCTAssertEqual(lines, [], "a session that never had pictures has none to lose")

            session.isCameraStreaming = true
            for second in 10...16 { session.followLockedSession(now: start.addingTimeInterval(TimeInterval(second))) }
            XCTAssertFalse(session.isCameraStreaming)
            XCTAssertEqual(session.cameraAbsence, cause.absence)
            XCTAssertTrue(session.systemInstructionForTesting().contains(cause.absence.modelSentence))
            XCTAssertEqual(lines, [.lost(cause)])

            session.isCameraStreaming = true
            XCTAssertFalse(session.systemInstructionForTesting().contains(cause.absence.modelSentence))
        }
    }

    func testANewReasonRefreshesTheModelOnce() {
        func isDue(told: Bool, has: Bool, reasonChanged: Bool) -> Bool {
            LiveInstructionRefreshPolicy.isDue(toldItHasPictures: told, hasPictures: has, sessionActive: true,
                                               connectionReady: true, busy: false, reasonChanged: reasonChanged)
        }
        XCTAssertTrue(isDue(told: false, has: false, reasonChanged: true))
        XCTAssertFalse(isDue(told: false, has: false, reasonChanged: false))
        XCTAssertFalse(isDue(told: true, has: true, reasonChanged: true), "with pictures there is no reason to give")
        XCTAssertTrue(isDue(told: false, has: true, reasonChanged: true))
    }

    // MARK: - Wording

    func testTheWearersLinesSayWhatHappensAndWhatToDo() {
        for cause in Policy.Cause.allCases {
            let line = LockedSessionWatch.Line.lost(cause).wearerLine
            XCTAssertTrue(line.contains("We can keep talking."), line)
            XCTAssertTrue(line.contains("Open the app"), line)
            XCTAssertTrue(cause.absence.isMidSession)
            XCTAssertTrue(cause.absence.isFailure)
            XCTAssertTrue(cause.absence.modelSentence.contains(line))
        }
        XCTAssertTrue(LockedSessionPolicy.Cause.blurUnavailable.absence.modelSentence.contains("faces cannot be blurred"))
        XCTAssertTrue(LockedSessionPolicy.Cause.cameraParked.absence.modelSentence.contains("phone was locked"))
        XCTAssertFalse(LockedSessionWatch.Line.back.wearerLine.isEmpty)
    }

    // MARK: - The support report

    func testTheReportLine() {
        let ledger = LockedSessionLedger()
        XCTAssertEqual(LockedSessionLedger.line(for: ledger.record),
                       "Camera while the phone was locked: no stream has ended · 0 live pictures sent while locked")
        for presence: Presence? in [.foreground, .background, nil] { ledger.notePictureSent(presence) }
        XCTAssertEqual(ledger.record.picturesSentWhileLocked, 0)
        ledger.notePictureSent(.locked)
        ledger.noteStreamEnded(.locked)
        XCTAssertEqual(LockedSessionLedger.line(for: ledger.record),
                       "Camera while the phone was locked: the last stream ended with the phone locked · 1 live picture sent while locked")
        ledger.noteStreamEnded(.background)
        XCTAssertTrue(LockedSessionLedger.line(for: ledger.record).contains("ended with the app in the background"))
        ledger.noteStreamEnded(.foreground)
        XCTAssertTrue(LockedSessionLedger.line(for: ledger.record).contains("ended with the app in front"))
    }

    // MARK: - The send path, read from the source

    /// Every picture offered to a live session goes through `liveSessionFrame`, which asks the
    /// policy and then takes the blur's `nil`, never its opaque stand-in.
    func testEveryLiveSessionPictureGoesThroughThePolicy() throws {
        let app = try XCTUnwrap(SourceTree.appSource("App/OpenGlassesApp.swift")).text
        func count(_ needle: String) -> Int { app.components(separatedBy: needle).count - 1 }

        XCTAssertEqual(count("submitVideoFrame("), 2)
        XCTAssertEqual(count("submitVideoFrame(outbound)"), 2)
        XCTAssertEqual(count("guard let outbound = self.liveSessionFrame(image)"), 1)
        XCTAssertEqual(count("onRequestVideoFrame = "), 2)
        XCTAssertEqual(count("return self.liveSessionFrame(live)"), 2)

        let body = try XCTUnwrap(app.components(separatedBy: "private func liveSessionFrame(").dropFirst().first)
            .components(separatedBy: "\n    }\n")[0]
        XCTAssertTrue(body.contains("LockedSessionPolicy.sendsFrames("))
        XCTAssertTrue(body.contains("filteredOrUnavailable(image, for: .liveSession)"))

        for file in SourceTree.appSources() {
            for opaque in [".filtered(image, for: .liveSession)", ".filtered(live, for: .liveSession)",
                           ".filtered(frame, for: .pinnedFrame)"] {
                XCTAssertFalse(file.text.contains(opaque), "\(file.path): \(opaque)")
            }
        }
    }
}
