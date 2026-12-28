import Foundation

/// How a downloaded model's turn is answered when the open job's vault has facts and cards (Plan MV
/// P1), settled before any model runs. Everything that can be said is the app's own words.
enum LocalManualPlan: Equatable {
    /// Today's path.
    case today
    /// Say this, with no model.
    case say(ManualReply)
    /// One turn over these ([[LocalManualReader]]), then its answer or a decline.
    case read(LocalManualRead)

    /// In order:
    /// 1. Anything that isn't a manual question or the name of a value is today's.
    /// 2. A fact, or the question that would tell two apart, is said.
    /// 3. A question that names something the manual prints values of is told why there's none and
    ///    where they are. It never goes to the reader, which could give a nearby value for it.
    /// 4. A question about the manuals goes to the reader, with what there is to read.
    /// 5. Any other question is today's.
    @MainActor
    static func make(for said: String, turn: Int?, source: LocalManualTurnSource, contextWindow: Int) -> LocalManualPlan {
        // The answer to "Which one should I use?" comes first, whatever the turn looks like (owner,
        // 2026-12-02). Any other turn goes on as it would have.
        if let chosen = source.choose(said, turn) { return .say(chosen.reply) }
        let kind = LocalManualTurn.kind(of: said, routing: source.routing)
        guard kind != .other, let found = source.lookUp(said, turn) else { return .today }
        guard case .nothing = found.outcome else { return .say(found.reply) }
        guard kind == .question else { return .today }

        let book = source.book
        let heard = FactGrounding.hear(said, vocabulary: book.vocabulary, models: book.models)
        let cards = LocalManualReader.cards(for: said, in: book.cards, vocabulary: book.vocabulary)
        // A manual's own text has its tables run together, so a question about a quantity reads
        // only cards, which have none.
        let passages = heard.quantities.isEmpty ? source.search(said) : []
        guard LocalManualTurn.isAboutManuals(said, book: book, cards: cards, found: !passages.isEmpty) else { return .today }

        if let refusal = source.refusal(said) { return .say(.init(refusal)) }
        if !book.quantitiesWithValues(in: said).isEmpty { return .say(found.reply) }
        guard heard.models.count <= 1 else { return .say(.init(book.miss(.severalModels))) }
        if heard.models.isEmpty, let equipment = source.equipment, book.models.isUncovered(equipment) {
            return .say(.init(book.miss(.unitNotCovered)))
        }
        let unit = heard.models.first ?? source.equipment.flatMap(book.models.model(of:))
        // A manual's chunk that is whole by itself is read as a card (Plan MV P2).
        let offered = LocalManualReader.candidates(cards: cards, passages: passages, unit: unit, models: book.models,
                                                   vocabulary: book.vocabulary)
        switch offered {
        case .needsModel:
            return .say(.init(String(localized: "That depends on the model. Tell me which unit you're working on, then ask me again.", comment: "Spoken. The model of a machine, such as a boiler.")))
        case .sources(let sources):
            guard !sources.isEmpty else {
                return .say(.init(LocalManualReader.declined(nearest: nil, vocabulary: book.vocabulary)))
            }
            return .read(LocalManualRead(question: said, unit: unit,
                                         sources: Array(sources.prefix(ManualCard.count(contextWindow: contextWindow)))))
        }
    }
}

/// A question for the reader and what it may be answered from.
struct LocalManualRead: Equatable {
    let question: String
    /// The one model it is about, when that's certain.
    let unit: FactModelList.Model?
    /// Best first.
    let sources: [LocalManualReader.Source]
}
