import XCTest

/// Every debug message built from a value, or passed as a variable, with why it's safe (Plan NO P0).
/// A source guard: it reads the app's source, and shows nothing about a running app.
///
/// The log is saved to a file, shown in the Developer panel and included in a day's or a job's
/// support report. So a message may hold fixed words, counts, the app's own case names and
/// `SafeErrorSummary`. It may not hold a name, a recipient, a part, a title, what was said or
/// answered, an address, a file name, a server's own words, or an error's description.
///
/// A message that's only fixed text needs no entry. Anything else fails here until it's listed, in
/// any file, and so does one more copy of a listed message. An entry whose message has gone fails
/// too. Where a message is handed on by a helper, the helper's own calls are read as well.
final class DebugEventGuardTests: XCTestCase {

    private struct Allowed {
        let message: String
        let reason: String
        var count = 1
    }

    private static let caseNames = "the app's own case names"
    private static let numbers = "numbers only"
    private static let summary = "SafeErrorSummary: a category, a type or case name, and a code"
    private static let mockDisplay = "simulated-Display development builds only (DAT_MOCK_DISPLAY); invented test pages"

    /// Functions that only pass a message on to a sink, by the file whose calls to them are read.
    private static let helpers: [String: [String]] = [
        "Services/GlassesPhotoAlbum.swift": ["report"],
        "Services/Camera/MetaCameraBackend.swift": ["debug"],
        "Services/Diagnostics/SubsystemTestRunner.swift": ["log"],
        "Glasses/MockDisplay/SimulatedDisplayLab.swift": ["note"],
        "Glasses/MockDisplay/SimulatedDisplayButtonRows.swift": ["note"],
        "Glasses/MockDisplay/SimulatedDisplayTallViews.swift": ["note"],
        "Glasses/MockDisplay/SimulatedDisplayWalkthrough.swift": ["note"],
    ]

    private static let allowed: [String: [Allowed]] = [
        "App/AppState+InstantReplay.swift": [
            .init(message: #""Instant Replay kept (\(request.destination.rawValue)).""#, reason: caseNames),
        ],
        "App/Intents/AskControlHandoff.swift": [
            .init(message: #""ActionButton: direct transcription requested (bg=\(UIApplication.shared.applicationState == .background))""#,
                  reason: "true or false"),
            .init(message: #""ActionButton: listening started (isListening=\(isListening))""#, reason: "true or false"),
            .init(message: #""[control] Ask Avenkin request taken (\(trigger))""#,
                  reason: "one of three words written at its three call sites"),
        ],
        "App/OpenGlassesApp.swift": [
            .init(message: "message", reason: "hands on what a service's onDebugEvent was given, read at that service",
                  count: 6),
            .init(message: "event", reason: "the two Hermes services' onDebugEvent, read at those services", count: 2),
            .init(message: "line", reason: "addDebugEvent's own message with its time, on its way to the file"),
            .init(message: #""Dropped \(source) callback: SDK unavailable""#,
                  reason: "a word written at the call sites of processWearablesCallbackURL"),
            .init(message: #""handleUrl success from \(source): \(PrivacyToken.caseName(of: result)?.description ?? "ok")""#,
                  reason: "the same word, and a case name without its payload"),
            .init(message: #""handleUrl failed from \(source): \(summary)""#, reason: "the same word; " + summary),
            .init(message: #""Callback received via \(source)""#, reason: "the same word, never the URL"),
            .init(message: #""Skipping wake word restart on foreground: registration state=\(regState)""#, reason: numbers),
            .init(message: #""Registration state -> \(newState.rawValue)""#, reason: numbers),
            .init(message: #""Initial registration state: \(initialState.rawValue)""#, reason: numbers),
            .init(message: #""Launch state check: state=\(state.rawValue)""#, reason: numbers),
            .init(message: #""SDK auto-reconnected to state \(settledState.rawValue)""#, reason: numbers),
            .init(message: #""State \(settledState.rawValue) — tap Connect to register""#, reason: numbers),
            .init(message: #""Wake word auto-start deferred: registration state=\(registrationStateRaw)""#, reason: numbers),
            .init(message: #""Wake word auto-start registration wait result: state=\(settled)""#, reason: numbers),
            .init(message: #""Glasses: \(phase)""#, reason: caseNames),
            .init(message: #""Glasses out of use (\(cause.map { "\($0)" } ?? "no cause")): cue \(cue)""#, reason: caseNames),
            .init(message: #""Glasses update notice (\(reading ?? "none"))""#, reason: "a case name without its payload"),
            .init(message: #""connectGlasses gave up: \(reachability.diagnosis)""#, reason: caseNames),
            .init(message: #""connectGlasses gave up: \(reachability.diagnosis), " + "config=\(PrivacyToken.caseName(of: configStatus)?.description ?? "unknown")""#,
                  reason: "case names without their payloads"),
            .init(message: #""Job clip saved (\(Int(finished.duration.rounded()))s).""#, reason: numbers),
            .init(message: #"answer == .turnOn ? "Display offer: turned on" : "Display offer: not now""#,
                  reason: "one of two fixed messages"),
            .init(message: #""Report route changed from \(staged.channel.rawValue) to \(resolution.channel.rawValue)""#,
                  reason: caseNames),
            .init(message: #""Handed to \(channel)""#, reason: "a DeliveryChannel's raw value, never the tool's reply"),
            .init(message: #"outcome.isSent ? "Team learnings sent by \(request.channel.rawValue)." : "Team learnings not confirmed sent — they stay waiting on this phone.""#,
                  reason: caseNames),
            .init(message: #"outcome.isSent ? "Job handover sent by \(request.channel.rawValue), update \(sent.generation)." : "Job handover not confirmed sent.""#,
                  reason: "a case name and a number, never the expert"),
            .init(message: #"outcome.isSent ? "Kept rule chains shared by \(request.channel.rawValue)." : "Kept rule chains not shared; they stay kept on this phone.""#,
                  reason: caseNames),
            .init(message: #""Parts order sent by \(request.channel.rawValue).""#, reason: "a case name, never the parts"),
            .init(message: #""Job report sent by \(request.channel.rawValue).""#, reason: caseNames),
            .init(message: #""ActionButton: direct transcription requested (bg=\(UIApplication.shared.applicationState == .background))""#,
                  reason: "true or false"),
            .init(message: #""ActionButton: listening started (isListening=\(isListening))""#, reason: "true or false"),
            .init(message: #""Voice \(command.rawValue) demoted: \(rule.rawValue)""#, reason: caseNames),
            .init(message: #""Transcription: \(heard.count) characters""#, reason: "a length, never the words"),
            .init(message: #""Hermes failed (\(SafeErrorSummary(error))) — using normal path""#, reason: summary),
        ],
        "Glasses/MockDisplay/SimulatedDisplayLab.swift": [
            .init(message: #""Simulated Display: \(line)""#, reason: mockDisplay),
            .init(message: #"appState, "kit enabled, Display glasses paired, powered on and worn""#, reason: mockDisplay),
            .init(message: #"appState, "test server on port \(port)""#, reason: mockDisplay),
            .init(message: #"appState, "test server not started""#, reason: mockDisplay),
            .init(message: #"appState, "switched off""#, reason: mockDisplay),
            .init(message: #"appState, "test manual not written""#, reason: mockDisplay),
            .init(message: #"appState, "test manual installed (\(SimulatedDisplayTestManual.pageCount) pages)""#,
                  reason: mockDisplay),
        ],
        "Glasses/MockDisplay/SimulatedDisplayButtonRows.swift": [
            .init(message: #"appState, "button rows " + line"#, reason: mockDisplay),
        ],
        "Glasses/MockDisplay/SimulatedDisplayTallViews.swift": [
            .init(message: #"appState, "tall views " + line"#, reason: mockDisplay),
        ],
        "Glasses/MockDisplay/SimulatedDisplayWalkthrough.swift": [
            .init(message: #"appState, "walkthrough " + (line.split(separator: "\n").first.map(String.init) ?? line)"#,
                  reason: mockDisplay),
        ],
        "Services/AudioCapture/CaptureAudioRouter.swift": [
            .init(message: "summary", reason: "built just above from a case name, on or off, and yes or no"),
            .init(message: #""Capture audio engine failed to start (\(SafeErrorSummary(error)))""#, reason: summary),
        ],
        "Services/BroadcastService.swift": [
            .init(message: #""Broadcast published but wrote 0 bytes in \(Int(BroadcastStallPolicy.stallSeconds))s — reconnecting""#,
                  reason: numbers),
        ],
        "Services/Camera/MetaCameraBackend.swift": [
            .init(message: "message", reason: "debug(_:) handing its message to the camera's events; its calls are read",
                  count: 2),
            .init(message: #""Camera: session refused (\(SafeErrorSummary(error)))""#, reason: summary),
            .init(message: #""Camera: compatibility advisory (\(SafeErrorSummary(error)))""#, reason: summary),
            .init(message: #""Camera: session ended (\(SafeErrorSummary(error)))""#, reason: summary),
            .init(message: #""Camera error: \(CameraErrorPolicy.token(for: error))""#, reason: caseNames),
            .init(message: #""Camera stall recovery #\(stallRecoveryCount) (\(action))""#, reason: "a number and a case name"),
            .init(message: #""Camera: no frames after \(framelessStallRecoveries) rebuilds — asking for \(lowered)""#,
                  reason: "a number and one of the camera's own resolution words"),
        ],
        "Services/CameraService.swift": [
            .init(message: "message", reason: "hands on the backend's debug event, read at MetaCameraBackend"),
        ],
        "Services/Diagnostics/SubsystemProbes.swift": [
            .init(message: "message", reason: "hands on SubsystemTestRunner's log, read there"),
        ],
        "Services/Diagnostics/SubsystemTestRunner.swift": [
            .init(message: #""Self-test: " + Self.reportLine(test, outcome)"#,
                  reason: "the test's fixed name, pass or fail, a time and a fixed reason (SubsystemTestRunnerTests)"),
        ],
        "Services/Display/MetaDisplayBackend.swift": [
            .init(message: #""HUD clip \(ending.rawValue)""#, reason: caseNames),
            .init(message: #""HUD display did not start (\(outcome.rawValue))""#, reason: caseNames),
        ],
        "Services/GlassesDisplayService.swift": [
            .init(message: "message", reason: "hands on MetaDisplayBackend's onDebugEvent, read there"),
            .init(message: #""HUD display \(next.rawValue) (\(sessionReading.token))""#, reason: caseNames),
            .init(message: #""HUD clip ended: \(ending.rawValue)""#, reason: caseNames),
            .init(message: #""HUD error: \(failureReason(for: error))""#,
                  reason: "DisplayRefusalReason's fixed token, or " + summary),
        ],
        "Services/GlassesPhotoAlbum.swift": [
            .init(message: "message", reason: "report(_:) handing its message on; its calls are read"),
            .init(message: #""Photo library \(GlassesPhotoAlbumPolicy.describe(status)) — image not saved""#,
                  reason: "the system's authorization status, in the app's words"),
            .init(message: #""Photo library \(GlassesPhotoAlbumPolicy.describe(status)) — recording not saved""#,
                  reason: "the system's authorization status, in the app's words"),
            .init(message: #""Photo library access \(GlassesPhotoAlbumPolicy.describe(requested))""#,
                  reason: "the system's authorization status, in the app's words"),
            .init(message: #"saved ? "Photo saved to the \(albumName) album" : "Photo library save failed""#,
                  reason: "the album name is a constant"),
            .init(message: #"saved ? "Recording saved to the \(albumName) album" : "Photo library save failed""#,
                  reason: "the album name is a constant"),
        ],
        "Services/HermesBridge/HermesAgentAPIClient.swift": [
            .init(message: #""Hermes API: answered\(previous == nil ? "" : " (chained)")\(imageJPEG == nil ? "" : " with a picture")""#,
                  reason: "fixed words, never the answer"),
            .init(message: #""Hermes API: test connection — \(diagnosis.logToken)""#,
                  reason: "a case name or a status code, never the server's text"),
        ],
        "Services/HermesBridge/HermesBridgeService.swift": [
            .init(message: #""Hermes bridge: test connection — \(diagnosis.logToken)""#,
                  reason: "a case name or a status code, never the server's text"),
            .init(message: #""Hermes bridge: session reset failed (\(SafeErrorSummary(error)))""#, reason: summary),
            .init(message: #""Hermes bridge: receive failed (\(SafeErrorSummary(error)))""#, reason: summary),
            .init(message: #""Hermes bridge: photo request failed (\(SafeErrorSummary(error)))""#, reason: summary),
            .init(message: #""Hermes bridge: served photo (\(jpeg.count / 1024) KB)""#, reason: numbers),
        ],
        "Services/VideoRecordingService.swift": [
            .init(message: #""Recording dropped \(mismatchedAudioBuffers) mis-formatted audio buffer(s)""#, reason: numbers),
            .init(message: #""Recording filed — app folder: \(outcome.savedToLibrary ? "yes" : "no"), " + "photos: \(photosState), " + "chosen folder: \(outcome.folderCopyURL == nil ? (outcome.folderRequested ? "failed" : "none") : "yes")""#,
                  reason: "fixed words for what was saved; never a file or a folder"),
        ],
    ]

    // MARK: - The app's source

    private static var sourcesRoot: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("OpenGlasses/Sources")
    }

    /// Each file that could hold a message, by its path under `Sources`.
    private func sources() throws -> [String: String] {
        let root = Self.sourcesRoot
        let paths = try FileManager.default.subpathsOfDirectory(atPath: root.path).filter { $0.hasSuffix(".swift") }
        XCTAssertGreaterThan(paths.count, 500, "the guard has lost sight of the sources")
        var found: [String: String] = [:]
        for path in paths {
            let text = try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
            if text.contains("DebugEvent") || text.contains("send(.debug") || Self.helpers[path] != nil {
                found[path] = text
            }
        }
        return found
    }

    func testEveryMessageBuiltFromAValueIsListedWithItsReason() throws {
        let sources = try sources()
        XCTAssertEqual(Set(Self.helpers.keys).subtracting(sources.keys), [], "a helper's file has moved")
        var problems: [String] = []
        for path in Set(sources.keys).union(Self.allowed.keys).sorted() {
            let found = sources[path].map {
                DebugMessageScanner.unfixedMessages(in: $0, helpers: Self.helpers[path] ?? [])
            } ?? []
            let counts = Dictionary(found.map { ($0, 1) }, uniquingKeysWith: +)
            let expected = Dictionary((Self.allowed[path] ?? []).map { ($0.message, $0.count) }, uniquingKeysWith: +)
            for message in Set(counts.keys).union(expected.keys).sorted()
            where counts[message] ?? 0 != expected[message] ?? 0 {
                problems.append("\(path): found \(counts[message] ?? 0), listed \(expected[message] ?? 0): \(message)")
            }
        }
        XCTAssertEqual(problems, [],
                       "The debug log holds fixed words, counts, case names and SafeErrorSummary. Make the "
                           + "message one of those, then list it here with why it's safe:\n"
                           + problems.joined(separator: "\n"))
    }

    func testEveryEntryHasAReason() {
        for (path, entries) in Self.allowed {
            for entry in entries { XCTAssertGreaterThan(entry.reason.count, 8, "\(path): \(entry.message)") }
        }
    }

    /// A sink handed on as a value (`onDebugEvent = appState.addDebugEvent`) would take its messages
    /// where this guard can't read them.
    func testTheSinksAreOnlyCalled() throws {
        let escapes = try sources().flatMap { path, text in
            DebugMessageScanner.escapes(in: text).map { "\(path): \($0)" }
        }
        XCTAssertEqual(escapes.sorted(), [])
    }

    /// Only `AppState` writes to the log and its file, through the sinks above.
    func testNothingElseWritesToTheLog() throws {
        for (path, text) in try sources() where path != "App/OpenGlassesApp.swift" {
            XCTAssertFalse(text.contains("DebugEventLog.shared.append("), path)
            XCTAssertFalse(text.contains("debugEvents.append("), path)
            XCTAssertFalse(text.contains("debugEvents.insert("), path)
        }
    }

    // MARK: - The scanner itself

    func testItReadsAMessageSplitOverLines() {
        let source = #"""
            func send(to customer: Customer) {
                appState.addDebugEvent(
                    "Order for " // the customer's name
                        + "\(customer.name)"
                )
            }
            """#
        XCTAssertEqual(DebugMessageScanner.unfixedMessages(in: source), [#""Order for " + "\(customer.name)""#])
    }

    func testItReadsEverySinkVariablesAndHelpers() {
        let source = #"""
            AppState.persistDebugEvent(line)
            display.onDebugEvent?(title)
            onDebugEvent!(error.localizedDescription)
            service.onDebugEvent = { [weak self] text in self?.addDebugEvent(text) }
            runner = Runner(log: { addDebugEvent($0) })
            events.send(.debug(reply))
            say("to \(recipient)")
            """#
        XCTAssertEqual(Set(DebugMessageScanner.unfixedMessages(in: source)),
                       ["line", "title", "error.localizedDescription", "text", "$0", "reply"])
        XCTAssertTrue(DebugMessageScanner.unfixedMessages(in: source, helpers: ["say"]).contains(#""to \(recipient)""#))
    }

    func testOnlyPlainTextNeedsNoEntry() {
        let source = #"""
            addDebugEvent("Display offer shown")
            addDebugEvent("Two parts, " + "one (message)")
            // addDebugEvent(customer.name)
            /* addDebugEvent(part.number) */
            func addDebugEvent(_ message: String) {}
            let quoted = "addDebugEvent(secret)"
            myaddDebugEvent(other)
            """#
        XCTAssertEqual(DebugMessageScanner.unfixedMessages(in: source), [])
        for risky in [#"addDebugEvent(flag ? "a" : name)"#, #"addDebugEvent("a" + name)"#, #"addDebugEvent("\(name)")"#,
                      ##"addDebugEvent(#"\#(name)"#)"##, "addDebugEvent(\"\"\"\nOrder \\(name)\n\"\"\")"] {
            XCTAssertEqual(DebugMessageScanner.unfixedMessages(in: risky).count, 1, risky)
        }
    }

    func testItFindsASinkHandedOnAsAValue() {
        XCTAssertEqual(DebugMessageScanner.escapes(in: "service.onDebugEvent = appState.addDebugEvent").count, 2)
        XCTAssertEqual(DebugMessageScanner.escapes(in: "lines.forEach(addDebugEvent)").count, 1)
        XCTAssertEqual(DebugMessageScanner.escapes(in: """
            var onDebugEvent: ((String) -> Void)?
            service.onDebugEvent = { [weak self] message in self?.addDebugEvent(message) }
            onDebugEvent?("Started")
            """), [])
    }

    /// One more copy of a listed message is still a new message: `addDebugEvent(message)` can be
    /// anything.
    func testEveryCopyIsCounted() {
        let source = "addDebugEvent(message)\naddDebugEvent(message)"
        XCTAssertEqual(DebugMessageScanner.unfixedMessages(in: source), ["message", "message"])
    }
}
