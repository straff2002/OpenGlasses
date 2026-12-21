import CoreGraphics
import Foundation

/// Which regions of a recognised page are headings, and whether they are written as `## `
/// (Plan MA §5, P7, decision 8). The recognised-page version of [[ManualStructure]]'s size rule: a
/// scan has no type to read, but its lines still have heights.
///
/// A block is a heading when it is
/// - the recogniser's title, always; or
/// - a paragraph that is one short line standing alone (at most `maximumWords` words and
///   `maximumCharacters` characters), whose line is at least `minimumHeightRatio` times the page's
///   median body line height.
///
/// A page whose lines are all one height has no heading by measure, and a tall line that is long
/// is a pull quote or a lead-in, not a heading.
///
/// **Written only on a measurement.** A document with any `## ` line stops getting the chunker's
/// lexical headings for the whole document, so a wrong heading here costs more than the sections
/// it adds. `writesHeadings` is off in production until a paired `retrieval-eval` comparison with
/// headings on shows no loss; with it off, `RecognisedLayout.render` writes every heading as a
/// paragraph. Pure.
struct LayoutHeadingPolicy: Equatable, Sendable {
    /// Whether headings are written as `## ` lines. Off in production (decision 8).
    var writesHeadings: Bool
    /// How much taller than the page's median body line a heading's line must be.
    var minimumHeightRatio: Double
    /// The most words a heading by measure may have.
    var maximumWords: Int
    /// The most characters a heading by measure may have: a citation is read aloud, as
    /// `DocumentChunker.detectHeading` bounds one.
    var maximumCharacters: Int

    init(writesHeadings: Bool = false, minimumHeightRatio: Double = 1.2,
         maximumWords: Int = 10, maximumCharacters: Int = 80) {
        self.writesHeadings = writesHeadings
        self.minimumHeightRatio = minimumHeightRatio
        self.maximumWords = maximumWords
        self.maximumCharacters = maximumCharacters
    }

    /// The policy every scanned page is read with: headings found, none written.
    static let production = LayoutHeadingPolicy()

    /// The median height of the page's body lines: every line of its paragraphs and list items
    /// (the title's left out). Nil when the page has none.
    func medianBodyLineHeight(in layout: RecognisedLayout) -> Double? {
        let heights = layout.blocks.flatMap { block -> [Double] in
            switch block.kind {
            case .paragraph, .listItem: return block.lines.map { Double($0.rect.height) }.filter { $0 > 0 }
            case .title, .table: return []
            }
        }.sorted()
        guard !heights.isEmpty else { return nil }
        let middle = heights.count / 2
        return heights.count % 2 == 1 ? heights[middle] : (heights[middle - 1] + heights[middle]) / 2
    }

    /// Whether `block` is a heading on a page whose median body line height is `median`.
    func isHeading(_ block: RecognisedLayout.Block, medianBodyLineHeight median: Double?) -> Bool {
        switch block.kind {
        case .title:
            return !block.isEmpty
        case .listItem, .table:
            return false
        case .paragraph:
            guard block.lines.count == 1, let line = block.lines.first, let median, median > 0 else { return false }
            let text = RecognisedLayout.collapsed(block.text)
            guard !text.isEmpty, text.count <= maximumCharacters,
                  text.split(separator: " ").count <= maximumWords else { return false }
            return Double(line.rect.height) / median >= minimumHeightRatio
        }
    }

    /// The indices of `layout`'s blocks that are headings, in order. Found whether or not they are
    /// written, so the measurement can count them either way.
    func headings(in layout: RecognisedLayout) -> [Int] {
        let median = medianBodyLineHeight(in: layout)
        return layout.blocks.indices.filter { isHeading(layout.blocks[$0], medianBodyLineHeight: median) }
    }
}
