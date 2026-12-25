import Foundation

/// The test answer: an entry given the fixed test input returns its name and version and does
/// nothing else. It is the only evidence the app has that an entry is installed, and which version.
enum ShortcutEntryTestAnswer {
    /// What is handed to an entry to ask for its test answer.
    static let testInput = "avenkin-test"

    /// Reads "Avenkin Example Read 3". The last part may also be "v3" or "version 3", and any
    /// whitespace, newlines included, may surround or separate the words. Nil for anything else.
    static func parse(_ text: String) -> (name: String, version: Int)? {
        var words = text.split(whereSeparator: \.isWhitespace)
        guard var digits = words.popLast() else { return nil }
        if let first = digits.first, first == "v" || first == "V" {
            digits = digits.dropFirst()
        } else if words.last?.lowercased() == "version" {
            words.removeLast()
        }
        // Digits only: `Int` alone would also take a sign.
        guard digits.utf8.allSatisfy({ (48...57).contains($0) }),
              let version = Int(digits), version >= 1, !words.isEmpty
        else { return nil }
        return (words.joined(separator: " "), version)
    }
}

/// How a check of an entry ended.
enum ShortcutEntryCheckOutcome: Equatable, Sendable {
    /// Came back with a readable test answer.
    case answered(name: String, version: Int)
    /// Came back finished, but not with a test answer.
    case wrongAnswer
    /// Shortcuts reported an error: a Shortcut of that name could not be run.
    case failed
    /// Nothing was learned.
    case cancelled, noReply, notRun
}
