import AppIntents
import XCTest
@testable import OpenGlasses

/// Notifications said aloud: the file in the app, the line, what is refused, and repeats.
@MainActor
final class NotificationReadoutTests: XCTestCase {

    // MARK: - The Shortcut and the action

    func testTheSignedFileIsInTheAppUnderTheNameItKeepsInShortcuts() throws {
        let file = try XCTUnwrap(ReadNotificationsShortcut.file())
        XCTAssertEqual(file.lastPathComponent, ReadNotificationsShortcut.name + ".shortcut")
        XCTAssertEqual(try Data(contentsOf: file).prefix(4), Data("AEA1".utf8), "it must be signed")
    }

    func testTheActionStaysInTheBackground() {
        XCTAssertFalse(ReadNotificationIntent.openAppWhenRun)
        XCTAssertTrue(ReadNotificationIntent.isDiscoverable)
    }

    func testTheActionTellsiOSItPlaysSoundAndNeverThatItRecords() {
        let action: Any = ReadNotificationIntent()
        XCTAssertTrue(action is any AudioPlaybackIntent)
        XCTAssertFalse(action is any AudioRecordingIntent)
    }

    /// Another app's words never go to a voice service or on the lens.
    func testItSpeaksOnlyWithAVoiceOnThePhone() throws {
        let source = try XCTUnwrap(SourceTree.appSource("App/Intents/ReadNotificationRun.swift")).text
        let calls = source.components(separatedBy: "speakReporting(").dropFirst()
        XCTAssertEqual(calls.count, 2, "in front or listening, and in the background or with no app")
        for call in calls {
            XCTAssertTrue(call.prefix(120).contains("mirrorToHUD: false, onDeviceOnly: true"), String(call.prefix(120)))
        }
        XCTAssertFalse(source.contains(".speak("), "every line spoken reports how it went")
    }

    /// The background is where a notification mostly arrives: being in front or listening is not asked.
    func testItMaySpeakInTheBackground() throws {
        let run = try XCTUnwrap(SourceTree.appSource("App/Intents/ReadNotificationRun.swift")).text
        XCTAssertFalse(run.contains("maySpeakUnprompted"))
        XCTAssertTrue(run.contains("refusal(sayingAnother: isSaying)"))
        XCTAssertTrue(run.contains("app.notificationRefusal(sayingAnother: sayingAnother)"))

        let wiring = try XCTUnwrap(SourceTree.appSource("App/AppState+AgentRelay.swift")).text
        let start = try XCTUnwrap(wiring.range(of: "func notificationRefusal(asleep: Bool"))
        let end = try XCTUnwrap(wiring.range(of: "\n    }", range: start.upperBound..<wiring.endIndex))
        let body = wiring[start.upperBound..<end.lowerBound]
        XCTAssertTrue(body.contains("environment.routeAllowsSpeech"))
        for asked in ["canSpeak", "inUse", "voiceSessionRunning", "applicationState"] {
            XCTAssertFalse(body.contains(asked), asked)
        }
    }

    /// iOS can launch the app in the background for the action alone, with no window and no `AppState`.
    func testItIsSaidWhenAvenkinIsNotRunning() throws {
        let run = try XCTUnwrap(SourceTree.appSource("App/Intents/ReadNotificationRun.swift")).text
        XCTAssertFalse(run.contains("guard let app"), "no app is not a reason to give up")
        XCTAssertFalse(run.contains("AppState()"), "making one starts the whole app")
        XCTAssertTrue(run.contains("awaitConnectedAppState(timeout: .seconds(1))"))
        XCTAssertTrue(run.contains("AppState.savedAssistantAsleep()"), "asleep still means silent")
        XCTAssertTrue(run.contains("AgentSpeechRoute.maySpeakNow"), "nor through the phone's own speaker")

        // The conversation route is only for an app in front or listening.
        let calls = run.components(separatedBy: "speakReporting(")
        XCTAssertEqual(calls.count, 3)
        XCTAssertTrue(calls[0].hasSuffix("""
                    if let app, app.isInFrontOrListening {
                        return NotificationReadoutResult(await voice.
            """), String(calls[0].suffix(160)))
        XCTAssertTrue(calls[2].prefix(120).contains("takesConversationRoute: false"))
    }

    /// With nothing of the app's holding the audio, the session taken is one iOS allows from the
    /// background, and it takes no microphone.
    func testTheBackgroundSessionIsPlaybackOnlyMixableAndHandedBack() throws {
        let source = try XCTUnwrap(SourceTree.appSource("App/Intents/ReadNotificationRun.swift")).text
        XCTAssertTrue(source.contains("category: .playback"))
        XCTAssertTrue(source.contains("[.duckOthers, .interruptSpokenAudioAndMixWithOthers]"))
        XCTAssertTrue(source.contains("takesConversationRoute: false"))
        XCTAssertTrue(source.contains("defer { if let lease { coordinator.release(lease) } }"))
        XCTAssertFalse(source.contains("playAndRecord"))
        XCTAssertFalse(source.contains("setCategory("))
    }

    // MARK: - Whether it may be said now

    private func refusal(asleep: Bool = false, routeAllowsSpeech: Bool = true, sayingAnother: Bool = false,
                         busy: Bool = false, settling: Bool = false) -> NotificationReadout.Refusal? {
        NotificationReadout.refusal(asleep: asleep, routeAllowsSpeech: routeAllowsSpeech,
                                    sayingAnother: sayingAnother, busy: busy, settling: settling)
    }

    func testItIsSaidWhenNothingStandsInTheWay() {
        XCTAssertNil(refusal())
    }

    func testEachThingInTheWayGivesItsOwnReason() {
        XCTAssertEqual(refusal(asleep: true), .asleep)
        XCTAssertEqual(refusal(routeAllowsSpeech: false), .phoneSpeaker)
        XCTAssertEqual(refusal(sayingAnother: true), .sayingAnother)
        XCTAssertEqual(refusal(busy: true), .busy)
        XCTAssertEqual(refusal(settling: true), .settling)
    }

    func testEachReasonIsRecordedAsItself() {
        XCTAssertEqual(NotificationReadout.Refusal.allCases.map(\.result),
                       [.asleep, .phoneSpeaker, .busy, .busy, .settling])
    }

    func testHowTheVoiceEndedIsRecorded() {
        XCTAssertEqual(NotificationReadoutResult(.completed), .said)
        XCTAssertEqual(NotificationReadoutResult(.interrupted(by: .stop)), .cutShort)
        XCTAssertEqual(NotificationReadoutResult(.suppressed(reason: .noRoute)), .voiceFailed)
        XCTAssertEqual(NotificationReadoutResult(.failed(reason: "engine never started")), .voiceFailed)
    }

    // MARK: - The line

    func testTheWordsAreSaidOnOneLine() {
        XCTAssertEqual(NotificationReadout.spoken(text: "  Backyard:\n\n someone\thas\u{00A0}been spotted \n", app: nil),
                       "Backyard: someone has been spotted")
        for empty in ["", " \n\t "] {
            XCTAssertNil(NotificationReadout.spoken(text: empty, app: "eufy"))
        }
    }

    func testTheAppIsSaidFirstWhenItIsKnownAndNotAlreadyThere() {
        let words = "Backyard: someone has been spotted"
        XCTAssertEqual(NotificationReadout.spoken(text: words, app: "eufy"), "eufy. " + words)
        for missing in [nil, "", " \n"] as [String?] {
            XCTAssertEqual(NotificationReadout.spoken(text: words, app: missing), words)
        }
        XCTAssertEqual(NotificationReadout.spoken(text: "Eufy: motion", app: "eufy"), "Eufy: motion")
        XCTAssertEqual(NotificationReadout.spoken(text: "eufy", app: "eufy"), "eufy")
        XCTAssertEqual(NotificationReadout.spoken(text: "Xavier wrote", app: "X"), "X. Xavier wrote")
    }

    func testALongOneIsCutAtAWord() throws {
        let limit = NotificationReadout.maxCharacters
        let whole = String(repeating: "a", count: limit)
        XCTAssertEqual(NotificationReadout.spoken(text: whole, app: nil), whole)
        XCTAssertEqual(NotificationReadout.spoken(text: whole + " b", app: nil), whole, "the word that just fits stays")
        XCTAssertEqual(NotificationReadout.spoken(text: whole + "b", app: nil), whole, "one long word is cut anyway")

        let unspaced = NotificationReadout.spoken(text: String(repeating: "日本語", count: 150), app: "LINE")
        XCTAssertEqual(unspaced?.count, limit, "not cut back to the app's name")

        let words = Array(repeating: "word", count: 100).joined(separator: " ")
        let cut = try XCTUnwrap(NotificationReadout.spoken(text: words, app: "Mail"))
        XCTAssertLessThanOrEqual(cut.count, limit)
        XCTAssertGreaterThan(cut.count, limit - 6)
        XCTAssertTrue(cut.hasPrefix("Mail. word"))
        XCTAssertTrue(cut.hasSuffix(" word"))
    }

    // MARK: - Sign-in codes

    func testWhatLooksLikeASignInCodeIsNotSaid() {
        for code in ["Your code is 482913", "482 913 is your verification code", "PIN: 4821", "G-482913 is your Google CODE",
                     "Dein Passwort:\n12345678", "Tu código es 482913", "验证码：482913"] {
            XCTAssertNil(NotificationReadout.spoken(text: code, app: nil), code)
        }
        for ordinary in ["Backyard: someone has been spotted", "Order 482913 has shipped", "Meeting at 14:30",
                         "The door code changed", "Shipping 4821 boxes"] {
            XCTAssertNotNil(NotificationReadout.spoken(text: ordinary, app: nil), ordinary)
        }
    }

    /// The Shortcut leaves codes out first. A word added there is needed here too.
    func testThePatternIsTheOneTheShortcutUses() throws {
        let script = try String(contentsOf: SourceTree.repoRoot.appendingPathComponent("Scripts/make-shortcut-entries.py"),
                                encoding: .utf8)
            // A pattern written over two lines is one pattern.
            .replacingOccurrences(of: #""\n\s+r""#, with: "", options: .regularExpression)
        XCTAssertTrue(script.contains(#"CODE_WORD = (r""# + NotificationReadout.codeWord + #"")"#))
        XCTAssertTrue(script.contains(#"CODE_DIGITS = r""# + NotificationReadout.codeDigits + "\"\n"))
        XCTAssertTrue(script.contains(
            #"CODE = f"{CODE_WORD}[\\s\\S]{{0,60}}?{CODE_DIGITS}|{CODE_DIGITS}[\\s\\S]{{0,60}}?{CODE_WORD}""#))
    }

    // MARK: - Repeats

    func testTheSameLineIsSaidOnceInHalfAMinute() {
        var filter = NotificationReadout.RepeatFilter()
        let start = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertTrue(filter.accept("a", at: start))
        XCTAssertFalse(filter.accept("a", at: start.addingTimeInterval(1)))
        XCTAssertTrue(filter.accept("b", at: start.addingTimeInterval(2)), "another line is its own")
        XCTAssertFalse(filter.accept("a", at: start.addingTimeInterval(29)))
        XCTAssertTrue(filter.accept("a", at: start.addingTimeInterval(30)), "counted from the one that was said")
        XCTAssertFalse(filter.accept("a", at: start.addingTimeInterval(31)))
    }
}
