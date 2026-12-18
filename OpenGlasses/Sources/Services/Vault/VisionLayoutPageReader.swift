import CoreGraphics
import Foundation
import Vision

/// The scanned-page reader that reads the layout first (Plan MA §5, P7): Apple Vision's document
/// reading (`RecognizeDocumentsRequest`), on the device, nothing sent anywhere. Same seam, same
/// checkpoints and progress as the line reading it replaces; `VaultDocumentExtractor` doesn't
/// change.
///
/// The document reading runs with the options the scanned path has always used ([[OCRService]]:
/// language correction on, the language detected), since prose wants the dictionary. Its container
/// is mapped to a [[RecognisedLayout]] — every rule (reading order, rendering, headings, the mean
/// confidence) lives there, pure — and the page is that layout's rendering and mean confidence.
///
/// **No page reads worse than it did:** when the document reading fails or finds no text, the page
/// is read by `fallback`, the line reading ([[VisionScannedPageReader]]).
///
/// Nothing is logged: not an image, not a word, not a failure (the fallback's own reading logs its
/// failures as it always has).
struct VisionLayoutPageReader: ScannedPageReader {
    typealias LayoutSource = @Sendable (CGImage) async -> RecognisedLayout?

    let headingPolicy: LayoutHeadingPolicy
    let fallback: any ScannedPageReader
    private let layoutSource: LayoutSource

    /// `layoutSource` is Vision's document reading in production; tests give a hand-built layout.
    init(headingPolicy: LayoutHeadingPolicy = .production,
         fallback: any ScannedPageReader = VisionScannedPageReader(),
         layoutSource: @escaping LayoutSource = { await VisionLayoutPageReader.documentLayout(of: $0) }) {
        self.headingPolicy = headingPolicy
        self.fallback = fallback
        self.layoutSource = layoutSource
    }

    func recognise(_ image: CGImage) async -> ScannedPageText {
        if let layout = await layoutSource(image), let page = layout.scannedPageText(policy: headingPolicy) {
            return page
        }
        return await fallback.recognise(image)
    }

    // MARK: - Vision's document reading, mapped

    /// The page's layout as Vision's document reading finds it; nil when the reading fails.
    static func documentLayout(of image: CGImage) async -> RecognisedLayout? {
        var request = RecognizeDocumentsRequest()
        request.textRecognitionOptions.useLanguageCorrection = true
        request.textRecognitionOptions.automaticallyDetectLanguage = true
        request.barcodeDetectionOptions.enabled = false
        guard let observations = try? await request.perform(on: image) else { return nil }
        let render = PictureRegion.Render(region: CGRect(x: 0, y: 0, width: image.width, height: image.height), scale: 1)
        return RecognisedLayout(blocks: observations.flatMap { layout(of: $0.document, render: render).blocks })
    }

    private static func layout(of document: DocumentObservation.Container, render: PictureRegion.Render) -> RecognisedLayout {
        let title = document.title.map { block(.title, text: $0, transcript: $0.transcript, render: render) }
        let paragraphs = document.paragraphs.map { block(.paragraph, text: $0, transcript: $0.transcript, render: render) }
        let lists = document.lists.map { list in
            RecognisedLayout.List(rect: pageRect(of: list.boundingRegion.boundingBox, render: render), items: list.items.map { item in
                block(.listItem(marker: RecognisedLayout.listMarker(item.markerString)), text: item.content.text,
                      transcript: item.itemString, render: render)
            })
        }
        let tables = document.tables.map { table(of: $0, render: render) }
        return RecognisedLayout(title: title, paragraphs: paragraphs, lists: lists, tables: tables)
    }

    private static func block(_ kind: RecognisedLayout.Kind, text: DocumentObservation.Container.Text,
                              transcript: String, render: PictureRegion.Render) -> RecognisedLayout.Block {
        RecognisedLayout.Block(kind, text: transcript,
                               rect: pageRect(of: text.boundingRegion.boundingBox, render: render),
                               lines: text.lines.map { line in
                                   RecognisedLayout.Line(line.topCandidates(1).first?.string ?? "",
                                                         rect: pageRect(of: line.boundingBox, render: render))
                               },
                               words: words(of: text, render: render))
    }

    /// A table as its rows. A cell spanning rows is listed under each of them; it is written once,
    /// in its first row, as `VisionTableReader` counts it once.
    private static func table(of table: DocumentObservation.Container.Table, render: PictureRegion.Render) -> RecognisedLayout.Block {
        var seen = Set<String>()
        var rows: [[String]] = []
        var words: [RecognisedWord] = []
        for row in table.rows {
            var cells: [String] = []
            for cell in row {
                let id = "\(cell.rowRange.lowerBound)-\(cell.rowRange.upperBound):\(cell.columnRange.lowerBound)-\(cell.columnRange.upperBound)"
                guard seen.insert(id).inserted else { continue }
                cells.append(cell.content.text.transcript)
                words += self.words(of: cell.content.text, render: render)
            }
            rows.append(cells)
        }
        return .table(rows: rows, rect: pageRect(of: table.boundingRegion.boundingBox, render: render), words: words)
    }

    /// A text's words with their confidences: Vision's words where it gives them, else its lines
    /// split at their spaces, each piece carrying its line's confidence and box.
    private static func words(of text: DocumentObservation.Container.Text, render: PictureRegion.Render) -> [RecognisedWord] {
        (text.words ?? text.lines).flatMap { observation -> [RecognisedWord] in
            guard let best = observation.topCandidates(1).first else { return [] }
            let rect = pageRect(of: observation.boundingBox, render: render)
            return best.string.split(whereSeparator: { $0.isWhitespace }).map {
                RecognisedWord(String($0), rect: rect, confidence: best.confidence)
            }
        }
    }

    /// Vision's box (normalised to the image, origin at its bottom left) in the image's top-down
    /// pixels, through the one mapping [[PictureRegion]] keeps.
    private static func pageRect(of box: NormalizedRect, render: PictureRegion.Render) -> CGRect {
        PictureRegion.pageRect(ofNormalised: box.cgRect, in: render)
    }
}
