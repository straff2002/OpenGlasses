import Foundation

/// Changing what the assistant calls the user, by voice or typing (Plan NP §4): a proposal, a
/// question the user answers, and a save **only** on an approved answer.
///
/// Pure. The caller asks the question (through `ToolConfirmationCoordinator`, P1) and writes the
/// saved value with `Config.setPreferredName`; this type decides whether there is a question at all,
/// what it says, and what an answer means. A refusal, a busy screen, silence, an unclear answer and a
/// newer proposal all save nothing.
struct PreferredNameChange: Equatable, Sendable {

    /// What the user is asked to agree to.
    enum Proposal: Equatable, Sendable {
        /// Call them this (already validated).
        case set(String)
        /// Stop using the name they have.
        case clear
    }

    /// How the question came back.
    enum Answer: Equatable, Sendable {
        case approved
        case declined
        /// Another question was already on screen, so this one wasn't asked.
        case busy
        /// No answer in time.
        case timedOut
        /// An answer that was neither yes nor no.
        case unclear
    }

    /// Why nothing was saved.
    enum NotSaved: Equatable, Sendable {
        /// The proposed name breaks a rule. The user is never asked about it.
        case refused(PreferredName.Problem)
        /// That's already the name. Nothing to ask.
        case alreadyCurrent
        /// There's no name to stop using.
        case nothingToClear
        case declined
        case busy
        case timedOut
        case unclear
        /// A newer proposal replaced this one before it was answered.
        case superseded
    }

    /// What a proposal or an answer comes to.
    enum Outcome: Equatable, Sendable {
        /// Ask the user this. Nothing is saved yet.
        case ask(Proposal)
        /// Write this value (`nil` clears the name).
        case save(String?)
        case notSaved(NotSaved)
    }

    /// The proposal waiting for an answer, if any.
    private(set) var pending: Proposal?

    init() {}

    /// Propose `raw` (empty or `nil` proposes clearing the name), given the name in use now. A new
    /// proposal while one is waiting replaces it; the replaced one comes back as `superseded`.
    mutating func propose(_ raw: String?, current: String?, assistantName: String)
        -> (outcome: Outcome, superseded: Proposal?) {
        let replaced = pending
        pending = nil
        let outcome = Self.proposal(for: raw, current: current, assistantName: assistantName)
        if case .ask(let proposal) = outcome { pending = proposal }
        return (outcome, replaced)
    }

    /// The answer to the waiting proposal. Without one waiting, nothing is saved.
    mutating func answer(_ answer: Answer) -> Outcome {
        guard let proposal = pending else { return .notSaved(.superseded) }
        pending = nil
        return Self.outcome(of: proposal, answer: answer)
    }

    // MARK: - The rules

    /// Whether `raw` makes a question, or why it doesn't.
    static func proposal(for raw: String?, current: String?, assistantName: String) -> Outcome {
        let text = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !text.isEmpty else {
            return current == nil ? .notSaved(.nothingToClear) : .ask(.clear)
        }
        switch PreferredName.validate(text, assistantName: assistantName) {
        case .failure(let problem):
            return .notSaved(.refused(problem))
        case .success(nil):
            return current == nil ? .notSaved(.nothingToClear) : .ask(.clear)
        case .success(let name?):
            if let current, current == name { return .notSaved(.alreadyCurrent) }
            return .ask(.set(name))
        }
    }

    /// What an answer to `proposal` comes to: a save only when approved.
    static func outcome(of proposal: Proposal, answer: Answer) -> Outcome {
        switch answer {
        case .approved:
            switch proposal {
            case .set(let name): return .save(name)
            case .clear: return .save(nil)
            }
        case .declined: return .notSaved(.declined)
        case .busy: return .notSaved(.busy)
        case .timedOut: return .notSaved(.timedOut)
        case .unclear: return .notSaved(.unclear)
        }
    }

    /// The question, in the app's own words, never the model's. `current` names the name being
    /// cleared.
    static func question(for proposal: Proposal, current: String?) -> String {
        switch proposal {
        case .set(let name):
            return String(localized: "Call you \(name) from now on?")
        case .clear:
            if let current { return String(localized: "Stop calling you \(current)?") }
            return String(localized: "Stop using a name for you?")
        }
    }

    /// The tool result the model reads (English, like every tool result): what happened, plainly,
    /// so it never claims a save that didn't happen.
    static func toolResult(_ outcome: Outcome) -> String {
        switch outcome {
        case .ask:
            return "The user is being asked to confirm. Nothing is saved yet."
        case .save(let name?):
            return "Saved. The user's name is \(name) now. Use it rarely, at most once in a conversation."
        case .save(nil):
            return "Saved. The user has no name set now; speak to them in the second person."
        case .notSaved(let reason):
            switch reason {
            case .refused(let problem): return "Not saved, and the user wasn't asked: \(refusalReason(problem)). Tell them why."
            case .alreadyCurrent: return "Not saved: that's already what the user is called."
            case .nothingToClear: return "Not saved: the user has no name set."
            case .declined: return "Not saved: the user said no."
            case .busy: return ConfirmationOutcome.busyToolResult
            case .timedOut: return "Not saved: the user didn't answer."
            case .unclear: return "Not saved: the answer wasn't a clear yes."
            case .superseded: return "Not saved: a newer request replaced this one."
            }
        }
    }

    /// Why a name was refused, for the model to pass on.
    static func refusalReason(_ problem: PreferredName.Problem) -> String {
        switch problem {
        case .tooLong: return "a name can have at most \(PreferredName.maxLength) characters"
        case .tooManyWords: return "a name can have at most \(PreferredName.maxWords) words"
        case .illegalCharacters: return "a name can only have letters, spaces, hyphens, apostrophes and full stops — no digits, emoji or other symbols"
        case .noLetter: return "a name needs at least one letter"
        case .reserved: return "that reads as a role or an instruction, not a name, or it's the assistant's own name"
        }
    }
}
