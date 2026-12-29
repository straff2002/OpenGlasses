import XCTest
@testable import OpenGlasses

/// Plan OU P0: what every request does, whatever asked and whatever is running.
final class LiveControlTests: XCTestCase {

    private typealias Control = LiveControl

    private static let requests: [LiveControl.Request] = [
        .start, .startMode("reading"), .startMode("observation"), .startMode("nonsense"), .changeMode("reading"),
        .changeMode("standard"), .cameraOn, .cameraOff, .cameraStatus, .end, .ordinaryVoice,
    ]

    /// Every state worth telling apart.
    private static var states: [LiveControl.State] {
        var all: [LiveControl.State] = []
        for phase in LiveControl.Phase.allCases {
            for selected in [true, false] {
                for asleep in [true, false] {
                    for refusal in [nil, "No key."] {
                        for camera: LiveControl.Camera in [.off, .starting, .on, .unavailable("No pictures.")] {
                            for allowed in [true, false] {
                                for sees in [true, false] {
                                    for glasses in [true, false] {
                                        all.append(.init(
                                            liveSelected: selected || phase != .none, phase: phase, asleep: asleep,
                                            liveModeID: "standard", engineRefusal: refusal,
                                            session: .init(modelSees: sees, cameraAvailable: glasses, drive: .none),
                                            camera: camera, cameraAllowed: allowed))
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        return all
    }

    private func answer(_ request: LiveControl.Request, _ source: LiveControl.Source = .voice,
                        _ change: (inout LiveControl.State) -> Void = { _ in }) -> LiveControl.Answer {
        var state = LiveControl.State()
        change(&state)
        return LiveControl.resolve(request, state: state, source: source)
    }

    private func running(_ state: inout LiveControl.State) {
        state.liveSelected = true
        state.phase = .running
    }

    // MARK: - Over every state

    func testOnlyTheScreenCanLeaveTheApp() {
        for state in Self.states {
            for request in Self.requests {
                for source in LiveControl.Source.allCases where !source.isScreen {
                    let effect = LiveControl.resolve(request, state: state, source: source).effect
                    XCTAssertFalse(effect.leavesTheApp, "\(request) from \(source) in \(state)")
                }
            }
        }
    }

    func testARefusalAlwaysSaysWhyAndDoesNothing() {
        for state in Self.states {
            for request in Self.requests {
                for source in LiveControl.Source.allCases {
                    let answer = LiveControl.resolve(request, state: state, source: source)
                    guard answer.isRefusal else { continue }
                    XCTAssertEqual(answer.effect, .none, "\(request)")
                    XCTAssertFalse((answer.line ?? "").isEmpty, "\(request) refused without a word")
                }
            }
        }
    }

    /// Nothing starts over a running conversation, and nothing stops or restarts without one.
    func testEffectsFitWhatIsRunning() {
        for state in Self.states {
            for request in Self.requests {
                switch LiveControl.resolve(request, state: state, source: .voice).effect {
                case .start: XCTAssertEqual(state.phase, .none)
                case .restart, .startCamera, .askForCamera, .stopCamera, .end: XCTAssertNotEqual(state.phase, .none)
                case .switchToOrdinaryVoice: XCTAssertTrue(state.liveSelected)
                case .none: break
                }
            }
        }
    }

    func testNothingStartsWithoutALiveModel() {
        for state in Self.states where state.engineRefusal != nil {
            for request in Self.requests {
                switch LiveControl.resolve(request, state: state, source: .voice).effect {
                case .start, .restart: XCTFail("\(request) started with no live model")
                default: break
                }
            }
        }
    }

    // MARK: - Starting

    func testAStartStartsTheChosenMode() {
        XCTAssertEqual(answer(.start), .init(effect: .start(modeID: nil), line: nil))
        XCTAssertEqual(answer(.startMode("reading")).effect, .start(modeID: "reading"))
        XCTAssertEqual(answer(.startMode("reading")).line,
                       LiveModeStart.allModes.first { $0.id == "reading" }?.name)
    }

    func testAskingAgainIsHarmless() {
        for phase in [LiveControl.Phase.starting, .running] {
            for source in LiveControl.Source.allCases {
                XCTAssertEqual(answer(.start, source) { $0.phase = phase }, .nothing)
                XCTAssertEqual(answer(.startMode("standard"), source) { $0.phase = phase }, .nothing)
                XCTAssertEqual(answer(.changeMode("standard"), source) { $0.phase = phase }, .nothing)
            }
        }
        XCTAssertEqual(answer(.end), .nothing)
        XCTAssertEqual(answer(.ordinaryVoice), .nothing)
    }

    func testAnotherModeRestartsARunningOne() {
        XCTAssertEqual(answer(.changeMode("reading")) { self.running(&$0) }.effect, .restart(modeID: "reading"))
        XCTAssertEqual(answer(.startMode("reading")) { self.running(&$0) }.effect, .restart(modeID: "reading"))
        XCTAssertTrue(answer(.changeMode("reading")).isRefusal, "nothing is running to change")
    }

    func testTheWakePhraseStartsNothingAsleep() {
        XCTAssertEqual(answer(.start, .wakePhrase) { $0.asleep = true }, .nothing)
        XCTAssertEqual(answer(.start, .wakePhrase).effect, .start(modeID: nil))
        for source in LiveControl.Source.allCases where source != .wakePhrase {
            XCTAssertEqual(answer(.start, source) { $0.asleep = true }.effect, .start(modeID: nil),
                           "asking for a conversation wakes the assistant")
        }
    }

    func testNoLiveModelIsSaid() {
        let refused = answer(.start) { $0.engineRefusal = "There's no key." }
        XCTAssertEqual(refused, .refuse("There's no key."))
        XCTAssertEqual(answer(.startMode("reading")) { $0.engineRefusal = "There's no key." }, refused)
    }

    func testAModeThatCantKeepItsPromiseSaysWhy() {
        XCTAssertEqual(answer(.startMode("nonsense")).line, LiveModeStart.Refusal.unknownMode.spoken)
        let blind = answer(.startMode("observation")) { $0.session.modelSees = false }
        XCTAssertTrue(blind.isRefusal)
        let noGlasses = answer(.startMode("observation")) { $0.session.cameraAvailable = false }
        XCTAssertTrue(noGlasses.isRefusal)
        XCTAssertNotEqual(blind.line, noGlasses.line)
    }

    // MARK: - The camera

    func testTheCameraStartsAndStops() {
        XCTAssertEqual(answer(.cameraOn) { self.running(&$0) }.effect, .startCamera)
        for camera: LiveControl.Camera in [.on, .starting, .unavailable("Gone.")] {
            XCTAssertEqual(answer(.cameraOff) { self.running(&$0); $0.camera = camera }.effect, .stopCamera)
        }
        XCTAssertEqual(answer(.cameraOff) { self.running(&$0) }, .init(effect: .none, line: Control.Line.cameraOff))
        XCTAssertEqual(answer(.cameraOn) { self.running(&$0); $0.camera = .on }.effect, .none)
    }

    func testWithoutPermissionOnlyTheScreenAsks() {
        for source in LiveControl.Source.allCases {
            let given = answer(.cameraOn, source) { self.running(&$0); $0.cameraAllowed = false }
            XCTAssertEqual(given, source.isScreen ? .init(effect: .askForCamera, line: nil)
                                                   : .refuse(Control.Line.cameraNotAllowed))
        }
    }

    func testTheCameraIsRefusedForItsOwnReason() {
        XCTAssertEqual(answer(.cameraOn), .refuse(Control.Line.notRunning))
        XCTAssertEqual(answer(.cameraOn) { self.running(&$0); $0.session.modelSees = false },
                       .refuse(Control.Line.modelCantSee))
        XCTAssertEqual(answer(.cameraOn) { self.running(&$0); $0.session.cameraAvailable = false },
                       .refuse(Control.Line.noCamera))
    }

    func testTheCameraStatusIsAlwaysAnswered() {
        for state in Self.states {
            let answer = LiveControl.resolve(.cameraStatus, state: state, source: .voice)
            XCTAssertEqual(answer.effect, .none)
            XCTAssertNotNil(answer.line)
        }
        XCTAssertEqual(answer(.cameraStatus) { self.running(&$0); $0.camera = .unavailable("Paused.") }.line, "Paused.")
    }

    // MARK: - The engine

    func testTheSelectedLiveModeIsNeverSwappedForAnother() {
        for mode in AppMode.allCases where mode.isRealtime {
            XCTAssertEqual(LiveEngineChoice.target(current: mode, isSetUp: { _ in false }), mode)
            XCTAssertEqual(LiveEngineChoice.target(current: mode, isSetUp: { $0 != mode }), mode)
        }
    }

    func testOrdinaryVoiceTakesTheFirstThatIsSetUp() {
        XCTAssertEqual(LiveEngineChoice.target(current: .direct, isSetUp: { _ in true }), .openaiCompatibleRealtime)
        XCTAssertEqual(LiveEngineChoice.target(current: .direct, isSetUp: { $0 != .openaiCompatibleRealtime }), .geminiLive)
        XCTAssertEqual(LiveEngineChoice.target(current: .direct, isSetUp: { $0 == .openaiRealtime }), .openaiRealtime)
        XCTAssertNil(LiveEngineChoice.target(current: .direct, isSetUp: { _ in false }))
    }
}
