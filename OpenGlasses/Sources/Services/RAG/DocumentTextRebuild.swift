import Foundation

/// A document's text put back together from its stored chunks: each chunk's sentences in order, with
/// the line break or space that stood before each, the sentences a chunk repeats from the one before
/// dropped, and a page break written where a chunk's page moves on. What the chunker read is not
/// stored, so this is its text as the chunks hold it: page markers and grammar lines were never in one.
///
/// **What a chunk repeats is worked out by the chunker's own rule** (`DocumentChunker.carriedCount`),
/// not by the longest match: lines the document really says twice are all kept, and a long sentence
/// carried over whole is written once.
enum DocumentTextRebuild {

    struct Row {
        let text: String
        let page: Int?
        /// Where each sentence starts in `text`, as the chunker recorded it. Empty for a row stored
        /// before it did.
        let starts: [Int]
    }

    /// The longest repeat looked for in a row with no recorded sentences.
    private static let unrecordedOverlap = 200

    /// `overlaps` are the overlap sizes the chunks may have been made with, the likeliest first.
    static func text(of rows: [Row], overlaps: [Int]) -> String? {
        guard !rows.isEmpty else { return nil }
        var before: [String] = []
        var page = rows.first?.page
        var out = ""
        for row in rows {
            var characters = Array(row.text)
            if row.starts.isEmpty, !out.isEmpty {
                // Cut by characters: the longest start of it that ends what is already rebuilt.
                let tail = Array(out.suffix(unrecordedOverlap))
                var cut = 0
                for length in stride(from: min(tail.count, characters.count), through: 1, by: -1)
                    where Array(tail.suffix(length)) == Array(characters.prefix(length)) {
                    cut = length
                    break
                }
                characters = Array(characters.dropFirst(cut)).drop(while: \.isWhitespace).map { $0 }
                guard !characters.isEmpty else { continue }
            }
            let starts = (row.starts.isEmpty ? [0] : row.starts).filter { $0 < characters.count }
            var pieces: [(text: String, separator: String)] = []
            for (k, start) in starts.enumerated() {
                let end = k + 1 < starts.count ? max(start, starts[k + 1] - 1) : characters.count
                // A chunk's first sentence has nothing before it to say: a line break, which every
                // whitespace rule reads as one and CJK text, which has no spaces, needs.
                let separator = start == 0 || characters[start - 1] == "\n" ? "\n" : " "
                pieces.append((String(characters[start..<min(end, characters.count)]), separator))
            }
            let sentences = pieces.map(\.text)
            let carried = overlaps.lazy
                .map { DocumentChunker.carriedCount(from: before, into: sentences, overlapChars: $0) }
                .first { $0 > 0 } ?? 0
            before = sentences
            if let rowPage = row.page, let open = page, rowPage > open {
                out += String(repeating: "\u{0C}", count: rowPage - open)
                page = rowPage
            }
            for piece in pieces.dropFirst(carried) {
                if !out.isEmpty, !out.hasSuffix("\u{0C}") { out += piece.separator }
                out += piece.text
            }
        }
        return out
    }
}
