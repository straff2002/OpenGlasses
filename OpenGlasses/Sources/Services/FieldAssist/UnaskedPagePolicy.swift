import Foundation

/// Whether `manual_figure` may open a page on this turn (owner's decision, 2026-11-30).
///
/// The assistant may open a page nobody asked for, such as the one it just cited. It may not on a
/// turn that gives a reading, a correction or a job update, unless the technician's own words ask
/// for a page, name one, or answer the tool's question (`ManualFigureQuestion`). A page or figure
/// number in the model's call says nothing about what the technician named. `show_source` keeps
/// its own, stricter check.
///
/// The turn, the work, the job commands, and the pages, tables and figures are all read by the
/// readers the rest of the app uses. Pure.
enum UnaskedPagePolicy {

    /// `tables` are the vault's, for a table named by its title; read only when nothing else
    /// settles it. No captured words (a live session) is not gated, as `TechnicianWords` documents.
    static func mayOpen(said: String?, answersQuestion: Bool,
                        tables: () -> [TableReference.Entry] = { [] }) -> Bool {
        guard let said, isReport(said) else { return true }
        return answersQuestion || asksForPage(said) || namesPage(said, tables: tables)
    }

    /// Whether the technician asked to see something, which makes a page opened on the turn
    /// theirs (`PageOrigin.requested`). Naming one is not asking to see it.
    static func asksToSee(_ said: String) -> Bool {
        switch ManualTurnClassifier.classify(said) {
        case .showMe: return true
        case .correction, .jobBookkeeping: return asksForPage(said)
        // "Open it" on its own. In a longer turn, "let's see" is only thinking aloud.
        case .statement: return ManualTurnClassifier.words(said).count <= 4 && TechnicianRequest.asksToSee(said)
        case .reading, .question: return false
        }
    }

    // MARK: - What the turn gives

    /// Whether the turn gives a reading, a correction or a job update. The classifier has no kind
    /// for finished work ("I replaced the igniter" is a statement) or for a log command, so those
    /// are read beside it.
    static func isReport(_ said: String) -> Bool {
        switch ManualTurnClassifier.classify(said) {
        case .reading, .correction, .jobBookkeeping: return true
        case .showMe: return false
        // "Can you log 47 ohms" is asked like a question.
        case .question: return isCommand(said)
        case .statement: return isCommand(said) || saysWorkDone(said) || hasMeasurement(said)
        }
    }

    /// "Log that the filter was dirty", "pause the job", "deduct it from stock".
    private static func isCommand(_ said: String) -> Bool {
        if let command = LocalTurnRouter.readCommand(said), command.isImperative,
           let verb = command.words.first, LocalToolLoop.logWords.contains(verb) { return true }
        if TechnicianRequest.asksToDeductStock(said) { return true }
        guard let action = LocalTurnRouter.jobCommand(said, procedureActive: false)?["action"] else { return false }
        return action != "status"
    }

    /// "I replaced the igniter", "put in a new one", "that's done", "the retest passed".
    private static func saysWorkDone(_ said: String) -> Bool {
        if DebriefSummaryDecoder.readsAsCompletedWork(said)
            || TaskCompletionStatement.states(said, completing: "Replace") { return true }
        // "Yes, that works" takes up an offer.
        return TaskCompletionStatement.statesPassedCheck(said) && TaskCompletionStatement.mentionsCheck(said)
            && !TechnicianRequest.isShortAffirmative(said)
    }

    /// A value with its unit, in a turn too long for the classifier's reading.
    private static func hasMeasurement(_ said: String) -> Bool {
        withoutMeasurements(said) != said
            || ShowMeReadout.spokenMeasurement(in: ManualTurnClassifier.words(said)) != nil
    }

    /// `said` without its values that have a unit ("47 ohms"), so none is taken for a number that
    /// names something.
    static func withoutMeasurements(_ said: String) -> String {
        var text = said
        for value in LocalTurnRouter.statedValues(in: said).reversed()
        where LocalTurnRouter.unit(after: value.range.upperBound, in: said) != nil {
            text.replaceSubrange(value.range, with: " ")
        }
        return text
    }

    // MARK: - What the words name

    /// Whether a turn asks for a page though its kind is a correction or the job's bookkeeping:
    /// "sorry, show me the wiring diagram", "open the wiring diagram for this job", and, correcting
    /// what to show, "sorry, I meant the wiring diagram". "Wiring" and "manual" alone are also parts
    /// ("the wiring is open", "the manual valve"), so neither counts. Beside a number, a chart is
    /// where a value came from.
    static func asksForPage(_ said: String) -> Bool {
        guard !ShowMeReadout.isReadout(said) else { return false }
        let words = ManualTurnClassifier.words(said).filter { $0 != "wiring" && $0 != "manual" }
        if ManualTurnClassifier.isShowMe(words) { return true }
        guard ManualTurnClassifier.classify(said) == .correction,
              !words.contains(where: { $0.contains(where: \.isNumber) }) else { return false }
        // With the verb supplied, the classifier says whether the words name a page at all.
        return ManualTurnClassifier.isShowMe(["see"] + words)
    }

    /// Whether the words name a page, figure or table: "page A-3", "Figure number 58", "diagram 3",
    /// "Table 8", or a table by its title. "I figure 47" is a guess, and "drawing 12" is a current.
    private static func namesPage(_ said: String, tables: () -> [TableReference.Entry]) -> Bool {
        let text = withoutMeasurements(said)
            .replacingOccurrences(of: #"(?i)\b(?:i|we|i['\u2019]?d|we['\u2019]d)\s+figure\b"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)\b(page\s+)[a-z]{1,2}-?(?=\d)"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)\b(?:fig(?:ure)?|diagram|schematic)\b\.?\s*(?:number|no\.?|#)?\s*(?=\d)"#,
                                  with: "figure ", options: .regularExpression)
        return !PageReference.pages(in: text).isEmpty
            || !RetrievedFigureLabelGate.namedLabels(in: text).isEmpty
            || TableReference.titled(in: text, catalogue: tables()) != nil
    }
}

/// A question `manual_figure` put to the technician ("which manual?"), which the next turn may
/// answer without naming a page ("the 2021 one"). Only words that are the answer count: "it's 47
/// ohms" straight after the question is still a reading. Pure.
struct ManualFigureQuestion: Equatable {

    enum Asked: Equatable {
        /// Which of these manuals, as the question listed them.
        case manual([String])
        /// Which page, figure or table number.
        case number
    }

    let asked: Asked
    /// The figure or page the call asked for, so the same call made again settles the question.
    let request: String
    /// The turn it was asked in (`TechnicianWords.currentTurn()`).
    let turn: Int
    /// The job it was asked on; in My Manuals, the chat and the manuals it can use.
    let scope: String?

    /// Whether it can still be answered: in the turn it was asked or the one after, on the same job.
    func isOpen(turn: Int, scope: String?) -> Bool {
        scope == self.scope && (turn == self.turn || turn == self.turn + 1)
    }

    /// Whether `said` is the answer and nothing else. `numbers` are the call's own figure and page
    /// numbers: a number answers only when the call uses it, and never with a unit or a decimal.
    func isAnswered(by said: String, numbers: Set<String>) -> Bool {
        guard UnaskedPagePolicy.withoutMeasurements(said) == said else { return false }
        let words = ManualTurnClassifier.words(said)
        switch asked {
        case .manual(let titles):
            guard let title = ManualDocumentChoice.named(in: said, among: titles) else { return false }
            let titleWords = Set(ManualTurnClassifier.words(title))
            // "It's the 2021 one" answers; "it's 2021" reads out a value.
            let around = words.contains("the") ? Self.aroundTitle.union(["its", "it", "is"]) : Self.aroundTitle
            return words.allSatisfy { titleWords.contains($0) || around.contains($0) }
        case .number:
            let rest = words.filter { !Self.aroundNumber.contains($0) }
            guard rest.count == 1, let number = rest.first else { return false }
            return CodeTokenizer.isNumber(number) && numbers.contains(number)
        }
    }

    /// What an answer says around the title, or around the number.
    private static let aroundTitle: Set<String> = [
        "the", "a", "one", "manual", "book", "guide", "copy", "edition", "version", "code", "from", "in", "use",
        "open", "i", "meant", "mean", "want", "please", "yes", "yeah", "no", "sorry", "um", "uh",
    ]
    private static let aroundNumber: Set<String> = [
        "the", "one", "page", "figure", "table", "number", "please", "yes", "yeah", "um", "uh",
    ]
}
