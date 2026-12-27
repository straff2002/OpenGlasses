import CryptoKit
import Foundation

/// A relay in this process's memory: the phone's five calls, the sign-in, and the agent's side of the
/// same mailbox (Plan OB P2b).
///
/// It is not a server. Nothing listens, nothing leaves the phone, and everything in it is gone when
/// the app quits. Two uses: the tests run the coordinator against it, and the developer switch puts
/// it behind "Your agents" on a phone so the whole path can be tried before a relay exists. It keeps
/// the relay's rules (the one-time code, the text limit, the waiting limit, the calls an hour, the tool
/// list) so the phone is tried against the behaviour the contract asks for. It takes any subscription proof.
actor InMemoryAgentRelay: AgentRelayClient {

    /// What an agent gets back from a tool call.
    struct Reply: Equatable, Sendable {
        let text: String
        let isError: Bool
        /// What `see_picture` showed.
        var jpeg: Data?

        fileprivate static func said(_ text: String) -> Reply { Reply(text: text, isError: false) }
        fileprivate static func refused(_ text: String) -> Reply { Reply(text: text, isError: true) }
    }

    /// Stands in for the tokens an agent holds once it has signed in.
    struct AgentToken: Hashable, Sendable, CustomStringConvertible, CustomReflectable {
        fileprivate let text: String
        var description: String { "AgentToken(<redacted>)" }
        var customMirror: Mirror { Mirror(self, children: [], displayStyle: .struct) }
    }

    /// One visit to the sign-in page.
    struct SignInPage: Hashable, Sendable { fileprivate let id: Int }

    enum SignInAnswer: Equatable, Sendable {
        case signedIn(AgentToken)
        /// Wrong, used or run out: the page does not say which.
        case refused(triesLeft: Int)
        /// Five wrong codes, or already signed in: the agent has to start again.
        case ended
    }

    private struct Mailbox {
        let ownerHash: Data
        var phoneKey: Data
        /// Held until the sign-in finishes or the code runs out.
        var pairing: AgentPairingCode?
        /// The read secret that came with the pairing. The real relay puts it in the agent's token and
        /// keeps nothing; here the agent and the relay are one process.
        var readSecret: String
        var tokenHash: Data?
        /// The last picture, still sealed.
        var picture: (sealed: Data, at: Date)?
        /// What the agent registered as, uncleaned: the phone must not count on the relay for that.
        var agentName: String?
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

        var standing: AgentRelayWire.Standing { paused ? .paused : .active }

        /// Without `see_picture` in the list, a picture sent before goes.
        mutating func setTools(_ names: [String]) {
            tools = names
            if !names.contains(AgentTool.seePicture.wireName) { picture = nil }
        }
    }

    private var mailboxes: [String: Mailbox] = [:]
    private var pages: [Int: (name: String, wrong: Int)] = [:]
    private var pageCount = 0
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
        let code = try pairingCode(from: request.pairing)
        let owner = Self.hash(credentials.ownerToken.secretText)
        if var existing = mailboxes[credentials.mailboxID] {
            guard existing.ownerHash == owner else { throw AgentRelayClientError.mailboxExists }
            existing.phoneKey = key
            existing.setTools(request.tools)
            existing.readSecret = request.pairing.secret
            existing.reasons = request.reasons
            existing.lastCheckIn = clock()
            existing.pairing = code
            mailboxes[credentials.mailboxID] = existing
            return AgentRelayWire.MakeResponse(standing: existing.standing)
        }
        mailboxes[credentials.mailboxID] = Mailbox(
            ownerHash: owner, phoneKey: key, pairing: code, readSecret: request.pairing.secret,
            tools: request.tools, reasons: request.reasons, lastCheckIn: clock())
        return AgentRelayWire.MakeResponse(standing: .active)
    }

    func newSignIn(_ request: AgentRelayWire.SignInRequest,
                   as credentials: AgentRelayCredentials) async throws -> AgentRelayWire.SignInResponse {
        if let failure { throw failure }
        guard var box = mailboxes[credentials.mailboxID] else { throw AgentRelayClientError.gone }
        guard box.ownerHash == Self.hash(credentials.ownerToken.secretText) else {
            throw AgentRelayClientError.unauthorised
        }
        box.pairing = try pairingCode(from: request.pairing)
        box.readSecret = request.pairing.secret
        box.tokenHash = nil
        box.agentName = nil
        box.picture = nil
        mailboxes[credentials.mailboxID] = box
        return AgentRelayWire.SignInResponse(standing: box.standing)
    }

    /// The ten minutes run from when the code arrived.
    private func pairingCode(from pairing: AgentRelayWire.Pairing) throws -> AgentPairingCode {
        guard let code = AgentPairingCode(wireText: pairing.code, validFrom: clock()),
              AgentRelayBase64URL.decode(pairing.secret)?.count == AgentRelayAddress.secretByteCount else {
            throw AgentRelayClientError.badRequest
        }
        return code
    }

    func checkIn(_ request: AgentRelayWire.CheckInRequest,
                 as credentials: AgentRelayCredentials) async throws -> AgentRelayWire.CheckInResponse {
        if let failure { throw failure }
        let id = credentials.mailboxID
        guard var box = mailboxes[id] else {
            return AgentRelayWire.CheckInResponse(standing: .gone, waiting: [], dropped: 0)
        }
        guard box.ownerHash == Self.hash(credentials.ownerToken.secretText) else {
            throw AgentRelayClientError.unauthorised
        }
        box.setTools(request.tools)
        box.reasons = request.reasons
        box.reachability = request.reachability
        box.lastCheckIn = clock()
        for finished in request.finished {
            box.waiting.removeAll { $0.id == finished.id }
            box.outcomes[finished.id] = finished.outcome
        }
        mailboxes[id] = box
        return AgentRelayWire.CheckInResponse(
            standing: box.standing,
            waiting: box.waiting.map { AgentRelayWire.Waiting(id: $0.id, sealed: $0.sealed) },
            dropped: box.dropped,
            agent: .init(signedIn: box.tokenHash != nil, name: box.agentName))
    }

    func deleteMailbox(as credentials: AgentRelayCredentials) async throws {
        if let failure { throw failure }
        guard let box = mailboxes[credentials.mailboxID] else { return }
        guard box.ownerHash == Self.hash(credentials.ownerToken.secretText) else {
            throw AgentRelayClientError.unauthorised
        }
        mailboxes[credentials.mailboxID] = nil
    }

    func sendPicture(_ sealed: Data, as credentials: AgentRelayCredentials) async throws -> AgentRelayWire.PictureResponse {
        if let failure { throw failure }
        guard var box = mailboxes[credentials.mailboxID] else { throw AgentRelayClientError.gone }
        guard box.ownerHash == Self.hash(credentials.ownerToken.secretText) else {
            throw AgentRelayClientError.unauthorised
        }
        guard sealed.count <= AgentRelayLimits.maxSealedPictureBytes else { throw AgentRelayClientError.badRequest }
        let kept = !box.paused && box.tokenHash != nil
        if kept { box.picture = (sealed, clock()) }
        mailboxes[credentials.mailboxID] = box
        return AgentRelayWire.PictureResponse(standing: box.standing, kept: kept,
                                              agent: .init(signedIn: box.tokenHash != nil, name: box.agentName))
    }

    // MARK: - The sign-in page

    /// An agent registers and its sign-in page opens.
    func openSignIn(as name: String) -> SignInPage {
        pageCount += 1
        pages[pageCount] = (name, 0)
        return SignInPage(id: pageCount)
    }

    /// Someone types a code into the page.
    func enter(_ typed: String, on page: SignInPage) -> SignInAnswer {
        guard var visit = pages[page.id] else { return .ended }
        let now = clock()
        for id in mailboxes.keys where mailboxes[id]?.pairing?.use(typed: typed, at: now) == true {
            let token = AgentToken(text: AgentRelayBase64URL.encode(AgentRelayAddress.systemRandom(32)))
            mailboxes[id]?.pairing = nil
            mailboxes[id]?.tokenHash = Self.hash(token.text)
            mailboxes[id]?.agentName = visit.name
            mailboxes[id]?.picture = nil
            pages[page.id] = nil
            return .signedIn(token)
        }
        visit.wrong += 1
        let left = AgentRelayLimits.wrongCodesPerSignIn - visit.wrong
        pages[page.id] = left > 0 ? visit : nil
        return left > 0 ? .refused(triesLeft: left) : .ended
    }

    /// The whole sign-in with one code. nil when the code was refused.
    func signIn(code: String, as name: String) -> AgentToken? {
        let page = openSignIn(as: name)
        guard case .signedIn(let token) = enter(code, on: page) else {
            pages[page.id] = nil
            return nil
        }
        return token
    }

    /// The page takes a code and the agent never collects its tokens (nothing was listening where
    /// the page sent it back, say). The code is used up and no agent is signed in, so a check-in
    /// answers as it did before the code was typed. False when the code was refused.
    func takeCodeWithoutFinishing(_ typed: String) -> Bool {
        let now = clock()
        for id in mailboxes.keys where mailboxes[id]?.pairing?.use(typed: typed, at: now) == true {
            mailboxes[id]?.pairing = nil
            return true
        }
        return false
    }

    // MARK: - The agent's side

    /// The tool names this agent is shown.
    func listedTools(as token: AgentToken) -> [String] { mailbox(of: token)?.box.tools ?? [] }

    /// One tool call, as a signed-in agent makes it.
    func call(as token: AgentToken, tool: String, arguments: [String: String] = [:]) -> Reply {
        guard let (id, found) = mailbox(of: token) else { return .refused("Not signed in.") }
        var box = found
        let now = clock()
        box.calls.removeAll { now.timeIntervalSince($0) >= AgentRelayLimits.hour }
        guard box.calls.count < AgentRelayLimits.callsPerHour else {
            return .refused("Too many calls. This agent may make \(AgentRelayLimits.callsPerHour) an hour.")
        }
        box.calls.append(now)
        defer { mailboxes[id] = box }

        guard box.tools.contains(tool) else { return .refused("This agent may not use \(tool).") }
        if tool == AgentTool.mailboxStatus.wireName { return .said(Self.status(of: box)) }
        guard !box.paused else { return .refused("This connection is paused.") }
        if tool == AgentTool.seePicture.wireName { return picture(in: box, id: id, now: now) }
        let kind: AgentRelayMessage.Kind
        switch tool {
        case AgentTool.tellWearer.wireName: kind = .tell
        case AgentTool.addNote.wireName: kind = .note
        case AgentTool.addReminder.wireName: kind = .reminder
        default: return .refused("This agent may not use \(tool).")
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

    /// Opened with the agent's own secret, as the real relay does while the agent is asking.
    private func picture(in box: Mailbox, id: String, now: Date) -> Reply {
        guard let held = box.picture, now.timeIntervalSince(held.at) < AgentRelayLimits.pictureLifetime else {
            return .refused("No picture is waiting.")
        }
        guard let address = try? AgentRelayAddress.restore(host: AgentRelayAvailability.testRelayHost, mailboxID: id,
                                                           secret: box.readSecret, name: "agent"),
              let opened = try? AgentRelaySealing.open(held.sealed, readKey: address.readKey(), purpose: .picture),
              let contents = try? AgentRelayWire.decode([String: String].self, from: opened),
              let jpeg = contents["jpeg"].flatMap({ Data(base64Encoded: $0) }) else {
            return .refused("The picture could not be opened.")
        }
        return Reply(text: contents["note"] ?? "", isError: false, jpeg: jpeg)
    }

    // MARK: - Handles for tests

    /// The subscription lapsed, or came back.
    func setPaused(_ paused: Bool, mailboxID: String) { mailboxes[mailboxID]?.paused = paused }

    /// The relay stopped the agent's tokens by itself.
    func stopTokens(mailboxID: String) {
        mailboxes[mailboxID]?.tokenHash = nil
        mailboxes[mailboxID]?.agentName = nil
    }

    /// Every phone call fails with this until it is cleared.
    func failPhoneCalls(with error: AgentRelayClientError?) { failure = error }

    /// Puts raw sealed text in a mailbox, as a faulty or hostile relay could.
    func plant(id: String, sealed: String, mailboxID: String) {
        mailboxes[mailboxID]?.waiting.append((id, sealed, clock()))
    }

    /// What is waiting, still sealed.
    func waiting(mailboxID: String) -> [AgentRelayWire.Waiting] {
        mailboxes[mailboxID]?.waiting.map { AgentRelayWire.Waiting(id: $0.id, sealed: $0.sealed) } ?? []
    }

    var mailboxCount: Int { mailboxes.count }

    // MARK: - Helpers

    private func mailbox(of token: AgentToken) -> (id: String, box: Mailbox)? {
        let hash = Self.hash(token.text)
        guard let found = mailboxes.first(where: { $0.value.tokenHash == hash }) else { return nil }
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
