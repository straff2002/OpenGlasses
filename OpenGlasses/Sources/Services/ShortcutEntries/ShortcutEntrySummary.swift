import Foundation

/// The line the wearer is asked about before an entry runs: its title, then what it is given.
///
/// "Send a message, to Mira Lindqvist: “Running ten minutes late”". The texts come last and in
/// quotes, because the Activity trail keeps only what stands before the first quote.
enum ShortcutEntrySummary {
    /// The most of one text that is shown.
    static let maxTextCharacters = 140

    /// One input that was given, in the entry's order.
    enum Part: Equatable {
        case text(String)
        /// Anything but a text: the input's name, and its value in words.
        case named(String, value: String)
    }

    static func line(title: String, parts: [Part]) -> String {
        var named: [String] = []
        var texts: [String] = []
        for part in parts {
            switch part {
            case .text(let text): texts.append("“\(preview(text))”")
            case .named(let name, let value):
                named.append("\(name.replacingOccurrences(of: "_", with: " ")) \(value)")
            }
        }
        let opening = ([title] + named).joined(separator: ", ")
        return texts.isEmpty ? opening : opening + ": " + texts.joined(separator: ", ")
    }

    private static func preview(_ text: String) -> String {
        text.count > maxTextCharacters ? String(text.prefix(maxTextCharacters)) + "…" : text
    }
}
