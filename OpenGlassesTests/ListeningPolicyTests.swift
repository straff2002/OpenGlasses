import XCTest
@testable import OpenGlasses

/// Issue 427 follow-up: turning listening off must END the conversation, not strand it.
///
/// The finish stage used to `return` early when the master toggle was off, leaving
/// `inConversation == true`. `onWakeWordDetected`'s `guard !inConversation && !isProcessing` then
/// dropped every later wake word. Field trace (build 371): `tts finished; wakeWord
/// listenerSkippedDisabled` at 16:11:10, then at 16:11:49 `wakeWord detected` immediately followed
/// by `app alreadyProcessing detail=wakeWord` — and no recovery short of a force-quit.
final class FinishStagePolicyTests: XCTestCase {

    func testListeningOnMidConversationKeepsTheMicOpenForAFollowUp() {
        XCTAssertEqual(FinishStagePolicy.action(listeningEnabled: true, inConversation: true),
                       .resumeDictation)
    }

    func testListeningOnWithNoConversationGoesBackToWakeWord() {
        XCTAssertEqual(FinishStagePolicy.action(listeningEnabled: true, inConversation: false),
                       .endConversation)
    }

    /// The regression proper.
    func testListeningDisabledMidConversationStillEndsTheConversation() {
        XCTAssertEqual(FinishStagePolicy.action(listeningEnabled: false, inConversation: true),
                       .endConversation,
                       "a disabled toggle must close the conversation, not leave it open forever")
    }

    func testListeningDisabledWithNoConversationIsAlsoTheEndPath() {
        XCTAssertEqual(FinishStagePolicy.action(listeningEnabled: false, inConversation: false),
                       .endConversation)
    }

    /// There is no input pair that means "do nothing" — that state was the bug.
    func testNoCombinationStrandsTheConversation() {
        for listening in [true, false] {
            for inConversation in [true, false] {
                let action = FinishStagePolicy.action(listeningEnabled: listening,
                                                      inConversation: inConversation)
                if action == .resumeDictation {
                    XCTAssertTrue(listening && inConversation,
                                  "only an enabled toggle inside a conversation may reopen the mic")
                }
            }
        }
    }
}

/// Issue 427 follow-up: a wake word must not be heard while the master toggle is off.
///
/// The toggle was enforced by `AppState.returnToWakeWord()` but not by the foreground restart
/// (`OpenGlassesApp.swift`) and not by `WakeWordService`'s own route-change / interruption
/// restarts. Field trace (build 371): `becameActive; routeChanged reconfigure; engineReused;
/// listenerStarted` at 16:11:46-47 and `wakeWord detected` at 16:11:49 — with the toggle off.
final class WakeAutoRestartPolicyTests: XCTestCase {

    private func restart(listening: Bool = true,
                         silent: Bool = false,
                         connected: Bool = true,
                         muted: Bool = false,
                         already: Bool = false) -> Bool {
        WakeAutoRestartPolicy.shouldRestart(listeningEnabled: listening,
                                            silentMode: silent,
                                            voiceInputAvailable: connected,
                                            micMuted: muted,
                                            alreadyListening: already)
    }

    func testRestartsWhenEverythingIsReady() {
        XCTAssertTrue(restart())
    }

    /// The regression proper.
    func testTheMasterToggleVetoesTheRestart() {
        XCTAssertFalse(restart(listening: false))
    }

    /// And it vetoes regardless of how favourable everything else is.
    func testTheMasterToggleVetoesEvenWhenEveryOtherConditionIsPerfect() {
        for silent in [true, false] {
            for connected in [true, false] {
                for muted in [true, false] {
                    for already in [true, false] {
                        XCTAssertFalse(restart(listening: false, silent: silent,
                                               connected: connected, muted: muted, already: already),
                                       "listening off must always win")
                    }
                }
            }
        }
    }

    func testPushToTalkSuppressesTheAlwaysOnListener() {
        XCTAssertFalse(restart(silent: true))
    }

    /// `connected` here is `voiceInputAvailable`: false only while the wearer has disconnected
    /// the app from their glasses. Glasses being away is not an input — the phone's mic is fine.
    func testAStandDownKeepsTheListenerShut() {
        XCTAssertFalse(restart(connected: false))
    }

    func testMutedMicDoesNotRestart() {
        XCTAssertFalse(restart(muted: true))
    }

    func testAlreadyListeningIsANoOp() {
        XCTAssertFalse(restart(already: true))
    }
}

/// Two TestFlight reports (build 858): the microphone in use on the first two setup pages. The launch
/// start waited for setup to end; the foreground restart did not.
final class SetupHoldsTheMicrophoneTests: XCTestCase {

    private static func source(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent("OpenGlasses/Sources/" + path), encoding: .utf8)
    }

    /// The text from `start` to the next line that closes a member of a type.
    private static func member(_ start: String, in source: String) throws -> String {
        let from = try XCTUnwrap(source.range(of: start), "\(start) not found")
        let end = try XCTUnwrap(source.range(of: "\n    }\n", range: from.upperBound..<source.endIndex))
        return String(source[from.lowerBound..<end.upperBound])
    }

    func testSetupKeepsVoiceOffTheMicrophoneWhateverTheGlassesSay() {
        XCTAssertFalse(WakeAutoRestartPolicy.voiceInputAvailable(setupShowing: true, glassesAllowIt: true))
        XCTAssertFalse(WakeAutoRestartPolicy.voiceInputAvailable(setupShowing: true, glassesAllowIt: false))
    }

    func testAfterSetupTheGlassesDecide() {
        XCTAssertTrue(WakeAutoRestartPolicy.voiceInputAvailable(setupShowing: false, glassesAllowIt: true))
        XCTAssertFalse(WakeAutoRestartPolicy.voiceInputAvailable(setupShowing: false, glassesAllowIt: false))
    }

    /// One truth: if setup were drawn from anything else, it could close and leave the microphone
    /// shut for good, or stay up with the microphone open.
    func testSetupIsDrawnFromTheFlagThatHoldsTheMicrophone() throws {
        let main = try Self.source("App/Views/MainView.swift")
        XCTAssertTrue(main.contains("private var showOnboarding: Bool { appState.setupShowing }"))
        XCTAssertTrue(main.contains("OnboardingView(isVisible: $appState.setupShowing,"))
    }

    /// Every way the app opens the wake-word listener by itself reads the flag: the foreground, a
    /// reconnect, unmute and the end of a turn through `voiceInputAvailable()`; launch, a mode switch
    /// and a settings change through `startWakeWordIfListeningEnabled`; and the service's own restarts.
    func testEveryAutomaticStartReadsTheFlag() throws {
        let app = try Self.source("App/OpenGlassesApp.swift")
        for start in ["func voiceInputAvailable() -> Bool",
                      "func startWakeWordIfListeningEnabled(_ source: PrivacyToken) async"] {
            XCTAssertTrue(try Self.member(start, in: app).contains("setupShowing"), start)
        }
        let restart = try XCTUnwrap(app.range(of: "wakeWordService.shouldAutoRestart = {"))
        XCTAssertTrue(app[restart.upperBound...].prefix(120).contains("setupShowing"))
    }
}

/// The end-of-turn re-arm, and the reason a field build (407) only ever heard one wake word per
/// launch: `returnToWakeWord()` skipped on a cached `isConnected` that had latched false, logged a
/// line and returned, and nothing was left watching for the condition to clear.
final class WakeRearmPolicyTests: XCTestCase {

    private func decide(listening: Bool = true,
                        silent: Bool = false,
                        wasInConversation: Bool = true,
                        connected: Bool = true,
                        muted: Bool = false) -> WakeRearmPolicy.Decision {
        WakeRearmPolicy.decide(.init(listeningEnabled: listening,
                                     silentMode: silent,
                                     wasInConversation: wasInConversation,
                                     voiceInputAvailable: connected,
                                     micMuted: muted))
    }

    func testAnOrdinaryTurnEndsWithTheMicReArmed() {
        XCTAssertEqual(decide(), .restart)
    }

    func testTheMasterToggleSkipsAndIsNotRetried() {
        XCTAssertEqual(decide(listening: false), .skip(.masterOff))
        XCTAssertFalse(WakeRearmPolicy.SkipReason.masterOff.isRecoverable,
                       "the wearer turned listening off; retrying would turn the mic back on")
    }

    /// Silent mode suppresses the *initial* auto-start only. Someone who has just been talking
    /// expects the mic back for their next wake word.
    func testPushToTalkStillReArmsAfterAConversation() {
        XCTAssertEqual(decide(silent: true, wasInConversation: true), .restart)
        XCTAssertEqual(decide(silent: true, wasInConversation: false), .skip(.silentMode))
    }

    func testAMutedMicSkipsAndIsNotRetried() {
        XCTAssertEqual(decide(muted: true), .skip(.micMuted))
        XCTAssertFalse(WakeRearmPolicy.SkipReason.micMuted.isRecoverable)
    }

    /// Phone-first: glasses being away no longer closes the mic, so the only glasses-shaped skip
    /// is the wearer's own Disconnect — a decision, and like the others never retried around.
    func testAStandDownSkipsAndNoSkipIsRetried() {
        XCTAssertEqual(decide(connected: false), .skip(.glassesStoodDown))
        for reason in [WakeRearmPolicy.SkipReason.masterOff, .silentMode, .micMuted, .glassesStoodDown] {
            XCTAssertFalse(reason.isRecoverable, "\(reason) is the wearer's decision, not a fault")
        }
    }

    /// Order matters: a wearer with listening off and no glasses must not be retried at, so the
    /// master toggle has to be read before the link.
    func testTheMasterToggleIsReadBeforeTheLink() {
        XCTAssertEqual(decide(listening: false, connected: false), .skip(.masterOff))
    }

    func testEveryReasonIsLoggableAsAStableToken() {
        XCTAssertEqual(WakeRearmPolicy.SkipReason.masterOff.rawValue, "masterOff")
        XCTAssertEqual(WakeRearmPolicy.SkipReason.silentMode.rawValue, "silentMode")
        XCTAssertEqual(WakeRearmPolicy.SkipReason.glassesStoodDown.rawValue, "glassesStoodDown")
        XCTAssertEqual(WakeRearmPolicy.SkipReason.micMuted.rawValue, "micMuted")
    }

    func testTheRetryScheduleIsBoundedAndAscending() {
        XCTAssertFalse(WakeRearmPolicy.retryDelays.isEmpty)
        XCTAssertEqual(WakeRearmPolicy.retryDelays, WakeRearmPolicy.retryDelays.sorted())
        XCTAssertLessThanOrEqual(WakeRearmPolicy.retryDelays.reduce(0, +), 30,
                                 "a re-arm that keeps trying forever is a mic that turns itself on")
    }
}

/// Build 420: a wake word that worked once per launch. The master listening switch was off, and
/// the launch auto-start, the settings-change restart, the mode switch, push-to-talk-off and
/// unmute all started the listener without reading it — while the end of every turn did read it,
/// and so never re-armed (`listeningDisabled detail=masterOff`, every turn).
///
/// Every place the app entry point opens the always-on listener must now be visibly deciding on
/// the switch — or be one of the two starts that are not the always-on listener at all. A new
/// start path that skips the switch fails here rather than on a customer's job.
final class MasterListeningSwitchSourceTests: XCTestCase {

    /// The one wake-word start that may ignore the switch, and why: `startStopListener` listens
    /// for "stop" over a reply the wearer asked for. `armWakeWord` is reached only through
    /// `WakeRearmPolicy` or, after a live conversation, `WakeAutoRestartPolicy`; both read the switch.
    private static let exemptions = ["func startStopListener", "func armWakeWord"]

    /// How far above a start call the decision must be visible.
    private static let window = 12

    func testEveryWakeWordStartInTheAppEntryPointReadsTheMasterSwitch() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("OpenGlasses/Sources/App/OpenGlassesApp.swift")
        let lines = try String(contentsOf: url, encoding: .utf8)
            .components(separatedBy: "\n")
        var sites = 0
        for (index, line) in lines.enumerated() where line.contains("wakeWordService.startListening()") {
            sites += 1
            let context = lines[max(0, index - Self.window)...index].joined(separator: "\n")
            let decides = context.contains("listeningEnabled")
                || Self.exemptions.contains(where: { context.contains($0) })
            XCTAssertTrue(decides, """
                OpenGlassesApp.swift:\(index + 1) starts the wake-word listener without reading \
                the master listening switch — use startWakeWordIfListeningEnabled(_:)
                """)
        }
        XCTAssertGreaterThan(sites, 0, "no start sites found — the scan would be vacuous")
    }
}
