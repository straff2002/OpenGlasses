import Foundation

/// Something an agent on a paired computer is asking the wearer partway through its work, and is waiting
/// to hear (`Tools/avenkin-desk/ask.go`).
struct ComputerQuestion: Equatable, Sendable {
    let id: String
    /// The agent's name, such as Claude Code.
    let agent: String
    let text: String
    /// Worked out from its age: the two clocks may differ.
    let createdAt: Date

    /// The program's own limits, held here too.
    static let maxCharacters = 400
    static let maxWaiting = 5
    static let maxAnswerCharacters = 2000

    private struct Listing: Decodable {
        struct Entry: Decodable { let id: String, from: String, text: String, ageSeconds: Double }
        let questions: [Entry]?
    }

    /// Empty from a program too old to have any. A question with no words or no usable id is left out.
    static func read(_ body: Data, now: Date) -> [ComputerQuestion] {
        guard let entries = (try? JSONDecoder().decode(Listing.self, from: body))?.questions else { return [] }
        return entries.prefix(maxWaiting).compactMap { entry in
            let text = String(AgentRelayMessage.normalised(entry.text).prefix(maxCharacters))
            guard !text.isEmpty, (1...64).contains(entry.id.count),
                  entry.id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
            let agent = AgentRelayAddress.claimedName(entry.from) ?? String(localized: "An agent")
            let age = min(max(0, entry.ageSeconds), ComputerMessage.lifetime)
            return ComputerQuestion(id: entry.id, agent: agent, text: text, createdAt: now.addingTimeInterval(-age))
        }
    }

    /// "Claude Code on Studio Mac".
    func asker(on computer: String) -> String {
        String(localized: "\(agent) on \(computer)", comment: "An agent's name, then the name of the computer it runs on.")
    }

    /// "Claude Code on Studio Mac asks: Which branch should I use?"
    func line(from computer: String) -> String {
        String(localized: "\(asker(on: computer)) asks: \(text)", comment: "Read aloud. Who is asking, then their question.")
    }
}

/// One question put to the wearer.
struct ComputerQuestionPrompt: Equatable, Sendable {
    let id: String
    let computer: UUID
    let asker: String
    let text: String
    /// Who asks, and the question: "Claude Code on Studio Mac asks: Which branch should I use?"
    let line: String
    /// The line is said, and then the microphone listens once. Otherwise it is only shown on the phone.
    let aloud: Bool
}

/// How a question ended.
enum ComputerQuestionOutcome: Equatable, Sendable {
    case answered(String)
    /// The wearer chose not to answer.
    case declined
    /// Nothing was said or typed in the time it was open.
    case unanswered
    /// Taken back: the agent stopped waiting.
    case withdrawn
    /// Something else was being asked, so this wasn't.
    case notAsked
}

@MainActor
protocol ComputerQuestionAsking: AnyObject {
    func ask(_ prompt: ComputerQuestionPrompt) async -> ComputerQuestionOutcome
    func withdrawQuestion(_ id: String)
}

/// Puts the questions agents on the wearer's computers are waiting on to the wearer, one at a time, and
/// takes back the answer.
///
/// The question is someone else's text: said and shown, never read as an instruction. The answer is the
/// wearer's own words, and an approval of nothing: what an agent may do is settled by its own prompts.
@MainActor
final class ComputerQuestions {
    private struct Held: Equatable {
        let question: ComputerQuestion
        let computer: UUID
        let receivedAt: Date
        /// Put to the wearer, or left as a notification, since the app last came forward.
        var offered = false
        var shown = false
    }

    private let store: PairedComputerStore
    private let client: any ComputerClient
    private let environment: any AgentRelayEnvironment
    private let actions: any AgentRelayActions
    private let asking: any ComputerQuestionAsking
    private let isOn: () -> Bool
    private let isInFront: () -> Bool
    private let pause: (TimeInterval) async -> Void
    private let now: () -> Date

    /// Called after an answer went: the agent may have the next question soon.
    var answered: () -> Void = {}

    private var held: [Held] = []
    /// The one the wearer is being asked, and any answer on its way.
    private(set) var current: String?
    /// Answered or declined since launch, in case the computer lists it again meanwhile.
    private var done: [String] = []

    init(store: PairedComputerStore, client: any ComputerClient, environment: any AgentRelayEnvironment,
         actions: any AgentRelayActions, asking: any ComputerQuestionAsking, isOn: @escaping () -> Bool,
         isInFront: @escaping () -> Bool,
         pause: @escaping (TimeInterval) async -> Void = { try? await Task.sleep(for: .seconds($0)) },
         now: @escaping () -> Date = Date.init) {
        self.store = store
        self.client = client
        self.environment = environment
        self.actions = actions
        self.asking = asking
        self.isOn = isOn
        self.isInFront = isInFront
        self.pause = pause
        self.now = now
    }

    /// The app came forward: what went unanswered is asked again, if the agent still waits.
    func startOver() {
        for index in held.indices { held[index].offered = false }
    }

    /// What a computer's agents are waiting on now. One that is gone from the list is no longer asked.
    func waiting(_ questions: [ComputerQuestion], on computer: UUID) {
        let ids = questions.map(\.id)
        for gone in held where gone.computer == computer && !ids.contains(gone.question.id) {
            held.removeAll { $0.question.id == gone.question.id }
            if current == gone.question.id { asking.withdrawQuestion(gone.question.id) }
        }
        for question in questions where !done.contains(question.id) && !held.contains(where: { $0.question.id == question.id }) {
            held.append(Held(question: question, computer: computer, receivedAt: now()))
        }
    }

    /// Asks the oldest one that may be asked now. Also called when something that rests on changed.
    func deliver() async {
        guard isOn() else {
            held = []
            if let current { asking.withdrawQuestion(current) }
            return
        }
        guard current == nil,
              let item = held.filter({ !$0.offered }).min(by: { $0.question.createdAt < $1.question.createdAt }) else { return }
        guard let computer = store.computer(item.computer) else {
            held.removeAll { $0.computer == item.computer }
            return
        }
        // Someone is waiting, so it waits for a pause for as long as it takes.
        let decision = environment.delivery(
            of: item.question.id, urgency: .now, createdAt: item.question.createdAt, receivedAt: item.receivedAt,
            busy: environment.conversationBusy, deliveredIDs: [], now: now())
        switch decision {
        case .waitForPause, .drop:
            return
        case .speakNow:
            guard !environment.audioSettling else { return }
            guard await ask(item, of: computer, aloud: true) else { return }
        case .notification, .notificationList:
            guard !environment.audioSettling else { return }
            if isInFront() {
                guard !environment.conversationBusy else { return }
                guard await ask(item, of: computer, aloud: false) else { return }
            } else {
                mark(item.question.id) { $0.offered = true }
                await leave(item.question, from: computer)
            }
        }
        await deliver()
    }

    /// False when it couldn't be asked now.
    private func ask(_ item: Held, of computer: PairedComputer, aloud: Bool) async -> Bool {
        let question = item.question, asker = question.asker(on: computer.name)
        current = question.id
        defer { current = nil }
        mark(question.id) { $0.offered = true }
        show(item, from: asker)
        let outcome = await asking.ask(ComputerQuestionPrompt(
            id: question.id, computer: computer.id, asker: asker, text: question.text,
            line: question.line(from: computer.name), aloud: aloud))
        switch outcome {
        case .answered(let words):
            await send(String(words.trimmingCharacters(in: .whitespacesAndNewlines).prefix(ComputerQuestion.maxAnswerCharacters)),
                       to: question, on: computer, aloud: aloud)
        case .declined:
            await send(nil, to: question, on: computer, aloud: aloud)
        case .unanswered:
            if !isInFront() { await leave(question, from: computer) }
        case .withdrawn:
            break
        case .notAsked:
            mark(question.id) { $0.offered = false }
        }
        return outcome != .notAsked
    }

    private struct Answer: Encodable { var text: String?, declined: Bool? }

    /// Nil words are "I'd rather not say". The same answer twice does no harm, so it is tried again.
    private func send(_ words: String?, to question: ComputerQuestion, on computer: PairedComputer, aloud: Bool) async {
        guard let body = try? JSONEncoder().encode(Answer(text: words, declined: words == nil ? true : nil)) else { return }
        let call = ComputerCall(method: "POST", path: "/v1/questions/\(question.id)/answer", body: body)
        var status: Int?
        for attempt in 0..<3 where status == nil {
            if attempt > 0 { await pause(2) }
            // Switched off or removed while it was being answered.
            guard isOn(), let there = store.computer(computer.id) else { return }
            status = (try? await client.call(call, on: there))?.status
        }
        let result: String
        switch status {
        case 200:
            finish(question.id)
            answered()
            guard let words else { return }
            result = String(localized: "Sent to \(question.agent): \(words)", comment: "Read aloud. An agent's name, then the wearer's answer to its question.")
        case nil:
            // Still waiting there: it is asked again when the app next comes forward.
            result = String(localized: "I couldn't reach \(computer.name), so your answer wasn't sent.", comment: "A computer's name.")
        default:
            finish(question.id)
            guard words != nil else { return }
            result = String(localized: "\(question.agent) stopped waiting, so your answer wasn't sent.", comment: "An agent's name.")
        }
        // The app's own line about the wearer's answer, so not under the agent's name.
        actions.showInConversation(result, from: Config.assistantName)
        if aloud { _ = await actions.say(result) }
    }

    /// Left where the wearer will find it. Opening the app asks it.
    private func leave(_ question: ComputerQuestion, from computer: PairedComputer) async {
        guard let item = held.first(where: { $0.question.id == question.id }) else { return }
        show(item, from: question.asker(on: computer.name))
        guard !environment.inQuietHours else { return }
        actions.postMessage(question.text, from: question.asker(on: computer.name))
    }

    private func show(_ item: Held, from asker: String) {
        guard !item.shown else { return }
        mark(item.question.id) { $0.shown = true }
        actions.showInConversation(item.question.text, from: asker)
    }

    private func finish(_ id: String) {
        held.removeAll { $0.question.id == id }
        done = Array((done + [id]).suffix(50))
    }

    private func mark(_ id: String, _ change: (inout Held) -> Void) {
        guard let index = held.firstIndex(where: { $0.question.id == id }) else { return }
        change(&held[index])
    }
}
