import Foundation

/// What a lookup may take from a model's arguments (Plan MV P1): only what the technician's own
/// words in the turn say too. Pure.
///
/// A model that fills in "natural gas" for a technician who never said the fuel would choose the
/// fact. So an argument can make plain what a turn means ("low" in "on low" is low fire), and it
/// can disagree with the turn, which stops the lookup. It can never add a quantity, a condition, a
/// model or a code. What's left out is then asked for, as it is when nobody says it.
enum FactGrounding {

    /// What a text says, by the book's own words.
    struct Heard: Equatable {
        /// Quantity names, in the order said.
        var quantities: [String] = []
        var values: [String: Set<String>] = [:]
        var units: Set<String> = []
        var models: [FactModelList.Model] = []
        /// Words after "on" or "at" that mean a value only under its heading ("on low").
        var keyed: [String: Set<String>] = [:]
        /// Keys of the words that mean none of these.
        var rest: [String] = []
    }

    static func hear(_ text: String, vocabulary: FactVocabulary, models: FactModelList) -> Heard {
        var heard = Heard()
        if let whole = vocabulary.keyedValue(text) {
            heard.values[whole.condition] = [whole.value]
            return heard
        }
        let words = FactText.turnWords(text)
        var index = 0
        while index < words.count {
            if let (model, length) = findModel(in: words, at: index, models: models) {
                if !heard.models.contains(model) { heard.models.append(model) }
                index += length
                continue
            }
            if let (meaning, length) = vocabulary.meaning(in: words, at: index) {
                switch meaning {
                case .quantity(let name): if !heard.quantities.contains(name) { heard.quantities.append(name) }
                case .value(let condition, let value): heard.values[condition, default: []].insert(value)
                case .unit(let unit): heard.units.insert(unit)
                case .held: heard.rest += words[index..<(index + length)].map(\.key)
                }
                index += length
                continue
            }
            if index > 0, ["on", "at"].contains(words[index - 1].key), let keyed = vocabulary.keyedValue(words[index].raw) {
                heard.keyed[keyed.condition, default: []].insert(keyed.value)
            } else {
                heard.rest.append(words[index].key)
            }
            index += 1
        }
        return heard
    }

    private static func findModel(in words: [FactText.Word], at index: Int,
                                  models: FactModelList) -> (FactModelList.Model, Int)? {
        for length in stride(from: min(3, words.count - index), through: 1, by: -1) {
            let run = words[index..<(index + length)]
            guard run.contains(where: \.hasDigit),
                  let found = models.model(spelled: run.map(\.raw).joined()) else { continue }
            return (found, length)
        }
        return nil
    }

    /// The arguments as the resolver may have them, or nil when they disagree with the turn.
    struct Arguments: Equatable {
        var what: String?
        var condition: String?
    }

    static func arguments(what: String?, condition: String?, turn: String, vocabulary: FactVocabulary,
                          models: FactModelList) -> Arguments? {
        let said = hear(turn, vocabulary: vocabulary, models: models)
        let saidWords = Set(FactText.turnWords(turn).map(\.key))
        var out = Arguments()
        var values: [String] = []
        for (text, isWhat) in [(what, true), (condition, false)] {
            guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { continue }
            let argument = hear(text, vocabulary: vocabulary, models: models)
            if !argument.quantities.isEmpty, !said.quantities.isEmpty,
               Set(argument.quantities).isDisjoint(with: said.quantities) { return nil }
            for (name, given) in argument.values.merging(argument.keyed, uniquingKeysWith: { $0.union($1) }) {
                if let spoken = said.values[name] {
                    if spoken.isDisjoint(with: given) { return nil }
                } else if let spoken = said.keyed[name] {
                    let both = spoken.intersection(given)
                    if both.isEmpty { return nil }
                    values += both.sorted()
                }
            }
            // A heading or a code as printed, in words the turn has too. The resolver reads it.
            let isAllSaid = FactText.turnWords(text).allSatisfy { saidWords.contains($0.key) }
            if isWhat {
                if let name = argument.quantities.first(where: said.quantities.contains) {
                    out.what = name
                } else if argument.quantities.isEmpty, argument.values.isEmpty, argument.models.isEmpty, isAllSaid {
                    out.what = text
                }
            } else if argument.quantities.isEmpty, argument.values.isEmpty, argument.keyed.isEmpty,
                      argument.models.isEmpty, isAllSaid {
                values.append(text)
            }
        }
        if !values.isEmpty { out.condition = values.joined(separator: ", ") }
        return out
    }

    /// A reply to a question, as the resolver can have it beside others: the values and models it
    /// says by name, or as said when it says neither.
    static func plain(_ reply: String, vocabulary: FactVocabulary, models: FactModelList) -> String {
        let heard = hear(reply, vocabulary: vocabulary, models: models)
        guard heard.rest.isEmpty, heard.quantities.isEmpty else { return reply }
        let values = heard.values.merging(heard.keyed, uniquingKeysWith: { $0.union($1) })
        let names = values.keys.sorted().flatMap { values[$0, default: []].sorted() } + heard.models.map(\.name)
        return names.isEmpty ? reply : names.joined(separator: ", ")
    }
}

/// A lookup and the questions asked back about it, across turns (Plan MV P1). Pure.
///
/// "Low fire manifold" is asked back "Natural gas or LP?", and the next turn says "natural". The
/// app keeps what the technician said, so no model has to remember it. It is kept for the very
/// next turn and no longer, and only on the same job, the same unit and the same book. Anything
/// else starts afresh, so an old question can never take a new turn for its answer.
struct FactConversation: Equatable {

    /// What has to be the same for a reply to be to the question.
    struct Place: Equatable {
        let job: String
        let book: String
        /// The unit on the job, as it was said.
        let unit: String?

        /// The same job and book, and the same unit, or the first one: "which model is it?" is
        /// often answered by the unit being set.
        func follows(_ earlier: Place) -> Bool {
            job == earlier.job && book == earlier.book && (earlier.unit == nil || earlier.unit == unit)
        }
    }

    private struct Pending: Equatable {
        let place: Place
        /// The turn the question was asked in.
        let turn: Int
        let said: String
        let arguments: FactGrounding.Arguments
        let replies: [String]
    }

    private var pending: Pending?
    /// Whether a question is waiting for the next turn.
    var isWaiting: Bool { pending != nil }

    mutating func forget() { pending = nil }

    /// Resolve a lookup. `said` is the technician's own turn and `turn` its number; with no number
    /// nothing is carried over. The arguments are a model's, or nil.
    mutating func resolve(what: String? = nil, condition: String? = nil, said: String, turn: Int?, place: Place,
                          equipment: EquipmentIdentity?, in set: ManualFactSet) -> FactResolver.Outcome {
        let asked = pending
        // Used now or never. The same turn asking again leaves nothing waiting from before it.
        pending = nil
        func resolved(_ arguments: FactGrounding.Arguments, said: String) -> FactResolver.Outcome {
            set.resolver.resolve(.init(what: arguments.what, condition: arguments.condition, turn: said,
                                       equipment: equipment))
        }
        func wait(_ outcome: FactResolver.Outcome, said: String, arguments: FactGrounding.Arguments,
                  replies: [String]) -> Pending? {
            guard case .question = outcome, let turn else { return nil }
            return Pending(place: place, turn: turn, said: said, arguments: arguments, replies: replies)
        }

        if let asked, let turn, turn == asked.turn &+ 1, place.follows(asked.place) {
            let heard = FactGrounding.hear(said, vocabulary: set.vocabulary, models: set.models)
            let tells = !heard.values.isEmpty || !heard.keyed.isEmpty || !heard.models.isEmpty
            let replies = asked.replies + [said]
            var together = asked.arguments
            let conditions = [asked.arguments.condition].compactMap { $0 }
                + replies.map { FactGrounding.plain($0, vocabulary: set.vocabulary, models: set.models) }
            // One reply alone can be a heading as printed, so it goes as it is.
            together.condition = conditions.joined(separator: ", ")
            let outcome = resolved(together, said: asked.said)
            switch outcome {
            case .fact, .disputed:
                return outcome
            case .question where tells:
                pending = wait(outcome, said: asked.said, arguments: asked.arguments, replies: replies)
                return outcome
            case .question, .nothing:
                break   // "Okay", or a turn of its own: not an answer to it.
            }
        }

        guard let arguments = FactGrounding.arguments(what: what, condition: condition, turn: said,
                                                      vocabulary: set.vocabulary, models: set.models) else {
            return .nothing(.contradiction)
        }
        let outcome = resolved(arguments, said: said)
        pending = wait(outcome, said: said, arguments: arguments, replies: [])
        return outcome
    }
}
