import AppIntents
import Foundation

/// The one generic Siri intent behind the user-curated action catalog (Plan BQ P1).
/// "Run *daily briefing* on OpenGlasses" — the `action` entity resolves against whatever
/// the user has exposed in Settings → Tools & Skills → Siri & Search.
struct RunGlassesActionIntent: AppIntent {
    static var title: LocalizedStringResource = "Run Avenkin Action"
    // App Intent metadata must not name a reserved term — App Store Connect rejects the upload
    // with ITMS-90626 ("Invalid Siri Support") if a title or description contains "Siri" (or
    // "Apple"). Ordinary UI copy is unaffected; only extracted intent metadata is scanned.
    static var description = IntentDescription(
        "Run an Avenkin action you've exposed for voice — built-in, authored, or custom"
    )

    static var isDiscoverable: Bool { true }
    static var openAppWhenRun: Bool = true

    @Parameter(title: "Action")
    var action: SiriActionEntity

    /// Only "Remember Something" uses it, and asks for it when it is missing.
    @Parameter(title: "Fact", description: "What to remember, for the Remember Something action")
    var fact: String?

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog & ShowsSnippetView {
        let appState = try await IntentSupport.awaitConnectedAppState()
        let catalog = SiriActionCatalogProvider.current()

        guard let entry = catalog.entry(id: action.id) else {
            throw SiriActionError.notFound
        }
        // A stream on air can always be stopped, even with its action turned off.
        guard entry.isEnabled
                || (entry.binding == .builtin(id: "broadcast_toggle") && appState.broadcastService.isBroadcasting) else {
            throw SiriActionError.disabled
        }

        let result: String
        if entry.binding == .builtin(id: RememberFactIntent.actionID) {
            guard let fact else { throw $fact.needsValueError("What should I remember?") }
            result = DirectFactWriter(store: appState.userMemory).save(fact)
        } else {
            result = try await SiriActionDispatcher.run(entry.binding, appState: appState)
        }
        let snippet = AnswerSnippetView(personaName: nil, answer: result)
        return .result(value: result, dialog: IntentDialog(stringLiteral: result), view: snippet)
    }
}

enum SiriActionError: Error, CustomLocalizedStringResourceConvertible {
    case notFound
    case disabled
    case busy
    case noResponse

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .notFound:
            return "That action no longer exists. Check Avenkin Settings → Tools & Skills → Siri & Search."
        case .disabled:
            return "That action is turned off in Avenkin Settings → Tools & Skills → Siri & Search."
        case .busy:
            return "Avenkin is busy with another request. Try again in a moment."
        case .noResponse:
            return "Avenkin didn't return a response. Try again."
        }
    }
}

/// Maps a `SiriActionBinding` to the app machinery that fulfils it. Tool failures come back
/// as speakable text (not thrown) so Siri reads something useful instead of a generic error.
@MainActor
enum SiriActionDispatcher {

    /// Why this binding can't run, or nil to proceed.
    ///
    /// The catalog drops such a binding at admission, but an action saved by an earlier build is
    /// already in `SiriExposureConfig` — so the dispatcher re-decides rather than trusting that
    /// what reached it was screened. Pure, so the refusal is asserted without an `AppState`.
    static func refusalReason(for binding: SiriActionBinding) -> String? {
        if case .builtin(let id) = binding, !GlassesSupportPolicy.isSupported,
           BuiltinSiriAction.glassesOnlyIDs.contains(id) {
            return GlassesSupportPolicy.unavailableReason()
        }
        guard let tool = binding.toolName, ComposedToolPolicy.isRestrictedTarget(tool) else {
            return nil
        }
        return ComposedToolPolicy.refusalMessage(target: tool)
    }

    static func run(_ binding: SiriActionBinding, appState: AppState) async throws -> String {
        if let refusal = refusalReason(for: binding) { return refusal }
        switch binding {
        case .builtin(let id):
            return try await BuiltinActionRunner.run(id, appState: appState)

        case .prompt(let text):
            guard !appState.isProcessing else { throw SiriActionError.busy }
            await appState.sendTextMessage(text, speakResponse: false)
            let answer = appState.lastResponse.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !answer.isEmpty else { throw SiriActionError.noResponse }
            return answer

        case .tool(let name, let argsJSON):
            return await IntentSupport.runTool(name, args: Self.parseArgs(argsJSON), appState: appState)

        case .capability(let kind, let id):
            switch kind {
            case .captureFlow:
                return await IntentSupport.runTool(
                    "capture_flow", args: ["action": "start", "flow_id": id], appState: appState)
            case .procedure:
                return await IntentSupport.runTool(
                    "procedure_runner", args: ["action": "start", "procedure_id": id], appState: appState)
            case .playbook:
                return await IntentSupport.runTool(
                    "playbook", args: ["action": "start", "playbook_id": id], appState: appState)
            case .customTool:
                return await IntentSupport.runTool(id, args: [:], appState: appState)
            case .gridAction:
                return await runGridAction(id, appState: appState)
            }
        }
    }

    /// A grid tile, run by the id the grid itself uses, through the grid's own dispatcher.
    ///
    /// No second execution path: `HomeGridDispatcher` is what a tap on the tile calls, and
    /// `AppState` is the same `HomeGridSession` conformance the dock passes it. What a phrase or a
    /// hardware button can do is therefore exactly what the tile could do, by construction.
    private static func runGridAction(_ id: String, appState: AppState) async -> String {
        guard let entry = HomeGridCatalog.entry(id: id, quickActions: Config.quickActions) else {
            return String(localized: "That action is no longer on your grid.")
        }
        await HomeGridDispatcher.run(entry, on: appState)
        // Speed-dial actions that aren't prompts (a light, a shortcut) leave no reply to read —
        // the tile's own name is the honest acknowledgement rather than a stale earlier answer.
        let answer = appState.lastResponse.trimmingCharacters(in: .whitespacesAndNewlines)
        if case .quickAction(let action) = entry,
           action.type != .prompt, action.type != .photoThenPrompt {
            return String(localized: "\(action.displayName) done.")
        }
        return answer.isEmpty ? String(localized: "\(entry.label) done.") : answer
    }

    static func parseArgs(_ json: String) -> [String: Any] {
        let trimmed = json.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let data = trimmed.data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return [:]
        }
        return object
    }
}

/// Fulfils the curated built-in actions — the same `AppState` calls the static intents make,
/// returned as a uniform speakable string.
@MainActor
enum BuiltinActionRunner {
    static func run(_ id: String, appState: AppState) async throws -> String {
        if let refusal = SiriActionDispatcher.refusalReason(for: .builtin(id: id)) { return refusal }
        switch id {
        case "take_photo":
            await appState.captureAndAnalyzePhoto()
            return nonEmpty(appState.lastResponse, fallback: String(localized: "Photo captured."))

        case "capture_photo":
            guard appState.cameraService.hasPhotoLink else { return String(localized: "Connect your glasses first.") }
            await appState.capturePhotoSilently()
            return String(localized: "Photo saved.")

        case "record_video":
            guard appState.isConnected else { return String(localized: "Connect your glasses first.") }
            await appState.toggleRecording()
            return appState.videoRecorder.isRecording ? String(localized: "Recording started.") : String(localized: "Recording stopped.")

        case "describe_scene": return await vision(.describe, appState)
        case "read_text": return await vision(.read, appState)
        case "translate_text": return await vision(.translate, appState)
        case "analyze_food": return await vision(.health, appState)
        case "identify_object": return await vision(.identify, appState)
        case "describe_environment": return await vision(.accessibility, appState)

        case "connect_glasses":
            await appState.connectAndListen()
            return appState.isConnected ? String(localized: "Connected and listening.")
                                        : String(localized: "Listening on your phone — glasses aren't connected.")

        case "disconnect_glasses":
            guard appState.isConnected else { return String(localized: "Glasses are already disconnected.") }
            appState.disconnectGlasses()
            return String(localized: "Glasses disconnected.")

        case "toggle_glasses":
            if appState.isConnected {
                appState.disconnectGlasses()
                return String(localized: "Glasses disconnected.")
            }
            await appState.connectAndListen()
            return appState.isConnected ? String(localized: "Connected and listening.")
                                        : String(localized: "Listening on your phone — glasses aren't connected.")

        case "listening_on":
            UserDefaults.standard.set(true, forKey: "listeningEnabled")
            appState.wakeAssistant(PrivacyToken("listeningOn"))
            appState.setListeningEnabled(true)
            return String(localized: "Listening enabled.")

        case "listening_off":
            UserDefaults.standard.set(false, forKey: "listeningEnabled")
            appState.setListeningEnabled(false)
            return String(localized: "Listening disabled.")

        case "assistant_sleep":
            guard appState.assistantCanSleep else {
                return String(localized: "The assistant isn't listening for its wake phrase, so there's nothing to put to sleep.")
            }
            await appState.putAssistantToSleep(.siri)
            return String(localized: "Asleep. Tap the mic to wake it.")

        case "assistant_wake":
            guard appState.assistantAsleep else { return String(localized: "The assistant is already awake.") }
            appState.wakeAssistant(PrivacyToken("siri"))
            return String(localized: "Awake.")

        case "gemini_live_toggle":
            // Plan FF P1/PR3 — through the one activation owner, like every other entry point.
            let target = appState.liveTargetMode
            if appState.isSessionActive(target) {
                appState.stopLiveSession(target, source: .siriShortcut)
                return String(localized: "Live session stopped.")
            }
            await appState.requestLiveSession(target, source: .siriShortcut)
            return String(localized: "Live session started.")

        case let modeId where modeId.hasPrefix("live_mode_"):
            return try await startLiveMode(String(modeId.dropFirst("live_mode_".count)), appState)

        case "memory_rewind":
            return await IntentSupport.runTool("memory_rewind", args: ["action": "rewind"], appState: appState)
        case "daily_briefing":
            return await IntentSupport.runTool("daily_briefing", args: [:], appState: appState)
        case "teleprompter_start":
            return await IntentSupport.runTool("teleprompter", args: ["action": "start"], appState: appState)
        case "teleprompter_stop":
            return await IntentSupport.runTool("teleprompter", args: ["action": "stop"], appState: appState)
        case "meeting_summary":
            return await IntentSupport.runTool("meeting_summary", args: [:], appState: appState)
        case "save_location":
            return await IntentSupport.runTool("save_location", args: [:], appState: appState)

        case "broadcast_toggle":
            return await appState.toggleBroadcastFromIntent().message

        default:
            throw SiriActionError.notFound
        }
    }

    private static func vision(_ mode: QuickVisionMode, _ appState: AppState) async -> String {
        await appState.capturePhotoAndSend(prompt: mode.prompt)
        return nonEmpty(appState.lastResponse, fallback: String(localized: "Done."))
    }

    private static func startLiveMode(_ mode: String, _ appState: AppState) async throws -> String {
        Config.setActiveLiveAIModeId(mode)
        await appState.requestLiveSession(appState.liveTargetMode, source: .siriShortcut, restartIfActive: true)
        return String(localized: "Live session started.")
    }

    private static func nonEmpty(_ value: String, fallback: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? fallback : trimmed
    }
}
