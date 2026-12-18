import CoreGraphics
import Foundation
import Vision

// Plan MA P7's candidate changes to the layout reading, measured on the Mac by this bench and by
// `RETRIEVAL_EVAL_SCAN=layout-candidate`, and nowhere in the app. If one is adopted, it moves into
// `VisionLayoutPageReader` and `RecognisedLayout` with their tests, and this copy goes.

/// Plan MA P7 prototypes, measured here and nowhere in the app.
enum Prototype {
    /// What the mapping changes: `fixMapping` reads a list item from its content and drops a list that
    /// sits inside a table; `minimumTextHeight` sets the document reading's smallest text, as a share
    /// of the image's height (nil: Vision's default).
    struct Options {
        var fixMapping: Bool
        var minimumTextHeight: Float?
    }

    /// `VisionLayoutPageReader.documentLayout(of:)` as the app maps it, copied, with `options`:
    ///
    /// - **List items from their content.** The app takes Vision's `itemString`, which drops the
    ///   marker's length from the front of the content even when the marker (a drawn bullet) was
    ///   never read into it, so the item's first word loses its first characters. Here the item is
    ///   its content's transcript, the marker taken off only when the content starts with it.
    /// - **A list inside a table is the table's.** `RecognisedLayout.init` places a list no paragraph
    ///   claimed before the first block below its top; when the list lies inside a table, the table
    ///   already wrote its words, so they were written twice.
    /// - **Small text.** The document reading's default smallest text is 1/32 of the image's height;
    ///   the line reading (`VNRecognizeTextRequest`) has none.
    ///
    /// Also returns the container's whole transcript, the most any mapping could write.
    static func documentLayout(of image: CGImage, _ options: Options) async -> (layout: RecognisedLayout, container: String)? {
        var request = RecognizeDocumentsRequest()
        request.textRecognitionOptions.useLanguageCorrection = true
        request.textRecognitionOptions.automaticallyDetectLanguage = true
        request.barcodeDetectionOptions.enabled = false
        if let height = options.minimumTextHeight { request.textRecognitionOptions.minimumTextHeightFraction = height }
        guard let observations = try? await request.perform(on: image) else { return nil }
        let render = PictureRegion.Render(region: CGRect(x: 0, y: 0, width: image.width, height: image.height), scale: 1)
        func rect(_ box: NormalizedRect) -> CGRect { PictureRegion.pageRect(ofNormalised: box.cgRect, in: render) }
        func words(_ text: DocumentObservation.Container.Text) -> [RecognisedWord] {
            (text.words ?? text.lines).flatMap { observation -> [RecognisedWord] in
                guard let best = observation.topCandidates(1).first else { return [] }
                return best.string.split(whereSeparator: { $0.isWhitespace }).map {
                    RecognisedWord(String($0), rect: rect(observation.boundingBox), confidence: best.confidence)
                }
            }
        }
        func block(_ kind: RecognisedLayout.Kind, _ text: DocumentObservation.Container.Text, _ transcript: String) -> RecognisedLayout.Block {
            RecognisedLayout.Block(kind, text: transcript, rect: rect(text.boundingRegion.boundingBox),
                                   lines: text.lines.map { RecognisedLayout.Line($0.topCandidates(1).first?.string ?? "", rect: rect($0.boundingBox)) },
                                   words: words(text))
        }
        var blocks: [RecognisedLayout.Block] = []
        var container = ""
        for observation in observations {
            let document = observation.document
            container += document.text.transcript + "\n"
            let title = document.title.map { block(.title, $0, $0.transcript) }
            let paragraphs = document.paragraphs.map { block(.paragraph, $0, $0.transcript) }
            let tables = document.tables.map { table -> RecognisedLayout.Block in
                var seen = Set<String>()
                var rows: [[String]] = []
                var tableWords: [RecognisedWord] = []
                for row in table.rows {
                    var cells: [String] = []
                    for cell in row {
                        let id = "\(cell.rowRange.lowerBound)-\(cell.rowRange.upperBound):\(cell.columnRange.lowerBound)-\(cell.columnRange.upperBound)"
                        guard seen.insert(id).inserted else { continue }
                        cells.append(cell.content.text.transcript)
                        tableWords += words(cell.content.text)
                    }
                    rows.append(cells)
                }
                return .table(rows: rows, rect: rect(table.boundingRegion.boundingBox), words: tableWords)
            }
            let lists = document.lists.compactMap { list -> RecognisedLayout.List? in
                let box = rect(list.boundingRegion.boundingBox)
                if options.fixMapping, tables.contains(where: { $0.rect.contains(CGPoint(x: box.midX, y: box.midY)) }) { return nil }
                return RecognisedLayout.List(rect: box, items: list.items.map { item in
                    guard options.fixMapping else {
                        return block(.listItem(marker: RecognisedLayout.listMarker(item.markerString)), item.content.text, item.itemString)
                    }
                    let content = item.content.text.transcript
                    let marker = item.markerString.trimmingCharacters(in: .whitespacesAndNewlines)
                    let body = !marker.isEmpty && content.hasPrefix(marker)
                        ? String(content.dropFirst(marker.count)).trimmingCharacters(in: .whitespaces) : content
                    return block(.listItem(marker: RecognisedLayout.listMarker(item.markerString)), item.content.text, body)
                })
            }
            blocks += RecognisedLayout(title: title, paragraphs: paragraphs, lists: lists, tables: tables).blocks
        }
        return (RecognisedLayout(blocks: blocks), container)
    }

    /// The layout with every region whose mean word confidence is under `floor` left out, as
    /// `OCRService` leaves out a line under 0.3. Left empty, the reader falls back to the line reading.
    static func dropping(_ layout: RecognisedLayout, under floor: Float) -> RecognisedLayout {
        RecognisedLayout(blocks: layout.blocks.filter { $0.words.isEmpty || $0.confidence >= floor })
    }
}
