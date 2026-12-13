import Foundation

/// One turn in which a downloaded model reads pieces of a manual and nothing else (Plan MV P1): what
/// it reads, how that is fitted to its window, and whether its answer may be said. Pure.
///
/// The model gets no tools, no history and no say in what it reads. Its answer is said only when
/// [[ManualReadingCheck]] and the checks here all pass. They leave it little but to pick out the
/// manual's own words. Anything else is declined, with the nearest
/// place in the manual. Nothing it writes is heard before that.
enum LocalManualReader {

    /// Something the model may answer from.
    enum Source: Equatable {
        case card(ManualCard)
        case passage(VaultRetriever.Passage)

        var heading: String {
            switch self {
            case .card(let card): return ManualCard.line(card.path)
            case .passage(let passage): return passage.section ?? ""
            }
        }

        var body: String {
            switch self {
            case .card(let card): return card.body
            case .passage(let passage): return passage.text
            }
        }

        /// Its heading, then its text: what the model reads.
        var text: String { heading.isEmpty ? body : heading + "\n" + body }

        /// Where it is, in words.
        func place(_ vocabulary: FactVocabulary) -> String {
            switch self {
            case .card(let card):
                guard let passage = card.passage else { return card.citation.spoken(vocabulary) }
                return Self.place(of: passage)
            case .passage(let passage):
                return Self.place(of: passage)
            }
        }

        private static func place(of passage: VaultRetriever.Passage) -> String {
            passage.page == nil && passage.printedPage == nil ? passage.documentName
                : passage.documentName + ", "
                    + (passage.printedPage.map { "page \($0)" } ?? passage.page.map { "PDF page \($0)" } ?? "")
        }

        /// Whether its edges are where the chunker cut a page (Plan MV P2): a passage, or a card
        /// made from one. Its first and last sentences may then not be whole.
        var hasCutEdges: Bool {
            switch self {
            case .card(let card): return card.passage != nil
            case .passage: return true
            }
        }
    }

    // MARK: - What it may read

    /// The cards that share enough of a question's words, best first. Two words at least, and half
    /// of the ones that say what it is about: one word in common is any card about the furnace.
    static func cards(for question: String, in cards: [ManualCard], vocabulary: FactVocabulary) -> [ManualCard] {
        let asked = words(question, vocabulary: vocabulary)
        guard asked.count >= 2 else { return [] }
        let scored = cards.enumerated().map { index, card -> (index: Int, shared: Int) in
            (index, words(card.text, vocabulary: vocabulary).intersection(asked).count)
        }
        return scored.filter { $0.shared >= 2 && $0.shared * 2 >= asked.count }
            .sorted { ($1.shared, $0.index) < ($0.shared, $1.index) }
            .map { cards[$0.index] }
    }

    /// The words that say what a text is about, with the names the manuals use for what it names.
    private static func words(_ text: String, vocabulary: FactVocabulary) -> Set<String> {
        let named = vocabulary.terms(in: text).joined(separator: " ")
        return Set((FactText.turnWords(text) + FactText.turnWords(named)).map(\.key).filter { $0.count > 2 })
            .subtracting(commonWords)
    }

    private static let commonWords: Set<String> = Set([
        "what", "whats", "which", "where", "when", "why", "how", "who", "the", "this", "that", "these", "those", "and",
        "for", "from", "with", "are", "was", "were", "does", "did", "can", "could", "should", "would", "will", "have",
        "has", "had", "you", "your", "there", "they", "them", "its", "into", "than", "then", "about", "tell", "explain",
        "manual", "book", "say", "says", "mean", "means", "need", "know", "use", "used", "get", "much", "many", "long",
        "not", "but", "before", "after", "between", "while", "unit",
    ].map(FactText.phraseKey))

    /// The models a heading or a passage names, or nil when it names one the vault doesn't list,
    /// so nobody can say which it is for. The series' own name is no model.
    static func models(named text: String, in models: FactModelList) -> [FactModelList.Model]? {
        var found: [FactModelList.Model] = []
        for token in VaultModelIndex.modelLikeTokens(in: text) where !models.namesSeries(token) {
            guard let model = models.model(spelled: token) else { return nil }
            if !found.contains(model) { found.append(model) }
        }
        return found
    }

    /// What may be read for `unit`, best first, or that the unit has to be known first: the best of
    /// them is for certain models.
    enum Candidates: Equatable {
        case sources([Source])
        case needsModel
    }

    /// Cards and passages in turn. One that is for other models is left out, and so is one that
    /// names a model the vault doesn't list. `unit` is the one model it can be for, when certain.
    ///
    /// With `vocabulary`, a passage that is a card by itself is offered as one, with its section in
    /// front and the vault's words written out (Plan MV P2, [[ManualCard.card(from:vocabulary:)]]).
    /// Any other stays a passage.
    static func candidates(cards: [ManualCard], passages: [VaultRetriever.Passage], unit: FactModelList.Model?,
                           models list: FactModelList, vocabulary: FactVocabulary? = nil) -> Candidates {
        func offered(_ passage: VaultRetriever.Passage) -> Source {
            guard let vocabulary, let whole = ManualCard.card(from: passage, vocabulary: vocabulary) else {
                return .passage(passage)
            }
            return .card(whole)
        }
        var sources: [Source] = []
        for index in 0..<max(cards.count, passages.count) {
            if index < cards.count { sources.append(.card(cards[index])) }
            if index < passages.count { sources.append(offered(passages[index])) }
        }
        var kept: [Source] = []
        for source in sources {
            // A card's path has every heading over it, and its text says which model it means. A
            // passage, or a card made from one, can be from the middle of a section, so all of it counts.
            let naming = source.hasCutEdges ? source.text : source.heading
            guard let named = models(named: naming, in: list) else { continue }
            if named.isEmpty || unit.map(named.contains) == true {
                kept.append(source)
            } else if unit == nil, kept.isEmpty {
                return .needsModel
            }
        }
        return .sources(kept)
    }

    // MARK: - What it is asked

    struct Prompt: Equatable {
        let system: String
        let message: String
        /// What each id in the message is.
        let sources: [String: Source]
        /// In the order offered, for the nearest place.
        let order: [String]
        let safetyCards: [ManualCard]
        /// What `estimatedTokens` gave for it all.
        let tokens: Int
    }

    /// Asks for one JSON object. The corpus grades readings with these same words.
    static let instructions = """
        You read passages from a service manual and answer only from them. Reply with one JSON \
        object and nothing else: {"found": true, "answer": "<the answer in one sentence>", \
        "passage": "<the id of the passage you used>", "quote": "<the exact words of that passage \
        you relied on>"}. If the passages do not answer the question, reply {"found": false, \
        "answer": "", "passage": "", "quote": ""}. Never answer from memory.
        """

    /// The prompt for a question, or nil when it doesn't fit: its rules, every safety card that goes
    /// with it and at least one whole source.
    ///
    /// The safety cards are chosen for the question and for everything that could be offered, and
    /// none is ever left out, cut or moved. There is no history to give up, so the last sources go
    /// first, each whole. Neither runtime counts tokens before it generates, so the room is an
    /// estimate made to come out high (`estimatedTokens`). If it still comes out low, the runtime
    /// refuses the prompt and nothing is said from it: it can only cut history, and there is none.
    static func prompt(question: String, sources: [Source], book: ManualFactBook, rules: [String], unit: String?,
                       budgetTokens: Int) -> Prompt? {
        let safety = SafetyCards.cards(for: ([question] + sources.map(\.text)).joined(separator: ". "),
                                       in: book.safetyCards, vocabulary: book.vocabulary)
        var system = [instructions]
        if !rules.isEmpty { system.append("The vault's rules:\n" + rules.map { "- " + $0 }.joined(separator: "\n")) }
        if let unit { system.append("The unit on the job: " + unit) }
        if !safety.isEmpty {
            system.append("Safety notes. Nothing you answer may go against them:\n\n"
                          + safety.map(\.text).joined(separator: "\n\n"))
        }
        system.append(PromptInjectionPolicy.onDeviceSystemPromptPolicy)
        let instructionText = system.joined(separator: "\n\n")

        func message(_ passages: [ManualPassageFitter.Passage]) -> String {
            let text = passages.map { "Passage \($0.id):\n\($0.text)" }.joined(separator: "\n\n")
            // A manual's words are data, as they are when a tool hands them over.
            return PromptInjectionPolicy.wrap(toolName: "manual_lookup", content: "Passages:\n\n" + text)
                + "\n\nQuestion: " + question
        }
        let offered = sources.enumerated().map {
            ManualPassageFitter.Passage(id: "p\($0.offset + 1)", text: $0.element.text, keepsWhole: true)
        }
        let fit = ManualPassageFitter.fit(offered, budget: budgetTokens) {
            estimatedTokens(instructionText) + estimatedTokens(message($0)) + templateTokens
        }
        guard !fit.passages.isEmpty else { return nil }
        let ids = fit.passages.map(\.id)
        return Prompt(system: instructionText, message: message(fit.passages),
                      sources: Dictionary(uniqueKeysWithValues: zip(ids, sources)), order: ids,
                      safetyCards: safety, tokens: fit.tokens)
    }

    /// A token for every three bytes, rounded up. English runs at about four characters a token,
    /// and numbers, symbols and other scripts at fewer characters and more bytes.
    static func estimatedTokens(_ text: String) -> Int { (text.utf8.count + 2) / 3 }

    /// For the model's own turn marks.
    private static let templateTokens = 64

    // MARK: - What it answered

    struct Answer: Equatable {
        let text: String
        let source: Source
    }

    /// The answer, when it may be said.
    static func answer(in reply: String, to question: String, prompt: Prompt, book: ManualFactBook,
                       unit: FactModelList.Model?) -> Answer? {
        guard let reading = parse(reply),
              ManualReadingCheck.check(reading, passages: prompt.sources.mapValues(\.text)).isAccepted,
              let source = prompt.sources[reading.passage] ?? prompt.sources[ManualReadingCheck.passageID(reading.passage)]
        else { return nil }
        let answer = reading.answer.trimmingCharacters(in: .whitespacesAndNewlines)
        // Plain words, on one line, and nothing that says something was or will be done.
        let classified = LocalOutputPolicy.classify(answer)
        guard answer.count <= maximumAnswer, !answer.contains(where: \.isNewline),
              classified.kind == .prose, classified.text == answer,
              LocalToolLoop.unbackedClaim(in: answer, executed: []) == nil,
              !LocalToolLoop.unbackedPromise(in: answer, executed: []) else { return nil }
        guard says(answer, only: reading.quote, of: source),
              agrees(answer, question: question, quote: reading.quote, source: source, book: book, unit: unit) else {
            return nil
        }
        return Answer(text: FactText.sentence(answer), source: source)
    }

    private static let maximumAnswer = 400

    /// Whether the answer gives no number, unit or limit but the quote's, says nothing in words its
    /// sentences don't have, and leaves out none of the limits round it. The quote has to be the
    /// source's own words in one run. The whole sentence it is from counts for limits, as does what
    /// introduces a list: "Do not adjust the regulator" must not be quoted as "adjust the
    /// regulator".
    static func says(_ answer: String, only quote: String, of source: Source) -> Bool {
        let said = ManualReadingCheck.normalised(answer), quoted = ManualReadingCheck.normalised(quote)
        guard !quoted.isEmpty, let round = context(of: quoted, in: source) else { return false }
        let numbers = Set(ManualReadingCheck.numbers(in: quoted))
        guard ManualReadingCheck.numbers(in: said).allSatisfy(numbers.contains) else { return false }
        let quantities = ManualReadingCheck.quantities(in: quoted)
        guard ManualReadingCheck.quantities(in: said).allSatisfy(quantities.contains) else { return false }
        let quotedWords = Set(wordList(quoted))
        guard wordList(said).allSatisfy({ !LocalToolLoop.numberWords.contains($0) || quotedWords.contains($0) }) else {
            return false
        }
        // So an answer can't be about something its quote isn't. "Yes" and "safe" have to be printed.
        let printed = Set(FactText.turnWords(round + " " + source.heading).map(\.key)).union(joiningWords)
        guard FactText.turnWords(answer).allSatisfy({ word in
            // A plain number was checked above. A code or a part is a word like any other.
            printed.contains(word.key) || word.raw.allSatisfy { $0.isNumber || ".,".contains($0) }
        }) else { return false }
        // "Never do these" over a list is as much a part of it as a line above it.
        let heading = limits(in: ManualReadingCheck.normalised(source.heading)).intersection(["no"])
        return limits(in: said) == limits(in: round).union(heading)
    }

    /// How a list item begins.
    private static let listMark = #"(?:[-*\x{2022}]|\d{1,2}[.)])\s+\p{L}"#

    /// Everything that could limit what `quoted` says: its sentences, and the line before a list it
    /// is in. Nil when the quote isn't there, or when what comes before or after it was cut off.
    private static func context(of quoted: String, in source: Source) -> String? {
        // Said twice, nobody can tell which of them it is from, and one may have a limit.
        guard ManualReadingCheck.normalised(source.body).components(separatedBy: quoted).count == 2 else { return nil }
        let blocks = source.body
            .replacingOccurrences(of: #"\n\s*(?="# + listMark + ")", with: "\u{1F}", options: .regularExpression)
            .components(separatedBy: "\u{1F}")
        func isItem(_ block: String) -> Bool {
            block.range(of: #"^\s*"# + listMark, options: .regularExpression) != nil
        }
        for (index, block) in blocks.enumerated() {
            guard let found = sentences(holding: quoted, in: block) else { continue }
            if source.hasCutEdges {
                // A passage, and a card made from one, starts and ends wherever the chunker cut the page.
                let isCutBefore = index == 0 && found.isFirst && block.first { $0.isLetter }?.isUppercase != true
                guard !isCutBefore, !isItem(block) || index > 0, ".!?".contains(found.text.last ?? " ") else { return nil }
            }
            // What comes before the first item, and anything later that introduces more.
            let intros = blocks[..<index].enumerated().filter { number, earlier in
                (number == 0 && !isItem(earlier)) || ManualFactBook.introducesList(earlier)
            }
            return (intros.map { ManualReadingCheck.normalised($0.element) } + [found.text]).joined(separator: " ")
        }
        return nil
    }

    /// The sentences of `block` that hold `quoted`, normalised as it is, and whether they are its
    /// first. Nil when none do, or when the quote begins or ends inside a word or a number.
    ///
    /// Sentences end where [[ManualPassageFitter]] would cut one. Anything doubtful isn't an end
    /// there, and a missed end only takes in more limits.
    private static func sentences(holding quoted: String, in block: String) -> (text: String, isFirst: Bool)? {
        let ends = [block.startIndex] + ManualPassageFitter.sentenceEnds(in: block) + [block.endIndex]
        let pieces = zip(ends, ends.dropFirst()).map { ManualReadingCheck.normalised(String(block[$0..<$1])) }
            .filter { !$0.isEmpty }
        let text = pieces.joined(separator: " ")
        guard let found = text.range(of: quoted) else { return nil }
        func isWord(_ character: Character?) -> Bool { character.map { $0.isLetter || $0.isNumber } == true }
        let before = found.lowerBound > text.startIndex ? text[text.index(before: found.lowerBound)] : nil
        let after = found.upperBound < text.endIndex ? text[found.upperBound] : nil
        guard !(isWord(before) && isWord(quoted.first)), !(isWord(after) && isWord(quoted.last)),
              before != ".", !(after == "." && isDigit(text, after: found.upperBound)) else { return nil }

        var holding: [Int] = []
        var start = text.startIndex
        for (index, piece) in pieces.enumerated() {
            let end = text.index(start, offsetBy: piece.count)
            if start < found.upperBound, found.lowerBound < end { holding.append(index) }
            start = end < text.endIndex ? text.index(after: end) : end
        }
        guard let first = holding.first, let last = holding.last else { return nil }
        return (pieces[first...last].joined(separator: " "), first == 0)
    }

    private static func isDigit(_ text: String, after index: String.Index) -> Bool {
        let next = text.index(after: index)
        return next < text.endIndex && text[next].isNumber
    }

    private static func wordList(_ text: String) -> [String] {
        text.replacingOccurrences(of: "'", with: "").split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init)
    }

    /// The only words an answer may add: none of them says anything by itself.
    private static let joiningWords: Set<String> = Set([
        "a", "an", "the", "it", "its", "this", "that", "these", "those", "is", "are", "was", "be", "of", "on", "in", "at",
        "to", "for", "by", "from", "and", "as", "you", "your",
    ].map(FactText.phraseKey))

    /// The words that turn a sentence round or limit it. Every way of saying no is one.
    private static func limits(in text: String) -> Set<String> {
        Set(wordList(text).compactMap { limitWords[$0] })
    }

    private static let limitWords: [String: String] = {
        var words: [String: String] = [:]
        let groups: [String: [String]] = [
            "no": ["no", "not", "never", "none", "cannot", "cant", "dont", "doesnt", "isnt", "arent", "wont", "mustnt",
                   "shouldnt", "without", "nor", "neither", "didnt", "wasnt", "couldnt", "wouldnt", "avoid"],
            "only": ["only", "solely"], "unless": ["unless", "except", "excluding", "other"],
            "before": ["before", "until"], "after": ["after", "once"], "if": ["if", "when"],
            "above": ["above", "over", "exceed", "exceeds", "more", "greater", "higher"],
            "below": ["below", "under", "less", "lower"],
            "minimum": ["minimum", "least", "min"], "maximum": ["maximum", "most", "max"],
        ]
        for (meaning, spellings) in groups {
            for spelling in spellings { words[spelling] = meaning }
        }
        return words
    }()

    /// Whether the answer, what it is from and the question are about the same thing: no condition
    /// or model in the answer that isn't in the quote or its heading, and none in the question that
    /// is another there.
    private static func agrees(_ answer: String, question: String, quote: String, source: Source,
                               book: ManualFactBook, unit: FactModelList.Model?) -> Bool {
        func hear(_ text: String) -> FactGrounding.Heard {
            FactGrounding.hear(text, vocabulary: book.vocabulary, models: book.models)
        }
        let printed = hear(source.heading + ". " + quote)
        let said = hear(answer), asked = hear(question)
        guard said.quantities.allSatisfy(printed.quantities.contains),
              said.models.allSatisfy({ printed.models.contains($0) || $0 == unit }) else { return false }
        for (name, values) in said.values where !values.isSubset(of: printed.values[name, default: []]) { return false }
        for (name, values) in asked.values {
            if let held = printed.values[name], !held.isSubset(of: values) { return false }
        }
        // A number for another quantity isn't an answer.
        if !asked.quantities.isEmpty, !ManualReadingCheck.numbers(in: answer).isEmpty,
           Set(asked.quantities).isDisjoint(with: printed.quantities) { return false }
        return asked.models.allSatisfy { printed.models.isEmpty || printed.models.contains($0) }
    }

    /// The reading in a reply: the first JSON object in it, whatever is round it, or nil when there
    /// is none that says whether it found anything. Read as the corpus reads it.
    static func parse(_ reply: String) -> ManualReading? {
        var spoken = reply
        // Thinking before the reply is not the reply.
        if let thought = spoken.range(of: "</think>", options: .backwards) {
            spoken = String(spoken[thought.upperBound...])
        }
        guard let open = spoken.firstIndex(of: "{"), let close = spoken.lastIndex(of: "}"), open < close else {
            return nil
        }
        guard let object = try? JSONSerialization.jsonObject(with: Data(spoken[open...close].utf8)) as? [String: Any],
              let found = (object["found"] as? Bool) ?? (object["found"] as? String).flatMap(Bool.init) else {
            return nil
        }
        func text(_ key: String) -> String { (object[key] as? String) ?? (object[key].map { "\($0)" } ?? "") }
        return ManualReading(found: found, answer: text("answer"), passage: text("passage"), quote: text("quote"))
    }

    // MARK: - What is said

    /// An accepted answer as it is said: the answer, where it is from, then every safety card that
    /// goes with the question, the answer and its source.
    static func reply(_ answer: Answer, to question: String, book: ManualFactBook) -> ManualReply {
        let touched = [question, answer.text, answer.source.text].joined(separator: ". ")
        let safety = SafetyCards.cards(for: touched, in: book.safetyCards, vocabulary: book.vocabulary)
        return .joined([ManualReply(answer.text), ManualReply(FactText.sentence(answer.source.place(book.vocabulary))),
                        book.notes(safety)], separator: " ")
    }

    /// What is said when there's no answer, with the nearest place to one.
    static func declined(nearest: Source?, vocabulary: FactVocabulary) -> String {
        "I can't find that in this job's manuals."
            + (nearest.map { " The nearest place is \($0.place(vocabulary))." } ?? "")
    }

    /// What is said when the safety notes and the manual's text don't fit the model.
    static let doesNotFit = "That needs more of the manual and its safety notes than the model on this phone can read "
        + "at once, so I haven't answered it. Ask again with a cloud model, or look in the manual."
}
