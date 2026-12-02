import Foundation

/// Where a value the technician read falls against the one range printed for it (Plan MV P1): inside
/// it, below it or above it. Pure.
///
/// It says where the value is and nothing about what that means, and never what to do. It is made
/// only from the technician's own words. Every word of them has to be understood, so a reading with
/// anything more to it ("after the regulator", "about 0.6") gets none. Nothing is converted or
/// rounded.
enum ReadingComparison {

    /// `said` is the turn the reading was given in. `quantity`, `value` and `unit` are the model's
    /// arguments, which have to agree with it.
    /// `chosen` gives the value the technician chose where places print it differently (owner,
    /// 2026-12-02): it is compared as the one printed, and the reply says it was their choice.
    static func comparison(said: String, quantity: String, value: String, unit: String?,
                           equipment: EquipmentIdentity, book: ManualFactBook,
                           chosen: ([ManualFact]) -> ManualFact? = { _ in nil }) -> ManualReply? {
        let vocabulary = book.vocabulary
        // One number, and the one that was recorded.
        let stated = LocalTurnRouter.statedValues(in: said)
        guard stated.count == 1, let number = stated.first, let read = decimal(number.text), read == decimal(value) else {
            return nil
        }
        let rest = FactText.turnWords(said.replacingCharacters(in: number.range, with: " "))
        guard !rest.contains(where: { approximate.contains($0.key) }) else { return nil }
        let turn = rest.filter { !readingWords.contains($0.key) }.map(\.raw).joined(separator: " ")

        let outcome = book.facts.resolver.resolve(.init(turn: turn, equipment: equipment))
        var found: (fact: ManualFact, answer: FactAnswer)?
        var isChoice = false
        switch outcome {
        case .fact(let fact, let answer):
            found = (fact, answer)
        case .disputed(let facts):
            if let fact = chosen(facts), let answer = FactAnswer(fact, vocabulary: vocabulary) {
                found = (fact, answer)
                isChoice = true
            }
        case .question, .nothing:
            break
        }
        guard case let (fact, answer)? = found,
              fact.kind == .value, book.isCertain(fact, said: turn, equipment: equipment),
              fact.notes.isEmpty, !fact.hasMissingNote, fact.pictureNote == nil,
              case .range(let lowest, let highest) = fact.value,
              let low = decimal(lowest), let high = decimal(highest), low <= high else { return nil }

        let heard = FactGrounding.hear(turn, vocabulary: vocabulary, models: book.models)
        guard let printedUnit = fact.unit, heard.units.count == 1, let saidUnit = heard.units.first,
              vocabulary.isSameUnit(saidUnit, printedUnit) else { return nil }
        if let given = unit?.trimmingCharacters(in: .whitespacesAndNewlines), !given.isEmpty {
            guard vocabulary.isSameUnit(given, printedUnit) else { return nil }
        }
        let recorded = FactGrounding.hear(quantity, vocabulary: vocabulary, models: book.models)
        guard recorded.quantities.map(FactText.phraseKey) == [FactText.phraseKey(fact.quantity)],
              recorded.values.allSatisfy({ name, values in fact.value(of: name).map { values == [$0] } == true }),
              recorded.models.allSatisfy({ $0 == book.models.model(of: equipment) }) else { return nil }

        let place = read < low ? "below" : (read > high ? "above" : "inside")
        let range = isChoice ? "the range you chose" : "the manual's printed range"
        let choice = isChoice ? ManualReply(book.choiceLine(fact)) : nil
        return .joined([ManualReply("That's \(place) \(range)."), choice, book.reply(for: fact, answer)],
                       separator: " ")
    }

    /// Words that say a value was read or is to be written down, and nothing about what it is.
    private static let readingWords: Set<String> = Set([
        "log", "record", "note", "save", "down", "got", "getting", "have", "measured", "measure", "reads", "showing",
        "shows", "just",
    ].map(FactText.phraseKey))

    /// Words the resolver passes over that make a number less than exact.
    private static let approximate: Set<String> = ["about"]

    /// A plain number, for telling which of two is larger. Nil for anything else, a sign included.
    private static func decimal(_ written: String) -> Decimal? {
        let plain = written.trimmingCharacters(in: .whitespaces)
        guard plain.range(of: #"^(?:\d+(?:\.\d+)?|\.\d+)$"#, options: .regularExpression) != nil else { return nil }
        return Decimal(string: plain.hasPrefix(".") ? "0" + plain : plain, locale: Locale(identifier: "en_US_POSIX"))
    }
}
