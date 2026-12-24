import Foundation

/// Answers the function calls of delegated work (Plan OQ). A backend response can issue several
/// calls; it carries on only after every one has a result and it is told to, exactly once.
struct GPTLiveToolLoop {
    enum Output {
        case run(GPTLiveFunctionCall)
        case send(GPTLiveCommand)
    }

    private struct Response {
        let delegationID: String?
        let responseID: String?
        var pending: Set<String> = []
        var issuedCalls = false
        var completed = false
    }

    private var responses: [Response] = []
    private var seenCalls: Set<String> = []
    private var isClosed = false
    private var sent = 0
    private let idPrefix: String

    /// `idPrefix` makes the event ids, so tests and logs can predict them.
    init(idPrefix: String = "tool") { self.idPrefix = idPrefix }

    mutating func handle(_ event: GPTLiveEvent) -> [Output] {
        guard !isClosed else { return [] }
        switch event {
        case .responseCreated(let delegationID, let responseID):
            responses.append(Response(delegationID: delegationID, responseID: responseID))
            return []
        case .functionCall(let call):
            guard seenCalls.insert(call.callID).inserted else { return [] }
            let index = openResponse(for: call.delegationID)
            responses[index].issuedCalls = true
            responses[index].pending.insert(call.callID)
            return [.run(call)]
        case .responseCompleted(let delegationID, let responseID, _, _):
            guard let index = index(delegationID: delegationID, responseID: responseID) else { return [] }
            responses[index].completed = true
            return settle(index)
        case .otherResponseEvent(let delegationID, let responseID, let type):
            // A response that ended any other way has nothing left to continue.
            if ["response.failed", "response.incomplete", "response.cancelled"].contains(type),
               let index = index(delegationID: delegationID, responseID: responseID) {
                responses.remove(at: index)
            }
            return []
        case .closed:
            close()
            return []
        default: return []
        }
    }

    mutating func toolFinished(callID: String, output: String) -> [Output] {
        guard !isClosed, let index = responses.firstIndex(where: { $0.pending.contains(callID) }) else { return [] }
        responses[index].pending.remove(callID)
        let result = GPTLiveCommand.toolResult(callID: callID, output: output, eventID: nextID("result"))
        return [.send(result)] + settle(index)
    }

    /// Results that arrive after this are dropped.
    mutating func close() {
        isClosed = true
        responses = []
    }

    private mutating func settle(_ index: Int) -> [Output] {
        let response = responses[index]
        guard response.completed, response.pending.isEmpty else { return [] }
        responses.remove(at: index)
        return response.issuedCalls ? [.send(.continueBackend(eventID: nextID("continue")))] : []
    }

    private mutating func openResponse(for delegationID: String?) -> Int {
        if let index = responses.lastIndex(where: { $0.delegationID == delegationID && !$0.completed }) {
            return index
        }
        responses.append(Response(delegationID: delegationID, responseID: nil))
        return responses.count - 1
    }

    private func index(delegationID: String?, responseID: String?) -> Int? {
        if let responseID, let exact = responses.firstIndex(where: { $0.responseID == responseID }) { return exact }
        // Without a matching id, the delegation's open response is the only one it can mean.
        return responses.lastIndex {
            $0.delegationID == delegationID && !$0.completed && (responseID == nil || $0.responseID == nil)
        }
    }

    private mutating func nextID(_ kind: String) -> String {
        sent += 1
        return "\(idPrefix)_\(kind)_\(sent)"
    }
}
