import Foundation

/// Recognises an English request to change what the assistant calls the user (Plan NP §4): "call me
/// Sam", "my name's actually Sam", "I go by Sam", "stop calling me Sam", "change my name".
///
/// Pure, and English only. It does two jobs: it keeps those lines out of the memory nudge, so a name
/// never becomes a memory fact that way, and (P1) it lets the app make the proposal itself when the
/// active model has no tools. It never saves anything: what it finds is a proposal for
/// `PreferredNameChange`. Other languages rely on the model calling the tool.
enum CallMeRequest {

    enum Intent: Equatable, Sendable {
        /// Call me this. The text as typed or heard, not yet validated.
        case setName(String)
        /// Stop using my name.
        case clearName
        /// Change my name, with no name given. The assistant asks what to call them.
        case askToChange
    }

    /// The request in `text`, or `nil` when it isn't one. A question is never a request.
    static func parse(_ text: String) -> Intent? {
        var line = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.hasSuffix("?") else { return nil }
        while let last = line.last, ".!".contains(last) { line.removeLast() }
        line = stripLeadIns(line)
        let lower = line.lowercased()

        for phrase in clearPhrases where lower == phrase || lower.hasPrefix(phrase + " ") {
            return .clearName
        }
        for phrase in askPhrases where lower == phrase {
            return .askToChange
        }
        for opener in setOpeners where lower.hasPrefix(opener) {
            let rest = String(line.dropFirst(opener.count))
            guard let name = nameText(rest) else { return nil }
            return .setName(name)
        }
        return nil
    }

    // MARK: - Phrases

    /// Openers that name the name. Longer first, so "my name is actually" wins over "my name is".
    static let setOpeners: [String] = [
        "you can call me ", "please call me ", "just call me ", "call me ",
        "my name is actually ", "my name's actually ", "my name’s actually ",
        "my name is ", "my name's ", "my name’s ", "my names ",
        "change my name to ", "change what you call me to ", "i go by ", "i prefer to be called ", "i'd like to be called ", "i’d like to be called ",
    ]

    static let clearPhrases: [String] = [
        "stop calling me", "don't call me by my name", "don’t call me by my name",
        "stop using my name", "forget my name", "don't use my name", "don’t use my name",
    ]

    static let askPhrases: [String] = [
        "change my name", "change what you call me", "call me something else",
        "can you change my name", "i want to change my name",
    ]

    /// Words that, straight after "call me", mean something other than a name: "call me later",
    /// "call me a taxi", "call me back", "my name is not important".
    static let notANameFirstWords: Set<String> = [
        "a", "an", "the", "back", "later", "when", "whenever", "at", "on", "in", "if", "about",
        "after", "before", "once", "tomorrow", "tonight", "today", "now", "sometime", "maybe",
        "not", "up", "out", "over", "please", "by", "with", "from", "to", "and", "or", "so", "it",
    ]

    /// Words a request ends with that aren't part of the name.
    private static let trailingFillers: [String] = [
        " from now on", " instead", " please", " now", " thanks", " thank you",
    ]

    private static let leadIns: [String] = [
        "hey", "hi", "hello", "ok", "okay", "actually", "oh", "well", "and", "so", "no",
    ]

    private static func stripLeadIns(_ line: String) -> String {
        var result = line
        var changed = true
        while changed {
            changed = false
            for word in leadIns {
                let lower = result.lowercased()
                for joiner in [", ", " "] where lower.hasPrefix(word + joiner) {
                    result = String(result.dropFirst(word.count + joiner.count))
                    changed = true
                }
            }
        }
        return result
    }

    /// The name in what follows an opener, without trailing fillers and a trailing comma clause.
    private static func nameText(_ rest: String) -> String? {
        var name = rest
        if let comma = name.firstIndex(where: { ",;".contains($0) }) { name = String(name[..<comma]) }
        var changed = true
        while changed {
            changed = false
            for filler in trailingFillers where name.lowercased().hasSuffix(filler) {
                name = String(name.dropLast(filler.count))
                changed = true
            }
        }
        name = name.trimmingCharacters(in: .whitespaces)
        guard let first = name.split(separator: " ").first?.lowercased(),
              !notANameFirstWords.contains(first) else { return nil }
        return name
    }
}
