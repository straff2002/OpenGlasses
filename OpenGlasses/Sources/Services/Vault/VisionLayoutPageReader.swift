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
/// Two of its options are set from the Mac measurement (2026-12-19): the smallest text it reads is
/// `minimumTextHeightFraction` of the image's height, not Vision's default 1/32, which dropped
/// small print; and a list item is read from its content (`RecognisedLayout.listItemText`).
///
/// **The line reading is the fallback:** when the document reading fails or finds no text, the
/// page is read by `fallback`, the line reading ([[VisionScannedPageReader]]), and keeps the line
/// reading's floor. A page the document reading read carries `RecognisedLayout.lowConfidenceFloor`.
///
/// **Vision stopped answering** is not a page with no text: when the document reading threw and
/// the fallback then read nothing, the page comes back `readingFailed`, so the import does not keep
/// it in its checkpoint and a resumed import reads it again.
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
        guard let layout = await layoutSource(image) else {
            // The document reading threw. An empty line reading after it is Vision not answering,
            // not a blank page.
            let page = await fallback.recognise(image)
            return page.text.allSatisfy(\.isWhitespace) ? .failed : page
        }
        if let page = layout.scannedPageText(policy: headingPolicy) { return page }
        return await fallback.recognise(image)
    }

    // MARK: - Vision's document reading, mapped

    /// The smallest text the document reading reads, as a share of the image's height. Vision's
    /// default is 1/32 (about 70 px on a 200 dpi page), which skipped small print the line reading
    /// reads; at 0.005 the two find the same words on two clean pages in five, and 0 measured the
    /// same (Plan MA P7, 2026-12-19).
    static let minimumTextHeightFraction: Float = 0.005

    /// The page's layout as Vision's document reading finds it; nil when the reading fails.
    static func documentLayout(of image: CGImage) async -> RecognisedLayout? {
        guard let observations = await documentReading(of: image) else { return nil }
        return layout(of: observations, image: image)
    }

    /// Vision's document reading of the page, with the scanned path's options; nil when it fails.
    /// `minimumTextHeightFraction` nil leaves Vision's default; only the Mac bench asks for that.
    static func documentReading(of image: CGImage,
                                minimumTextHeightFraction: Float? = Self.minimumTextHeightFraction) async -> [DocumentObservation]? {
        var request = RecognizeDocumentsRequest()
        request.textRecognitionOptions.useLanguageCorrection = true
        request.textRecognitionOptions.automaticallyDetectLanguage = true
        if let minimumTextHeightFraction {
            request.textRecognitionOptions.minimumTextHeightFraction = minimumTextHeightFraction
        }
        request.barcodeDetectionOptions.enabled = false
        return try? await request.perform(on: image)
    }

    /// A document reading of `image` as one layout.
    static func layout(of observations: [DocumentObservation], image: CGImage) -> RecognisedLayout {
        let render = PictureRegion.Render(region: CGRect(x: 0, y: 0, width: image.width, height: image.height), scale: 1)
        return RecognisedLayout(blocks: observations.flatMap { layout(of: $0.document, render: render).blocks })
    }

    private static func layout(of document: DocumentObservation.Container, render: PictureRegion.Render) -> RecognisedLayout {
        let title = document.title.map { block(.title, text: $0, transcript: $0.transcript, render: render) }
        let paragraphs = document.paragraphs.map { block(.paragraph, text: $0, transcript: $0.transcript, render: render) }
        let lists = document.lists.map { list in
            RecognisedLayout.List(rect: pageRect(of: list.boundingRegion.boundingBox, render: render), items: list.items.map { item in
                block(.listItem(marker: RecognisedLayout.listMarker(item.markerString)), text: item.content.text,
                      transcript: RecognisedLayout.listItemText(content: item.content.text.transcript, marker: item.markerString),
                      render: render)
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
