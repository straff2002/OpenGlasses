import CoreGraphics
import Foundation

/// A recognised page read layout first (Plan MA §5, P7): its regions in reading order — a title,
/// paragraphs, list items, tables — each with its box, its words and their confidences, and the
/// text they make in the grammar [[DocumentChunker]] reads.
///
/// Pure input: [[VisionLayoutPageReader]] fills one from Vision's document reading, and tests build
/// one by hand. Foundation and CoreGraphics only, so every rule here runs headless.
///
/// **Boxes** are in the top-down space of the page image the recogniser was given (origin at its
/// top left, y growing downwards, in the image's pixels), as [[RecognisedWord]] keeps one. Only
/// ratios between them are ever compared, so the unit doesn't matter.
///
/// **Reading order** is the recogniser's own paragraph order, which follows columns (a two-column
/// page reads down the left column, then the right). A list or a table takes the place of the first
/// paragraph that falls inside it (`init(title:paragraphs:lists:tables:)`). Sorting blocks by their
/// top and then their left edge was the alternative and was not taken: on a two-column page it
/// interleaves the columns line by line.
struct RecognisedLayout: Equatable, Sendable {

    /// One recognised line: its text and its box. Kept for its height, which is what tells a
    /// heading from the body on a page with no type to read ([[LayoutHeadingPolicy]]).
    struct Line: Equatable, Sendable {
        var text: String
        var rect: CGRect

        init(_ text: String, rect: CGRect) {
            self.text = text
            self.rect = rect
        }
    }

    enum Kind: Equatable, Sendable {
        /// The page's title, as the recogniser named it.
        case title
        case paragraph
        /// One item of a list. `marker` is the item's own number or letter ("3.", "b)"), kept so a
        /// numbered step keeps its number; empty for a bullet or a dash.
        case listItem(marker: String)
        /// A table, as its rows: each row its cells' text in column order, a cell spanning rows
        /// written once, in its first row.
        case table(rows: [[String]])
    }

    /// One region of the page: what §3's *Regions* component counts and §4's model re-reads.
    struct Block: Equatable, Sendable {
        var kind: Kind
        /// The region's text: a paragraph's lines run together, a list item's words after its
        /// marker, a table's rows one to a line.
        var text: String
        var rect: CGRect
        /// The region's lines, for their heights. Empty for a table.
        var lines: [Line]
        /// The region's words, each with the recogniser's confidence.
        var words: [RecognisedWord]

        init(_ kind: Kind, text: String, rect: CGRect = .zero, lines: [Line] = [], words: [RecognisedWord] = []) {
            self.kind = kind
            self.text = text
            self.rect = rect
            self.lines = lines
            self.words = words
        }

        /// A table block, its text the rows one to a line ([[RecognisedLayout/tableText(rows:)]]).
        static func table(rows: [[String]], rect: CGRect = .zero, words: [RecognisedWord] = []) -> Block {
            Block(.table(rows: rows), text: RecognisedLayout.tableText(rows: rows), rect: rect, words: words)
        }

        /// The mean of the region's words' confidences; zero when it has none.
        var confidence: Float {
            RecognisedLayout.mean(words.map(\.confidence))
        }

        /// Whether the region came back with no text at all.
        var isEmpty: Bool {
            text.allSatisfy { $0.isWhitespace }
        }

        var isListItem: Bool {
            if case .listItem = kind { return true }
            return false
        }
    }

    /// A list as the recogniser found it: its box and its items, in order, each a `.listItem` block.
    struct List: Equatable, Sendable {
        var rect: CGRect
        var items: [Block]

        init(rect: CGRect, items: [Block]) {
            self.rect = rect
            self.items = items
        }
    }

    /// The regions in reading order.
    var blocks: [Block]

    init(blocks: [Block]) {
        self.blocks = blocks
    }

    /// Put what a document reading returned in reading order. A document reading lists every run
    /// of text as a paragraph — the title, each list item and each table cell among them — and
    /// lists and tables beside them as regions. So the paragraphs give the order, and:
    ///
    /// - a paragraph whose centre falls inside a table is that table's: the table is placed there,
    ///   once, and its cells' paragraphs are not written again;
    /// - likewise a list: its items are placed where its first paragraph was;
    /// - the paragraph that is the title (its centre inside the title's box, or the same text)
    ///   becomes the title block.
    ///
    /// A table or list no paragraph fell inside is placed before the first block below its top;
    /// a title no paragraph matched goes first. Nothing the reading returned is dropped.
    init(title: Block?, paragraphs: [Block], lists: [List] = [], tables: [Block] = []) {
        var blocks: [Block] = []
        var titlePlaced = title == nil
        var listsPlaced = Set<Int>()
        var tablesPlaced = Set<Int>()

        for paragraph in paragraphs {
            let centre = CGPoint(x: paragraph.rect.midX, y: paragraph.rect.midY)
            if let table = tables.indices.first(where: { tables[$0].rect.contains(centre) }) {
                if tablesPlaced.insert(table).inserted { blocks.append(tables[table]) }
                continue
            }
            if let list = lists.indices.first(where: { lists[$0].rect.contains(centre) }) {
                if listsPlaced.insert(list).inserted { blocks += lists[list].items }
                continue
            }
            if !titlePlaced, let title,
               title.rect.contains(centre) || Self.collapsed(paragraph.text) == Self.collapsed(title.text) {
                titlePlaced = true
                blocks.append(title)
                continue
            }
            blocks.append(paragraph)
        }

        func place(_ placed: [Block], top: CGFloat) {
            let at = blocks.firstIndex(where: { $0.rect.minY > top }) ?? blocks.endIndex
            blocks.insert(contentsOf: placed, at: at)
        }
        for index in tables.indices where !tablesPlaced.contains(index) {
            place([tables[index]], top: tables[index].rect.minY)
        }
        for index in lists.indices where !listsPlaced.contains(index) {
            place(lists[index].items, top: lists[index].rect.minY)
        }
        if !titlePlaced, let title { blocks.insert(title, at: 0) }
        self.blocks = blocks
    }

    // MARK: - Confidence

    /// Every word on the page.
    var words: [RecognisedWord] { blocks.flatMap(\.words) }

    /// The mean of every word's confidence on the page — not the mean of the regions' means, so a
    /// long paragraph weighs more than a one-word cell. Zero when the page has no words.
    var meanConfidence: Float {
        Self.mean(words.map(\.confidence))
    }

    // MARK: - Rendering

    /// The page as text in the grammar [[DocumentChunker]] reads:
    ///
    /// - each paragraph on one line, its recognised lines run together, and a blank line between
    ///   paragraphs, so the chunker's sentences are the page's sentences and its packing sees real
    ///   paragraph ends;
    /// - each list item a `- ` line, a numbered item keeping its own number (`- 3. Close the
    ///   valve.`), consecutive items on consecutive lines;
    /// - a table as its rows, one line per row, its cells run together with a space as today's
    ///   recognised text runs them — **never a grid**: cells read with language correction on would
    ///   break Plan JN's rule that a value read from a picture keeps its glyphs;
    /// - a heading as `## ` only when `policy.writesHeadings` and the policy names the block one
    ///   ([[LayoutHeadingPolicy]]); otherwise a heading is written as a paragraph, and a document
    ///   with no `## ` keeps the chunker's lexical headings.
    ///
    /// Regions with no text are left out. Pure.
    func render(policy: LayoutHeadingPolicy = .production) -> String {
        let headings = policy.writesHeadings ? Set(policy.headings(in: self)) : []
        var output = ""
        var previousWasItem = false
        for (index, block) in blocks.enumerated() where !block.isEmpty {
            let line: String
            switch block.kind {
            case .table:
                line = block.text.split(whereSeparator: \.isNewline)
                    .map { Self.collapsed(String($0)) }.filter { !$0.isEmpty }.joined(separator: "\n")
            case .listItem(let marker):
                let body = Self.collapsed(block.text)
                line = "- " + (marker.isEmpty ? body : marker + " " + body)
            case .title, .paragraph:
                let body = Self.collapsed(block.text)
                line = headings.contains(index) ? "## " + body : body
            }
            guard !line.isEmpty else { continue }
            if !output.isEmpty { output += previousWasItem && block.isListItem ? "\n" : "\n\n" }
            output += line
            previousWasItem = block.isListItem
        }
        return output
    }

    /// What a scanned-page reader returns for this layout: its rendering and its mean confidence.
    /// Nil when the rendering has no text, so the reader falls back to the line reading.
    func scannedPageText(policy: LayoutHeadingPolicy = .production) -> ScannedPageText? {
        let text = render(policy: policy).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : ScannedPageText(text: text, confidence: meanConfidence)
    }

    // MARK: - Pieces

    /// A table's rows as text: each row's non-empty cells run together with a space, one row to a
    /// line, empty rows left out.
    static func tableText(rows: [[String]]) -> String {
        rows.map { row in row.map(collapsed).filter { !$0.isEmpty }.joined(separator: " ") }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    /// A list item's marker as it is written: a number or letter kept ("3.", "b)", "iv."), a bullet
    /// or a dash dropped, since the `- ` the item is written with already says it is one.
    static func listMarker(_ raw: String) -> String {
        let marker = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return marker.contains(where: { $0.isLetter || $0.isNumber }) ? marker : ""
    }

    /// Text on one line: every run of whitespace, line breaks included, as one space.
    static func collapsed(_ text: String) -> String {
        text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    static func mean(_ values: [Float]) -> Float {
        values.isEmpty ? 0 : values.reduce(0, +) / Float(values.count)
    }
}
