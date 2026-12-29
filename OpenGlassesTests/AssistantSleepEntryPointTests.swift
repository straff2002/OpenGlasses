import XCTest
@testable import OpenGlasses

/// Plan ON: pressing something always wakes the assistant, and a shake or the app itself never does.
///
/// Waking sits in the two functions every start goes through, so this holds that they do it first
/// and lists who calls them: a new way in is added here with a look at whether it is a press.
final class AssistantSleepEntryPointTests: XCTestCase {

    private func body(of signature: String, in path: String) throws -> String {
        let source = try XCTUnwrap(SourceTree.appSource(path), "\(path) moved").text
        let start = try XCTUnwrap(source.range(of: signature), "\(signature) is gone from \(path)")
        let rest = source[start.lowerBound...]
        let end = try XCTUnwrap(rest.range(of: "\n    }\n"))
        return String(rest[..<end.upperBound])
    }

    /// Files calling `call`, with how many times, comments and declarations left out.
    private func callers(of call: String) -> [String: Int] {
        var found: [String: Int] = [:]
        for file in SourceTree.appSources() {
            let count = file.text.components(separatedBy: "\n").filter {
                let line = $0.trimmingCharacters(in: .whitespaces)
                return line.contains(call) && !line.hasPrefix("//") && !line.contains("func ")
            }.count
            if count > 0 { found[file.path] = count }
        }
        return found
    }

    func testEveryConversationStartWakesIt() throws {
        let body = try body(of: "func handleWakeWordDetected(manual: Bool = false) async {",
                            in: "App/OpenGlassesApp.swift")
        let wakes = try XCTUnwrap(body.range(of: "wakeAssistant("))
        let starts = try XCTUnwrap(body.range(of: "manuallyTriggered = manual"))
        XCTAssertLessThan(wakes.lowerBound, starts.lowerBound)
    }

    func testALiveSessionTheWearerAskedForWakesItAndOneTheAppStartsDoesNot() throws {
        let body = try body(of: "func requestLiveSession(_ mode: AppMode,", in: "App/AppState+LiveActivation.swift")
        XCTAssertTrue(body.contains("if source.isExplicit {\n            wakeAssistant("))
        XCTAssertTrue(body.contains("} else if assistantAsleep {\n            return .skipped(.asleep)"))
        XCTAssertFalse(LiveActivationSource.offlineReturn.isExplicit)
        XCTAssertFalse(LiveActivationSource.launch.isExplicit)
        XCTAssertFalse(LiveActivationSource.foreground.isExplicit)
    }

    /// The whole list, so that a new caller is looked at. The shake is the only one that isn't a
    /// press or the wake phrase; `testAShakeIsIgnoredAsleep` holds it.
    func testTheEntryPointsAreTheseOnes() {
        XCTAssertEqual(callers(of: "handleWakeWordDetected("), Self.conversationStarts)
        XCTAssertEqual(callers(of: "requestLiveSession("), Self.liveStarts)
    }

    func testAShakeIsIgnoredAsleep() throws {
        let source = try XCTUnwrap(SourceTree.appSource("App/OpenGlassesApp.swift")).text
        let start = try XCTUnwrap(source.range(of: "alternativeTriggers.onTrigger = "))
        let handler = source[start.lowerBound...].prefix(400)
        let guarded = try XCTUnwrap(handler.range(of: "!self.assistantAsleep else { return }"))
        let conversation = try XCTUnwrap(handler.range(of: "handleWakeWordDetected("))
        XCTAssertLessThan(guarded.lowerBound, conversation.lowerBound)
    }

    /// An announcement that opens the microphone for an answer doesn't go through either function.
    func testAnAnnouncementDoesNotOpenTheMicrophoneAsleep() throws {
        let source = try XCTUnwrap(SourceTree.appSource("Services/AgentNotificationQueue.swift")).text
        XCTAssertTrue(source.contains("if waitForResponse, !appState.assistantAsleep {"))
        XCTAssertEqual(callers(of: "inConversation = true"),
                       ["App/AppState+AgentRelay.swift": 1, "App/OpenGlassesApp.swift": 1,
                        "Services/AgentNotificationQueue.swift": 1],
                       "another way into a conversation: does it wake the assistant?")
    }

    /// The answer to a question one of the wearer's agents needs answered opens the microphone too,
    /// and never asleep: asleep, that question is a notification and is not spoken at all.
    func testAnAgentsQuestionDoesNotOpenTheMicrophoneAsleep() throws {
        let body = try body(of: "private func openMicrophone(for id: String) async -> Bool {",
                            in: "App/AppState+AgentRelay.swift")
        let guarded = try XCTUnwrap(body.range(of: "!app.assistantAsleep"))
        let opened = try XCTUnwrap(body.range(of: "app.inConversation = true"))
        XCTAssertLessThan(guarded.lowerBound, opened.lowerBound)

        let relay = try XCTUnwrap(SourceTree.appSource("App/AppState+AgentRelay.swift")).text
        XCTAssertTrue(relay.contains("guard let app, !app.assistantAsleep else { return false }"),
                      "asleep, the app does not speak for an agent, so it asks by notification")
    }

    private static let conversationStarts: [String: Int] = [
        "App/AppState+TempleTaps.swift": 3,
        "App/CarPlaySceneDelegate.swift": 1,
        "App/Intents/AskControlHandoff.swift": 1,
        "App/OpenGlassesApp.swift": 6,
        "Glasses/Experimental/DATExperimentalFeatures.swift": 1,
        "Services/WakeWordService.swift": 1,   // its own function of the same name
        "Services/WatchConnectivityManager.swift": 5,
    ]
    private static let liveStarts: [String: Int] = [
        "App/AppState+Interpreter.swift": 1,
        "App/AppState+LiveActivation.swift": 1,
        "App/AppState+LiveByVoice.swift": 1,   // the wake phrase in a live mode, a fixed phrase, the tool
        "App/AppState+LiveModeChoice.swift": 1,   // the Live Mode picker, over a running session only
        "App/AppState+OfflineHandoff.swift": 1,
        "App/AppState+TempleTaps.swift": 2,
        "App/Intents/LiveAIModeIntents.swift": 4,
        "App/Intents/RunGlassesActionIntent.swift": 2,
        "App/Intents/ToggleGeminiLiveIntent.swift": 1,
        "App/Views/BottomControlBar.swift": 2,
        "Glasses/Experimental/DATExperimentalFeatures.swift": 1,
    ]
}
