import Foundation

/// The edition mark on a `Source:` line (Plan NY P4 item 6): "Title (edition: Rev C), page 12".
///
/// Plan IV kept the `Source:` line as the document's title so a citation opens its page by title.
/// The edition rides beside the title in one fixed shape that no title is expected to end with,
/// and the citation parser takes it back off (`split`), so the title a citation resolves by is
/// unchanged and the edition is there to pick between two copies with one title. Pure.
enum CitationEdition {

    /// `title` with its edition mark, or `title` alone when there is no edition or the title
    /// already says it ("Fixture Code 2024" needs no "(edition: 2024)").
    static func marked(_ title: String, edition: String?) -> String {
        guard let edition = edition?.trimmingCharacters(in: .whitespacesAndNewlines), !edition.isEmpty,
              !edition.contains("("), !edition.contains(")"), edition.count <= 40,
              title.range(of: edition, options: [.caseInsensitive]) == nil else { return title }
        // A comma would split the citation in two: "Rev C, March 2021" is written "Rev C · March 2021".
        return "\(title) (edition: \(edition.replacingOccurrences(of: ",", with: " \u{00B7}")))"
    }

    /// Whether two edition names are the same once punctuation is set aside: "Rev C, March 2021"
    /// and "Rev C · March 2021" are.
    static func same(_ a: String, _ b: String) -> Bool {
        func words(_ s: String) -> [String] {
            s.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        }
        let x = words(a)
        return !x.isEmpty && x == words(b)
    }

    /// A cited name split into its title and edition. A name without the mark is all title.
    static func split(_ name: String) -> (title: String, edition: String?) {
        guard let range = name.range(of: #"\s*\(edition:\s*([^()]{1,40})\)\s*$"#, options: .regularExpression) else {
            return (name, nil)
        }
        let mark = name[range]
        let inner = mark.drop { $0 != ":" }.dropFirst().trimmingCharacters(in: CharacterSet(charactersIn: " )"))
        let title = String(name[name.startIndex..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty, !inner.isEmpty else { return (name, nil) }
        return (title, inner)
    }
}
