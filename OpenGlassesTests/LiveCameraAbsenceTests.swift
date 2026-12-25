import XCTest
@testable import OpenGlasses

/// Why a live session has no pictures: one reason, said to the wearer and to the model alike, and
/// the model's instructions kept true as the camera comes and goes.
@MainActor
final class LiveCameraAbsenceTests: XCTestCase {

    private let notice = "Open the glasses and try again."
    private var every: [LiveCameraAbsence] {
        [.audioOnlyMode, .modelTakesNoPictures, .startFailed(notice: notice), .startFailedWithoutNotice,
         .paused, .stopped, .pausedForFaceBlur, .stoppedWhileAway]
    }
    private var savedAudioOnly = false

    override func setUp() {
        super.setUp()
        savedAudioOnly = Config.audioOnlyMode
        Config.setAudioOnlyMode(false)
    }

    override func tearDown() {
        Config.setAudioOnlyMode(savedAudioOnly)
        super.tearDown()
    }

    // MARK: - Which reason

    private func reason(modelTakesPictures: Bool = true, audioOnly: Bool = false, hadPictures: Bool = false,
                        phase: CameraReadiness.Phase? = .stopped, notice: String? = nil) -> LiveCameraAbsence {
        LiveCameraAbsence.current(modelTakesPictures: modelTakesPictures, audioOnly: audioOnly,
                                  hadPictures: hadPictures, phase: phase, notice: notice)
    }

    func testEachReason() {
        XCTAssertEqual(reason(audioOnly: true, notice: notice), .audioOnlyMode)
        XCTAssertEqual(reason(modelTakesPictures: false, audioOnly: true), .modelTakesNoPictures,
                       "turning Audio-Only Mode off would not help a model that takes no pictures")
        XCTAssertEqual(reason(notice: notice), .startFailed(notice: notice))
        XCTAssertEqual(reason(), .startFailedWithoutNotice)
        XCTAssertEqual(reason(notice: ""), .startFailedWithoutNotice)
        XCTAssertEqual(reason(hadPictures: true, phase: .paused), .paused)
        XCTAssertEqual(reason(hadPictures: true, phase: .framesUnavailable), .stopped)
    }

    // MARK: - Wording

    func testBothLinesSayThingsPlainly() {
        for absence in every {
            for line in [absence.wearerLine, absence.modelSentence] {
                XCTAssertFalse(line.isEmpty)
                let lower = line.lowercased()
                for banned in ["beta", "experimental", "coming soon", "not yet", "designed to", "still connecting"] {
                    XCTAssertFalse(lower.contains(banned), "\(absence): \(line)")
                }
            }
        }
    }

    func testTheWearerIsToldWhereAudioOnlyModeIs() {
        let line = LiveCameraAbsence.audioOnlyMode.wearerLine
        XCTAssertTrue(line.contains("Audio-Only Mode"))
        XCTAssertTrue(line.contains(SettingsHub.path(to: .devices)))
        XCTAssertTrue(line.contains("Hardware & Privacy"))
    }

    func testTheCameraServicesNoticeIsPassedOnAsItIs() {
        XCTAssertEqual(LiveCameraAbsence.startFailed(notice: notice).wearerLine, notice)
        XCTAssertTrue(LiveCameraAbsence.startFailed(notice: notice).modelSentence.contains(notice))
    }

    func testTheInstructionCarriesTheReasonAndNeverPromisesWaitingHelps() {
        for absence in every {
            let instruction = LiveCameraFailureInstruction.unavailable(absence)
            XCTAssertTrue(instruction.contains(absence.modelSentence), "\(absence)")
            XCTAssertTrue(instruction.contains("promise that waiting will fix it"), "\(absence)")
            XCTAssertEqual(instruction.contains("You have not received any camera images."), !absence.isMidSession)
        }
    }

    // MARK: - What the session's instructions say

    private func manager(_ profile: RealtimeProtocolProfile) -> RealtimeSessionManager {
        let manager = RealtimeSessionManager()
        manager.useModelForTesting(RealtimeModelConfig(
            id: "test", name: "Test", providerID: "test", profileID: profile.rawValue,
            endpoint: "wss://gateway.example/realtime", apiKey: "k", model: "m", voice: "v"))
        return manager
    }

    func testTheSessionNamesItsOwnReason() {
        let failed = manager(.openAIRealtimeV1)
        failed.cameraFailureNotice = { "Open the glasses and try again." }
        XCTAssertEqual(failed.cameraAbsence, .startFailed(notice: notice))
        XCTAssertTrue(failed.systemInstructionForTesting().contains(notice))

        XCTAssertEqual(manager(.qwenAudioV1).cameraAbsence, .modelTakesNoPictures)

        Config.setAudioOnlyMode(true)
        let audioOnly = manager(.openAIRealtimeV1)
        XCTAssertEqual(audioOnly.cameraAbsence, .audioOnlyMode)
        XCTAssertTrue(audioOnly.systemInstructionForTesting().contains(LiveCameraAbsence.audioOnlyMode.wearerLine))
    }

    func testTheInstructionsFollowTheCameraBothWays() {
        let session = manager(.openAIRealtimeV1)
        session.isCameraStreaming = true
        XCTAssertNil(session.cameraAbsence)
        XCTAssertFalse(session.systemInstructionForTesting().contains("Never guess what the user is looking at"))

        session.isCameraStreaming = false
        XCTAssertEqual(session.cameraAbsence, .stopped)
        XCTAssertTrue(session.systemInstructionForTesting().contains("You are not receiving camera images now."))
    }

    // MARK: - Losing the pictures

    func testAGapCountsOnlyOnceItHasLasted() {
        var watch = LiveCameraWatch()
        let start = Date(timeIntervalSince1970: 1_000)
        XCTAssertFalse(watch.hasLostPictures(phase: .framesUnavailable, now: start))
        XCTAssertFalse(watch.hasLostPictures(phase: .framesUnavailable, now: start.addingTimeInterval(2)))
        XCTAssertTrue(watch.hasLostPictures(phase: .framesUnavailable, now: start.addingTimeInterval(3)))
    }

    func testAPictureOrARecoveringCameraEndsTheGap() {
        var watch = LiveCameraWatch()
        let start = Date(timeIntervalSince1970: 1_000)
        _ = watch.hasLostPictures(phase: .paused, now: start)
        watch.notePicture()
        XCTAssertFalse(watch.hasLostPictures(phase: .paused, now: start.addingTimeInterval(3)))
        XCTAssertFalse(watch.hasLostPictures(phase: .connecting, now: start.addingTimeInterval(9)))
        XCTAssertFalse(watch.hasLostPictures(phase: .paused, now: start.addingTimeInterval(10)))
        XCTAssertFalse(watch.hasLostPictures(phase: nil, now: start.addingTimeInterval(60)))
    }

    // MARK: - Refreshing the model

    private func isDue(told: Bool, has: Bool, active: Bool = true, ready: Bool = true, busy: Bool = false) -> Bool {
        LiveInstructionRefreshPolicy.isDue(toldItHasPictures: told, hasPictures: has, sessionActive: active,
                                           connectionReady: ready, busy: busy)
    }

    func testOneRefreshPerChangeInEachDirection() {
        var told = false
        var refreshes = 0
        for has in [false, true, true, true, false, false, true, true] where isDue(told: told, has: has) {
            told = has
            refreshes += 1
        }
        XCTAssertEqual(refreshes, 3)
    }

    func testARefreshWaitsForAQuietConnectedSession() {
        XCTAssertTrue(isDue(told: true, has: false))
        XCTAssertFalse(isDue(told: true, has: false, active: false))
        XCTAssertFalse(isDue(told: true, has: false, ready: false))
        XCTAssertFalse(isDue(told: true, has: false, busy: true))
    }
}

/// Which live engine a request that names none starts.
final class LiveTargetModeTests: XCTestCase {
    func testTheSelectedLiveEngineIsTheTarget() {
        XCTAssertEqual(AppMode.geminiLive.liveTarget, .geminiLive)
        XCTAssertEqual(AppMode.openaiRealtime.liveTarget, .openaiRealtime)
        XCTAssertEqual(AppMode.openaiCompatibleRealtime.liveTarget, .openaiCompatibleRealtime)
    }

    func testDirectModeStartsGeminiLive() {
        XCTAssertEqual(AppMode.direct.liveTarget, .geminiLive)
    }

    /// An action that names no engine asks for the selected one.
    func testThePresetActionsNameNoEngine() throws {
        for path in ["App/Intents/LiveAIModeIntents.swift", "App/Intents/RunGlassesActionIntent.swift"] {
            let file = try XCTUnwrap(SourceTree.appSource(path))
            XCTAssertFalse(file.text.contains("LiveSession(.geminiLive"), path)
            XCTAssertTrue(file.text.contains("liveTargetMode"), path)
        }
    }
}
