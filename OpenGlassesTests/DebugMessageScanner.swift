import Foundation

/// Finds what's passed to the debug log in Swift source, for `DebugEventGuardTests`.
///
/// Reads the text as code, strings and comments, so a message can run over several lines, hold
/// parentheses and nested strings, or sit beside a comment without hiding from it. It knows nothing
/// about line numbers.
enum DebugMessageScanner {

    /// Names that take a debug message wherever they're called, `?`/`!` allowed before the
    /// parenthesis.
    static let sinks = ["addDebugEvent", "persistDebugEvent", "onDebugEvent"]

    /// A message that isn't just fixed text: what was passed, with its whitespace collapsed.
    static func unfixedMessages(in source: String, helpers: [String] = []) -> [String] {
        let text = Text(source)
        var found: [String] = []
        for name in sinks + helpers {
            for open in text.calls(to: name) {
                let argument = text.argument(openedAt: open)
                if !text.isFixedText(argument) { found.append(text.collapsed(argument)) }
            }
        }
        // `events.send(.debug(message))`: the camera backends' way to the same log.
        for open in text.calls(to: "debug", after: "send(.") {
            let argument = text.argument(openedAt: open)
            if !text.isFixedText(argument) { found.append(text.collapsed(argument)) }
        }
        return found
    }

    /// Places a sink is used as a value rather than called, declared or given a closure, so its
    /// messages could go where this scanner can't follow.
    static func escapes(in source: String) -> [String] {
        let text = Text(source)
        return sinks.flatMap { name in
            text.uses(of: name).filter { !text.isFollowed($0) }.map { text.collapsed(text.line(around: $0)) }
        }
    }

    struct Text {
        enum Kind { case code, string, comment }

        private let characters: [Character]
        private var kinds: [Kind]

        init(_ source: String) {
            characters = Array(source)
            kinds = Array(repeating: .code, count: characters.count)
            var index = 0
            scanCode(&index, insideInterpolation: false)
        }

        // MARK: Reading the source

        private mutating func scanCode(_ index: inout Int, insideInterpolation: Bool) {
            var depth = 0
            while index < characters.count {
                if matches("//", at: index) {
                    while index < characters.count, !characters[index].isNewline { mark(&index, .comment) }
                } else if matches("/*", at: index) {
                    var nesting = 0
                    repeat {
                        if matches("/*", at: index) { nesting += 1; mark(&index, .comment, 2)
                        } else if matches("*/", at: index) { nesting -= 1; mark(&index, .comment, 2)
                        } else { mark(&index, .comment) }
                    } while nesting > 0 && index < characters.count
                } else if let hashes = stringOpens(at: index) {
                    scanString(&index, hashes: hashes)
                } else {
                    if characters[index] == "(" { depth += 1 }
                    if characters[index] == ")" {
                        if insideInterpolation, depth == 0 { return }
                        depth -= 1
                    }
                    index += 1
                }
            }
        }

        /// How many `#`s open a string here, or nil if none does.
        private func stringOpens(at index: Int) -> Int? {
            var cursor = index
            while cursor < characters.count, characters[cursor] == "#" { cursor += 1 }
            return cursor < characters.count && characters[cursor] == "\"" ? cursor - index : nil
        }

        private mutating func scanString(_ index: inout Int, hashes: Int) {
            let pounds = String(repeating: "#", count: hashes)
            mark(&index, .string, hashes)
            let quote = matches("\"\"\"", at: index) ? "\"\"\"" : "\""
            mark(&index, .string, quote.count)
            while index < characters.count {
                if matches("\\" + pounds + "(", at: index) {
                    mark(&index, .string, 2 + hashes)
                    scanCode(&index, insideInterpolation: true)
                    if index < characters.count { mark(&index, .string) }   // the interpolation's `)`
                } else if matches("\\" + pounds, at: index) {
                    mark(&index, .string, min(2 + hashes, characters.count - index))
                } else if matches(quote + pounds, at: index) {
                    mark(&index, .string, quote.count + hashes)
                    return
                } else {
                    mark(&index, .string)
                }
            }
        }

        private mutating func mark(_ index: inout Int, _ kind: Kind, _ count: Int = 1) {
            for _ in 0..<count where index < characters.count {
                kinds[index] = kind
                index += 1
            }
        }

        private func matches(_ text: String, at index: Int) -> Bool {
            guard index + text.count <= characters.count else { return false }
            return zip(index..., text).allSatisfy { characters[$0.0] == $0.1 }
        }

        // MARK: Finding calls

        /// Where `name` is used as code, by the index just after it.
        func uses(of name: String) -> [Int] {
            guard let first = name.first else { return [] }
            return characters.indices.compactMap { index in
                guard characters[index] == first, kinds[index] == .code, matches(name, at: index),
                      index == 0 || !Self.isWord(characters[index - 1]),
                      index + name.count >= characters.count || !Self.isWord(characters[index + name.count])
                else { return nil }
                return index + name.count
            }
        }

        /// The index just after the `(` of each call to `name`, leaving its declaration out.
        func calls(to name: String, after prefix: String = "") -> [Int] {
            uses(of: name).compactMap { end in
                let start = end - name.count
                guard !matches("func ", at: max(0, start - 5)) || start < 5,
                      prefix.isEmpty || (start >= prefix.count && matches(prefix, at: start - prefix.count))
                else { return nil }
                var cursor = end
                while cursor < characters.count, "?!".contains(characters[cursor]) { cursor += 1 }
                return cursor < characters.count && characters[cursor] == "(" ? cursor + 1 : nil
            }
        }

        /// Whether the use ending at `end` is a call, a declaration, an optional check, or is being
        /// given a closure.
        func isFollowed(_ end: Int) -> Bool {
            var rest = ""
            var cursor = end
            while cursor < characters.count, rest.count < 5 {
                if !characters[cursor].isWhitespace { rest.append(characters[cursor]) }
                cursor += 1
            }
            return rest.hasPrefix("(") || rest.hasPrefix("?(") || rest.hasPrefix("!(")
                || rest.hasPrefix(":") || rest.hasPrefix("={")
        }

        func argument(openedAt open: Int) -> Range<Int> {
            var depth = 0
            for index in open..<characters.count where kinds[index] == .code {
                if characters[index] == "(" { depth += 1 }
                if characters[index] == ")" {
                    if depth == 0 { return open..<index }
                    depth -= 1
                }
            }
            return open..<characters.count
        }

        /// Only string literals, joined with `+` if there's more than one, and nothing put into them.
        func isFixedText(_ range: Range<Int>) -> Bool {
            var sawText = false
            for index in range {
                switch kinds[index] {
                case .comment: continue
                case .string: sawText = true
                case .code where characters[index].isWhitespace || characters[index] == "+": continue
                case .code: return false
                }
            }
            return sawText
        }

        func collapsed(_ range: Range<Int>) -> String {
            String(range.filter { kinds[$0] != .comment }.map { characters[$0] })
                .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }

        func line(around index: Int) -> Range<Int> {
            var start = min(index, characters.count - 1)
            while start > 0, !characters[start - 1].isNewline { start -= 1 }
            var end = index
            while end < characters.count, !characters[end].isNewline { end += 1 }
            return start..<max(start, end)
        }

        private static func isWord(_ character: Character) -> Bool {
            character.isLetter || character.isNumber || character == "_"
        }
    }
}
