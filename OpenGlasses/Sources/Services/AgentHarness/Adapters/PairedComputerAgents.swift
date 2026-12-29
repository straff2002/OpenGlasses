import Foundation

/// The wearer's paired computers as agent backends (Plan IC): each asks the agent session open
/// there, through `avenkin-desk`. The run contract and polling are `CustomAgentHarness`'s; the
/// connection is `HTTPComputerClient`'s, with the computer's own certificate and key.
@MainActor
struct PairedComputerAgents {
    let store: () -> PairedComputerStore?
    let client: any ComputerClient
    let allowed: () -> Bool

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

    /// The computer the wearer named, or the only one.
    func find(_ spoken: String?) -> Choice {
        let all = computers
        let named = all.map { PictureDestination(kind: .computer($0.id), name: $0.name) }
        switch PictureDestinationMatch.find(spoken, in: named) {
        case .one(let match):
            guard let computer = all.first(where: { .computer($0.id) == match.kind }) else { return .none }
            return .one(harness(for: computer))
        case .ask(let several): return .ask(several.map(\.name))
        case .none: return .none
        }
    }

    private func harness(for computer: PairedComputer) -> AgentHarness {
        var harness = CustomAgentHarness(kind: .computer, config: AgentHarnessPreset.pairedComputer(name: computer.name),
                                         displayName: computer.name, isConfigured: true)
        let id = computer.id, name = computer.name
        harness.transport = { request in try await send(request, to: id, named: name) }
        return harness
    }

    /// Reads the computer again each time: it may have been removed, or answer at another address now.
    private func send(_ request: URLRequest, to id: UUID, named name: String) async throws -> Data {
        guard let computer = computers.first(where: { $0.id == id }), let path = request.url?.path(percentEncoded: true) else {
            throw AgentHarnessError.notConfigured(.computer)
        }
        let method = request.httpMethod ?? "GET"
        let isStart = method == "POST" && path == "/v1/runs"
        let call = ComputerCall(method: method, path: path, body: request.httpBody,
                                key: isStart ? UUID().uuidString.lowercased() : nil)
        let answer: ComputerAnswer
        do {
            answer = try await client.call(call, on: computer)
        } catch ComputerClientError.pairAgain {
            throw AgentHarnessError.transport("\(name) doesn't know this phone any more. Pair it again in Settings, Agentic Features, Your computer.")
        } catch let error as ComputerClientError {
            throw AgentHarnessError.transport(error == .refused
                ? "\(name) gave an answer this phone couldn't read."
                : "\(name) didn't answer. Avenkin Desk has to be running there, on the same network as this phone.")
        }
        store()?.answered(id, at: answer.host)
        guard answer.status != 200 else { return answer.body }
        throw Self.problem(answer, isStart: isStart, name: name)
    }

    static func problem(_ answer: ComputerAnswer, isStart: Bool, name: String) -> AgentHarnessError {
        struct Refusal: Decodable { let error: String?, sessions: [String]? }
        let refusal = try? JSONDecoder().decode(Refusal.self, from: answer.body)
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
        default:
            // A program from before questions has no such address.
            return isStart && answer.status == 404
                ? .transport("Avenkin Desk on \(name) is too old to take questions. Update it there.") : .http(answer.status)
        }
    }
}
