import Foundation

/// "Done" and "stop asking", taken before the model (Plan LG). Only the whole utterance counts, only
/// in the ten minutes after an ask, and never while a job is open, where "done" is the job's. Any
/// other wording, and every other language, reaches the model, which has the `keep_asking` tool.
enum KeepAskingReply {

    enum Answer: Equatable, Sendable { case done, stop }

    private static let doneWords: Set<String> = [
        "done", "all done", "its done", "it is done", "thats done", "that is done",
        "ive done it", "i have done it", "ive done that", "i did it", "i did that",
        "ive sent it", "i have sent it", "i sent it", "ive taken it", "i have taken it", "ive taken them", "i took it",
        "i took them",
    ]
    private static let stopWords: Set<String> = [
        "stop asking", "stop asking me", "stop asking for today", "stop asking today", "stop for today",
        "not today", "skip it today", "skip today", "skip it for today",
    ]

    static func parse(_ text: String) -> Answer? {
        var words = text.lowercased()
            .replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "\u{2019}", with: "")
            .split { !$0.isLetter && !$0.isNumber }.map(String.init)
        // "Yes, done" and "Okay, I've done it".
        while words.count > 1, let first = words.first, ["yes", "yeah", "yep", "ok", "okay"].contains(first) {
            words.removeFirst()
        }
        while words.count > 1, let last = words.last, ["please", "thanks", "now"].contains(last) {
            words.removeLast()
        }
        let phrase = words.joined(separator: " ")
        if doneWords.contains(phrase) { return .done }
        if stopWords.contains(phrase) { return .stop }
        return nil
    }

    enum Decision: Equatable, Sendable {
        case settle(id: UUID, day: String, as: Answer)
        /// Two or more asked: their names, to choose from.
        case askWhich(Answer, titles: [String])
        /// Not a reply to an ask: the words go on.
        case none
    }

    /// `questionOpen`: something else is waiting on the wearer's answer, and the words are its.
    static func decide(_ text: String, reminders: [KeepAskingReminder], now: Date, calendar: Calendar,
                       jobOpen: Bool, questionOpen: Bool) -> Decision {
        guard !jobOpen, !questionOpen, let answer = parse(text) else { return .none }
        let asked = KeepAskingPlanner.recentlyAsked(reminders, now: now, calendar: calendar)
        guard let only = asked.first else { return .none }
        guard asked.count == 1 else { return .askWhich(answer, titles: asked.map(\.reminder.title)) }
        return .settle(id: only.reminder.id, day: only.day, as: answer)
    }
}

// MARK: - What is said back

extension KeepAskingReply {
    static func acknowledgement(_ answer: Answer, title: String) -> String {
        switch answer {
        case .done:
            return String(localized: "Done: \(title).",
                          comment: "Spoken: the wearer said a reminder that keeps asking is done; the value is the reminder.")
        case .stop:
            return String(localized: "I won't ask again today: \(title).",
                          comment: "Spoken: the wearer said to stop asking for today; the value is the reminder.")
        }
    }

    static var notSaved: String {
        String(localized: "I've stopped asking for now, but I couldn't save that.",
               comment: "Spoken: a reminder's answer could not be written to the phone's storage.")
    }

    static func which(_ titles: [String]) -> String {
        let names = ListFormatter.localizedString(byJoining: titles)
        return String(localized: "Which one: \(names)?",
                      comment: "Spoken: several reminders asked just now and the wearer said done; the value lists them.")
    }
}
