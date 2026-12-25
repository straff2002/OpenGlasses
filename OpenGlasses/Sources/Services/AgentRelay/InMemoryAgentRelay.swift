import CryptoKit
import Foundation

/// A relay in this process's memory: the phone's three calls and the agent's side of the same
/// mailbox (Plan OB P2).
///
/// It is not a server. Nothing listens, nothing leaves the phone, and everything in it is gone when
/// the app quits. Two uses: the tests run the coordinator against it, and the developer switch puts
/// it behind "Your agents" on a phone so the whole path can be tried before a relay exists. It keeps
/// the relay's rules (the text limit, the waiting limit, the calls an hour, the tool list) so the
/// phone is tried against the behaviour the contract asks for. It takes any subscription proof.
actor InMemoryAgentRelay: AgentRelayClient {

    /// What an agent gets back from a tool call.
    struct Reply: Equatable, Sendable {
        let text: String
        let isError: Bool

        fileprivate static func said(_ text: String) -> Reply { Reply(text: text, isError: false) }
        fileprivate static func refused(_ text: String) -> Reply { Reply(text: text, isError: true) }
    }

    private struct Mailbox {
        let addressHash: Data
        let ownerHash: Data
        let phoneKey: Data
        var tools: [String]
        var reasons: Bool
        var reachability: String?
        var lastCheckIn: Date
        var paused = false
        var waiting: [(id: String, sealed: String, at: Date)] = []
        var dropped = 0
        var calls: [Date] = []
        var lastMessageID: String?
        var outcomes: [String: AgentRelayWire.Outcome] = [:]
    }

    private var mailboxes: [String: Mailbox] = [:]
    private var messageCount = 0
    private var failure: AgentRelayClientError?
    private let clock: @Sendable () -> Date

    init(clock: @escaping @Sendable () -> Date = { Date() }) { self.clock = clock }

    // MARK: - The phone's side

    func makeMailbox(_ request: AgentRelayWire.MakeRequest,
                     as credentials: AgentRelayCredentials) async throws -> AgentRelayWire.MakeResponse {
        if let failure { throw failure }
        guard let key = AgentRelayBase64URL.decode(request.phoneKey), key.count == 32 else {
            throw AgentRelayClientError.badRequest
        }
        let owner = Self.hash(credentials.ownerToken.secretText)
        if let existing = mailboxes[credentials.address.mailboxID], existing.ownerHash != owner {
            throw AgentRelayClientError.mailboxExists
        }
        mailboxes[credentials.address.mailboxID] = Mailbox(
            addressHash: Self.hash(credentials.address.secretURLString), ownerHash: owner, phoneKey: key,
            tools: request.tools, reasons: request.reasons, lastCheckIn: clock())
        return AgentRelayWire.MakeResponse(standing: .active)
    }

    func checkIn(_ request: AgentRelayWire.CheckInRequest,
                 as credentials: AgentRelayCredentials) async throws -> AgentRelayWire.CheckInResponse {
        if let failure { throw failure }
        let id = credentials.address.mailboxID
        guard var box = mailboxes[id] else {
            return AgentRelayWire.CheckInResponse(standing: .gone, waiting: [], dropped: 0)
        }
        guard box.ownerHash == Self.hash(credentials.ownerToken.secretText) else {
            throw AgentRelayClientError.unauthorised
        }
        box.tools = request.tools
        box.reasons = request.reasons
        box.reachability = request.reachability
        box.lastCheckIn = clock()
        for finished in request.finished {
            box.waiting.removeAll { $0.id == finished.id }
            box.outcomes[finished.id] = finished.outcome
        }
        mailboxes[id] = box
        return AgentRelayWire.CheckInResponse(
            standing: box.paused ? .paused : .active,
            waiting: box.waiting.map { AgentRelayWire.Waiting(id: $0.id, sealed: $0.sealed) },
            dropped: box.dropped)
    }

    func deleteMailbox(as credentials: AgentRelayCredentials) async throws {
        if let failure { throw failure }
        guard let box = mailboxes[credentials.address.mailboxID] else { return }
        guard box.ownerHash == Self.hash(credentials.ownerToken.secretText) else {
            throw AgentRelayClientError.unauthorised
        }
        mailboxes[credentials.address.mailboxID] = nil
    }

    // MARK: - The agent's side

    /// The tool names this address is shown.
    func listedTools(address: String) -> [String] { mailbox(at: address)?.box.tools ?? [] }

    /// One tool call, as an agent holding the address makes it.
    func call(address: String, tool: String, arguments: [String: String] = [:]) -> Reply {
        guard let (id, found) = mailbox(at: address) else { return .refused("No such address.") }
        var box = found
        let now = clock()
        box.calls.removeAll { now.timeIntervalSince($0) >= AgentRelayLimits.hour }
        guard box.calls.count < AgentRelayLimits.callsPerHour else {
            return .refused("Too many calls. This address takes \(AgentRelayLimits.callsPerHour) an hour.")
        }
        box.calls.append(now)
        defer { mailboxes[id] = box }

        guard box.tools.contains(tool) else { return .refused("This address may not use \(tool).") }
        if tool == AgentTool.mailboxStatus.wireName { return .said(Self.status(of: box)) }
        guard !box.paused else { return .refused("This address is paused.") }
        let kind: AgentRelayMessage.Kind
        switch tool {
        case AgentTool.tellWearer.wireName: kind = .tell
        case AgentTool.addNote.wireName: kind = .note
        case AgentTool.addReminder.wireName: kind = .reminder
        default: return .refused("This address may not use \(tool).")
        }

        messageCount += 1
        let messageID = "msg-\(messageCount)"
        var object: [String: String] = ["id": messageID, "kind": kind.rawValue, "text": arguments["text"] ?? "",
                                        "created_at": now.formatted(.iso8601)]
        if let when = arguments["when"] { object["when"] = when }
        if kind == .tell { object["urgency"] = arguments["urgency"] ?? AgentRelayMessage.Urgency.whenever.rawValue }
        guard let json = try? AgentRelayWire.encode(object) else { return .refused("The call could not be read.") }
        do { _ = try AgentRelayMessage.decode(json) }
        catch { return .refused(Self.explain(error)) }
        guard let sealed = try? AgentRelaySealing.seal(json, to: box.phoneKey, mailboxID: id) else {
            return .refused("The message could not be sealed.")
        }
        box.waiting.append((messageID, AgentRelayBase64URL.encode(sealed), now))
        while box.waiting.count > AgentRelayLimits.maxWaitingMessages {
            box.waiting.removeFirst()
            box.dropped += 1
        }
        box.lastMessageID = messageID
        return .said("Queued for the wearer's phone. Not yet heard.")
    }

    // MARK: - Handles for tests

    /// The subscription lapsed, or came back.
    func setPaused(_ paused: Bool, address: String) {
        guard let (id, _) = mailbox(at: address) else { return }
        mailboxes[id]?.paused = paused
    }

    /// Every phone call fails with this until it is cleared.
    func failPhoneCalls(with error: AgentRelayClientError?) { failure = error }

    /// Puts raw sealed text in a mailbox, as a faulty or hostile relay could.
    func plant(id: String, sealed: String, address: String) {
        guard let (mailboxID, _) = mailbox(at: address) else { return }
        mailboxes[mailboxID]?.waiting.append((id, sealed, clock()))
    }

    /// What is waiting, still sealed.
    func waiting(address: String) -> [AgentRelayWire.Waiting] {
        mailbox(at: address)?.box.waiting.map { AgentRelayWire.Waiting(id: $0.id, sealed: $0.sealed) } ?? []
    }

    var mailboxCount: Int { mailboxes.count }

    // MARK: - Helpers

    private func mailbox(at address: String) -> (id: String, box: Mailbox)? {
        let hash = Self.hash(address)
        guard let found = mailboxes.first(where: { $0.value.addressHash == hash }) else { return nil }
        return (found.key, found.value)
    }

    private static func hash(_ text: String) -> Data { Data(SHA256.hash(data: Data(text.utf8))) }

    /// `mailbox_status`: how the last message went, and why the wearer can't be reached if they can't.
    private static func status(of box: Mailbox) -> String {
        var object: [String: String] = ["waiting": String(box.waiting.count), "last_message": "none"]
        if let id = box.lastMessageID { object["last_message"] = box.outcomes[id]?.rawValue ?? "waiting" }
        if let oldest = box.waiting.first?.at, box.lastCheckIn < oldest {
            let reason = AgentReachabilityReason.notCheckedInSince(box.lastCheckIn)
            object["reason"] = (box.reasons ? reason : .notNow).wireText
        } else if let word = box.reachability {
            object["reason"] = word
        }
        let data = (try? AgentRelayWire.encode(object)) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    private static func explain(_ error: Error) -> String {
        switch error as? AgentRelayMessage.DecodeError {
        case .textTooLong, .tooLarge: return "The text is too long. The limit is \(AgentRelayLimits.maxMessageTextBytes) bytes."
        case .emptyText: return "The text is empty."
        case .badUrgency: return "urgency is now, soon or whenever."
        case .missingWhen, .badDate: return "when is needed, as an ISO 8601 date and time."
        case .unexpectedWhen: return "when is only for a reminder."
        default: return "The call could not be read."
        }
    }
}
