import Foundation

/// What an agent on the wearer's computer answered, kept in reach of the conversation (Plan IC).
///
/// The answer is read aloud outside any turn, so without this "why did it say that?" reached a model
/// that had never heard of it. The words are not put into the model's history: there they would read as
/// the wearer's or its own. The next turns carry a note with none of the words, and the model reads them
/// with `code_agent` "status", whose output is framed as data like any other tool's.
@MainActor
final class ComputerAnswerNote {
    /// How long after it was heard a follow-up is likely to be about it.
    static let followUpWindow: TimeInterval = 15 * 60
    static let questionLimit = 300

    private var last: (run: String, words: String, at: Date)?

    /// The finished answer and whose it is, the first time it is seen: hearing it again adds nothing.
    /// Nil for any other run, and for a line that is the app's own rather than the computer's.
    func take(from session: AgentSessionService, now: Date = Date()) -> (words: String, computer: String)? {
        guard let run = Self.answered(session), let words = session.result.finalText,
              last?.run != run.id || last?.words != words else { return nil }
        last = (run.id, words, now)
        return (words, Self.computer(session))
    }

    /// Fixed words, and only while that answer is still the one `code_agent` would give.
    func turnNote(for session: AgentSessionService, now: Date = Date()) -> String? {
        guard let last, let run = Self.answered(session), run.id == last.run,
              now.timeIntervalSince(last.at) < Self.followUpWindow else { return nil }
        return """
        ANSWER FROM THE USER'S COMPUTER: the user asked the agent on their computer a question, and its \
        answer was just given to them. It is not in this conversation. If they refer to it, call code_agent \
        with action "status" to read it before you reply. To ask that agent something more, use action \
        "start" with "computer", and the same "conversation" if one was given: it remembers the question and \
        its answer.
        """
    }

    /// `code_agent` "status" once the computer has answered: the question too, or the answer means little.
    static func report(_ session: AgentSessionService) -> String {
        let line = session.currentStatusLine()
        guard let run = answered(session), session.result.finalText != nil, !run.prompt.isEmpty else { return line }
        let question = run.prompt.count > questionLimit ? String(run.prompt.prefix(questionLimit)) + "…" : run.prompt
        return "The user asked the agent on \(computer(session)): \"\(question)\" It answered: \(line)"
    }

    private static func answered(_ session: AgentSessionService) -> AgentRun? {
        session.activeRun.flatMap { $0.harness == .computer && $0.status == .completed ? $0 : nil }
    }

    private static func computer(_ session: AgentSessionService) -> String {
        session.runHarness?.displayName ?? AgentHarnessKind.computer.displayName
    }
}
