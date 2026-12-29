import CryptoKit
import Foundation

/// "Your agents" (Plan OB P2, P2b): the wearer's agents, how each signs in, what each may do, the
/// check-ins, and what happens to each message.
///
/// A one-time code is held here, in memory, until it is used, runs out or is replaced. It is never
/// written down: after a relaunch the wearer asks for a new one.
///
/// Nothing opened is written to disk except in the activity log. A message still waiting for a pause
/// or for the wearer's answer is held in memory only; after a relaunch the relay hands it over
/// again and it is recognised by its id.
@MainActor
final class AgentRelayCoordinator: ObservableObject {

    /// Why another agent can't be added.
    enum MakeBlock: Equatable, Sendable {
        case unavailable(AgentRelayAvailability.Reason)
        case needsSubscription
        /// The subscription that covered the wearer has ended.
        case subscriptionEnded
        case limitReached

        var message: String {
            switch self {
            case .unavailable(.agentModeOff): return String(localized: "Turn on Agent Mode to connect an agent.")
            case .unavailable(.medicalMode): return String(localized: "Agents can't be connected in Medical Compliance.")
            case .unavailable(.noRelay): return String(localized: "Connecting an agent isn't available in this version.")
            case .unavailable(.switchedOff):
                return String(localized: "Turn on Connect your own agents, in Agentic Features, to connect an agent.")
            case .needsSubscription: return String(localized: "Connecting an agent needs a subscription or a team licence.")
            case .subscriptionEnded: return String(localized: "Your subscription has ended. Renew it to connect another agent.")
            case .limitReached:
                return String(localized: "You have \(AgentRelayLimits.mailboxesPerSubscription) agents connected, which is the most. Delete one to connect another.")
            }
        }
    }

    enum Problem: LocalizedError, Equatable {
        case blocked(MakeBlock)
        case invalidName
        case unknownAddress
        /// The phone has not been unlocked since it started, or storage failed.
        case storage
        case relay(AgentRelayClientError)

        var errorDescription: String? {
            switch self {
            case .blocked(let block): return block.message
            case .invalidName:
                return String(localized: "Use a name of 1 to \(AgentRelayLimits.maxDisplayNameLength) characters.")
            case .unknownAddress: return String(localized: "That agent is no longer connected.")
            case .storage: return String(localized: "The agent couldn't be saved on this phone. Unlock it and try again.")
            case .relay(.unreachable), .relay(.relayFailed), .relay(.badResponse):
                return String(localized: "The relay couldn't be reached. Try again in a moment.")
            case .relay(.proofRefused): return String(localized: "Your subscription couldn't be confirmed.")
            case .relay(.gone):
                return String(localized: "The relay no longer has this agent. Delete it and add it again.")
            case .relay(.mailboxLimit): return MakeBlock.limitReached.message
            case .relay: return String(localized: "The relay refused the request.")
            }
        }
    }

    enum CheckInResult: Equatable, Sendable {
        /// Unavailable, no agents, or the phone has not been unlocked yet.
        case skipped
        /// Every mailbox answered; how many messages were new.
        case done(newMessages: Int)
        /// At least one could not check in.
        case failed
    }

    /// How often to check in while a voice session runs. The app's timer uses it.
    static let sessionCheckInInterval: TimeInterval = 5 * AgentRelayLimits.minute
    /// Automatic check-ins closer together than this are skipped.
    static let minimumAutomaticInterval: TimeInterval = AgentRelayLimits.minute
    private static let voiceRetryInterval: TimeInterval = 30
    private static let quietHoursRecheck: TimeInterval = 5 * AgentRelayLimits.minute

    /// An agent just added, and the code it signs in with.
    struct NewAgent: Equatable, Sendable {
        let record: AgentRelayRecord
        let code: AgentPairingCode
    }

    /// How often a screen showing a code checks in, so the wearer sees the agent arrive.
    static let signInCheckInterval: TimeInterval = 15

    // MARK: - For the screens

    /// The wearer's agents, in the order they were added. Each carries its sign-in, last message time,
    /// last check-in and standing.
    @Published private(set) var records: [AgentRelayRecord] = []
    /// Oldest first.
    @Published private(set) var pendingAsks: [AgentRelayAsk] = []
    @Published private(set) var availability: AgentRelayAvailability = .unavailable(.agentModeOff)
    /// The codes still out, by agent.
    @Published private(set) var codes: [UUID: AgentPairingCode] = [:]
    /// nil when another agent can be added.
    @Published private(set) var makeBlock: MakeBlock?
    @Published private(set) var isCheckingIn = false

    let activity: AgentActivityLog

    // MARK: - State

    private struct Key: Hashable { let record: UUID; let message: String }

    private struct Held {
        let message: AgentRelayMessage
        let tool: AgentTool
        let receivedAt: Date
        /// The wearer said yes to this one.
        var approved = false
        /// Set while the wearer is being asked.
        var stage: AgentRelayAsk.Stage?
        /// An action for it is under way.
        var acting = false
    }

    private let store: AgentRelayStore
    private let hosted: any AgentRelayClient
    private let testRelay: InMemoryAgentRelay
    private let clock: any AgentRelayClock
    private let environment: any AgentRelayEnvironment
    private let actions: any AgentRelayActions
    private let random: AgentRelayAddress.RandomBytes

    private var held: [Key: Held] = [:]
    private var subscription = AgentRelaySubscription.none
    /// Mailboxes being made: on the to-delete list, and not to be deleted yet.
    private var making: Set<UUID> = []
    /// Answers for asks this process has not seen yet (pressed on a notification that launched it).
    private var earlyAnswers: [String: (allow: Bool, at: Date)] = [:]
    private var voiceAsk: String?
    private var voiceRetryAt: Date?
    private var isSpeaking = false
    /// Something could be said or asked now but for the audio still settling; looked at again shortly.
    private var waitsForAudio = false
    private var isReconsidering = false
    private var reconsiderAgain = false
    /// Sign-ins being renewed at the relay.
    private var renewing: [UUID: Task<AgentPairingCode, any Error>] = [:]
    /// Counts each agent's new sign-ins, so a check-in that was out meanwhile cannot bring back the old one.
    private var signInRound: [UUID: Int] = [:]
    /// The test agent's own tokens on the on-phone test relay.
    private var testTokens: [UUID: InMemoryAgentRelay.AgentToken] = [:]
    private var checkIn: Task<CheckInResult, Never>?
    private var checkInAgain = false
    private var lastCheckInStarted: Date?

    /// Work started without waiting for it, for tests to wait on.
    private(set) var voiceTask: Task<Void, Never>?
    private(set) var followUp: Task<Void, Never>?

    init(store: AgentRelayStore, activity: AgentActivityLog, hosted: any AgentRelayClient,
         testRelay: InMemoryAgentRelay, clock: any AgentRelayClock, environment: any AgentRelayEnvironment,
         actions: any AgentRelayActions, random: @escaping AgentRelayAddress.RandomBytes = AgentRelayAddress.systemRandom) {
        self.store = store
        self.activity = activity
        self.hosted = hosted
        self.testRelay = testRelay
        self.clock = clock
        self.environment = environment
        self.actions = actions
        self.random = random
        publish()
    }

    // MARK: - Agents

    /// Makes a mailbox for an agent and the code it signs in with. The name is the wearer's own word for
    /// the agent and stays on the phone.
    @discardableResult
    func add(name: String) async throws -> NewAgent {
        let checked = try validName(name)
        let relay = try await relayForNewMailbox()
        let secrets = try newSecrets(host: relay.host, name: checked)
        // Made before the call, so it runs out here no later than at the relay.
        let code = AgentPairingCode.make(at: clock.now, random: random)
        let staged = try await makeMailbox(secrets, code: code, relay: relay)
        defer { making.remove(staged) }
        let record: AgentRelayRecord
        do { record = try store.adopt(staged: staged, address: secrets.address, at: clock.now, codeExpiresAt: code.expiresAt) }
        catch { throw Problem.storage }
        codes[record.id] = code
        publish()
        scheduleWake()
        return NewAgent(record: record, code: code)
    }

    /// The code to show for an agent, while it can still be used. nil after a relaunch too: a code is
    /// never written down.
    func pairingCode(for id: UUID) -> AgentPairingCode? {
        codes[id].flatMap { $0.isUsable(at: clock.now) ? $0 : nil }
    }

    /// A new sign-in for the same mailbox: a new code and a new read secret. The agent's old tokens stop
    /// at once. Its name, its grants, its activity and its waiting messages stay.
    @discardableResult
    func signInAgain(_ id: UUID) async throws -> AgentPairingCode {
        if let renewing = renewing[id] { return try await renewing.value }
        let task = Task { try await renewSignIn(id) }
        renewing[id] = task
        defer { renewing[id] = nil }
        return try await task.value
    }

    /// Another code, for an agent that has not signed in. It checks in first: when the agent signed in
    /// with the last code after all, that stands, and there is no new one.
    @discardableResult
    func newCode(for id: UUID) async throws -> AgentPairingCode? {
        _ = await checkInNow()
        guard let record = store.record(id) else { throw Problem.unknownAddress }
        return record.signedIn ? nil : try await signInAgain(id)
    }

    private func renewSignIn(_ id: UUID) async throws -> AgentPairingCode {
        publish()
        if case .unavailable(let reason) = availability { throw Problem.blocked(.unavailable(reason)) }
        guard store.load() else { throw Problem.storage }
        guard let record = store.record(id) else { throw Problem.unknownAddress }
        guard !record.isOnTestRelay || environment.testRelayOn else { throw Problem.blocked(.unavailable(.noRelay)) }
        guard let old = try? store.secrets(for: id, name: record.name) else { throw Problem.storage }
        let secrets = old.withFreshSecret(random: random)
        let code = AgentPairingCode.make(at: clock.now, random: random)
        do {
            let answer = try await client(for: record.host).newSignIn(
                AgentRelayWire.SignInRequest(pairing: Self.pairing(code, secrets)), as: secrets.credentials)
            guard answer.standing != .gone else { throw AgentRelayClientError.gone }
        } catch {
            // The old secret stays: without an answer the old sign-in may still stand.
            let problem = error as? AgentRelayClientError ?? .unreachable
            if problem == .gone { markGone(id) }
            throw Problem.relay(problem)
        }
        do { try store.signInRenewed(id, secrets: secrets, codeExpiresAt: code.expiresAt) }
        catch AgentRelayStore.StoreError.unknownAddress { throw Problem.unknownAddress }
        catch { throw Problem.storage }
        signInRound[id, default: 0] += 1
        testTokens[id] = nil
        codes[id] = code
        publish()
        scheduleWake()
        return code
    }

    private static func pairing(_ code: AgentPairingCode, _ secrets: AgentRelaySecrets) -> AgentRelayWire.Pairing {
        AgentRelayWire.Pairing(code: code.wireText, secret: secrets.address.secretText)
    }

    func rename(_ id: UUID, to name: String) throws {
        let checked = try validName(name)
        try change(id) { $0.name = checked }
    }

    /// Takes an agent off the phone at once, and asks the relay to delete its mailbox, now and at
    /// every check-in until it is done.
    func delete(_ id: UUID) async throws {
        do { try store.retire(id, at: clock.now) }
        catch AgentRelayStore.StoreError.unknownAddress { throw Problem.unknownAddress }
        catch { throw Problem.storage }
        letGo(of: id)
        codes[id] = nil
        testTokens[id] = nil
        publish()
        await deleteRetired()
    }

    func setLevel(_ level: AgentGrant.Level, for tool: AgentTool, on id: UUID) throws {
        try change(id) { $0.grant.set(level, for: tool) }
        startFollowUp()
    }

    /// "Tell the agent why I can't be reached". Off, the agent only hears "not now".
    func setTellsReasons(_ on: Bool, for id: UUID) throws {
        try change(id) { $0.tellsReasons = on }
        startFollowUp()
    }

    // MARK: - Pictures

    /// The agents a picture can be sent to now: signed in, and allowed to see pictures.
    var pictureAgents: [AgentRelayRecord] {
        guard availability.isAvailable else { return [] }
        return records.filter { $0.signedIn && $0.standing == .active && maySeePictures($0) }
    }

    private func maySeePictures(_ record: AgentRelayRecord) -> Bool {
        record.grant.level(for: .seePicture) != .never && (!record.isOnTestRelay || environment.testRelayOn)
    }

    /// Seals a picture for one agent and leaves it at the relay, in place of the last one.
    func sendPicture(_ picture: OutgoingPicture, to id: UUID) async -> PictureSendResult {
        publish()
        guard availability.isAvailable, let record = store.record(id), maySeePictures(record) else { return .notAllowed }
        guard let secrets = try? store.secrets(for: id, name: record.name),
              let contents = try? picture.sealedContents(),
              let sealed = try? AgentRelaySealing.seal(contents, readKey: secrets.address.readKey(), purpose: .picture),
              sealed.count <= AgentRelayLimits.maxSealedPictureBytes else { return .refused }
        let answer: AgentRelayWire.PictureResponse
        do { answer = try await client(for: record.host).sendPicture(sealed, as: secrets.credentials) }
        catch {
            // What became of the mailbox is a check-in's to find out.
            startFollowUp()
            return (error as? AgentRelayClientError)?.isRefusal == true ? .refused : .unreachable
        }
        guard answer.kept else {
            startFollowUp()
            return answer.standing == .active ? .nobodyThere : .paused
        }
        // Taken away while it was on its way: the check-in's list of tools deletes it.
        guard let current = store.record(id), maySeePictures(current) else {
            startFollowUp()
            return .notAllowed
        }
        activity.append(AgentActivityEntry(at: clock.now, addressID: id, addressName: current.name,
                                           tool: AgentTool.seePicture.wireName, grant: current.grant.level(for: .seePicture),
                                           decision: .allowed, input: picture.note.isEmpty ? nil : picture.note,
                                           result: .pictureSent))
        return .sent
    }

    // MARK: - Being told things changed

    /// Something a decision rests on changed: a pause, the glasses, quiet hours, a mode or a setting.
    func environmentChanged() async {
        publish()
        guard availability.isAvailable else { return standDown() }
        await reconsider()
    }

    /// Reads the subscription again, for whether another agent can be added.
    func refreshSubscription() async {
        subscription = await environment.subscription()
        publish()
    }

    /// The wearer's answer, from the screen, a notification or a voice.
    func answer(_ askID: String, allow: Bool) async {
        guard availability.isAvailable else { return }
        guard let key = held.first(where: { $0.value.stage != nil && Self.askID($0.key.record, $0.key.message) == askID })?.key,
              let item = held[key] else {
            // Pressed on a notification from before this launch: the check-in brings the message back.
            earlyAnswers[askID] = (allow, clock.now)
            _ = await checkInNow()
            return
        }
        if !AgentApprovalRoute.isExpired(requestedAt: item.receivedAt, now: clock.now) { apply(allow, to: key) }
        await reconsider()
        startFollowUp()
    }

    // MARK: - Developer test relay

    enum TestCallOutcome: Equatable, Sendable {
        /// What the agent was told. `signedIn`: it had to sign in first.
        case told(String, signedIn: Bool)
        /// It has not signed in, and there is no code to do it with.
        case needsCode
        /// Deleted, or not on the test relay.
        case notOnTestRelay
    }

    /// A tool call to the on-phone test relay, as this agent would make it, then a check-in. An agent
    /// that has not signed in yet does that first, with the code on the screen.
    func sendTestCall(to id: UUID, tool: AgentTool, text: String, urgency: AgentRelayMessage.Urgency = .now,
                      when: Date? = nil) async -> TestCallOutcome {
        guard let record = store.record(id), record.isOnTestRelay else { return .notOnTestRelay }
        var signedIn = false
        if testTokens[id] == nil {
            guard let code = pairingCode(for: id),
                  let token = await testRelay.signIn(code: code.displayText, as: Self.testAgentName) else { return .needsCode }
            testTokens[id] = token
            signedIn = true
        }
        guard let token = testTokens[id] else { return .needsCode }
        var arguments = ["text": text]
        if tool == .tellWearer { arguments["urgency"] = urgency.rawValue }
        if let when { arguments["when"] = when.formatted(.iso8601) }
        let reply = await testRelay.call(as: token, tool: tool.wireName, arguments: arguments)
        _ = await checkInNow()
        return .told(reply.text, signedIn: signedIn)
    }

    /// What the test agent registers as.
    static let testAgentName = "Test agent"

    // MARK: - Checking in

    /// Checks in for every agent unless one was started less than a minute ago.
    @discardableResult
    func checkInIfDue(deliver: Bool = true) async -> CheckInResult {
        if checkIn == nil, let last = lastCheckInStarted {
            let since = clock.now.timeIntervalSince(last)
            if since >= 0, since < Self.minimumAutomaticInterval { return .skipped }
        }
        return await checkInNow(deliver: deliver)
    }

    /// Checks in for every agent. One at a time: a call while one is out runs it again after.
    /// - Parameter deliver: false in a background refresh beside a running voice session, where
    ///   nothing may be said; what came is held for the next change.
    @discardableResult
    func checkInNow(deliver: Bool = true) async -> CheckInResult {
        if let checkIn {
            checkInAgain = true
            return await checkIn.value
        }
        let task = Task { await runCheckIns(deliver: deliver) }
        checkIn = task
        let result = await task.value
        return result
    }

    private func runCheckIns(deliver: Bool) async -> CheckInResult {
        isCheckingIn = true
        defer { isCheckingIn = false; checkIn = nil }
        publish()
        guard availability.isAvailable else { standDown(); return .skipped }
        guard store.load() else { return .skipped }
        lastCheckInStarted = clock.now
        subscription = await environment.subscription()
        await deleteRetired()
        var new = 0
        var failed = false
        // Once, and once more to report what was done with what came, or because someone asked.
        for _ in 0..<2 {
            checkInAgain = false
            for id in store.records.map(\.id) {
                switch await checkIn(id) {
                case .done(let count): new += count
                case .failed: failed = true
                case .skipped: break
                }
            }
            publish()
            if deliver { await reconsider() }
            let owed = store.records.contains { $0.standing != .gone && $0.finished.contains { !$0.acknowledged } }
            guard checkInAgain || (owed && !failed), availability.isAvailable else { break }
        }
        PrivacyLog.agent(.relay, failed ? .relayCheckInFailed : .relayCheckedIn, count: new)
        guard !store.records.isEmpty else { return .skipped }
        return failed ? .failed : .done(newMessages: new)
    }

    private func checkIn(_ id: UUID) async -> CheckInResult {
        guard let record = store.record(id), record.standing != .gone,
              !record.isOnTestRelay || environment.testRelayOn else { return .skipped }
        guard let secrets = try? store.secrets(for: id, name: record.name) else { return .failed }
        let now = clock.now
        let round = signInRound[id]
        let proofDue = AgentRelayEligibility.proofResendDue(lastSent: record.proofLastSent, now: now)
            || record.standing == .paused
        let proof = proofDue ? subscription.proof : nil
        let told = record.finished.filter { !$0.acknowledged }
        let request = AgentRelayWire.CheckInRequest(
            proof: proof, tools: record.grant.listedTools(fieldAssist: environment.fieldAssistOn),
            reasons: record.tellsReasons, reachability: reachability(of: record, now: now),
            finished: told.map { AgentRelayWire.Finished(id: $0.id, outcome: $0.outcome) })
        let response: AgentRelayWire.CheckInResponse
        do { response = try await client(for: record.host).checkIn(request, as: secrets.credentials) }
        catch { return .failed }
        // Deleted while the call was out, or the feature went off: the answer is stale.
        guard availability.isAvailable, let current = store.record(id) else { return .skipped }
        guard response.standing != .gone else {
            markGone(id)
            return .done(newMessages: 0)
        }
        // A new sign-in while the call was out: what it says about the agent is about the old one.
        let agent = signInRound[id] == round ? response.agent ?? .init(signedIn: false) : nil
        let toldIDs = Set(told.map(\.id))
        let waitingIDs = Set(response.waiting.map(\.id))
        let dropped = response.dropped - current.droppedCount
        let inHand = waitingIDs.union(held.keys.filter { $0.record == id }.map(\.message))
        try? store.update(id) { record in
            record.standing = response.standing
            record.lastCheckIn = now
            if proof != nil { record.proofLastSent = now }
            record.droppedCount = max(0, response.dropped)
            if let agent {
                record.signedIn = agent.signedIn
                record.claimedName = agent.signedIn ? AgentRelayAddress.claimedName(agent.name) : nil
                if agent.signedIn { record.codeExpiresAt = nil }
            }
            for index in record.finished.indices {
                let finished = record.finished[index].id
                // Told already, and the relay still has it: tell it again.
                record.finished[index].acknowledged = !waitingIDs.contains(finished)
                    && (record.finished[index].acknowledged || toldIDs.contains(finished))
            }
            record = AgentRelayStore.pruned(record, stillInHand: inHand, now: now)
        }
        if agent?.signedIn == true { codes[id] = nil }
        if dropped > 0 {
            activity.append(AgentActivityEntry(at: now, addressID: id, addressName: current.name,
                                               decision: .droppedOverLimit, count: dropped))
            await actions.list(String(localized: "\(current.name) sent more messages than can wait. The oldest \(dropped) were dropped."))
        }
        var new = 0
        for waiting in response.waiting where receive(waiting, on: id, secrets: secrets, now: now) { new += 1 }
        return .done(newMessages: new)
    }

    /// The relay has no such mailbox any more.
    private func markGone(_ id: UUID) {
        try? store.update(id) { record in
            record.standing = .gone
            record.lastCheckIn = clock.now
            record.signedIn = false
            record.claimedName = nil
        }
        letGo(of: id)
        codes[id] = nil
        publish()
    }

    /// Opens one message. Returns whether it was new.
    private func receive(_ waiting: AgentRelayWire.Waiting, on id: UUID, secrets: AgentRelaySecrets, now: Date) -> Bool {
        let key = Key(record: id, message: waiting.id)
        guard AgentRelayWire.isMessageID(waiting.id), let record = store.record(id), held[key] == nil,
              !record.finished.contains(where: { $0.id == waiting.id }) else { return false }
        guard let json = try? AgentRelaySealing.open(base64URL: waiting.sealed, with: secrets.phoneKey,
                                                     mailboxID: secrets.address.mailboxID),
              let message = try? AgentRelayMessage.decode(json), message.id == waiting.id else {
            PrivacyLog.agent(.relay, .relayMessageUnreadable)
            finish(key, outcome: .failed)
            activity.append(AgentActivityEntry(at: now, addressID: id, addressName: record.name, decision: .unreadable))
            return true
        }
        let receivedAt = record.firstSeen[waiting.id] ?? now
        let isNew = record.firstSeen[waiting.id] == nil
        held[key] = Held(message: message, tool: Self.tool(for: message.kind), receivedAt: receivedAt)
        try? store.update(id) { record in
            record.firstSeen[waiting.id] = receivedAt
            if isNew { record.lastMessageAt = now }
        }
        return isNew
    }

    /// Why the wearer can't be reached now, as this agent may hear it.
    private func reachability(of record: AgentRelayRecord, now: Date) -> String? {
        let owesFirstRun = held.contains {
            $0.key.record == record.id && $0.value.stage != nil && !record.grant.hasRun($0.value.tool)
        }
        // The phone is checking in as it says this, so nothing is unseen from its side.
        let facts = AgentReachabilityReason.Facts(
            inQuietHours: environment.inQuietHours, glassesWorn: environment.glassesWorn,
            phoneLocked: environment.phoneLocked, needsFirstRun: owesFirstRun, lastCheckIn: now, oldestWaitingSince: nil)
        return AgentReachabilityReason.reason(facts, reasonsEnabled: record.tellsReasons)?.wireText
    }

    // MARK: - Deciding

    /// Decides again about everything in hand, oldest first.
    private func reconsider() async {
        guard !isReconsidering else { reconsiderAgain = true; return }
        isReconsidering = true
        repeat {
            reconsiderAgain = false
            waitsForAudio = false
            let order = held.sorted { ($0.value.message.createdAt, $0.key.message) < ($1.value.message.createdAt, $1.key.message) }
            for (key, _) in order where availability.isAvailable { await decide(key) }
        } while reconsiderAgain
        isReconsidering = false
        publish()
        scheduleWake()
    }

    private func decide(_ key: Key) async {
        guard let item = held[key], !item.acting else { return }
        guard let record = store.record(key.record) else { held[key] = nil; return }
        let now = clock.now
        if AgentRelayDeliveryPolicy.isExpired(createdAt: item.message.createdAt, now: now) {
            return close(key, record: record, outcome: .expired, decision: .expired)
        }
        switch record.grant.decide(item.tool, fieldAssist: environment.fieldAssistOn) {
        case .refuse:
            close(key, record: record, outcome: .refused, decision: .refused)
        case .ask where !item.approved:
            await ask(key, item, record: record, now: now)
        case .ask, .run:
            await act(key, record: record)
        }
    }

    private func act(_ key: Key, record: AgentRelayRecord) async {
        withdrawAsk(key)
        guard let item = held[key] else { return }
        let decision: AgentActivityEntry.Decision = item.approved ? .askedAndAllowed : .allowed
        switch item.message.kind {
        case .tell:
            await tell(key, item, record: record, decision: decision)
        case .note:
            held[key]?.acting = true
            let done = await actions.addNote(item.message.text, from: record.name)
            closeRun(key, record: record, decision: decision, result: done ? .noteAdded : .failed)
        case .reminder:
            held[key]?.acting = true
            var done = false
            if let when = item.message.when { done = await actions.setReminder(item.message.text, when: when, from: record.name) }
            closeRun(key, record: record, decision: decision, result: done ? .reminderSet : .failed)
        }
    }

    private func tell(_ key: Key, _ item: Held, record: AgentRelayRecord, decision: AgentActivityEntry.Decision) async {
        let context = AgentRelayDeliveryPolicy.Context(
            messageID: key.message, urgency: item.message.urgency, createdAt: item.message.createdAt,
            receivedAt: item.receivedAt, glassesWorn: wornAndAudible, inQuietHours: environment.inQuietHours,
            routeAllowsSpeech: environment.routeAllowsSpeech, conversationBusy: busy,
            deliveredIDs: Set(record.finished.map(\.id)), now: clock.now)
        let line = item.message.spokenLine(from: record.name)
        switch AgentRelayDeliveryPolicy.decide(context) {
        case .waitForPause:
            return
        case .drop(.duplicate):
            held[key] = nil
        case .drop(.expired):
            close(key, record: record, outcome: .expired, decision: .expired)
        case .speakNow:
            guard !environment.audioSettling else { waitsForAudio = true; return }
            held[key]?.acting = true
            isSpeaking = true
            let spoken = await actions.say(line)
            isSpeaking = false
            // Not said, or not to its end: it goes on the list once, whole, and is never said again.
            // Let go of meanwhile (the agent deleted, a mode turned on), nothing is shown either.
            if spoken != .said, held[key] != nil { await actions.list(line) }
            delivered(key, item, record: record, decision: decision, result: Self.result(of: spoken))
        case .notification:
            // The route may still be on its way to the glasses.
            guard !environment.audioSettling else { waitsForAudio = true; return }
            held[key]?.acting = true
            await actions.list(line)
            if held[key] != nil { actions.postMessage(item.message.text, from: record.name) }
            delivered(key, item, record: record, decision: decision, result: .listed)
        case .notificationList:
            held[key]?.acting = true
            await actions.list(line)
            delivered(key, item, record: record, decision: decision, result: .listed)
        }
    }

    /// A message that was said or listed is shown in the conversation too, once.
    private func delivered(_ key: Key, _ item: Held, record: AgentRelayRecord,
                           decision: AgentActivityEntry.Decision, result: AgentActivityEntry.Result) {
        guard held[key] != nil else { return }
        actions.showInConversation(item.message.text, from: record.name)
        closeRun(key, record: record, decision: decision, result: result)
    }

    private static func result(of spoken: AgentSpokenResult) -> AgentActivityEntry.Result {
        switch spoken {
        case .said: return .said
        case .cutShort: return .cutShort
        case .notSaid: return .listed
        }
    }

    /// Whether the glasses are worn and the app is able to speak into them.
    private var wornAndAudible: Bool? { environment.canSpeak ? environment.glassesWorn : nil }
    private var busy: Bool { environment.conversationBusy || isSpeaking || voiceAsk != nil }

    // MARK: - Asking

    private func ask(_ key: Key, _ item: Held, record: AgentRelayRecord, now: Date) async {
        let id = Self.askID(key.record, key.message)
        if item.stage == nil {
            let waiting = held.filter { $0.key.record == key.record && $0.value.stage != nil }.count
            guard AgentApprovalRoute.admit(waitingRequests: waiting) == .accept else {
                return close(key, record: record, outcome: .refused, decision: .refused)
            }
        }
        // Not asked through the phone's own speaker: by notification, once the route has settled.
        let speakable = environment.routeAllowsSpeech || environment.audioSettling
        let route = AgentApprovalRoute.route(glassesWorn: speakable ? wornAndAudible : nil, inQuietHours: environment.inQuietHours,
                                             requestedAt: item.receivedAt, now: now)
        if route == .expire { return close(key, record: record, outcome: .noAnswer, decision: .expired) }
        if let early = earlyAnswers.removeValue(forKey: id) {
            held[key]?.stage = .onScreenOnly
            apply(early.allow, to: key)
            reconsiderAgain = true
            return
        }
        switch route {
        case .expire:
            return
        case .waitForQuietHoursToEnd:
            // A notification already up can still be answered; nothing new is said or posted.
            if item.stage == .notificationPosted || item.stage == .onScreenOnly { return }
            withdrawAsk(key)
            held[key]?.stage = .waitingForQuietHoursToEnd
        case .askByVoice:
            if item.stage == .askingByVoice { return }
            withdrawAsk(key)
            held[key]?.stage = .waitingForPause
            guard !busy, voiceRetryAt.map({ $0 <= now }) ?? true else { return }
            guard !environment.audioSettling else { waitsForAudio = true; return }
            startVoiceAsk(key, id: id)
        case .postNotification:
            if item.stage == .notificationPosted || item.stage == .onScreenOnly { return }
            withdrawAsk(key)
            held[key]?.stage = .onScreenOnly
            guard let ask = pendingAsk(key) else { return }
            held[key]?.acting = true
            let posted = await actions.postApproval(ask)
            held[key]?.acting = false
            // Answered or let go while it was being posted: take it down again.
            guard held[key]?.stage == .onScreenOnly else {
                if posted { actions.withdrawApproval(id) }
                return
            }
            if posted { held[key]?.stage = .notificationPosted }
        }
    }

    private func startVoiceAsk(_ key: Key, id: String) {
        guard var ask = pendingAsk(key) else { return }
        ask.stage = .askingByVoice
        held[key]?.stage = .askingByVoice
        voiceAsk = id
        voiceRetryAt = nil
        let question = ask
        voiceTask = Task { [weak self] in
            // Taken back before it was asked.
            guard let self, self.voiceAsk == id else { return }
            let actions = self.actions
            let answer = await actions.askByVoice(question)
            await self.voiceEnded(id, key: key, answer)
        }
    }

    private func voiceEnded(_ id: String, key: Key, _ answer: AgentVoiceAnswer) async {
        guard voiceAsk == id else { return }
        voiceAsk = nil
        switch answer {
        case .allowed: await self.answer(id, allow: true)
        case .refused: await self.answer(id, allow: false)
        case .notAsked, .withdrawn:
            if held[key]?.stage == .askingByVoice { held[key]?.stage = .waitingForPause }
            voiceRetryAt = clock.now.addingTimeInterval(Self.voiceRetryInterval)
            await reconsider()
        }
    }

    private func apply(_ allow: Bool, to key: Key) {
        guard let record = store.record(key.record), let item = held[key] else { return }
        withdrawAsk(key)
        guard allow else { return close(key, record: record, outcome: .refused, decision: .refused) }
        held[key]?.approved = true
        // An allowed ask is the first run, even if the message itself still waits for a pause.
        try? store.update(key.record) { $0.grant.recordRun(item.tool) }
    }

    /// Takes down whatever is asking about this message, wherever it is being asked.
    private func withdrawAsk(_ key: Key) {
        let id = Self.askID(key.record, key.message)
        switch held[key]?.stage {
        case .askingByVoice:
            if voiceAsk == id {
                voiceAsk = nil
                actions.withdrawVoiceAsk(id)
            }
        case .notificationPosted:
            actions.withdrawApproval(id)
        default: break
        }
        held[key]?.stage = nil
    }

    private func pendingAsk(_ key: Key) -> AgentRelayAsk? {
        guard let item = held[key], let stage = item.stage, let record = store.record(key.record) else { return nil }
        return AgentRelayAsk(id: Self.askID(key.record, key.message), addressID: key.record, addressName: record.name,
                             tool: item.tool, text: item.message.text, when: item.message.when,
                             receivedAt: item.receivedAt, stage: stage)
    }

    /// Stable across launches, and says nothing about the message.
    private static func askID(_ record: UUID, _ message: String) -> String {
        let digest = SHA256.hash(data: Data((record.uuidString + "/" + message).utf8))
        return digest.prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Finishing

    private func closeRun(_ key: Key, record: AgentRelayRecord, decision: AgentActivityEntry.Decision,
                          result: AgentActivityEntry.Result) {
        if let tool = held[key]?.tool { try? store.update(key.record) { $0.grant.recordRun(tool) } }
        close(key, record: record, outcome: result == .failed ? .failed : .delivered, decision: decision, result: result)
    }

    private func close(_ key: Key, record: AgentRelayRecord, outcome: AgentRelayWire.Outcome,
                       decision: AgentActivityEntry.Decision, result: AgentActivityEntry.Result? = nil) {
        // Let go of while something for it was under way: a deleted agent, or a mode that went on.
        guard let item = held[key] else { return }
        withdrawAsk(key)
        finish(key, outcome: outcome)
        activity.append(AgentActivityEntry(at: clock.now, addressID: key.record, addressName: record.name,
                                           tool: item.tool.wireName, grant: record.grant.level(for: item.tool),
                                           decision: decision, input: item.message.text, result: result))
    }

    private func finish(_ key: Key, outcome: AgentRelayWire.Outcome) {
        held[key] = nil
        let now = clock.now
        try? store.update(key.record) { record in
            record.finished.append(.init(id: key.message, outcome: outcome, at: now, acknowledged: false))
            record.firstSeen[key.message] = nil
        }
    }

    /// Lets go of one agent's messages without finishing them.
    private func letGo(of id: UUID) {
        for key in held.keys where key.record == id {
            withdrawAsk(key)
            held[key] = nil
        }
    }

    /// Unavailable: nothing is said, asked or shown. The relay still has the messages.
    private func standDown() {
        for key in Array(held.keys) {
            withdrawAsk(key)
            held[key] = nil
        }
        clock.wake(at: nil) {}
        publish()
    }

    private func scheduleWake() {
        let now = clock.now
        var times: [Date] = []
        for item in held.values where !item.acting {
            switch item.stage {
            case nil:
                if item.message.urgency == .soon {
                    times.append(item.receivedAt.addingTimeInterval(AgentRelayLimits.soonWaitForPause))
                }
                times.append(item.message.createdAt.addingTimeInterval(AgentRelayLimits.messageLifetime))
            case .waitingForPause:
                times.append(item.receivedAt.addingTimeInterval(AgentRelayLimits.requestLifetime))
                if let voiceRetryAt, voiceRetryAt > now { times.append(voiceRetryAt) }
            case .waitingForQuietHoursToEnd:
                times.append(item.receivedAt.addingTimeInterval(AgentRelayLimits.requestLifetime))
                times.append(now.addingTimeInterval(Self.quietHoursRecheck))
            case .askingByVoice, .notificationPosted, .onScreenOnly:
                times.append(item.receivedAt.addingTimeInterval(AgentRelayLimits.requestLifetime))
            }
        }
        if waitsForAudio, !held.isEmpty { times.append(now) }
        // The screens hear that a code has run out.
        times += codes.values.map(\.expiresAt)
        // Never sooner than a second from now, so a time already past cannot spin.
        let next = times.min().map { max($0, now.addingTimeInterval(1)) }
        clock.wake(at: next) { [weak self] in await self?.environmentChanged() }
    }

    // MARK: - Making and deleting at the relay

    private func client(for host: String) -> any AgentRelayClient {
        host == AgentRelayAvailability.testRelayHost ? testRelay : hosted
    }

    private func relayForNewMailbox() async throws -> AgentRelayAvailability.Relay {
        await refreshSubscription()
        guard store.load() else { throw Problem.storage }
        if let block = block() { throw Problem.blocked(block) }
        guard case .available(let relay) = availability else { throw Problem.blocked(.unavailable(.noRelay)) }
        return relay
    }

    private func newSecrets(host: String, name: String) throws -> AgentRelaySecrets {
        guard let address = try? AgentRelayAddress.make(host: host, name: name, random: random) else { throw Problem.invalidName }
        return AgentRelaySecrets(address: address, phoneKey: AgentRelaySealing.PhoneKey(),
                                 ownerToken: AgentRelayOwnerToken.make(random: random))
    }

    /// Makes the mailbox at the relay, its secrets already kept. Returns the staged id, in `making`.
    private func makeMailbox(_ secrets: AgentRelaySecrets, code: AgentPairingCode,
                             relay: AgentRelayAvailability.Relay) async throws -> UUID {
        // The test relay takes anything, so a developer's phone needs no subscription.
        let proof = subscription.proof ?? AgentRelayWire.Proof(kind: .teamLicence, token: "on-phone-test")
        guard relay == .onPhoneTest || subscription.proof != nil else { throw Problem.blocked(.needsSubscription) }
        let staged: UUID
        do { staged = try store.stage(secrets, at: clock.now) } catch { throw Problem.storage }
        making.insert(staged)
        do {
            _ = try await client(for: relay.host).makeMailbox(
                AgentRelayWire.MakeRequest(phoneKey: secrets.phoneKey.publicKeyBase64URL, proof: proof,
                                           tools: AgentGrant.defaults.listedTools(fieldAssist: environment.fieldAssistOn),
                                           reasons: true, pairing: Self.pairing(code, secrets)),
                as: secrets.credentials)
        } catch {
            making.remove(staged)
            let problem = error as? AgentRelayClientError ?? .unreachable
            // Refused: there is nothing to delete. Otherwise it stays on the list to be deleted.
            if problem.isRefusal { try? store.forgetRetired(staged) }
            throw Problem.relay(problem)
        }
        return staged
    }

    /// Asks the relay to delete every mailbox the wearer no longer has.
    private func deleteRetired() async {
        guard availability.isAvailable else { return }
        for old in store.retired where !making.contains(old.id) {
            let secrets: AgentRelaySecrets?
            do { secrets = try store.secrets(for: old.id, name: "retired") } catch { return }
            if let secrets {
                do { try await client(for: secrets.address.host).deleteMailbox(as: secrets.credentials) }
                catch AgentRelayClientError.unauthorised {}  // Never ours to delete.
                catch {
                    // Idle that long, the relay has deleted it by itself.
                    guard clock.now >= AgentRelayEligibility.idleDeletionDate(lastCheckIn: old.retiredAt) else { continue }
                }
            }
            try? store.forgetRetired(old.id)
        }
    }

    // MARK: - Small things

    private func validName(_ name: String) throws -> String {
        guard let checked = try? AgentRelayAddress.displayName(name) else { throw Problem.invalidName }
        return checked
    }

    private func change(_ id: UUID, _ change: (inout AgentRelayRecord) -> Void) throws {
        do { try store.update(id, change) }
        catch AgentRelayStore.StoreError.unknownAddress { throw Problem.unknownAddress }
        catch { throw Problem.storage }
        publish()
    }

    private func startFollowUp() {
        followUp = Task { [weak self] in _ = await self?.checkInNow() }
    }

    private static func tool(for kind: AgentRelayMessage.Kind) -> AgentTool {
        switch kind {
        case .tell: return .tellWearer
        case .note: return .addNote
        case .reminder: return .addReminder
        }
    }

    private func block() -> MakeBlock? {
        switch availability {
        case .unavailable(let reason): return .unavailable(reason)
        case .available(let relay):
            let standing = relay == .onPhoneTest ? .eligible : AgentRelayEligibility.standing(
                store: subscription.store, licence: subscription.licence, lastCheckIn: nil, now: clock.now)
            if AgentRelayEligibility.canMakeMailbox(standing: standing, existingMailboxes: store.records.count) { return nil }
            switch standing {
            case .eligible: return .limitReached
            case .notEligible: return .needsSubscription
            case .paused, .deleted: return .subscriptionEnded
            }
        }
    }

    private func publish() {
        let decided = AgentRelayAvailability.decide(
            agentModeOn: environment.agentModeOn, medicalMode: environment.medicalMode,
            host: environment.relayHost, testRelayOn: environment.testRelayOn,
            switchedOn: environment.switchedOn)
        if availability != decided { availability = decided }
        store.load()
        let block = block()
        if makeBlock != block { makeBlock = block }
        if records != store.records { records = store.records }
        let now = clock.now
        let usable = codes.filter { $0.value.isUsable(at: now) }
        if codes != usable { codes = usable }
        let asks = held.keys.compactMap(pendingAsk).sorted { ($0.receivedAt, $0.id) < ($1.receivedAt, $1.id) }
        if pendingAsks != asks { pendingAsks = asks }
        let live = earlyAnswers.filter { clock.now.timeIntervalSince($0.value.at) < AgentRelayLimits.requestLifetime }
        if live.count != earlyAnswers.count { earlyAnswers = live }
    }
}
