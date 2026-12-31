import Network
import XCTest
@testable import OpenGlasses

/// What the Activity trail says about the tools that reach another person, share data or control a
/// device: a refusal or a question never reads as sent, shared, played or switched. Every call runs
/// the real tool through the real router. Every name, message and device is invented.
@MainActor
final class MessageAndDeviceTrailTests: XCTestCase {

    private var probe: TrailProbe!
    private var root: URL!

    override func setUp() {
        super.setUp()
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("MessageAndDeviceTrailTests-\(UUID().uuidString)", isDirectory: true)
        probe = TrailProbe()
    }

    override func tearDown() {
        probe.cleanUp()
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    @discardableResult
    private func expect(_ title: String?, _ tool: any NativeTool, _ args: [String: Any], _ note: String = "",
                        file: StaticString = #filePath, line: UInt = #line) async -> String {
        let (reply, made) = await probe.run(tool, args, file: file, line: line)
        XCTAssertEqual(made, title, "\(tool.name) \(args) \(note): \(reply.prefix(200))", file: file, line: line)
        return reply
    }

    // MARK: - Messages and calls

    func testAMessageThatWasNotOpenedSaysSo() async {
        await expect("Didn't open a message", SendMessageTool(), [:], "nobody to send to")
        await expect("Didn't open a message", SendMessageTool(), ["to": "+15550100"], "no words")
        await expect("Didn't open a message", MultiChannelMessageTool(), [:], "no channel")
        await expect("Didn't open a message", MultiChannelMessageTool(), ["channel": "email"], "no words")
        await expect("Didn't open a message", MultiChannelMessageTool(), ["channel": "pigeon", "body": "Hello"])
        await expect("Didn't open a message", MultiChannelMessageTool(), ["channel": "whatsapp", "to": "+15550100", "body": "Hello"],
                     "WhatsApp is not on this simulator")
        await expect("Didn't open an app", AsianMessagingTool(), [:], "no app")
        await expect("Didn't open an app", AsianMessagingTool(), ["app": "line"], "LINE is not on this simulator")
    }

    func testACallThatWasNotOpenedSaysSo() async {
        await expect("Didn't open a call", PhoneCallTool(), [:], "nobody to call")
        await expect("Didn't open a call", PhoneCallTool(), ["number": "+15550100"], "a simulator can't call")
    }

    func testAnAppThatWasNotOpenedSaysSo() async {
        await expect("Didn't open an app", OpenAppTool(), [:], "no app named")
        await expect("Didn't open an app", OpenAppTool(), ["app_name": "No Such App"])
        await expect("Didn't open an app", ChineseAppsTool(), [:], "no app named")
        await expect("Didn't open an app", ChineseAppsTool(), ["app": "wechat"], "WeChat is not on this simulator")
    }

    /// An opener that answers for iOS, and keeps what it was asked to open.
    private final class Opener {
        var accepts = true
        private(set) var opened: [URL] = []
        var link: AppLinkOpener {
            AppLinkOpener(canOpen: { _ in true }, open: { [self] url in
                opened.append(url)
                return accepts
            })
        }
    }

    func testWhatOnlyOpensAnotherAppSaysOpenedNeverSentOrCalled() async {
        let opener = Opener()
        var message = SendMessageTool(), channel = MultiChannelMessageTool(), call = PhoneCallTool()
        var app = OpenAppTool(), chinese = ChineseAppsTool(), asian = AsianMessagingTool()
        message.opener = opener.link
        channel.opener = opener.link
        call.opener = opener.link
        app.opener = opener.link
        chinese.opener = opener.link
        asian.opener = opener.link
        let calls: [(any NativeTool, [String: Any], String, String)] = [
            (message, ["to": "+15550100", "body": "Hello"], "Opened a message for you to send", "Didn't open a message"),
            (channel, ["channel": "email", "to": "a@example.com", "body": "Hello"],
             "Opened a message for you to send", "Didn't open a message"),
            (channel, ["channel": "whatsapp", "to": "+15550100", "body": "Hello"],
             "Opened a message for you to send", "Didn't open a message"),
            (channel, ["channel": "telegram", "to": "example", "body": "Hello"],
             "Opened a message for you to send", "Didn't open a message"),
            (call, ["number": "+15550100"], "Opened a call for you to make", "Didn't open a call"),
            (app, ["app_name": "Maps"], "Opened an app for you", "Didn't open an app"),
            (chinese, ["app": "wechat"], "Opened an app for you", "Didn't open an app"),
            // It carries no message: the app is all that opens.
            (asian, ["app": "line"], "Opened an app for you", "Didn't open an app"),
        ]
        for (tool, args, opened, not) in calls {
            opener.accepts = true
            await expect(opened, tool, args)
            opener.accepts = false
            let refused = await expect(not, tool, args, "iOS refused the link")
            XCTAssertFalse(refused.hasPrefix("Opening") || refused.hasPrefix("Calling"), refused)
        }
        XCTAssertEqual(opener.opened.count, calls.count * 2)
    }

    /// iOS may not answer until the wearer taps, so nothing is claimed for a call it never answered.
    func testACallIOSHasNotAnsweredForClaimsNothing() async throws {
        let link = AppLinkOpener(canOpen: { _ in true }, open: { _ in
            try? await Task.sleep(for: .seconds(30))
            return true
        })
        let url = try XCTUnwrap(URL(string: "tel://+15550100"))
        let answer = await link.openCall(url, answerWait: .milliseconds(20))
        XCTAssertNil(answer)
        var call = PhoneCallTool()
        call.opener = link
        await expect("Tried to open a call", call, ["number": "+15550100"])
    }

    // MARK: - Clinical data

    func testClinicalDataIsExportedOnlyWhenAFileOrAnUploadWasMade() async throws {
        let suite = "MessageAndDeviceTrailTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let secrets = InMemoryFHIRSecretStore()
        let service = MedicalExportService(
            configurationStore: FHIRConfigurationStore(defaults: defaults, credentials: secrets, contexts: secrets),
            leases: MedicalExportLeaseCoordinator(store: MedicalExportFileStore(root: root, protector: RecordingProtector())))
        let tool = MedicalExportTool(exportService: service, videoRecorder: nil)
        let not = "Didn't export your clinical data"
        await expect(not, tool, [:], "no action")
        await expect(not, tool, ["action": "export_file"], "no transcript")
        await expect(not, tool, ["action": "share"], "no transcript")
        await expect(not, tool, ["action": "export_fhir", "transcript": "Invented note"], "no server is set up")
        await expect(not, tool, ["action": "fax", "transcript": "Invented note"])
        await expect("Made a file of your clinical data", tool, ["action": "export_file", "transcript": "Invented note"])
        // Only the share sheet opens: what happens there is the wearer's.
        await expect("Prepared your clinical data for you to share", tool, ["action": "share", "transcript": "Invented note"])
    }

    // MARK: - The home

    func testAHomeCallWithNoActionChangedNothing() async {
        await expect("Didn't change anything in your home", HomeKitTool(), [:])
    }

    /// Answers every request on loopback with one status and body.
    private final class HomeServer: @unchecked Sendable {
        private let listener: NWListener
        private(set) var port: UInt16 = 0
        var status = 200
        var body = "[]"
        /// What `GET /api/states/<entity>` answers; nil answers `body`.
        var entityState: String?
        /// How many commands arrived.
        private(set) var commands = 0

        init() throws { listener = try NWListener(using: .tcp, on: .any) }

        func start() async {
            await withCheckedContinuation { (ready: CheckedContinuation<Void, Never>) in
                listener.stateUpdateHandler = { [weak self] state in
                    guard case .ready = state else { return }
                    self?.port = self?.listener.port?.rawValue ?? 0
                    self?.listener.stateUpdateHandler = nil
                    ready.resume()
                }
                listener.newConnectionHandler = { [weak self] connection in
                    connection.start(queue: .global())
                    connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, _, _ in
                        guard let self else { return }
                        let request = String(decoding: data ?? Data(), as: UTF8.self)
                        if request.hasPrefix("POST /api/services/") { self.commands += 1 }
                        let body = request.hasPrefix("GET /api/states/") ? self.entityState ?? self.body : self.body
                        let reply = "HTTP/1.1 \(self.status) X\r\nContent-Type: application/json\r\n"
                            + "Content-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
                        connection.send(content: Data(reply.utf8), completion: .contentProcessed { _ in connection.cancel() })
                    }
                }
                listener.start(queue: .global())
            }
        }

        func stop() { listener.cancel() }
    }

    func testAHomeAssistantCommandIsSentOnlyWhenItWasTaken() async throws {
        let (url, token) = (Config.homeAssistantURL, Config.homeAssistantToken)
        defer {
            Config.setHomeAssistantURL(url)
            Config.setHomeAssistantToken(token)
        }
        let tool = HomeAssistantTool()
        let not = "Didn't send a command to your home"
        let light: [String: Any] = ["action": "toggle", "entity_id": "light.example_lamp"]
        Config.setHomeAssistantURL("")
        await expect(not, tool, light, "not set up")

        let server = try HomeServer()
        await server.start()
        defer { server.stop() }
        Config.setHomeAssistantURL("http://127.0.0.1:\(server.port)")
        Config.setHomeAssistantToken("test-token")
        await expect(not, tool, ["action": "toggle"], "which entity?")
        await expect(not, tool, ["action": "converse"], "what should it be told?")
        await expect(not, tool, ["action": "wander"])
        await expect(not, tool, ["action": "call_service", "entity_id": "light.example_lamp", "data": ["code": "1"]])
        await expect("Didn't run a home automation", tool, ["action": "run_automation"], "which automation?")
        await expect("Sent a command to your home", tool, light)
        // Taking the request is not running it: the automation's own conditions decide.
        await expect("Asked your home to run an automation", tool,
                     ["action": "run_automation", "entity_id": "automation.example_evening"])
        await expect(nil, tool, ["action": "list"])
        await expect(nil, tool, ["action": "get_state", "entity_id": "light.example_lamp"])

        server.status = 500
        await expect(not, tool, light, "the home refused it")
        await expect("Didn't run a home automation", tool,
                     ["action": "run_automation", "entity_id": "automation.example_evening"], "the home refused it")
    }

    /// Home Assistant answers an empty list both when a light was already off and when it never moved.
    func testAHomeCommandIsDoneOnlyWhenTheDeviceSaysSo() async throws {
        let (url, token) = (Config.homeAssistantURL, Config.homeAssistantToken)
        defer {
            Config.setHomeAssistantURL(url)
            Config.setHomeAssistantToken(token)
        }
        let server = try HomeServer()
        await server.start()
        defer { server.stop() }
        Config.setHomeAssistantURL("http://127.0.0.1:\(server.port)")
        Config.setHomeAssistantToken("test-token")
        let tool = HomeAssistantTool()
        let off: [String: Any] = ["action": "call_service", "service": "turn_off", "entity_id": "light.example_lamp"]
        func state(_ value: String) -> String {
            #"{"entity_id":"light.example_lamp","state":"\#(value)","attributes":{"friendly_name":"Example lamp"}}"#
        }
        func favourite() async -> Bool {
            await tool.runFavourite(domain: "light", service: "turn_off", entityId: "light.example_lamp", data: [:])
        }

        server.entityState = state("off")
        var reply = await expect("Sent a command to your home", tool, off)
        XCTAssertEqual(reply, "Done — Example lamp off.")
        var ran = await favourite()
        XCTAssertTrue(ran)

        server.entityState = state("unavailable")
        let before = server.commands
        reply = await expect("Sent a command to your home", tool, off, "the lamp never moved")
        XCTAssertFalse(reply.hasPrefix("Done"), reply)
        XCTAssertTrue(reply.contains("Example lamp did not change: it reads unavailable"), reply)
        XCTAssertEqual(server.commands, before + 1, "a command that did nothing is not sent again")
        ran = await favourite()
        XCTAssertFalse(ran, "the lens must not show a tick")

        // Nothing readable came back: it was sent, and that is all anyone knows.
        server.entityState = "[]"
        reply = await expect("Sent a command to your home", tool, off)
        XCTAssertTrue(reply.hasPrefix("Sent turn_off to light.example lamp."), reply)
    }

    // MARK: - Music

    func testMusicIsTitledForWhatThePlayerDid() async {
        let apple = RecordingMusicProvider(id: .appleMusic)
        var spotifyOpens = false
        var tool = MusicControlTool()
        tool.makeEnvironment = {
            MusicControlEnvironment(
                appleMusic: apple, homeAssistant: nil, homeAssistantClient: nil,
                homeAssistantUnavailableLine: MusicPhraser.speakersNeedHomeAssistant,
                defaultProvider: .appleMusic, defaultSpeakerEntityId: nil, hiddenSpeakers: [],
                askWhenUnsure: true, appleMusicPlaying: { false }, postUserPlaybackRequested: {},
                openSpotifySearch: { _ in spotifyOpens })
        }
        let not = "Didn't change what's playing"
        await expect(not, tool, [:], "no action")
        await expect(not, tool, ["action": "play_song"], "no song")
        await expect(not, tool, ["action": "volume"], "no level")
        await expect(not, tool, ["action": "wander"])
        await expect("Started your music", tool, ["action": "play"])
        await expect("Paused your music", tool, ["action": "stop"])
        await expect("Skipped to the next track", tool, ["action": "skip"])
        await expect("Changed what's playing", tool, ["action": "play_song", "query": "Example Song"])
        await expect("Changed the volume", tool, ["action": "louder"])
        await expect("Added something to your music library", tool, ["action": "save"])
        await expect(nil, tool, ["action": "now_playing"])
        await expect(nil, tool, ["action": "speakers"])
        await expect(nil, tool, ["action": "list_devices"])
        for reply in [MusicCommandResult.failed("Nothing is queued."), .unsupported("It can't do that.")] {
            apple.reply = reply
            for action in ["play", "pause", "next", "louder", "save"] {
                await expect(not, tool, ["action": action], reply.spoken)
            }
        }
        spotifyOpens = true
        await expect("Opened a music search for you", tool, ["action": "play_song", "query": "Example Song on Spotify"],
                     "nothing plays until a tap")
    }

    // MARK: - This phone

    func testThePhonesOwnControlsSayWhenTheyChangedNothing() async {
        await expect("Didn't switch the torch", FlashlightTool(), ["action": "on"], "a simulator has none")
        await expect(nil, BrightnessTool(), [:], "asking for the level")
        await expect("Didn't change your screen brightness", BrightnessTool(), ["level": "purple"])
        var shortcut = SiriShortcutsTool()
        shortcut.isAppActive = { false }
        await expect("Didn't run a Shortcut", shortcut, [:], "none named")
        // The app isn't open: recorded as a call that failed, which the trail titles as only tried.
        let (outcome, title) = await probe.runToOutcome(shortcut, ["shortcut_name": "Example"])
        XCTAssertEqual(outcome, .failedBeforeExecution(reason: ShortcutRunner.notInForegroundMessage))
        XCTAssertEqual(title, "Tried to run a Shortcut")
        await expect("Didn't run a quick action", QuickActionTool(), ["action": "run"], "none named")
        await expect("Didn't run a quick action", QuickActionTool(), ["action": "wander"])
        await expect(nil, QuickActionTool(), [:], "no action lists them")
    }

    private final class Tiles: AppStateProtocol {
        private(set) var pressed: [String] = []
        func executeQuickAction(_ action: QuickAction) async { pressed.append(action.label) }
    }

    func testAQuickActionIsStartedAndAShortcutIsOpened() async {
        let before = Config.quickActions
        defer { Config.setQuickActions(before) }
        Config.setQuickActions([QuickAction(id: "example", label: "Example Tile", icon: "star", type: .prompt,
                                            promptText: "Say hello")])
        let tiles = Tiles(), opener = Opener()
        var tool = QuickActionTool()
        tool.opener = opener.link
        await expect("Didn't run a quick action", tool, ["action": "run", "name": "Example Tile"], "nothing to press it")
        tool.appState = tiles
        await expect("Started a quick action for you", tool, ["action": "run", "name": "Example Tile"])
        XCTAssertEqual(tiles.pressed, ["Example Tile"])
        await expect("Opened a Shortcut for you", tool, ["action": "run", "name": "Zebra"], "not a tile")
        opener.accepts = false
        await expect("Didn't run a quick action", tool, ["action": "run", "name": "Zebra"], "Shortcuts didn't open")
    }

    /// A Shortcut that was cancelled or stopped on an error came back, but didn't finish.
    func testHowAShortcutEndedIsKept() async throws {
        let manager = ShortcutCallbackManager()
        let ends: [(String, ShortcutCallbackManager.Reply)] = [
            ("shortcut-result?cb=t&output=Milk", .init(text: "Milk", ending: .finished)),
            ("shortcut-result?cb=t", .init(text: "Shortcut completed successfully.", ending: .finished)),
            ("shortcut-cancel?cb=t", .init(text: "Shortcut was cancelled.", ending: .cancelled)),
            ("shortcut-error?cb=t&errorMessage=No%20list",
             .init(text: "Shortcut encountered an error.", ending: .failed(reason: "No list"))),
        ]
        for (link, expected) in ends {
            manager.setPending(toolName: "run_shortcut", callbackToken: "t")
            let wait = Task { await manager.waitForReply(timeout: 5) }
            for _ in 0..<5 { await Task.yield() }
            manager.handleCallback(url: try XCTUnwrap(URL(string: "openglasses://" + link)))
            let reply = await wait.value
            XCTAssertEqual(reply, expected, link)
            XCTAssertEqual(reply?.finished, link.hasPrefix("shortcut-result"), link)
        }
        manager.setPending(toolName: "run_shortcut", callbackToken: "t")
        let none = await manager.waitForReply(timeout: 0.05)
        XCTAssertNil(none, "nothing came back")
    }

    func testLookingAtTheGatewaysSkillsUsesNone() async {
        for action in ["list_skills", "skill_info", "gateway_status", "search_skills"] {
            await expect(nil, OpenClawSkillsTool(), ["action": action])
        }
    }

    // MARK: - A coding agent

    private struct Agent: AgentHarness {
        var takesReplies = true
        let kind: AgentHarnessKind = .custom
        var displayName: String { "Example Agent" }
        var isConfigured: Bool { true }
        func start(prompt: String, project: String?) async throws -> AgentRun {
            AgentRun(id: "r1", harness: kind, prompt: prompt, project: project, startedAt: Date())
        }
        func events(for run: AgentRun) -> AsyncStream<AgentEvent> { AsyncStream { $0.finish() } }
        func status(_ run: AgentRun) async throws -> AgentRunStatus { run.status }
        func cancel(_ run: AgentRun) async throws {}
        func respondToInput(_ run: AgentRun, reply: AgentReply) async throws {
            if !takesReplies { throw URLError(.notConnectedToInternet) }
        }
    }

    func testACodingAgentsAnswersAreTitledForWhatItWasTold() async {
        let agentMode = Config.agentModeEnabled
        let shared = AgentSessionService.shared
        defer {
            shared.requestUserConsent = nil
            shared.requestUserText = nil
            shared.handle(.completed(AgentRunResult()))
            Config.setAgentModeEnabled(agentMode)
        }
        let tool = AgentControlTool()
        Config.setAgentModeEnabled(false)
        await expect("Didn't start a coding-agent run", tool, ["action": "start", "prompt": "Tidy the tests"], "isn't allowed to work on its own yet")
        Config.setAgentModeEnabled(true)
        shared.speak = { _ in }
        shared.setHarness(Agent())
        shared.handle(.completed(AgentRunResult()))

        func ask(_ id: String, _ kind: AgentQuestion.Kind) {
            shared.handle(.started(AgentRun(id: "r1", harness: .custom, prompt: "p", project: nil, status: .running,
                                            startedAt: Date())))
            shared.handle(.awaitingInput(AgentQuestion(id: id, revision: 0, kind: kind, prompt: "\(id)?", runID: "r1")))
        }

        await expect("Didn't start a coding-agent run", tool, ["action": "start"], "no task")
        await expect("Didn't cancel a coding-agent run", tool, ["action": "cancel"], "none is running")
        await expect("Didn't approve a coding-agent step", tool, ["action": "confirm"], "nothing is waiting")
        await expect("Didn't decline a coding-agent step", tool, ["action": "deny"], "nothing is waiting")
        await expect("Didn't answer a coding agent's question", tool, ["action": "answer", "text": "Yes"], "nothing is waiting")
        await expect("Didn't send a coding agent your answer again", tool, ["action": "retry"], "there is none")
        await expect("Didn't change a coding-agent run", tool, ["action": "wander"])
        await expect("Didn't switch your coding agent", tool, ["action": "switch_harness", "harness": "No Such Agent"])
        for action in ["status", "replay", "repeat", "again"] { await expect(nil, tool, ["action": action]) }

        shared.requestUserConsent = { _ in .approved }
        ask("q1", .approval(actionSummary: "push"))
        await expect("Approved a coding-agent step", tool, ["action": "yes"])
        await expect("Didn't approve a coding-agent step", tool, ["action": "confirm"], "already answered")

        // The model asked for a yes; the wearer said no at the card.
        shared.requestUserConsent = { _ in .declined }
        ask("q2", .approval(actionSummary: "push"))
        await expect("Declined a coding-agent step", tool, ["action": "confirm"])

        shared.requestUserText = { _, _ in .declined }
        ask("q3", .freeText)
        await expect("Didn't answer a coding agent's question", tool, ["action": "answer", "text": "Yes"], "not sent")
        shared.requestUserText = { _, draft in .answered(draft) }
        await expect("Answered a coding agent's question", tool, ["action": "reply", "text": "Yes"])

        shared.setHarness(Agent(takesReplies: false))
        shared.requestUserConsent = { _ in .approved }
        ask("q4", .approval(actionSummary: "push"))
        await expect("Didn't approve a coding-agent step", tool, ["action": "confirm"], "it never got there")
        shared.setHarness(Agent())
        await expect("Cancelled a coding-agent run", tool, ["action": "cancel"])
    }

    // MARK: - A call that ended in no reply claims nothing

    func testACallWithNoReplyClaimsNothing() {
        let calls: [(String, [String?])] = [
            ("send_message", [nil]), ("send_via", [nil]), ("phone_call", [nil]), ("asian_messaging", [nil]),
            ("chinese_app", [nil]), ("open_app", [nil]), ("medical_export", [nil, "export_fhir", "export_file", "share"]),
            ("smart_home", [nil, "on", "off", "lock", "unlock", "scene"]), ("home_assistant", [nil, "run_automation"]),
            ("music_control", [nil, "play", "pause", "next", "add_to_library"]), ("quick_action", ["run"]),
            ("run_shortcut", [nil]), ("flashlight", [nil]), ("brightness", [nil]), ("openclaw_skills", ["wander"]),
            ("code_agent", [nil, "start", "cancel", "confirm", "deny", "answer", "retry"]),
        ]
        for (tool, actions) in calls {
            for action in actions {
                for outcome in [ToolExecutionOutcome.failedBeforeExecution(reason: "x"),
                                .outcomeUnknown(operationID: "call-1", message: "x")] {
                    let title = ActivityFeed.toolCall(
                        tool: tool, actionKey: action, effectClass: .write, gate: .ran(approvalSummary: nil),
                        outcome: outcome, invocationOrigin: .model, scheduledTask: nil, plannedStep: nil,
                        operationID: "call-1", jobThreadID: nil, report: .titled("Reported too soon"),
                        at: Date(timeIntervalSince1970: 1_790_000_000))?.title
                    XCTAssertEqual(title?.hasPrefix("Tried to "), true, "\(tool) \(action ?? "-"): \(title ?? "no row")")
                }
            }
        }
    }
}
