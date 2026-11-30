import Foundation

/// Which line of the van somebody means (Plan IH §2).
///
/// Deducting is the easy direction — what was said only has to match one of the lines on this van
/// — and this is what makes it easy. In order:
///
/// 1. a scanned code already attached to a line;
/// 2. the part number exactly, then the vault's supersession in both directions, then the number
///    spelled with other separators: "NMD90 14/2" is NMD90-14-2, and "72 W 34" is 72W34. The
///    groups of letters and digits must be the same ones in the same order;
/// 3. the words of the description: every word said is one of the line's, however its letters and
///    digits are spaced ("NMD 90" is "NMD90"). A number the recogniser broke up ("2 50" for "250",
///    "1 200" for "1200") is tried put back together as well as the way it was heard, and either
///    way is a match word for word. A part number given beside the description that is only part
///    of a line's name ("NMD90" with "14/2") narrows the search rather than ruling the line out;
/// 4. for a line counted by length, its whole name or number said with only a word for what is
///    sold that way: "NMD90 14/2 wire";
/// 5. failing that, a near miss: every word said but one is the line's, at least two of them are,
///    and the one left over sounds like a word of the line the technician did not say — the
///    recogniser heard a brand as the common word it sounds like. Never a number: a different
///    number is a different part.
///
/// Several candidates are handed back to be asked about, and near misses always are, however
/// many there are. It never picks one. `suggestions` looks wider, for an answer that would
/// otherwise be "none": what it finds is only ever asked about.
///
/// Pure over the lines and a parts index, so it runs headless with no store around it.
struct VanStockMatcher {

    enum Match: Equatable {
        case one(VanStockItem)
        /// More than one line fits. The technician is asked which.
        case several([VanStockItem])
        /// Nothing fits word for word, but these lines would if one misheard word were what it
        /// sounds like. Asked about, never acted on: a build-728 tester's request for a line by its
        /// brand was heard with the brand as an everyday word and was answered "none on the van"
        /// while 22 packs were on it.
        case near([VanStockItem])
        case none
    }

    let items: [VanStockItem]
    /// The vault's parts table, for superseded numbers. Empty when there is no vault to ask.
    var partsIndex = VaultPartsIndex(files: [])

    func match(number: String? = nil, description: String? = nil, code: String? = nil) -> Match {
        if let code = code?.trimmingCharacters(in: .whitespacesAndNewlines), !code.isEmpty,
           let item = items.first(where: { $0.codes.contains(code) }) {
            return .one(item)
        }

        let wanted = number.map(VaultPartsIndex.normalise).flatMap { $0.isEmpty ? nil : $0 }
        if let wanted {
            let exact = items.filter { $0.number == wanted }
            if let found = Self.result(exact) { return found }
            if let found = Self.result(superseded(wanted)) { return found }
        }
        if let number, let found = Self.result(respelled(number)) { return found }

        // The words. With no description, what was given as a number is tried as words, because
        // "45/5 capacitor" arrives in whichever argument the model chose.
        let said = description?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let given = number?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let heard = Self.readings(said.isEmpty ? given : said)
        guard !heard.isEmpty else { return .none }
        let lines = items.map(LineWords.init)

        // Both fields given, and the number is part of some lines' names: one name in two fields.
        var whole = heard
        if !said.isEmpty, !given.isEmpty {
            let named = lines.filter { line in
                !Self.conflicts(given, with: line) && Self.readings(given).contains(where: line.holds)
            }
            if let found = Self.result(named.filter { line in heard.contains(where: line.holds) }.map(\.item)) {
                return found
            }
            whole += Self.readings("\(given) \(said)")
        }

        // A different number is a different part, however alike the descriptions are.
        let eligible = said.isEmpty ? lines : lines.filter { !Self.conflicts(given, with: $0) }
        let described = eligible.filter { line in heard.contains(where: line.holds) }.map(\.item)
        if let found = Self.result(described) { return found }

        let byLength = eligible.filter { line in whole.contains(where: line.isNamedByLength) }.map(\.item)
        if let found = Self.result(byLength) { return found }

        let near = eligible.filter { line in heard.contains { Self.isNearMiss($0, of: line) } }.map(\.item)
        return near.isEmpty ? .none : .near(near)
    }

    /// The lines to ask about before saying there is none, once `match` has found nothing. Never
    /// a match, and never acted on:
    ///
    /// - every size and number said is the line's, and so is a word of its name, with at most
    ///   two plain words over ("NMD90 14/2 house cable"). With none over, it is a line `match`
    ///   passed by because what was given as its part number is in its description only;
    /// - or the letters and digits run together are the line's name or number, or the start of it
    ///   ("NMD 9014 2", "NMD 9014"): the recogniser moved the gap.
    ///
    /// A number said that no line has is still a different part, so "NMD90 12/2" suggests nothing.
    func suggestions(number: String? = nil, description: String? = nil) -> [VanStockItem] {
        let given = number?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let said = description?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let readings = Self.readings("\(given) \(said)")
        let joined = readings.map { $0.joined() }
        return items.map(LineWords.init).filter { line in
            readings.contains(where: line.isAlmostNamed) || joined.contains(where: line.runsTogether)
        }.map(\.item)
    }

    /// Lines whose number is the one given but for how it is punctuated or spaced.
    func respelled(_ number: String) -> [VanStockItem] {
        let atoms = Self.runs(Self.spokenCableSize(number)).flatMap { Self.atoms($0.run) }
        guard atoms.count > 1 else { return [] }
        return items.filter { item in
            item.number.map { Self.runs($0).flatMap { run in Self.atoms(run.run) } } == atoms
        }
    }

    /// Whether what was given as a part number is some other part's: the line has a number, and
    /// what was given is neither words nor part of that number.
    private static func conflicts(_ given: String, with line: LineWords) -> Bool {
        guard !given.isEmpty, let own = line.item.number else { return false }
        guard !given.contains(where: \.isWhitespace), given.contains(where: \.isNumber) else {
            // Words where a number goes rule nothing out, unless a size among them is not the line's.
            return !readings(given).contains { reading in
                zip(reading, line.covered(reading)).allSatisfy { $0.1 || !$0.0.contains(where: \.isNumber) }
            }
        }
        let numberOnly = LineWords(text: [own], item: line.item)
        return !readings(given).contains(where: numberOnly.holds)
    }

    /// Lines the vault says are the same part under another number: the number printed on the old
    /// component finds the stock of its replacement, and the new number finds old stock.
    private func superseded(_ wanted: String) -> [VanStockItem] {
        let replacement = partsIndex.part(number: wanted).map { VaultPartsIndex.normalise($0.number) }
        return items.filter { item in
            guard let own = item.number, own != wanted else { return false }
            if own == replacement { return true }
            return partsIndex.part(number: own).map { VaultPartsIndex.normalise($0.number) } == wanted
        }
    }

    private static func result(_ found: [VanStockItem]) -> Match? {
        switch found.count {
        case 0: return nil
        case 1: return .one(found[0])
        default: return .several(found)
        }
    }

    // MARK: - Words

    /// Words that say nothing about which part is meant.
    private static let filler: Set<String> = [
        "a", "an", "the", "of", "for", "my", "some", "any", "part", "number", "one", "ones", "and",
    ]

    /// Lowercased letter-and-digit runs, plural "s" dropped, filler removed. "45/5 capacitors" and
    /// "Capacitor, dual run, 45/5 µF" share `45`, `5` and `capacitor`.
    static func tokens(_ text: String) -> Set<String> {
        Set(words(runs(text).map(\.run)))
    }

    /// The same words in the order they were said.
    private static func words(_ runs: [String]) -> [String] {
        runs.compactMap { run in
            let word = run.count > 3 && run.hasSuffix("s") && !run.hasSuffix("ss") ? String(run.dropLast()) : run
            return filler.contains(word) ? nil : word
        }
    }

    /// A run cut where letters meet digits: "nmd90" is `nmd`, `90`.
    private static func atoms(_ run: String) -> [String] {
        var found: [String] = []
        for character in run {
            if let last = found.last?.last, last.isNumber == character.isNumber {
                found[found.count - 1].append(character)
            } else {
                found.append(String(character))
            }
        }
        return found
    }

    /// Cable sizes as suppliers print them: the C of "14/2C" counts conductors, and nobody says
    /// it. Only after a slash between two numbers, so "62-2C" keeps its letter.
    private static func sized(_ runs: [(run: String, gap: String)]) -> [(run: String, gap: String)] {
        runs.enumerated().map { offset, entry in
            guard offset > 0, entry.gap == "/", runs[offset - 1].run.allSatisfy(\.isNumber),
                  entry.run.count > 1, entry.run.hasSuffix("c"), entry.run.dropLast().allSatisfy(\.isNumber)
            else { return entry }
            return (String(entry.run.dropLast()), entry.gap)
        }
    }

    /// Speech can render the slash in an NMD90 cable size as “x”. Keep other uses of “x” as
    /// dimensions, including the boundaries between spoken numbers.
    private static func spokenCableSize(_ text: String) -> String {
        guard text.range(of: "nmd", options: .caseInsensitive) != nil else { return text }
        return text.replacingOccurrences(
            of: #"\b(nmd[\s-]*90[\s-]*[0-9]{1,2})\s*[x×]\s*([0-9]{1,2})(?=c?\b)"#,
            with: "$1/$2", options: [.regularExpression, .caseInsensitive])
    }

    /// Words for what is sold by length. They say nothing about which part is meant on a line
    /// counted that way, and only there.
    private static let lengthWords: Set<String> = [
        "wire", "cable", "metre", "meter", "m", "foot", "feet", "ft", "length", "stock",
    ]

    /// One line's words, and the ways they can be spelled.
    private struct LineWords {
        let item: VanStockItem
        /// Every word that may be said on its own.
        private let words: Set<String>
        /// The description's and the number's words, each in order.
        private let names: [[String]]
        /// The letters and digits of up to four neighbouring words of one name, so "nmd90" and
        /// "nmd 90" are the same thing said.
        private let spellings: Set<[String]>

        private static let longestSpelling = 4

        init(_ item: VanStockItem) {
            self.init(text: [item.description, item.number ?? ""], item: item, bin: item.bin ?? "")
        }

        init(text: [String], item: VanStockItem, bin: String = "") {
            self.item = item
            names = text.map { VanStockMatcher.words(VanStockMatcher.sized(VanStockMatcher.runs($0)).map(\.run)) }
                .filter { !$0.isEmpty }
            // Where a line is kept is not its size: a bare number in a bin ("Stand 2") is never
            // the 2 of "14/2".
            let place = VanStockMatcher.tokens(bin).filter { !$0.allSatisfy(\.isNumber) }
            words = text.reduce(into: Set(names.flatMap { $0 }).union(place)) {
                $0.formUnion(VanStockMatcher.tokens($1))
            }
            var spellings: Set<[String]> = []
            for name in names {
                for start in name.indices {
                    for end in start..<min(start + Self.longestSpelling, name.count) {
                        spellings.insert(name[start...end].flatMap(VanStockMatcher.atoms))
                    }
                }
            }
            self.spellings = spellings
        }

        /// Which of the words said are the line's.
        func covered(_ said: [String]) -> [Bool] {
            var covered = said.map(words.contains)
            for start in said.indices {
                for end in start..<min(start + Self.longestSpelling, said.count)
                where spellings.contains(said[start...end].flatMap(VanStockMatcher.atoms)) {
                    for index in start...end { covered[index] = true }
                }
            }
            return covered
        }

        /// Every word said is the line's.
        func holds(_ said: [String]) -> Bool { !said.isEmpty && covered(said).allSatisfy { $0 } }

        /// The line is counted by length, and its whole description or number was said, in order,
        /// with nothing else but words for what is sold that way.
        func isNamedByLength(_ said: [String]) -> Bool {
            guard item.unit == .m || item.unit == .ft else { return false }
            let rest = said.filter { !VanStockMatcher.lengthWords.contains($0) }.flatMap(VanStockMatcher.atoms)
            return names.contains { name in
                let own = name.filter { !VanStockMatcher.lengthWords.contains($0) }.flatMap(VanStockMatcher.atoms)
                return own.count > 1 && own == rest
            }
        }

        /// Every number said is the line's, with at least one of them and a word of its name, and
        /// at most two plain words over.
        func isAlmostNamed(_ said: [String]) -> Bool {
            let covered = covered(said)
            let held = zip(said, covered).filter(\.1).map(\.0)
            let over = Set(zip(said, covered).filter { !$0.1 }.map(\.0))
            return over.count <= 2
                && !over.contains { $0.contains(where: \.isNumber) }
                && held.contains { $0.contains(where: \.isNumber) }
                && held.contains { $0.filter(\.isLetter).count >= 2 && !VanStockMatcher.lengthWords.contains($0) }
        }

        /// What was said, run together, is the start of one of the line's names run together, or
        /// all of it with letters after. Five characters at least, letters and digits both.
        func runsTogether(_ said: String) -> Bool {
            func isLong(_ text: String) -> Bool {
                text.count >= 5 && text.contains(where: \.isLetter) && text.contains(where: \.isNumber)
            }
            guard isLong(said) else { return false }
            return names.map { $0.joined() }.contains { name in
                guard isLong(name) else { return false }
                return name.hasPrefix(said) || (said.hasPrefix(name) && !said.dropFirst(name.count).contains(where: \.isNumber))
            }
        }

        /// A word of the line that nobody said, and that sounds like `heard`.
        func hasUnsaidWord(soundingLike heard: String, said: Set<String>) -> Bool {
            words.subtracting(said).contains { word in
                !word.contains(where: \.isNumber) && VanStockMatcher.soundsAlike(heard, word)
            }
        }
    }

    /// Each letter-and-digit run, with what separated it from the run before.
    private static func runs(_ text: String) -> [(run: String, gap: String)] {
        var found: [(run: String, gap: String)] = []
        var current = ""
        var gap = ""
        for character in text.lowercased() {
            if character.isLetter || character.isNumber {
                current.append(character)
            } else {
                if !current.isEmpty { found.append((current, gap)); current = ""; gap = "" }
                gap.append(character)
            }
        }
        if !current.isEmpty { found.append((current, gap)) }
        return found
    }

    /// The most ways one run of spoken digits is put back together, and the most readings of a
    /// whole phrase; past either, only the words as heard and with every broken number rejoined.
    private static let longestBrokenNumber = 4
    private static let mostReadings = 16

    /// What was said as words: first as heard, then with each number the recogniser broke at a
    /// space put back together every way it can be ("6 x 2 50" is also `6 x 250`; the "x" keeps the
    /// 8 apart). The reading as heard is always kept, so "2 4" still finds "2 x 4".
    static func saidTokens(_ text: String) -> [Set<String>] {
        var seen: [Set<String>] = []
        for reading in readings(text) where !seen.contains(Set(reading)) { seen.append(Set(reading)) }
        return seen
    }

    /// The same readings with their words in order.
    private static func readings(_ text: String) -> [[String]] {
        // Pieces of the phrase: a word on its own, or digit runs with only spaces between them.
        var pieces: [[String]] = []
        for (run, gap) in sized(runs(spokenCableSize(text))) {
            let digits = run.allSatisfy(\.isNumber)
            if digits, !gap.isEmpty, gap.allSatisfy(\.isWhitespace),
               let previous = pieces.last?.last, previous.allSatisfy(\.isNumber) {
                pieces[pieces.count - 1].append(run)
            } else {
                pieces.append([run])
            }
        }
        let options = pieces.map { piece -> [[String]] in
            guard piece.count > 1 else { return [piece] }
            guard piece.count <= longestBrokenNumber else { return [piece, [piece.joined()]] }
            return joinings(piece)
        }
        let product = options.reduce(1) { $0 * $1.count }
        let readings: [[String]]
        if product <= mostReadings {
            readings = options.reduce([[]]) { partial, choices in
                partial.flatMap { reading in choices.map { reading + $0 } }
            }
        } else {
            readings = [pieces.flatMap { $0 }, pieces.map { $0.joined() }]
        }
        var seen: [[String]] = []
        for reading in readings {
            let said = words(reading)
            if !said.isEmpty, !seen.contains(said) { seen.append(said) }
        }
        return seen
    }

    /// Every way to join neighbouring runs of one broken number, as heard first: ["2", "50"] gives
    /// ["2", "50"] and ["250"].
    private static func joinings(_ runs: [String]) -> [[String]] {
        guard let first = runs.first else { return [[]] }
        var results: [[String]] = [[first]]
        for run in runs.dropFirst() {
            results = results.flatMap { result in
                [result + [run], Array(result.dropLast()) + [result[result.count - 1] + run]]
            }
        }
        return results
    }

    // MARK: - Near misses

    /// Every word said but one is the line's, at least two are, and the one left over sounds like
    /// a word of the line that nobody said. Neither of the two is a number.
    private static func isNearMiss(_ said: [String], of line: LineWords) -> Bool {
        let unmatched = Set(zip(said, line.covered(said)).filter { !$0.1 }.map(\.0))
        guard unmatched.count == 1, let heard = unmatched.first, Set(said).count - 1 >= 2,
              !heard.contains(where: \.isNumber) else { return false }
        return line.hasUnsaidWord(soundingLike: heard, said: Set(said))
    }

    /// The same sound by `soundKey`, or the same word but for a slip of the recogniser: within one
    /// edit for a word of four or five letters and two for a longer one. One edit in four letters
    /// is already a quarter of the word; below four, a single letter makes another word
    /// ("cap"/"cat"), so short words must sound the same. A closing s sound is left out of the
    /// comparison, because `tokens` has already taken a plural-looking "s" off one of the two
    /// ("kwarts" is `kwart`, "quartz" keeps its z).
    static func soundsAlike(_ heard: String, _ word: String) -> Bool {
        guard heard.count >= 3, word.count >= 3 else { return false }
        func stem(_ key: String) -> String { key.hasSuffix("S") ? String(key.dropLast()) : key }
        let key = stem(soundKey(heard))
        if key.count >= 2, key == stem(soundKey(word)) { return true }
        let shorter = min(heard.count, word.count)
        guard shorter >= 4 else { return false }
        return distance(heard, word) <= (shorter <= 5 ? 1 : 2)
    }

    /// A small phonetic key, Soundex-like but with the first letter coded too, so that "quartz"
    /// and a "kwartz" brand both read `KRTS`: consonants by the sound they make (a hard c, k, q and g
    /// are one; s, z and a soft c another; b/p, d/t, f/v/ph, m/n), vowels and h, w, y dropped
    /// after the start, and a repeated sound said once.
    static func soundKey(_ word: String) -> String {
        let letters = Array(word.lowercased().filter { $0.isLetter })
        var codes: [Character] = []
        func say(_ code: Character) { if codes.last != code { codes.append(code) } }
        var index = 0
        while index < letters.count {
            let letter = letters[index]
            let next: Character? = index + 1 < letters.count ? letters[index + 1] : nil
            var step = 1
            switch letter {
            case "a", "e", "i", "o", "u": if index == 0 { say("A") }
            case "h", "w", "y": break
            case "p" where next == "h": say("F"); step = 2
            case "f", "v": say("F")
            case "b", "p": say("B")
            case "d", "t": say("T")
            case "c" where next == "k" || next == "h": say("K"); step = 2
            case "c" where next == "e" || next == "i" || next == "y": say("S")
            case "s" where next == "h": say("S"); step = 2
            case "c", "k", "q", "g": say("K")
            case "s", "z": say("S")
            case "x": say("K"); say("S")
            case "j": say("J")
            case "l": say("L")
            case "m", "n": say("N")
            case "r": say("R")
            default: break
            }
            index += step
        }
        return String(codes)
    }

    /// Letters changed, added or dropped to turn one word into the other.
    static func distance(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        guard !a.isEmpty else { return b.count }
        guard !b.isEmpty else { return a.count }
        var previous = Array(0...b.count)
        for i in 1...a.count {
            var current = [i] + Array(repeating: 0, count: b.count)
            for j in 1...b.count {
                current[j] = min(previous[j] + 1, current[j - 1] + 1,
                                 previous[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            previous = current
        }
        return previous[b.count]
    }
}
