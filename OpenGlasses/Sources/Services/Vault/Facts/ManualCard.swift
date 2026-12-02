import Foundation

/// One piece of a manual's prose, short enough for a small model to read and whole by itself (Plan
/// MV P0): its headings, then its text with the units and abbreviations written out.
struct ManualCard: Equatable {

    let file: String
    /// Its headings, outermost first, written out: "Service values", "Flame signal".
    let path: [String]
    let body: String
    let citation: FactCitation
    /// For a card made from an imported manual's retrieved chunk (Plan MV P2): that chunk. Its
    /// edges are where the chunker cut the page, so a reader checks it as it checks a passage, and
    /// "show me" opens and marks it. Nil for a card cut from the vault's own text.
    var passage: VaultRetriever.Passage? = nil

    /// What the model reads: the headings on a line, then the text.
    var text: String { path.isEmpty ? body : Self.line(path) + "\n" + body }
    /// The estimate the local path budgets with.
    var tokens: Int { LocalJobContext.estimatedTokens(text) }

    static func line(_ path: [String]) -> String { path.joined(separator: ManualTable.Column.pathSeparator) }

    // What a reader turn holds (decision 6).
    static let maximumTokens = 200
    static let maximumSafetyTokens = 150

    /// Cards a reader turn takes beside its safety cards: two on a 4K window, three on 8K.
    static func count(contextWindow: Int) -> Int { contextWindow >= 8192 ? 3 : 2 }
}

// MARK: - From an imported manual (Plan MV P2)

extension ManualCard {

    /// A retrieved chunk of an imported manual as a card (§5): its section in front, the
    /// vocabulary's expansions applied, and nothing else changed. Nil when the chunk isn't a card by
    /// itself, and then it stays a passage, read as it was:
    /// - it is longer than a card once written out, by the estimate the local path budgets with;
    /// - it runs over a page break, so its place is a range;
    /// - it doesn't start at a capital letter, so it may start in a sentence or a list (a list mark
    ///   or a number first is a list item, whose list may be introduced before it);
    /// - it doesn't end at a full stop, a question or an exclamation mark;
    /// - it holds an ellipsis, as a cut does;
    /// - it isn't a manual's prose.
    static func card(from passage: VaultRetriever.Passage, vocabulary: FactVocabulary) -> ManualCard? {
        guard passage.source == .manual, passage.kind == .prose, passage.pageBreaks.isEmpty else { return nil }
        let trimmed = passage.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = vocabulary.spelledOut(trimmed)
        guard let first = body.first, first.isUppercase, let last = body.last, ".!?".contains(last),
              !body.contains("\u{2026}") else { return nil }
        let section = passage.section?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let path = section.isEmpty ? [] : [vocabulary.spelledOut(section)]
        let printed = passage.printedPage.map { String($0) }
        let page = printed ?? passage.page.map { String($0) }
        let place = FactCitation.Reference(table: nil, book: passage.documentName, page: page,
                                           isPDFPage: printed == nil && page != nil,
                                           documentId: passage.documentId, physicalPage: passage.page)
        let citation = FactCitation(references: [place], source: passage.documentName, heading: section)
        let made = ManualCard(file: passage.documentName, path: path, body: body, citation: citation, passage: passage)
        guard made.tokens <= maximumTokens else { return nil }
        return made
    }
}

/// Cuts a core file's prose into [[ManualCard]]s (Plan MV P0). Pure.
///
/// A card never crosses a heading and no two overlap. It is cut between list items and paragraphs,
/// and inside one only when it is longer than a card by itself, between its sentences: "They are
/// factory set" must not be read without "Do not adjust" before it. A sentence too long for a card is cut at a semicolon, then a comma, then a space, with an ellipsis
/// either side of the cut so neither piece reads as the whole. Tables aren't in cards: their values
/// are facts ([[FactReader]]). A table that couldn't be read as one is prose, so nothing is lost.
enum CardBuilder {

    /// Four characters a token, as `LocalJobContext.estimatedTokens` counts them.
    private static let charactersPerToken = 4
    /// Text always left room for, whatever the headings take.
    private static let minimumBody = 200

    static func cards(in files: [(filename: String, contents: String)], vocabulary: FactVocabulary,
                      models: FactModelList, maximumTokens: Int = ManualCard.maximumTokens) -> [ManualCard] {
        files.flatMap { file in
            CoreMarkdown.sections(in: file.contents).flatMap {
                cards(in: $0, file: file.filename, vocabulary: vocabulary, models: models, maximumTokens: maximumTokens)
            }
        }
    }

    private struct Piece {
        let text: String
        /// A list item or a paragraph begins here.
        let startsLine: Bool
    }

    private static func cards(in section: CoreMarkdown.Section, file: String, vocabulary: FactVocabulary,
                              models: FactModelList, maximumTokens: Int) -> [ManualCard] {
        let most = maximumTokens * charactersPerToken
        var path = section.headings.enumerated().map { index, heading in
            vocabulary.spelledOut(title(of: heading, isOutermost: index == 0, models: models))
        }
        // Headings too long to leave room for text: the nearest one says the most.
        while path.count > 1, most - ManualCard.line(path).count - 1 < minimumBody { path.removeFirst() }
        if let only = path.first, path.count == 1, most - only.count - 1 < minimumBody {
            path = [String(only.prefix(max(0, most - minimumBody - 2))) + "\u{2026}"]
        }
        let room = most - (path.isEmpty ? 0 : ManualCard.line(path).count + 1)
        guard room > 0 else { return [] }

        let cited = section.headings.reversed().lazy.map { CoreCitation.read($0).references }.first { !$0.isEmpty }
        let citation = FactCitation(references: cited ?? [], source: file,
                                    heading: section.headings.last.map { CoreCitation.read($0).title } ?? "")
        var bodies: [String] = []
        var body = ""
        for piece in pieces(section.prose, room: room, vocabulary: vocabulary) {
            let joined = body.isEmpty ? piece.text : body + (piece.startsLine ? "\n" : " ") + piece.text
            if joined.count <= room {
                body = joined
            } else {
                bodies.append(body)
                body = piece.text
            }
        }
        if !body.isEmpty { bodies.append(body) }
        return bodies.map { ManualCard(file: file, path: path, body: $0, citation: citation) }
    }

    /// A heading as a card's path has it: without its references, and the file's own heading
    /// without what follows its dash, unless that names one model rather than the series.
    private static func title(of heading: String, isOutermost: Bool, models: FactModelList) -> String {
        let title = CoreCitation.read(heading).title
        guard isOutermost, let dash = title.range(of: " \u{2014} ") else { return title }
        let rest = String(title[dash.upperBound...])
        let namesModel = VaultModelIndex.modelLikeTokens(in: rest).contains { !models.namesSeries($0) }
        return namesModel ? title : String(title[..<dash.lowerBound])
    }

    // MARK: - Cutting

    private static let listItem = try! NSRegularExpression(pattern: #"^(?:[-*+]\s+|\d{1,2}[.)]\s+)\S"#)

    /// The prose as list items and paragraphs, written out: each whole when it fits a card, else
    /// its sentences. A line that continues one is part of it.
    private static func pieces(_ lines: [String], room: Int, vocabulary: FactVocabulary) -> [Piece] {
        var blocks: [String] = []
        var isOpen = false
        for line in lines {
            let isItem = listItem.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil
            if line.isEmpty {
                isOpen = false
            } else if isOpen, !isItem, !line.hasPrefix("|") {
                blocks[blocks.count - 1] += " " + line
            } else {
                blocks.append(line)
                isOpen = true
            }
        }
        return blocks.flatMap { block -> [Piece] in
            let text = vocabulary.spelledOut(block)
            if text.count <= room { return [Piece(text: text, startsLine: true)] }
            return sentences(text).enumerated().flatMap { offset, sentence in
                fitted(Piece(text: sentence, startsLine: offset == 0), to: room)
            }
        }
    }

    /// A sentence ends at a full stop, a question or an exclamation mark, then a space and a
    /// capital. A digit after one isn't taken for a new sentence, since "No. 4 screw" isn't two.
    private static let sentenceEnd = try! NSRegularExpression(pattern: #"(?<=[.!?][)"”]?)\s+(?=["“(]?\p{Lu})"#)

    static func sentences(_ text: String) -> [String] {
        let ns = text as NSString
        var out: [String] = []
        var start = 0
        for match in sentenceEnd.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            out.append(ns.substring(with: NSRange(location: start, length: match.range.location - start)))
            start = NSMaxRange(match.range)
        }
        out.append(ns.substring(from: start))
        return out.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    private static func fitted(_ piece: Piece, to room: Int) -> [Piece] {
        guard piece.text.count > room else { return [piece] }
        var out: [Piece] = []
        var rest = piece.text
        while rest.count > room {
            // Room for the ellipses the two sides of the cut get.
            let head = rest.prefix(max(1, room - 2))
            let cut = ["; ", ", ", " "].lazy.compactMap { head.range(of: $0, options: .backwards) }
                .first { $0.upperBound > head.startIndex }?.upperBound ?? head.endIndex
            out.append(Piece(text: rest[..<cut].trimmingCharacters(in: .whitespaces) + "\u{2026}",
                             startsLine: out.isEmpty && piece.startsLine))
            rest = "\u{2026}" + rest[cut...].trimmingCharacters(in: .whitespaces)
        }
        out.append(Piece(text: rest, startsLine: false))
        return out
    }
}

/// The safety cards that go with a card or a fact (Plan MV P0): the hazards its words touch, and
/// the safety sections whose headings name one of them. Pure.
///
/// **Gas brings every card** (owner, 2026-12-01; `hazardsBringingEveryCard`): each card of each
/// section whose heading names it, in the file's order, however little it shares with the text. The
/// caller makes room for them and never drops one. Any other hazard's section is often longer than
/// one card, so its one card is the one that shares the most words with the text, the earlier on a
/// tie. Where the hazard named most isn't gas, its card comes as well as the gas ones. The
/// manifest's safety rules stay in every prompt, as they do today.
enum SafetyCards {

    /// The cards of the vault's safety files: those the prompt builder never leaves out, with
    /// "safety" in the name.
    static func cards(in files: [(filename: String, contents: String)], vocabulary: FactVocabulary,
                      models: FactModelList) -> [ManualCard] {
        CardBuilder.cards(in: files.filter { $0.filename.lowercased().contains("safety") }, vocabulary: vocabulary,
                          models: models, maximumTokens: ManualCard.maximumSafetyTokens)
    }

    /// The cards for `text`: none when it touches no hazard, or when no section's heading names one
    /// it touches.
    static func cards(for text: String, in cards: [ManualCard], vocabulary: FactVocabulary) -> [ManualCard] {
        let whole = vocabulary.hazards(in: text).filter(vocabulary.hazardsBringingEveryCard.contains)
        var chosen = cards.filter { card in whole.contains { names($0, card, vocabulary) } }
        if let closest = closestCard(for: text, in: cards, vocabulary: vocabulary), !chosen.contains(closest) {
            chosen.append(closest)
        }
        return chosen
    }

    /// Whether the heading of the card's section names `hazard`.
    private static func names(_ hazard: String, _ card: ManualCard, _ vocabulary: FactVocabulary) -> Bool {
        card.path.last.map { vocabulary.hazards(in: $0).contains(hazard) } == true
    }

    /// The closest card of the hazard `text` names most that has a section.
    private static func closestCard(for text: String, in cards: [ManualCard],
                                    vocabulary: FactVocabulary) -> ManualCard? {
        let words = significant(text)
        for hazard in vocabulary.hazards(in: text) {
            let named = cards.filter { names(hazard, $0, vocabulary) }
            let scored = named.map { card in (card, significant(card.body).intersection(words).count) }
            guard let best = scored.map(\.1).max() else { continue }
            return scored.first { $0.1 == best }?.0
        }
        return nil
    }

    /// The words worth comparing: none of the short ones every sentence has.
    private static func significant(_ text: String) -> Set<String> {
        Set(FactText.turnWords(text).map(\.key).filter { $0.count > 3 })
    }

    /// The cards for a fact: for what it is of, what that depends on, its unit and its headings.
    static func cards(for fact: ManualFact, in cards: [ManualCard], vocabulary: FactVocabulary) -> [ManualCard] {
        var words = [fact.quantity] + fact.conditions.map(\.value) + fact.row + fact.column + [fact.citation.heading]
        if let unit = fact.unit { words.append(vocabulary.spokenUnit(unit, after: "")) }
        if case .entries(let entries) = fact.value { words += entries.map(\.text) }
        return self.cards(for: words.joined(separator: ". "), in: cards, vocabulary: vocabulary)
    }
}
