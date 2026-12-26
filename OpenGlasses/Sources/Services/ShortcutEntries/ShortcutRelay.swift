import Foundation

/// A way to run a Shortcut without bringing Shortcuts to the front.
@MainActor
protocol ShortcutRelay {
    var standing: ShortcutRelayStanding { get }
    /// Hands one run to the relay and waits up to `timeout` for its result. A request that comes
    /// back `.notTaken` must have been withdrawn first: the caller may then run it another way.
    func run(shortcutName: String, input: String?, timeout: TimeInterval) async -> ShortcutRelayAnswer
}

/// What came of handing a run to the relay.
enum ShortcutRelayAnswer: Equatable, Sendable {
    case answered(ShortcutCallbackManager.Reply)
    /// Never collected, and withdrawn. Nothing ran.
    case notTaken
    /// Collected, and no result came in time. It may be running.
    case takenNoAnswer

    /// The answer without its reply, for `ShortcutRunRouting`.
    var result: ShortcutRelayResult {
        switch self {
        case .answered: return .answered
        case .notTaken: return .notTaken
        case .takenNoAnswer: return .takenNoAnswer
        }
    }
}

/// No relay: never set up, takes nothing. For a run that has to open Shortcuts, such as a check.
struct NoShortcutRelay: ShortcutRelay {
    var standing: ShortcutRelayStanding { .notSetUp }

    func run(shortcutName: String, input: String?, timeout: TimeInterval) async -> ShortcutRelayAnswer {
        .notTaken
    }
}

/// The relay Shortcut the wearer added (Plan OB P5). Avenkin cannot start a Shortcut from the
/// background, but the wearer's own automation can, with the phone locked too: Avenkin posts a quiet
/// notification, the automation starts the relay, and the relay asks for the waiting run, runs it
/// and hands back what it returned.
///
/// A run happens at most once. The relay collects it once (`ShortcutRelayQueue`), and one that is
/// not collected in time is withdrawn before anybody is told so.
@MainActor
final class AutomationShortcutRelay: ShortcutRelay {
    static let shared = AutomationShortcutRelay()

    /// The relay's name in Shortcuts, fixed in every language: the test runs it by name.
    nonisolated static let shortcutName = "Avenkin Relay"

    /// What the relay answers when nothing is waiting.
    nonisolated static let idleReply = "Nothing is waiting."

    /// How long a run waits to be collected. Seen on a phone: 1.4 to 3.9 seconds.
    nonisolated static let collectTimeout: TimeInterval = 8

    /// Whether the relay may be used at all: the same rule as the screen that sets it up, so that it
    /// never goes on working with nowhere to stop it.
    static func liveRule() -> Bool {
        Config.agentModeEnabled && ExperimentalFeaturePolicy.isOn(.readyMadeShortcuts)
    }

    /// Everything outside the queue, so tests can stand in for it.
    struct Surroundings {
        var isAllowed: @MainActor () -> Bool = AutomationShortcutRelay.liveRule
        var post: @MainActor (_ requestID: String) async -> Bool = ShortcutRelayNotification.post
        var clear: @MainActor (_ requestID: String) -> Void = ShortcutRelayNotification.clear
        var sleep: @Sendable (_ seconds: TimeInterval) async -> Void = { try? await Task.sleep(for: .seconds($0)) }
        var now: () -> Date = { Date() }
        var newID: @MainActor () -> String = ShortcutCallbackManager.makeCallbackToken
    }

    private struct Wait {
        var collectDue = false
        var answerDue = false
        var parked: CheckedContinuation<Void, Never>?
    }

    private let records: any ShortcutRelayRecordStoring
    private let surroundings: Surroundings
    private var queue = ShortcutRelayQueue()
    private var waits: [String: Wait] = [:]

    init(records: (any ShortcutRelayRecordStoring)? = nil, surroundings: Surroundings? = nil) {
        self.records = records ?? ShortcutRelayRecordStore()
        self.surroundings = surroundings ?? Surroundings()
    }

    var record: ShortcutRelayRecord? { records.record }

    var standing: ShortcutRelayStanding {
        surroundings.isAllowed() ? ShortcutRelayStandings.standing(of: records.record) : .notSetUp
    }

    func note(_ event: ShortcutRelayStandings.Event) {
        records.record = ShortcutRelayStandings.applying(event, to: records.record)
    }

    // MARK: - A run

    func run(shortcutName: String, input: String?, timeout: TimeInterval) async -> ShortcutRelayAnswer {
        let answer = await run(shortcutName: shortcutName, input: input, collectWithin: Self.collectTimeout,
                               answerWithin: timeout, start: surroundings.post)
        PrivacyLog.toolRun(answer.result == .answered ? .succeeded : .failed, tool: "run_shortcut",
                           characters: answer.characters, detail: PrivacyToken(answer.logName))
        return answer
    }

    /// Queues the run, starts the relay by `start`, and waits. `start` says whether the relay could
    /// be started at all.
    func run(shortcutName: String, input: String?, collectWithin: TimeInterval, answerWithin: TimeInterval,
             start: @MainActor (_ requestID: String) async -> Bool) async -> ShortcutRelayAnswer {
        let id = surroundings.newID()
        queue.add(.init(id: id, shortcutName: shortcutName, input: input))
        waits[id] = Wait()
        defer {
            waits[id] = nil
            surroundings.clear(id)
        }

        guard await start(id) else { return close(id) }
        let sleep = surroundings.sleep
        let timers = [
            Task { [weak self] in
                await sleep(collectWithin)
                self?.wake(id) { $0.collectDue = true }
            },
            Task { [weak self] in
                await sleep(answerWithin)
                self?.wake(id) { $0.answerDue = true }
            }
        ]
        defer { timers.forEach { $0.cancel() } }

        return await withTaskCancellationHandler {
            while true {
                if queue.result(id: id) != nil || Task.isCancelled { return close(id) }
                let wait = waits[id] ?? Wait(answerDue: true)
                if wait.answerDue { return close(id) }
                if wait.collectDue, queue.isWaiting(id: id) {
                    note(.missed)
                    return close(id)
                }
                await withCheckedContinuation { waits[id]?.parked = $0 }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.wake(id) }
        }
    }

    /// Ends a request, whichever way it stands. Nothing suspends between reading how it stands and
    /// withdrawing it, so the relay cannot collect a run that is reported as not taken.
    private func close(_ id: String) -> ShortcutRelayAnswer {
        let text = queue.result(id: id)
        switch queue.close(id: id) {
        case .answered: return .answered(Self.reply(text ?? ""))
        case .notTaken: return .notTaken
        case .takenNoAnswer: return .takenNoAnswer
        }
    }

    /// What the relay handed back, read as the app switch reads it: a Shortcut that returned nothing
    /// still finished.
    private static func reply(_ text: String) -> ShortcutCallbackManager.Reply {
        .init(text: text.isEmpty ? ShortcutCallbackManager.finishedWithoutOutput : text, ending: .finished)
    }

    private func wake(_ id: String, _ change: (inout Wait) -> Void = { _ in }) {
        guard var wait = waits[id] else { return }
        change(&wait)
        let parked = wait.parked
        wait.parked = nil
        waits[id] = wait
        parked?.resume()
    }

    // MARK: - What the relay Shortcut calls

    /// The next run for a relay of `version`, as the text it reads. One older than is served gets
    /// nothing, and the setup screen says there is a newer one.
    func next(forRelayVersion version: Int) -> String {
        note(.asked(version: version, at: surroundings.now()))
        guard version >= ShortcutRelayStandings.oldestServed else { return ShortcutRelayHandout.nothing }
        return ShortcutRelayHandout.text(for: queue.handOut())
    }

    func handBack(requestID: String, result: String) {
        guard queue.answer(id: requestID, with: result) else {
            PrivacyLog.toolRun(.failed, tool: "run_shortcut", characters: result.count, detail: PrivacyToken("relayLate"))
            return
        }
        wake(requestID)
    }
}

private extension ShortcutRelayAnswer {
    var characters: Int? {
        if case .answered(let reply) = self { return reply.text.count }
        return nil
    }

    var logName: String {
        switch self {
        case .answered: return "relayAnswered"
        case .notTaken: return "relayNotTaken"
        case .takenNoAnswer: return "relayNoAnswer"
        }
    }
}
