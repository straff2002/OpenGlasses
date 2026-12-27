import XCTest
@testable import OpenGlasses

/// Who an entry is for is settled before the wearer is asked, the question names them, and what
/// runs is what was shown. A send is treated as a message while the wearer is away and at night.
@MainActor
final class ShortcutEntryApprovalTests: XCTestCase {

    /// Contacts that can change between one lookup and the next.
    private final class People: ShortcutPersonDirectory {
        var lookups: [[ShortcutPerson]]
        private(set) var asked = 0
        let canLookUp = true
        init(_ lookups: [[ShortcutPerson]]) { self.lookups = lookups }
        func people(matching spokenName: String) -> [ShortcutPerson] {
            defer { asked += 1 }
            return lookups[min(asked, lookups.count - 1)]
        }
        func person(forRelationship relationship: String) -> ShortcutPerson? { nil }
        func person(withHandle handle: String) -> ShortcutPerson? { nil }
    }

    private struct Rig {
        let router: NativeToolRouter
        let coordinator: ToolConfirmationCoordinator
        let recorder: FakeActivityRecorder
        let people: People
        let toolName: String
    }

    private let mira = ShortcutPerson(fullName: "Mira Lindqvist", handles: ["+64 21 555 0142"], lastContact: nil, contactID: "1")
    private let tove = ShortcutPerson(fullName: "Mira Example", handles: ["+64 21 555 0143"], lastContact: nil, contactID: "2")
    private let args: [String: Any] = ["who": "Mira", "words": "Running late"]
    private let question = "Which “Mira” do you mean: Mira Lindqvist or Mira Example?"

    private var inputs: [String?] = []
    private var workspace: URL!
    private var savedAgentMode = false

    override func setUp() {
        super.setUp()
        workspace = FileManager.default.temporaryDirectory
            .appendingPathComponent("ShortcutEntryApprovalTests_\(UUID().uuidString)", isDirectory: true)
        savedAgentMode = Config.agentModeEnabled
        Config.setAgentModeEnabled(false)
    }

    override func tearDown() {
        Config.setAgentModeEnabled(savedAgentMode)
        try? FileManager.default.removeItem(at: workspace)
        super.tearDown()
    }

    private func rig(_ lookups: [ShortcutPerson]..., effect: String = "sends",
                     autonomy: Autonomy = .autoAct) throws -> Rig {
        let people = People(lookups)
        let entry = try ShortcutEntryFixtures.entry(
            id: "example_send", effect: effect,
            inputs: [ShortcutEntryFixtures.personInput, ShortcutEntryFixtures.textInput])
        let tool = ShortcutEntryTool(entry: entry, people: people) { [weak self] request in
            self?.inputs.append(request.input)
            return ShortcutRunner.Run(reply: "Done", ending: .finished)
        }
        let registry = NativeToolRegistry(locationService: LocationService())
        registry.register(tool)
        let router = NativeToolRouter(registry: registry)
        router.operationJournal = ProtectedOperationJournal(directory: workspace)
        let coordinator = ToolConfirmationCoordinator()
        router.confirmationCoordinator = coordinator
        let recorder = FakeActivityRecorder()
        router.activityRecorder = recorder
        router.safetyContextProvider = {
            SafetyContext(now: Date(), location: nil, homeRegion: nil, enabledRules: [],
                          quietHoursStart: 22, quietHoursEnd: 7, autonomy: autonomy)
        }
        return Rig(router: router, coordinator: coordinator, recorder: recorder, people: people, toolName: tool.name)
    }

    /// Runs one call, answers whatever is asked, and gives back what was asked.
    private func run(_ rig: Rig, _ args: [String: Any], approve: Bool = true,
                     call: (@MainActor () async -> ToolExecutionOutcome?)? = nil) async
        -> (outcome: ToolExecutionOutcome?, asked: [String]) {
        var asked: [String] = []
        let answerer = Task { @MainActor in
            while !Task.isCancelled {
                if let pending = rig.coordinator.pending {
                    asked.append(pending.summary)
                    rig.coordinator.resolve(approve)
                }
                try? await Task.sleep(nanoseconds: 2_000_000)
            }
        }
        let outcome: ToolExecutionOutcome?
        if let call {
            outcome = await call()
        } else {
            outcome = await rig.router.executeRoot(name: rig.toolName, args: args)
        }
        answerer.cancel()
        await answerer.value
        return (outcome, asked)
    }

    private func handed(_ person: ShortcutPerson) -> String {
        #"{"who":{"handles":["\#(person.handles[0])"],"name":"\#(person.fullName)"},"words":"Running late"}"#
    }

    // MARK: - Asking

    func testTheQuestionNamesThePersonAndTheRunUsesThem() async throws {
        // Contacts answers with somebody else after the first lookup.
        let rig = try rig([mira], [tove])
        let (outcome, asked) = await run(rig, args)
        XCTAssertEqual(asked, ["Example, who Mira Lindqvist: “Running late”"])
        XCTAssertEqual(outcome, .completed("Took “Mira” to mean Mira Lindqvist.\nDone"))
        XCTAssertEqual(inputs, [handed(mira)])
        XCTAssertEqual(rig.people.asked, 1, "looked up once")
        XCTAssertEqual(rig.recorder.entries.map(\.title), ["Ran a Shortcut for you"])
        XCTAssertEqual(rig.recorder.entries.map(\.detail), ["You approved: Example, who Mira Lindqvist"])
    }

    func testAnUnclearNameIsAskedBackAndNoApprovalGoesUp() async throws {
        for agentMode in [false, true] {
            Config.setAgentModeEnabled(agentMode)
            let rig = try rig([mira, tove], [mira])
            let (outcome, asked) = await run(rig, args)
            XCTAssertEqual(asked, [])
            XCTAssertEqual(outcome, .completed(question))
            XCTAssertEqual(rig.recorder.entries.map(\.title), ["Didn't run a Shortcut"])
        }
        XCTAssertEqual(inputs, [], "not even when a second lookup would have been clear")
    }

    func testAMissingInputIsAnsweredWithoutAsking() async throws {
        let rig = try rig([mira])
        let (outcome, asked) = await run(rig, ["who": "Mira"])
        XCTAssertEqual(asked, [])
        XCTAssertEqual(outcome, .completed("This needs words: What to say."))
        XCTAssertEqual(inputs, [])
    }

    func testAnUnclearNameNeedsNoConfirmationSurface() async throws {
        let rig = try rig([mira, tove])
        rig.router.confirmationCoordinator = nil
        let outcome = await rig.router.executeRoot(name: rig.toolName, args: args)
        XCTAssertEqual(outcome, .completed(question))
        XCTAssertEqual(inputs, [])
    }

    func testANoIsTitledAsAShortcut() async throws {
        let rig = try rig([mira])
        let (outcome, asked) = await run(rig, args, approve: false)
        XCTAssertEqual(asked.count, 1)
        guard case .rejected = outcome else { return XCTFail("\(String(describing: outcome))") }
        XCTAssertEqual(inputs, [])
        XCTAssertEqual(rig.recorder.entries.map(\.title), ["Didn't run a Shortcut: you said no"])
    }

    // MARK: - Away

    func testASendIsHeldWhileTheWearerIsAway() async throws {
        Config.setAgentModeEnabled(true)
        for autonomy in [Autonomy.recommend, .paused] {
            let rig = try rig([mira], autonomy: autonomy)
            var held: [String] = []
            rig.router.onActionHeld = { held.append($0) }
            let (outcome, asked) = await run(rig, args)
            guard case .rejected = outcome else { return XCTFail("\(String(describing: outcome))") }
            XCTAssertEqual(asked, [], "no card in front of nobody")
            XCTAssertEqual(held, ["Example, who Mira Lindqvist: “Running late”"])
            XCTAssertEqual(rig.recorder.entries.map(\.title), ["Your OK to run a Shortcut"])
            XCTAssertEqual(rig.recorder.entries.map(\.kind), [.held])
        }
        XCTAssertEqual(inputs, [])
    }

    func testAnUnclearSendIsStillHeld() async throws {
        Config.setAgentModeEnabled(true)
        let rig = try rig([mira, tove], autonomy: .paused)
        let (outcome, asked) = await run(rig, args)
        guard case .rejected = outcome else { return XCTFail("\(String(describing: outcome))") }
        XCTAssertEqual(asked, [])
        XCTAssertEqual(rig.recorder.entries.map(\.kind), [.held])
    }

    /// Raised again, a held send asks with the settled name; while the name is unclear it only says
    /// so, and stays held.
    func testAHeldSendStaysHeldUntilItCouldRun() async throws {
        Config.setAgentModeEnabled(true)
        let rig = try rig([mira], [mira, tove], [mira], autonomy: .paused)
        let first = await run(rig, args)
        XCTAssertEqual(first.asked, [])
        let key = try XCTUnwrap(rig.recorder.entries.first?.holdKey)
        rig.router.safetyContextProvider = {
            SafetyContext(now: Date(), location: nil, homeRegion: nil, enabledRules: [], quietHoursStart: 22, quietHoursEnd: 7)
        }
        let unclear = await run(rig, args) { await rig.router.replayHeld(key: key) }
        XCTAssertEqual(unclear.outcome, .completed(question))
        XCTAssertEqual(unclear.asked, [])
        XCTAssertTrue(rig.router.canReplayHeld(key: key))
        let clear = await run(rig, args) { await rig.router.replayHeld(key: key) }
        XCTAssertEqual(clear.asked, ["Example, who Mira Lindqvist: “Running late”"])
        XCTAssertEqual(inputs, [handed(mira)])
        XCTAssertFalse(rig.router.canReplayHeld(key: key))
    }

    func testAChangeRunsWhileAwayAsOtherChangesDo() async throws {
        Config.setAgentModeEnabled(true)
        let rig = try rig([mira], effect: "changes", autonomy: .paused)
        let (_, asked) = await run(rig, args)
        XCTAssertEqual(asked, [])
        XCTAssertEqual(inputs, [handed(mira)])
    }

    // MARK: - A plan's one yes

    func testAPlansYesPaysOnlyForThePersonItNamed() async throws {
        for (second, asksAgain) in [(mira, false), (tove, true)] {
            inputs = []
            let rig = try rig([mira], [second])
            guard case .confirm(let summary, let binding) = rig.router.planPreflight(name: rig.toolName, args: args) else {
                return XCTFail("a send asks")
            }
            XCTAssertEqual(summary, "Example, who Mira Lindqvist: “Running late”")
            let approval = PlanApproval(items: [.init(stepIndex: 0, summary: summary, binding: binding)], isSecondHalf: false)
            var grant: PlanStepGrant?
            _ = await run(rig, args) {
                guard case .approved(let grants) = await rig.coordinator.requestPlanApproval(approval, scope: "plan-A") else { return nil }
                grant = grants[0]
                return .completed("")
            }
            let planned = try XCTUnwrap(grant)
            let step = await run(rig, args) {
                await PlanApprovalScope.$stepGrant.withValue(planned) {
                    await rig.router.executeRoot(name: rig.toolName, args: self.args)
                }
            }
            XCTAssertEqual(step.asked, asksAgain ? ["Example, who Mira Example: “Running late”"] : [])
            XCTAssertEqual(inputs, [handed(second)])
        }
    }

    func testAPlanIsNotAskedAboutAStepThatCannotRunYet() throws {
        let rig = try rig([mira, tove])
        XCTAssertEqual(rig.router.planPreflight(name: rig.toolName, args: args), .noAsk)
    }

    // MARK: - The policy

    private func decision(tool: String = "shortcut_example_send", sends: Bool, effectClass: ToolEffectClass = .messaging,
                          agentMode: Bool = true, rules: Set<SafetyRuleKind> = [], hour: Int = 12,
                          autonomy: Autonomy = .autoAct, readWeb: Bool = false,
                          prepared: String? = "Prepared") throws -> ToolAuthorizationDecision {
        let now = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2026, month: 6, day: 16, hour: hour)))
        return ToolAuthorizationPolicy.evaluate(.init(
            call: .root(name: tool, arguments: ToolArguments(["to": "Mira"]), origin: .model),
            agentModeEnabled: agentMode,
            safetyContext: SafetyContext(now: now, location: nil, homeRegion: nil, enabledRules: rules,
                                         quietHoursStart: 22, quietHoursEnd: 7, autonomy: autonomy),
            seam: .native, effectClass: effectClass, turnReadWeb: readWeb,
            preparedSummary: prepared, sendingShortcut: sends))
    }

    func testThePolicyUsesThePreparedLineWhereverItAsksOrHolds() throws {
        XCTAssertEqual(try decision(sends: true, agentMode: false), .confirm(summary: "Prepared"))
        XCTAssertEqual(try decision(sends: true, agentMode: false, readWeb: true), .confirm(summary: "Prepared"))
        XCTAssertEqual(try decision(sends: true, rules: [.needsVoiceApproval]), .confirm(summary: "Prepared"))
        XCTAssertEqual(try decision(sends: true, rules: [.timeOfDay], hour: 23), .confirm(summary: "Prepared"))
        for autonomy in [Autonomy.recommend, .paused] {
            guard case .hold(let summary, let message) = try decision(sends: true, autonomy: autonomy) else {
                return XCTFail("a send is held at \(autonomy)")
            }
            XCTAssertEqual(summary, "Prepared")
            XCTAssertTrue(message.contains("Prepared"))
        }
    }

    func testAReadAndAChangeAreUntouchedByTheSendRules() throws {
        for effectClass in [ToolEffectClass.readOnly, .write] {
            for autonomy in [Autonomy.autoAct, .recommend, .paused] {
                XCTAssertEqual(try decision(sends: false, effectClass: effectClass, rules: [.timeOfDay, .needsVoiceApproval],
                                            hour: 23, autonomy: autonomy), .allow)
            }
        }
    }

    func testAnOrdinaryMessageIsDecidedAsBefore() throws {
        XCTAssertEqual(try decision(tool: "send_message", sends: false, prepared: nil),
                       .confirm(summary: "Send a message to Mira"))
        guard case .hold(let summary, _) = try decision(tool: "send_message", sends: false, autonomy: .paused, prepared: nil) else {
            return XCTFail("held while away")
        }
        XCTAssertEqual(summary, "Send a message to Mira")
    }

    func testTheSupervisorTreatsASendingShortcutAsAMessage() {
        func verdict(_ rules: Set<SafetyRuleKind>, hour: Int, sends: Bool) -> SafetyVerdict {
            let now = Calendar.current.date(from: DateComponents(year: 2026, month: 6, day: 16, hour: hour)) ?? Date()
            return SafetySupervisor.evaluate(
                tool: "shortcut_example_send", args: [:],
                context: SafetyContext(now: now, location: nil, homeRegion: nil, enabledRules: rules,
                                       quietHoursStart: 22, quietHoursEnd: 7),
                sendingShortcut: sends)
        }
        guard case .confirm = verdict([.timeOfDay], hour: 23, sends: true) else { return XCTFail("quiet hours") }
        XCTAssertEqual(verdict([.timeOfDay], hour: 12, sends: true), .allow)
        XCTAssertEqual(verdict([.timeOfDay], hour: 23, sends: false), .allow)
        XCTAssertEqual(verdict([.needsVoiceApproval], hour: 12, sends: true),
                       .confirm(reason: "‘Run a Shortcut’ can take a real action — confirm first"))
        XCTAssertEqual(verdict([.needsVoiceApproval], hour: 12, sends: false), .allow)
    }
}
