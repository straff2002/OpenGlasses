import Foundation

/// A message left with `avenkin-desk tell` on a paired computer (Plan IC P5).
struct ComputerMessage: Equatable, Sendable {
    let id: String
    let text: String
    /// Worked out from its age: the two clocks may differ.
    let createdAt: Date

    /// The program's own limits (`messages.go` in avenkin-desk), held here too.
    static let maxCharacters = 300
    static let maxWaiting = 20
    static let lifetime: TimeInterval = 24 * 60 * 60
    /// From this age on, a message says how old it is.
    static let oldAfter: TimeInterval = 10 * 60

    private struct Listing: Decodable {
        struct Entry: Decodable { let id: String, text: String, ageSeconds: Double }
        let messages: [Entry]
    }

    /// Nil when it isn't the program's list. A message with no words or no usable id is left out.
    static func read(_ body: Data, now: Date) -> [ComputerMessage]? {
        guard let listing = try? JSONDecoder().decode(Listing.self, from: body) else { return nil }
        return listing.messages.prefix(maxWaiting).compactMap { entry in
            let text = String(AgentRelayMessage.normalised(entry.text).prefix(maxCharacters))
            guard !text.isEmpty, (1...64).contains(entry.id.count),
                  entry.id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
            let age = min(max(0, entry.ageSeconds), lifetime)
            return ComputerMessage(id: entry.id, text: text, createdAt: now.addingTimeInterval(-age))
        }
    }

    /// "From Studio Mac: The build finished", or "From Studio Mac, 2 hours ago: The build finished".
    func line(from computer: String, now: Date) -> String {
        guard now.timeIntervalSince(createdAt) >= Self.oldAfter else {
            return String(localized: "From \(computer): \(text)", comment: "Read aloud. A computer's name, then the message left on it.")
        }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        let age = formatter.localizedString(for: createdAt, relativeTo: now)
        return String(localized: "From \(computer), \(age): \(text)",
                      comment: "Read aloud. A computer's name, how long ago such as '2 hours ago', then the message left on it.")
    }
}

/// A question the wearer asked with check-ins, still open on their computer or answered since the phone
/// lost touch with it (`checkin.go` in avenkin-desk).
struct ComputerRun: Equatable, Sendable {
    let id: String
    let session: String
    let question: String
    let startedAt: Date

    static let maxQuestion = 300

    private struct Listing: Decodable {
        struct Entry: Decodable { let id: String, session: String, text: String, ageSeconds: Double }
        let runs: [Entry]?
    }

    /// Empty from a program too old to have any.
    static func read(_ body: Data, now: Date) -> [ComputerRun] {
        guard let entries = (try? JSONDecoder().decode(Listing.self, from: body))?.runs else { return [] }
        return entries.prefix(16).compactMap { entry in
            guard (1...64).contains(entry.id.count),
                  entry.id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
            let age = min(max(0, entry.ageSeconds), 7 * ComputerMessage.lifetime)
            return ComputerRun(id: entry.id, session: AgentRelayAddress.claimedName(entry.session) ?? "",
                               question: String(AgentRelayMessage.normalised(entry.text).prefix(maxQuestion)),
                               startedAt: now.addingTimeInterval(-age))
        }
    }
}

/// Collects the messages waiting on the wearer's paired computers and says them under the rules an
/// agent's message follows (`AgentRelayDeliveryPolicy`).
///
/// The words are someone else's: said, listed and shown, and never read as an instruction. They are
/// held in memory only, and the computer keeps each until it is told the message was said or listed, so
/// closing the app loses none.
@MainActor
final class ComputerMessages {
    static let interval: TimeInterval = 30
    /// How far apart the questions to a computer that doesn't answer, or is too old to, become.
    static let longestInterval: TimeInterval = 5 * 60
    static let quickInterval: TimeInterval = 5
    static let quickFor: TimeInterval = 2 * 60

    private struct Held {
        let message: ComputerMessage
        let computer: UUID
        let receivedAt: Date
    }

    private struct Turn {
        var next: Date
        var failures = 0
    }

    private let store: PairedComputerStore
    private let client: any ComputerClient
    private let environment: any AgentRelayEnvironment
    private let actions: any AgentRelayActions
    private let isOn: () -> Bool
    private let mayFetch: () -> Bool
    private let now: () -> Date

    /// What agents there are asking the wearer comes with the messages.
    var questions: ComputerQuestions?
    /// Asked every few seconds until then: an agent just had an answer, and may have more to ask.
    private var quickUntil = Date.distantPast
    private var quickChecks: Task<Void, Never>?

    /// Takes up a question again that has check-ins, when the phone isn't already following it.
    var takeUp: ((ComputerRun, PairedComputer) -> Void)?
    /// This computer just answered: what is waiting there is in hand.
    var answered: ((UUID) -> Void)?
    /// Computers with a request kept open to them, which they answer as soon as they have something.
    private var open: [UUID: Task<Void, Never>] = [:]

    private var held: [Held] = []
    private var turns: [UUID: Turn] = [:]
    /// Said or listed since launch, so an answer that was already on its way repeats nothing.
    private var done: [UUID: [String]] = [:]
    private var isAsking = false
    private var isDelivering = false
    private var deliverAgain = false

    /// - Parameters:
    ///   - isOn: the switch, and what paired computers need.
    ///   - mayFetch: the app is in front or listening.
    init(store: PairedComputerStore, client: any ComputerClient, environment: any AgentRelayEnvironment,
         actions: any AgentRelayActions, isOn: @escaping () -> Bool, mayFetch: @escaping () -> Bool,
         now: @escaping () -> Date = Date.init) {
        self.store = store
        self.client = client
        self.environment = environment
        self.actions = actions
        self.isOn = isOn
        self.mayFetch = mayFetch
        self.now = now
    }

    /// The app came forward, perhaps on another network: computers that didn't answer are asked again.
    func startOver() {
        turns = [:]
        // One kept open over the last network may never be answered.
        open.values.forEach { $0.cancel() }
        open = [:]
        questions?.startOver()
    }

    /// Asks often for a while, so a conversation with an agent doesn't wait half a minute each time.
    func expectMore() {
        quickUntil = now().addingTimeInterval(Self.quickFor)
        // Those that answer are asked at the next check, not when their half minute is up.
        turns = turns.filter { $0.value.failures > 0 }
        guard quickChecks == nil else { return }
        quickChecks = Task { [weak self] in
            while let self, self.now() < self.quickUntil, !Task.isCancelled {
                try? await Task.sleep(for: .seconds(Self.quickInterval))
                await self.check()
            }
            self?.quickChecks = nil
        }
    }

    /// Asks each computer whose turn it is, then says what can be said.
    func check() async {
        if isOn(), mayFetch(), !isAsking {
            isAsking = true
            store.load()
            for computer in store.computers where open[computer.id] == nil && (turns[computer.id]?.next ?? .distantPast) <= now() {
                await ask(computer)
            }
            isAsking = false
        }
        await deliver()
        await questions?.deliver()
    }

    private func ask(_ computer: PairedComputer) async {
        guard let answer = try? await client.call(ComputerCall(method: "GET", path: "/v1/messages", isRoutine: true), on: computer),
              answer.status == 200, let messages = ComputerMessage.read(answer.body, now: now()) else {
            let failures = (turns[computer.id]?.failures ?? 0) + 1
            let wait = min(Self.interval * pow(2, Double(min(failures, 10))), Self.longestInterval)
            turns[computer.id] = Turn(next: now().addingTimeInterval(wait), failures: failures)
            return
        }
        // A little early, so a timer that fires a moment before its time doesn't skip a turn.
        turns[computer.id] = Turn(next: now().addingTimeInterval(now() < quickUntil ? Self.quickInterval - 1 : Self.interval - 5))
        await take(answer, messages, from: computer)
        if let change = ComputerChange.read(answer.body) { keepOpen(to: computer.id, since: change) }
    }

    /// Asks again as soon as each answer comes, so a message or a question arrives when it is left and not
    /// at the next turn. Ends when the app is out of use, or the computer can't be reached.
    private func keepOpen(to id: UUID, since first: ComputerChange) {
        guard open[id] == nil else { return }
        open[id] = Task { [weak self] in
            var change = first, asked = Date(), failed = false
            while !Task.isCancelled, let self, self.isOn(), self.mayFetch(), let computer = self.store.computer(id) {
                asked = Date()
                guard let answer = try? await self.client.call(
                        ComputerCall(method: "GET", path: "/v1/messages", isRoutine: true, since: change), on: computer),
                      !Task.isCancelled, answer.status == 200, let next = ComputerChange.read(answer.body),
                      let messages = ComputerMessage.read(answer.body, now: self.now()) else { failed = true; break }
                let nothingNew = next == change
                change = next
                await self.take(answer, messages, from: computer)
                // On its own: a question is open for as long as the wearer takes, and may be withdrawn meanwhile.
                Task {
                    await self.deliver()
                    await self.questions?.deliver()
                }
                // A program that answers at once with nothing new isn't asked without end.
                if nothingNew, Date().timeIntervalSince(asked) < 1 { try? await Task.sleep(for: .seconds(Self.quickInterval)) }
            }
            // Cancelled: another may be open by now.
            guard !Task.isCancelled, let self else { return }
            self.open[id] = nil
            self.turns[id] = nil
            // Perhaps another network: its other addresses are tried now. One that fails at once waits for the next turn.
            if failed, Date().timeIntervalSince(asked) > Self.quickInterval { await self.check() }
        }
    }

    private func take(_ answer: ComputerAnswer, _ messages: [ComputerMessage], from computer: PairedComputer) async {
        // Removed or switched off while it was answering.
        guard isOn(), let current = store.computer(computer.id) else { return }
        store.answered(computer.id, at: answer.host)
        answered?(computer.id)
        for run in ComputerRun.read(answer.body, now: now()) { takeUp?(run, current) }

        questions?.waiting(ComputerQuestion.read(answer.body, now: now()), on: computer.id)
        let finished = Set(done[computer.id] ?? []).union(current.unconfirmedMessages ?? [])
        let offered = messages.map(\.id)
        for message in messages where !finished.contains(message.id)
            && !held.contains(where: { $0.computer == computer.id && $0.message.id == message.id }) {
            held.append(Held(message: message, computer: computer.id, receivedAt: now()))
        }
        // The computer still has these: an earlier word that they were done with never arrived.
        await confirm(offered.filter(finished.contains), on: current)
    }

    /// Tells the computer it can let these go. What it couldn't be told is remembered past a relaunch.
    private func confirm(_ ids: [String], on computer: PairedComputer) async {
        var unconfirmed = ids
        if !ids.isEmpty, let body = try? JSONEncoder().encode(["ids": ids]) {
            let call = ComputerCall(method: "POST", path: "/v1/messages/received", body: body)
            if let answer = try? await client.call(call, on: computer), answer.status == 200 { unconfirmed = [] }
        }
        store.setUnconfirmed(unconfirmed, on: computer.id)
    }

    /// Decides about everything in hand, oldest first. Also called when something a decision rests on
    /// changed: a pause, the glasses, quiet hours.
    func deliver() async {
        guard !isDelivering else { deliverAgain = true; return }
        isDelivering = true
        defer { isDelivering = false }
        repeat {
            deliverAgain = false
            for item in held.sorted(by: { $0.message.createdAt < $1.message.createdAt }) {
                guard isOn() else { held = []; return }
                guard let computer = store.computer(item.computer) else { letGo(item); continue }
                await deliver(item, from: computer)
            }
        } while deliverAgain
    }

    private func deliver(_ item: Held, from computer: PairedComputer) async {
        let message = item.message
        let decision = environment.delivery(
            of: message.id, urgency: .soon, createdAt: message.createdAt, receivedAt: item.receivedAt,
            busy: environment.conversationBusy, deliveredIDs: Set(done[computer.id] ?? []), now: now())
        let line = message.line(from: computer.name, now: now())
        switch decision {
        case .waitForPause:
            return
        case .drop:
            letGo(item)
            return
        case .speakNow:
            guard !environment.audioSettling else { return }
            let spoken = await actions.say(line)
            // Removed or switched off while it was being said.
            guard isOn(), store.computer(computer.id) != nil else { return letGo(item) }
            // Not said, or not to its end: it goes on the list, whole, and is not said again.
            if spoken != .said { await actions.list(line) }
        case .notification:
            // It would come out of the phone's own speaker, unless the sound is still on its way to the glasses.
            guard !environment.audioSettling else { return }
            await actions.list(line)
            guard isOn(), store.computer(computer.id) != nil else { return letGo(item) }
            actions.postMessage(message.text, from: computer.name)
        case .notificationList:
            await actions.list(line)
        }
        letGo(item)
        done[computer.id] = Array(((done[computer.id] ?? []) + [message.id]).suffix(ComputerMessage.maxWaiting * 5))
        actions.showInConversation(message.text, from: computer.name)
        let earlier = store.computer(computer.id)?.unconfirmedMessages ?? []
        await confirm(earlier.filter { $0 != message.id } + [message.id], on: computer)
    }

    private func letGo(_ item: Held) {
        held.removeAll { $0.computer == item.computer && $0.message.id == item.message.id }
    }
}
