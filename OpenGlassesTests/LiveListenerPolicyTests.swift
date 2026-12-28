import XCTest
@testable import OpenGlasses

/// Plan OU §2: the wake listener and a live conversation never both have the microphone, and one of
/// them always gets it back.
final class LiveListenerPolicyTests: XCTestCase {

    private static let flags = [true, false]

    func testTheListenerStartsOnlyWhenNothingElseHasTheMicrophone() {
        for active in Self.flags {
            for starting in Self.flags {
                let live = LiveListenerPolicy.Live(sessionActive: active, startInFlight: starting)
                XCTAssertEqual(LiveListenerPolicy.liveHoldsMicrophone(live), active || starting)
                for turn in Self.flags {
                    for switching in Self.flags {
                        for may in Self.flags {
                            let step = LiveListenerPolicy.restore(live: live, turnOpen: turn, switching: switching,
                                                                  mayListen: may)
                            XCTAssertEqual(step == .start, !active && !starting && !turn && !switching && may)
                        }
                    }
                }
            }
        }
    }

    /// Whoever it is left to comes back here, or re-arms the listener itself.
    func testItIsLeftToWhoeverFinishesNext() {
        func restore(active: Bool = false, starting: Bool = false, turn: Bool = false, switching: Bool = false,
                     may: Bool = true) -> LiveListenerPolicy.Restore {
            LiveListenerPolicy.restore(live: .init(sessionActive: active, startInFlight: starting), turnOpen: turn,
                                       switching: switching, mayListen: may)
        }
        XCTAssertEqual(restore(active: true, turn: true, switching: true), .leaveToLive)
        XCTAssertEqual(restore(starting: true), .leaveToLive)
        XCTAssertEqual(restore(turn: true, switching: true), .leaveToSwitch)
        XCTAssertEqual(restore(turn: true), .leaveToTurn)
        XCTAssertEqual(restore(may: false), .nothingToDo)
    }

    /// Push to talk, the master switch, the glasses put down and the mute, by the ordinary gate.
    func testTheOrdinarySettingsDecide() {
        for listening in Self.flags {
            for silent in Self.flags {
                for available in Self.flags {
                    for muted in Self.flags {
                        let may = WakeAutoRestartPolicy.shouldRestart(
                            listeningEnabled: listening, silentMode: silent, voiceInputAvailable: available,
                            micMuted: muted, alreadyListening: false)
                        let step = LiveListenerPolicy.restore(live: .init(), turnOpen: false, switching: false, mayListen: may)
                        XCTAssertEqual(step == .start, listening && !silent && available && !muted)
                    }
                }
            }
        }
    }
}

/// The same, in the parts that carry it out.
@MainActor
final class LiveHandoverWiringTests: XCTestCase {

    func testTheServiceStartsNothingWhileALiveConversationHasTheMicrophone() async throws {
        let service = WakeWordService()
        service.shouldAutoRestart = { true }
        service.glassesStoodDown = { false }
        XCTAssertTrue(service.mayAutoRestart())
        service.liveHoldsMicrophone = { true }
        XCTAssertFalse(service.mayAutoRestart())
        XCTAssertTrue(service.liveSessionOwnsMicrophone)
        try await service.startListening()
        XCTAssertFalse(service.isListening)
        XCTAssertFalse(service.handOverToLive(), "nothing was running to let go of")
    }

    /// A start that never became a session hands the microphone back, and says it isn't one.
    func testARefusedStartReportsItsEndOnce() async {
        let previous = Config.appMode
        defer { Config.setAppMode(previous) }
        Config.setAppMode(.direct)   // no live model answers for it
        let manager = OpenAIRealtimeSessionManager()
        var events: [String] = []
        manager.onWillStart = { [weak manager] in events.append("will start \(manager?.isStarting == true)") }
        manager.onStartEndedWithoutSession = { [weak manager] said in
            events.append("ended \(said) \(manager?.isStarting == true) \(manager?.errorMessage != nil)")
        }
        manager.onWillEnd = { _ in events.append("will end") }
        manager.onDidEnd = { events.append("did end") }
        await manager.startSession()
        XCTAssertEqual(events, ["will start true", "ended false false true"])
    }

    /// A mode switch or a disconnect while the microphone is being handed over calls the start off:
    /// nothing opens afterwards.
    func testAStopDuringTheHandOverOpensNothing() async {
        let previous = Config.appMode
        defer { Config.setAppMode(previous) }
        Config.setAppMode(.direct)   // opening would leave its "no live model" error behind
        let manager = OpenAIRealtimeSessionManager()
        var reasons: [String?] = []
        manager.onWillStart = { [weak manager] in manager?.stopSession() }
        manager.onStartEndedWithoutSession = { [weak manager] _ in reasons.append(manager?.errorMessage) }
        await manager.startSession()
        XCTAssertFalse(manager.isActive)
        XCTAssertEqual(reasons, [nil], "called off, not failed")
    }

    func testStoppingWhatIsNotRunningTellsNothing() {
        let manager = OpenAIRealtimeSessionManager()
        manager.onWillEnd = { _ in XCTFail("no session ended") }
        manager.onDidEnd = { XCTFail("no session ended") }
        manager.stopSession()
    }

    func testAReconnectIsNotAnEnding() throws {
        let source = try XCTUnwrap(SourceTree.appSource("Services/Realtime/RealtimeSessionManager.swift")).text
        XCTAssertEqual(source.components(separatedBy: "onWillEnd?(").count - 1, 1)
        XCTAssertEqual(source.components(separatedBy: "onDidEnd?()").count - 1, 1)
        XCTAssertTrue(source.contains("if wasActive { onWillEnd?(ended) }"))
    }

    func testALiveSessionIsNotOfferedTheToolThatStartsOne() {
        let tools: [[String: Any]] = [["name": "set_timer"], ["name": LiveConversationTool.toolName]]
        XCTAssertEqual(LiveConversationTool.removed(from: tools).compactMap { $0["name"] as? String }, ["set_timer"])
        XCTAssertEqual(LiveConversationTool().name, LiveConversationTool.toolName)
    }

    func testTheToolPassesTheModeOnAndClaimsNothingItself() async throws {
        var asked: [String?] = []
        let tool = LiveConversationTool(start: { asked.append($0); return "Asked for." })
        _ = try await tool.execute(args: ["mode": " Reading "])
        _ = try await tool.execute(args: ["mode": ""])
        let answer = try await tool.execute(args: [:])
        XCTAssertEqual(asked, ["reading", nil, nil])
        XCTAssertEqual(answer, "Asked for.")
        // A scheduled run, with nobody asking, opens no microphone.
        let alone = try await TurnRecorder.$isOffTurnWork.withValue(true) { try await tool.execute(args: [:]) }
        XCTAssertTrue(alone.hasPrefix("Not started"))
        XCTAssertEqual(asked.count, 3)
    }

    /// The wake phrase starts a live conversation in a live mode, after the checks ordinary voice makes.
    func testTheWakePhraseStartsALiveConversationInALiveMode() throws {
        let app = try XCTUnwrap(SourceTree.appSource("App/OpenGlassesApp.swift")).text
        let start = try XCTUnwrap(app.range(of: "wakeWordService.onWakeWordDetected = {"))
        let handler = app[start.upperBound...].prefix(2200)
        let guarded = try XCTUnwrap(handler.range(of: "AssistiveModeService.shared.isActive"))
        let live = try XCTUnwrap(handler.range(of: "self.startLiveByWakePhrase()"))
        let turn = try XCTUnwrap(handler.range(of: "self.handleWakeWordDetected()"))
        XCTAssertLessThan(guarded.lowerBound, live.lowerBound)
        XCTAssertLessThan(live.lowerBound, turn.lowerBound)
    }
}
