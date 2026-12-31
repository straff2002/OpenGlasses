import Foundation

/// The wearer's paired computers as agent backends (Plan IC): each asks the agent session open
/// there, through `avenkin-desk`. The run contract and polling are `CustomAgentHarness`'s; the
/// connection is `HTTPComputerClient`'s, with the computer's own certificate and key.
@MainActor
struct PairedComputerAgents {
    let store: () -> PairedComputerStore?
    let client: any ComputerClient
    let allowed: () -> Bool
    /// Avenkin is open or listening, so an answer that arrives now is said or shown.
    var isInUse: () -> Bool = { false }
    private let ended = Ended()

    /// Runs whose end this app has read since it was started.
    @MainActor private final class Ended { var runs: Set<String> = [] }

    enum Choice {
        case one(AgentHarness)
        /// Several fit: their names.
        case ask([String])
        case none
    }

    var isReady: Bool { !computers.isEmpty }

    private var computers: [PairedComputer] {
        guard allowed(), let store = store() else { return [] }
        store.load()
        return store.computers
    }

    /// The computer the wearer named, or the only one. With `checkIn`, what is asked there comes with it;
    /// with `past`, it goes to that past conversation.
    func find(_ spoken: String?, checkIn: ComputerCheckIn? = nil, past: PastConversation? = nil) -> Choice {
        let all = computers
        let named = all.map { PictureDestination(kind: .computer($0.id), name: $0.name) }
        switch PictureDestinationMatch.find(spoken, in: named) {
        case .one(let match):
            guard let computer = all.first(where: { .computer($0.id) == match.kind }) else { return .none }
            return .one(harness(for: computer, checkIn: checkIn, past: past))
        case .ask(let several): return .ask(several.map(\.name))
        case .none: return .none
        }
    }

    /// Whether the last status answer named a change, and is a request being kept open for the next one.
    @MainActor private final class Watch {
        var change: ComputerChange?
        var isOlder = false
        var isWaiting = false
    }

    func harness(for computer: PairedComputer, checkIn: ComputerCheckIn? = nil, past: PastConversation? = nil) -> AgentHarness {
        var harness = CustomAgentHarness(kind: .computer, config: AgentHarnessPreset.pairedComputer(name: computer.name),
                                         displayName: computer.name, isConfigured: true)
        let id = computer.id, name = computer.name
        let watch = Watch()
        harness.transport = { request in try await send(request, to: id, named: name, watch: watch, checkIn: checkIn, past: past) }
        // The computer holds each status request until something changes, so the next can follow at once.
        // A program from before that is asked every few seconds.
        let usual = harness.policy.interval, sleeper = harness.sleeper
        harness.policy.interval = 0.3
        harness.sleeper = { seconds in await sleeper(await watch.isOlder ? max(seconds, usual) : seconds) }
        return harness
    }

    /// Reads the computer again each time: it may have been removed, or answer at another address now.
    private func send(_ request: URLRequest, to id: UUID, named name: String, watch: Watch,
                      checkIn: ComputerCheckIn?, past: PastConversation?) async throws -> Data {
        guard let computer = computers.first(where: { $0.id == id }), let path = request.url?.path(percentEncoded: true) else {
            throw AgentHarnessError.notConfigured(.computer)
        }
        let method = request.httpMethod ?? "GET"
        let isStart = method == "POST" && path == "/v1/runs"
        // A second look while one is waiting is someone asking now.
        let since = method == "GET" && !watch.isWaiting ? watch.change : nil
        var body = request.httpBody
        if isStart {
            body = checkIn?.added(to: body) ?? body
            body = past?.added(to: body) ?? body
        }
        let call = ComputerCall(method: method, path: isStart && past != nil ? PastConversation.path : path, body: body,
                                key: isStart ? UUID().uuidString.lowercased() : nil, isRoutine: since != nil, since: since)
        if since != nil { watch.isWaiting = true }
        defer { if since != nil { watch.isWaiting = false } }
        let answer: ComputerAnswer
        do {
            answer = try await client.call(call, on: computer)
        } catch let error where since != nil && error as? ComputerClientError != .pairAgain {
            // Perhaps another network now: the next look tries every address.
            watch.change = nil
            throw AgentHarnessError.transport("\(name) didn't answer.")
        } catch ComputerClientError.pairAgain {
            throw AgentHarnessError.transport("\(name) doesn't know this phone any more. Pair it again in Settings, Automation & Agents, Your computer.")
        } catch let error as ComputerClientError {
            throw AgentHarnessError.transport(error == .refused
                ? "\(name) gave an answer this phone couldn't read."
                : "\(name) didn't answer. Avenkin Desk has to be running there, on the same network as this phone.")
        }
        store()?.answered(id, at: answer.host)
        if method == "GET" {
            watch.change = ComputerChange.read(answer.body)
            watch.isOlder = watch.change == nil
        }
        if isStart, answer.status == 200 {
            checkIn?.readAnswer(answer.body)
            past?.readAnswer(answer.body)
        }
        guard answer.status != 200 else {
            if method == "GET" { confirm(answer.body, on: computer) }
            return answer.body
        }
        throw Self.problem(answer, isStart: isStart, name: name)
    }

    /// Tells the computer that the wearer has this answer, so it isn't sent as a notification too.
    private func confirm(_ body: Data, on computer: PairedComputer) {
        struct Run: Decodable { let id: String, status: String }
        guard let run = try? JSONDecoder().decode(Run.self, from: body),
              ["completed", "failed", "cancelled"].contains(run.status) else { return }
        ended.runs.insert(run.id)
        if isInUse() { confirm(run.id, on: computer) }
    }

    /// The computer still lists this run as one nobody has heard the end of. Already read here, it isn't said
    /// again: the computer is told once more, since the first time was lost or came with the app out of use.
    func hasEnded(_ run: String, on computer: PairedComputer) -> Bool {
        guard ended.runs.contains(run) else { return false }
        confirm(run, on: computer)
        return true
    }

    private func confirm(_ run: String, on computer: PairedComputer) {
        guard let ids = try? JSONEncoder().encode(["ids": [run]]) else { return }
        Task { _ = try? await client.call(ComputerCall(method: "POST", path: "/v1/messages/received", body: ids), on: computer) }
    }

    static func problem(_ answer: ComputerAnswer, isStart: Bool, name: String) -> AgentHarnessError {
        struct Refusal: Decodable { let error: String?, sessions: [String]?, conversations: [PastConversation.Found]? }
        let refusal = try? JSONDecoder().decode(Refusal.self, from: answer.body)
        if let why = PastConversation.problem(refusal?.error, found: refusal?.conversations ?? [], on: name) { return .transport(why) }
        switch refusal?.error {
        case "no_session":
            return .transport("No Claude Code or Codex session is open on \(name). Open one there with avenkin-desk claude or avenkin-desk codex.")
        case "which_session":
            let open = (refusal?.sessions ?? []).prefix(16).compactMap { AgentRelayAddress.claimedName($0) }
            return .transport("These sessions are open on \(name): \(open.joined(separator: ", ")). Ask the user which one, then start again with it as the project.")
        case "busy":
            return .transport("That session on \(name) is still working on an earlier question.")
        case "session_closed":
            return .transport("The session on \(name) has closed.")
        case "settled":
            return .questionSettled
        case "needs_computer":
            return .needsComputer
        default:
            // A program from before questions has no such address.
            return isStart && answer.status == 404
                ? .transport("Avenkin Desk on \(name) is too old to take questions. Update it there.") : .http(answer.status)
        }
    }
}
