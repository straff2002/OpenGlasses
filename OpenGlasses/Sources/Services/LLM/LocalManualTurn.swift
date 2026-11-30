import Foundation

/// Tells a manual question from everything else said on a job (Plan MV P1). Pure: plain rules over
/// the words, and no model.
///
/// A job action must never be taken for a question, so every other use of the words comes first.
/// Anything `LocalTurnRouter` would run, whatever tools the turn offers, anything the offline
/// router or the turn classifier reads as a request, a reading, a correction or the job itself, and
/// anything that asks for something to be done, isn't one. Those turns go on as they do today. A
/// turn wrongly left out costs a manual answer, not an action.
enum LocalManualTurn {

    enum Kind: Equatable {
        /// It asks something. It may still not be about the manuals ([[isAboutManuals]]).
        case question
        /// Not asked as a question, but it may name a value ("low fire manifold pressure") or answer
        /// the question a lookup asked ("natural gas"). Only a lookup that understands every word
        /// of it may answer it.
        case mayName
        /// Today's path.
        case other
    }

    static func kind(of turn: String, routing: LocalTurnRouter.Context) -> Kind {
        // Another tool's words, or a request for something to be done.
        guard !LocalTurnRouter.asksAnotherTool(turn), OfflineKeywordRouter.route(turn) == nil,
              !LocalTurnRouter.isOtherOneFollowUp(turn), !asksForAction(turn) else { return .other }
        // A code is in the manual, and a model by itself can be the answer to "Which model is it?".
        let routes = LocalTurnRouter.routes(turn: turn, history: [], context: routing)
        guard routes.allSatisfy({ [.errorCode, .modelNumber].contains($0.kind) }) else { return .other }
        let isRouted = !routes.isEmpty
        switch ManualTurnClassifier.classify(turn) {
        case .question:
            return isRouted ? .mayName : .question
        case .statement:
            // While a step is running, a short remark is the step's answer.
            return routing.procedureActive ? .other : .mayName
        case .reading, .correction, .showMe, .jobBookkeeping:
            return .other
        }
    }

    /// Whether the turn asks for something to be done: it opens with a request for an action, or
    /// names one no manual question has.
    static func asksForAction(_ turn: String) -> Bool {
        let words = LocalTurnRouter.normalised(turn).split(separator: " ").map(String.init)
        if words.contains(where: actions.contains) { return true }
        var rest = words.drop(while: openers.contains)
        // "I need you to", "I want to", "I'd like to". "Can I open the valve?" is a question.
        if let first = rest.first, ["i", "i'd", "we"].contains(first), rest.dropFirst().first.map(wishes.contains) == true {
            rest = rest.drop(while: { ["i", "i'd", "we", "you", "to"].contains($0) || wishes.contains($0) })
        }
        return rest.first.map(openingActions.contains) == true
    }

    /// Words no question about a manual needs. A question that has one is answered as it is today.
    private static let actions: Set<String> = [
        "log", "logged", "record", "recorded", "save", "remind", "reminder", "reminders", "email", "emails", "message",
        "messages", "calendar", "meeting", "appointment", "photo", "photos", "picture", "pictures", "video", "snap",
        "calculate", "convert", "translate", "weather", "forecast", "outside", "traffic", "directions", "music", "song",
        "news", "timer", "alarm", "customer", "customers", "invoice", "invoices", "job", "jobs", "stock", "google",
    ]

    /// What comes before a request says nothing of it.
    private static let openers = LocalTurnRouter.commandOpeners.union(["hey", "kindly", "me", "now"])
    private static let wishes: Set<String> = ["need", "want", "like"]

    /// Words that ask for an action when they open a request. Further on they are part of a
    /// question ("when does the blower start?").
    private static let openingActions: Set<String> = [
        "add", "attach", "begin", "book", "call", "cancel", "change", "clear", "close", "complete", "correct", "create",
        "delete", "enter", "finish", "hold", "make", "mark", "move", "note", "open", "order", "pause", "play", "put",
        "remove", "reset", "resume", "ring", "run", "schedule", "send", "set", "share", "skip", "start", "stop",
        "switch", "take", "text", "turn", "update", "write",
    ]

    /// Whether a question is about what the vault holds: it says something the vault's own words
    /// know, names enough of what a card says, or a search of the manuals cleared its gate
    /// (`found`). A question about anything else stays on today's path.
    static func isAboutManuals(_ turn: String, book: ManualFactBook, cards: [ManualCard], found: Bool) -> Bool {
        if found || !cards.isEmpty { return true }
        let heard = FactGrounding.hear(turn, vocabulary: book.vocabulary, models: book.models)
        return !heard.quantities.isEmpty || !heard.values.isEmpty || !heard.models.isEmpty
            || !book.vocabulary.terms(in: turn).isEmpty || !book.vocabulary.hazards(in: turn).isEmpty
    }
}
