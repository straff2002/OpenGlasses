import XCTest
@testable import OpenGlasses

/// A field report of 2026-12-28: the wearer asked for Claude, said yes to starting it twice, and
/// then heard that Agent Mode was off and that "OpenClaw isn't configured yet". A question asked
/// after that was answered "Done — I … check device settings", with nothing of what was found.
@MainActor
final class AgentSetupAnswerTests: XCTestCase {
    private var savedMode = false
    private var savedDefault = AgentHarnessKind.openclaw
    private var savedRegistry: AgentHarnessRegistry?
    private var savedComputers: PairedComputerAgents?
    private var shared: AgentSessionService { .shared }

    override func setUp() async throws {
        savedMode = Config.agentModeEnabled
        savedDefault = Config.defaultAgentHarness
        savedRegistry = shared.registry
        savedComputers = shared.computers
        shared.computers = nil
        shared.handle(.completed(AgentRunResult()))
        // The session falls back to a harness set on its own, and other suites leave a working one there.
        shared.setHarness(SetupHarness(kind: .openclaw, isConfigured: false))
        Config.setAgentModeEnabled(true)
        Config.setDefaultAgentHarness(.openclaw)
        shared.setRegistry(AgentHarnessRegistry([SetupHarness(kind: .openclaw, isConfigured: false),
                                                 SetupHarness(kind: .claudeRemote, isConfigured: false)]))
    }

    override func tearDown() async throws {
        Config.setAgentModeEnabled(savedMode)
        Config.setDefaultAgentHarness(savedDefault)
        shared.setRegistry(savedRegistry ?? AgentHarnessRegistry([]))
        shared.computers = savedComputers
    }

    private let start: [String: Any] = ["action": "start", "prompt": "find the notice"]

    // MARK: - What it says

    func testNothingSetUpIsNotBlamedOnOpenClaw() async throws {
        let line = try await AgentControlTool().execute(args: start)
        XCTAssertTrue(line.contains("No remote agent is set up"), line)
        XCTAssertTrue(line.contains("Any one is enough"), line)
        XCTAssertFalse(line.contains("OpenClaw isn't configured"), line)
        XCTAssertFalse(line.contains("is chosen there"), "nobody chose the default")
    }

    func testAChosenAgentWithNoDetailsIsNamed() async throws {
        Config.setDefaultAgentHarness(.claudeRemote)
        let line = try await AgentControlTool().execute(args: start)
        XCTAssertTrue(line.contains("Claude Code (cloud task) is chosen there"), line)
    }

    func testAPairedComputerIsOffered() {
        let line = AgentControlTool.noAgentLine(chosen: .openclaw, computerPaired: true)
        XCTAssertTrue(line.contains("\"computer\""), line)
    }

    // MARK: - Nobody is asked about a start that can't happen

    private final class Seen { var asked = false }

    private func ask(_ args: [String: Any]) async -> (outcome: ToolExecutionOutcome, asked: Bool) {
        let registry = NativeToolRegistry(locationService: LocationService())
        registry.register(AgentControlTool())
        let router = NativeToolRouter(registry: registry)
        let coordinator = ToolConfirmationCoordinator()
        router.confirmationCoordinator = coordinator
        router.safetyContextProvider = {
            SafetyContext(now: Date(), location: nil, homeRegion: nil, enabledRules: [], quietHoursStart: 0, quietHoursEnd: 0)
        }
        let seen = Seen()
        coordinator.onSpeakPrompt = { _ in seen.asked = true }
        let answering = Task { @MainActor in
            while !Task.isCancelled {
                if coordinator.pending != nil { seen.asked = true; coordinator.resolve(false) }
                await Task.yield()
            }
        }
        let outcome = await router.executeRoot(name: "code_agent", args: args)
        answering.cancel()
        return (outcome, seen.asked)
    }

    func testAStartThatCannotHappenIsNotAskedAbout() async {
        for mode in [false, true] {
            Config.setAgentModeEnabled(mode)
            let (outcome, asked) = await ask(start)
            XCTAssertFalse(asked, "asked to approve a start that couldn't happen, agent mode \(mode)")
            XCTAssertTrue(outcome.text.contains(mode ? "No remote agent is set up" : "isn't allowed to work on its own yet"), outcome.text)
        }
    }

    func testAStartThatCanHappenIsStillAskedAbout() async {
        shared.setRegistry(AgentHarnessRegistry([SetupHarness(kind: .claudeRemote, isConfigured: true)]))
        let (outcome, asked) = await ask(start)
        XCTAssertTrue(asked)
        XCTAssertTrue(outcome.text.contains("did NOT approve"), outcome.text)
        XCTAssertNil(shared.activeRun.flatMap { $0.status.isTerminal ? nil : $0 })
    }

    /// The agent was set up between the check and the run: still nobody said yes.
    func testACallNobodyWasAskedAboutStartsNothing() async throws {
        shared.setRegistry(AgentHarnessRegistry([SetupHarness(kind: .claudeRemote, isConfigured: true)]))
        let line = try await ToolPreparationScope.$current.withValue(.answer("Not set up.")) {
            try await AgentControlTool().execute(args: self.start)
        }
        XCTAssertEqual(line, "Not set up.")
        XCTAssertNil(shared.activeRun.flatMap { $0.status.isTerminal ? nil : $0 })
    }

    // MARK: - A question is answered, not planned

    private func run(_ steps: String, reads: Set<String> = [], answers: Set<String> = []) async -> (result: AgentRunner.Result?, calls: [String]) {
        let planner = AgentPlanner()
        planner.complete = { _, _ in "{\"steps\":[\(steps)]}" }
        let router = CountingRouter()
        let runner = AgentRunner(router: router, planner: planner)
        runner.stepOnlyReads = { reads.contains($0.tool) }
        runner.stepOnlyAnswers = { answers.contains($0.tool) }
        let result = await runner.run(request: "check your settings and find out what needs changing",
                                      availableTools: ["discover_capabilities", "device_info", "send_message", "code_agent"])
        return (result, router.calls)
    }

    private let look = #"{"tool":"discover_capabilities","rationale":"inspect tools"},{"tool":"device_info","rationale":"check device settings"}"#

    func testAPlanThatOnlyLooksThingsUpGoesToTheOrdinaryLoop() async {
        let (result, calls) = await run(look, reads: ["discover_capabilities", "device_info"])
        XCTAssertNil(result, "it would say what it did and not what it found")
        XCTAssertEqual(calls, [], "the ordinary loop makes the calls itself")
    }

    func testAPlanThatAlsoActsStillRuns() async {
        let (result, calls) = await run(look + #",{"tool":"send_message","rationale":"text Sam"}"#,
                                        reads: ["discover_capabilities", "device_info"])
        XCTAssertEqual(result?.completedSteps, 3)
        XCTAssertEqual(calls.last, "send_message")
    }

    func testAPlanWithAStepThatCannotRunYetIsNotSummedUpAsDone() async {
        let (result, calls) = await run(#"{"tool":"send_message","rationale":"text Sam"},{"tool":"code_agent","rationale":"start Claude"}"#,
                                        answers: ["code_agent"])
        XCTAssertNil(result)
        XCTAssertEqual(calls, [])
    }

    func testTheRouterKnowsAStartThatWouldOnlyAnswer() {
        let registry = NativeToolRegistry(locationService: LocationService())
        registry.register(AgentControlTool())
        let router = NativeToolRouter(registry: registry)
        XCTAssertTrue(router.onlyAnswers(name: "code_agent", args: start))
        XCTAssertFalse(router.onlyAnswers(name: "code_agent", args: ["action": "status"]))
        shared.setRegistry(AgentHarnessRegistry([SetupHarness(kind: .claudeRemote, isConfigured: true)]))
        XCTAssertFalse(router.onlyAnswers(name: "code_agent", args: start))
    }

    // MARK: - Help

    func testHelpSaysWhetherAnAgentIsSetUp() {
        XCTAssertEqual(AppHelp.lookup("How do I set up a remote agent?"), .topic("remote-agents"))
        XCTAssertEqual(AppHelp.lookup("configure Claude remote agent connection"), .topic("remote-agents"))
        XCTAssertEqual(AppHelp.lookup("OK so what needs to be changed for me to be able to use Claude to access Microsoft 365 "
                                      + "and upload a file to DocuSign"), .topic("remote-agents"))
        XCTAssertEqual(AppHelp.lookup("connect Claude to Microsoft 365 and DocuSign"), .topic("remote-agents"))
        XCTAssertEqual(AppHelp.lookup("DocuSign"), .topic("remote-agents"))
        var context = AppHelpContext()
        func answer() -> String {
            AppHelp.answer(.topic("remote-agents"), context: context, settingsPath: { _ in "Automation & Agents" })
        }
        XCTAssertTrue(answer().contains("a remote agent is set up"))
        context.agentReady = false
        XCTAssertTrue(answer().contains("no remote agent is set up yet"))
        context.agentModeOn = false
        XCTAssertTrue(answer().contains("isn't allowed to work on its own yet."))
        XCTAssertTrue(answer().contains("connected to its own account"))
        XCTAssertFalse(answer().contains("Services & Integrations"))
    }

    func testTheModelIsToldNotToInventASettingHelpDidNotGive() {
        XCTAssertTrue(SystemPromptBuilder.routingRules(toolNames: ["app_help"])
            .contains("never name a setting, sign-in or integration it did not give you"))
    }
}

private struct SetupHarness: AgentHarness {
    let kind: AgentHarnessKind
    let isConfigured: Bool
    var displayName: String { kind.displayName }
    func start(prompt: String, project: String?) async throws -> AgentRun {
        AgentRun(id: "r", harness: kind, prompt: prompt, project: project, status: .running, startedAt: Date())
    }
    func events(for run: AgentRun) -> AsyncStream<AgentEvent> { AsyncStream { $0.finish() } }
    func status(_ run: AgentRun) async throws -> AgentRunStatus { .running }
    func cancel(_ run: AgentRun) async throws {}
}

@MainActor
private final class CountingRouter: ToolExecuting {
    var calls: [String] = []
    func executeRoot(name: String, args: [String: Any], origin: ToolInvocationOrigin,
                     invocationID: String) async -> ToolExecutionOutcome {
        calls.append(name)
        return .completed("ok")
    }
}
