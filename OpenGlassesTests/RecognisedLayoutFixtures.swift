import CoreGraphics
@testable import OpenGlasses

/// Hand-built recognised pages for Plan MA P7's tests. Invented words only; boxes in a page image's
/// top-down pixels, body lines 20 tall.
enum RecognisedLayoutFixtures {

    static let bodyHeight: CGFloat = 20

    /// Words for `text`, each at `confidence`.
    static func words(_ text: String, confidence: Float = 0.9) -> [RecognisedWord] {
        text.split(separator: " ").map { RecognisedWord(String($0), rect: .zero, confidence: confidence) }
    }

    /// A paragraph of `lines` stacked from `y`, at `x`, each `height` tall; its text the lines run
    /// together, as the document reading gives a paragraph.
    static func paragraph(_ lines: [String], x: CGFloat = 100, y: CGFloat, height: CGFloat = bodyHeight,
                          confidence: Float = 0.9) -> RecognisedLayout.Block {
        let rects = lines.indices.map { CGRect(x: x, y: y + CGFloat($0) * (height + 4), width: 600, height: height) }
        let box = rects.dropFirst().reduce(rects.first ?? .zero) { $0.union($1) }
        let text = lines.joined(separator: " ")
        return RecognisedLayout.Block(.paragraph, text: text, rect: box,
                                      lines: zip(lines, rects).map { RecognisedLayout.Line($0, rect: $1) },
                                      words: words(text, confidence: confidence))
    }

    static func paragraph(_ line: String, x: CGFloat = 100, y: CGFloat, height: CGFloat = bodyHeight,
                          confidence: Float = 0.9) -> RecognisedLayout.Block {
        paragraph([line], x: x, y: y, height: height, confidence: confidence)
    }

    static func title(_ text: String, y: CGFloat = 40, height: CGFloat = 40) -> RecognisedLayout.Block {
        let rect = CGRect(x: 100, y: y, width: 600, height: height)
        return RecognisedLayout.Block(.title, text: text, rect: rect, lines: [.init(text, rect: rect)], words: words(text))
    }

    static func item(_ text: String, marker: String, y: CGFloat) -> RecognisedLayout.Block {
        let rect = CGRect(x: 120, y: y, width: 500, height: bodyHeight)
        let shown = marker.isEmpty ? text : marker + " " + text
        return RecognisedLayout.Block(.listItem(marker: marker), text: text, rect: rect,
                                      lines: [.init(shown, rect: rect)], words: words(shown))
    }
}
