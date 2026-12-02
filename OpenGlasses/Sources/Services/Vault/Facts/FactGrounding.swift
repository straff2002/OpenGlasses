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

    /// Everything: the question waiting, the one asked about a dispute, and every choice made.
    mutating func forget() {
        pending = nil
        pendingChoice = nil
        choices = []
    }

    // MARK: - Which one to use (owner, 2026-12-02)

    /// What a choice between places is about: one value's quantity and conditions, or one code or
    /// part, for the unit in its place.
    struct Question: Equatable {
        let kind: ManualFact.Kind
        let quantity: String
        let conditions: Set<FactCondition>
        let key: String?

        init(_ fact: ManualFact) {
            kind = fact.kind
            quantity = FactText.phraseKey(fact.quantity)
            conditions = Set(fact.conditions)
            key = fact.key.map(EquipmentRecognition.normalised)
        }
    }

    /// The value the technician chose where places print it differently. In memory, for that job,
    /// book and unit only.
    private struct Choice: Equatable {
        let place: Place
        let question: Question
        let chosen: ManualFact
    }

    /// A dispute said with "Which one should I use?", for the very next turn's answer.
    private struct PendingChoice: Equatable {
        let place: Place
        let turn: Int
        let facts: [ManualFact]
    }

    private var pendingChoice: PendingChoice?
    private var choices: [Choice] = []

    /// Whether "Which one should I use?" waits for the next turn.
    var isWaitingForChoice: Bool { pendingChoice != nil }

    /// Every choice and the question about one are forgotten: the job paused or resumed, another
    /// unit or another vault text.
    mutating func forgetChoices() {
        pendingChoice = nil
        choices = []
    }

    /// A dispute was said, ending with the question, in turn `turn`. With no turn nothing waits.
    mutating func askedWhich(_ facts: [ManualFact], place: Place, turn: Int?) {
        guard let turn, facts.count >= 2 else { return }
        pendingChoice = PendingChoice(place: place, turn: turn, facts: facts)
    }

    /// The fact `said` chooses, when it is the very next turn after the question, at the same job
    /// and book and the same unit or the first one set, and it names one of them plainly. It is then
    /// kept for that question. The question is gone either way: an answer that names none is no
    /// choice, and the turn goes where it would have.
    mutating func choose(_ said: String, turn: Int?, place: Place, vocabulary: FactVocabulary) -> ManualFact? {
        guard let asked = pendingChoice, let turn else { return nil }
        pendingChoice = nil
        guard turn == asked.turn &+ 1, place.follows(asked.place),
              let index = Self.pick(said, among: asked.facts, vocabulary: vocabulary) else { return nil }
        let chosen = asked.facts[index]
        let question = Question(chosen)
        choices.removeAll { $0.place == place && $0.question == question }
        choices.append(Choice(place: place, question: question, chosen: chosen))
        return chosen
    }

    /// The fact chosen earlier on this job for the question `facts` answer, when it is still one
    /// of them: the same job, book and unit.
    func choice(among facts: [ManualFact], place: Place) -> ManualFact? {
        guard let first = facts.first else { return nil }
        let question = Question(first)
        guard let made = choices.last(where: { $0.place == place && $0.question == question }),
              facts.contains(made.chosen) else { return nil }
        return made.chosen
    }

    // MARK: Reading an answer

    /// Which of `facts` a plain answer names, or nil for anything else or anything that fits more
    /// than one: its value's numbers; "the first", "the second" or "the last"; "the manual" or "the
    /// vault" when only one is; or words of one manual's title, or the vault's own file.
    static func pick(_ said: String, among facts: [ManualFact], vocabulary: FactVocabulary) -> Int? {
        guard facts.count >= 2 else { return nil }
        func unique(_ hits: [Int]) -> Int? { hits.count == 1 ? hits[0] : nil }
        let stated = numbers(in: said)
        if !stated.isEmpty {
            return unique(facts.indices.filter { stated.isSubset(of: numbers(in: facts[$0].printed)) })
        }
        let content = FactText.turnWords(said).map(\.key).filter { !choiceFiller.contains($0) }
        guard !content.isEmpty else { return nil }
        if content.count == 1, let index = ordinal(content[0], count: facts.count) { return index }
        let isCore = facts.map { ManualFactSet.isCore(document: $0.table.document) }
        if content.allSatisfy(manualWords.contains) { return unique(facts.indices.filter { !isCore[$0] }) }
        if content.allSatisfy(vaultWords.contains) { return unique(facts.indices.filter { isCore[$0] }) }
        let named = facts.indices.filter { index in
            let source = facts[index].citation.source
            let name = isCore[index] ? (source as NSString).deletingPathExtension.replacingOccurrences(of: "_", with: " ")
                : source
            let words = Set(FactText.turnWords(name).map(\.key)).union(isCore[index] ? vaultWords : manualWords)
            return Set(content).isSubset(of: words)
        }
        return unique(named)
    }

    private static func ordinal(_ word: String, count: Int) -> Int? {
        let index: Int
        switch word {
        case "first", "1st": index = 0
        case "second", "2nd": index = 1
        case "third", "3rd": index = 2
        case "last": index = count - 1
        default: return nil
        }
        return index < count ? index : nil
    }

    /// Every number written by itself in `text`, as numbers, so "3.0" and "3.00" are one. Digits in
    /// a word ("1st", a model) aren't one.
    private static func numbers(in text: String) -> Set<Decimal> {
        guard let regex = try? NSRegularExpression(pattern: #"(?<![\p{L}\p{N}.])\d+(?:\.\d+)?(?![\p{L}\p{N}])"#) else {
            return []
        }
        let ns = text as NSString
        return Set(regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap {
            Decimal(string: ns.substring(with: $0.range), locale: Locale(identifier: "en_US_POSIX"))
        })
    }

    private static func keys(_ words: [String]) -> Set<String> { Set(words.map(FactText.phraseKey)) }
    /// Words an answer is said with that name none of them.
    private static let choiceFiller = keys([
        "the", "one", "use", "that", "this", "value", "please", "i", "we", "want", "go", "with", "from", "take",
        "pick", "choose", "its", "it", "in", "of", "a", "an", "say", "ok", "okay", "yes", "version", "number",
        "figure", "lets", "let", "us", "for", "by", "s", "ill", "id", "do", "says", "said", "prints", "printed",
    ])
    private static let manualWords = keys(["manual", "book", "pdf", "manufacturer"])
    private static let vaultWords = keys(["vault", "note", "own", "file", "our"])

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
