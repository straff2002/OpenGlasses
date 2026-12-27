import Foundation

/// A command with a gap in it for whatever the wearer names: "hint me about …" (Plan OV). The gap is
/// written "…", with words before it, after it or both, since the verb comes last in Japanese, Korean
/// and Urdu. A word written against the gap is part of the word said there: Korean "…에 대해",
/// Italian "sull'…". Pure.
///
/// Like the other features' commands it has to be everything that was said, bar the words a row
/// allows before and after. What was named comes back as the recogniser wrote it, case and hyphens
/// kept.
enum PhraseGap {

    static let mark: Character = "…"

    /// Words of what was said, or characters in a script without spaces, each with its place.
    private struct Word {
        let units: [String]
        let place: Range<String.Index>
    }

    /// What `text` says in the gap of the phrase that leaves the least there, so "…についてのヒント" is
    /// preferred to "…のヒント". One of `articles` is taken off the front of it.
    static func filling(of phrases: [String], in text: String, before: [String], after: [String],
                        articles: [String], unspaced: Bool) -> String? {
        let said = Said(text: text, before: before, after: after, unspaced: unspaced)
        return phrases
            .compactMap { said.filling(of: $0, articles: articles) }
            .min { $0.count < $1.count }
            .flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Everything the phrases leave in their gaps, the shortest first.
    static func fillings(of phrases: [String], in text: String, before: [String], after: [String],
                         articles: [String], unspaced: Bool) -> [String] {
        let said = Said(text: text, before: before, after: after, unspaced: unspaced)
        return phrases
            .compactMap { said.filling(of: $0, articles: articles) }
            .filter { !$0.isEmpty }
            .sorted { $0.count < $1.count }
    }

    private struct Said {
        let text: String
        let unspaced: Bool
        let words: [Word]
        /// Where a command may begin: at the front, or after nothing but the words allowed before it.
        private var starts: [Int] = []
        private let after: [[String]]

        init(text: String, before: [String], after: [String], unspaced: Bool) {
            self.text = text
            self.unspaced = unspaced
            let places = unspaced
                ? text.indices.map { $0..<text.index(after: $0) }
                : text.split(whereSeparator: \.isWhitespace).map { $0.startIndex..<$0.endIndex }
            words = places.compactMap { place in
                let units = PhraseMatcher.units(String(text[place]), unspaced: unspaced)
                return units.isEmpty ? nil : Word(units: units, place: place)
            }
            self.after = after.map { PhraseMatcher.units($0, unspaced: unspaced) }
            let before = before.map { PhraseMatcher.units($0, unspaced: unspaced) }
            var reached: Set<Int> = [0]
            for index in words.indices where reached.contains(index) {
                starts.append(index)
                reached.formUnion(before.compactMap { match($0, at: index) })
            }
        }

        func filling(of phrase: String, articles: [String]) -> String? {
            let parts = phrase.split(separator: PhraseGap.mark, omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 2 else { return nil }
            let head = side(parts[0], gapFollows: true), tail = side(parts[1], gapFollows: false)
            guard let start = gapStart(head.units), let end = gapEnd(tail, from: start), start < end else { return nil }
            var named = words[start..<end].map { written($0) }
            if let piece = head.attached {
                guard let rest = named[0].droppingPrefix(piece) else { return nil }
                named[0] = rest
            }
            if let piece = tail.attached {
                guard let rest = named[named.count - 1].droppingSuffix(piece) else { return nil }
                named[named.count - 1] = rest
            }
            if unspaced {
                return String(text[words[start].place.lowerBound..<words[end - 1].place.upperBound])
            }
            if articles.contains(where: { $0 == named[0].lowercased() }) { named.removeFirst() }
            return named.joined(separator: " ")
        }

        /// The units on one side of the gap, and the piece of a word written against it.
        private func side(_ part: String, gapFollows: Bool) -> (units: [String], attached: String?) {
            var pieces = part.split(separator: " ").map(String.init)
            guard !unspaced, let near = gapFollows ? part.last : part.first, near != " " else {
                return (PhraseMatcher.units(part, unspaced: unspaced), nil)
            }
            let attached = gapFollows ? pieces.removeLast() : pieces.removeFirst()
            return (PhraseMatcher.units(pieces.joined(separator: " "), unspaced: false), attached)
        }

        /// Where the gap starts: after the phrase's own words. With none of its own there, after all
        /// the words allowed before a command.
        private func gapStart(_ head: [String]) -> Int? {
            guard head.isEmpty else { return starts.lazy.compactMap { match(head, at: $0) }.first }
            return starts.last { $0 == 0 || isApart($0) }
        }

        /// Where it ends: before the phrase's own words, with nothing after them but one of `after`.
        private func gapEnd(_ tail: (units: [String], attached: String?), from start: Int) -> Int? {
            guard tail.units.isEmpty, tail.attached == nil else {
                guard start < words.count else { return nil }
                return ((start + 1)...words.count).first { end in
                    guard let last = match(tail.units, at: end) else { return false }
                    if let piece = tail.attached, written(words[end - 1]).droppingSuffix(piece) == nil { return false }
                    let rest = units(last..<words.count)
                    return rest.isEmpty || after.contains(rest)
                }
            }
            return words.indices.first { after.contains(units($0..<words.count)) && isApart($0) } ?? words.count
        }

        /// Whether the word at `index` is written apart from the one before it. Always, between words;
        /// between characters only where there is a comma or a space, so 酒吧 keeps its 吧.
        private func isApart(_ index: Int) -> Bool {
            index > 0 && words[index - 1].place.upperBound < words[index].place.lowerBound
        }

        /// The index after `needle`, when the words from `index` are it.
        private func match(_ needle: [String], at index: Int) -> Int? {
            var index = index, left = needle[...]
            while !left.isEmpty {
                guard index < words.count, left.starts(with: words[index].units) else { return nil }
                left = left.dropFirst(words[index].units.count)
                index += 1
            }
            return index
        }

        private func units(_ range: Range<Int>) -> [String] { words[range].flatMap(\.units) }

        /// A word as it was written, without the punctuation about it.
        private func written(_ word: Word) -> String {
            String(String.UnicodeScalarView(
                text[word.place].replacingOccurrences(of: "\u{2019}", with: "'").unicodeScalars
                    .filter { CharacterSet.alphanumerics.contains($0) || $0 == "'" || $0 == "-" }))
        }
    }
}

private extension String {
    /// The rest of the word, when it starts with `piece` in any case and there is more of it.
    func droppingPrefix(_ piece: String) -> String? {
        count > piece.count && lowercased().hasPrefix(piece) ? String(dropFirst(piece.count)) : nil
    }

    func droppingSuffix(_ piece: String) -> String? {
        count > piece.count && lowercased().hasSuffix(piece) ? String(dropLast(piece.count)) : nil
    }
}
