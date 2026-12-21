import CoreGraphics
import Foundation
import PDFKit
import UIKit

/// Recognises the text on one rendered page. The seam that keeps scanned-manual import
/// headless-testable: everything around it — which pages to send, how to assemble the result,
/// confidence counting, checkpointing, progress — is pure over this one call.
protocol ScannedPageReader: Sendable {
    func recognise(_ image: CGImage) async -> ScannedPageText
}

/// What a reader returns for one page. `confidence` is the mean of the recognised blocks'
/// confidences, or zero when nothing was recognised.
///
/// **The floor travels with the page** (Plan MA P7): readers' confidences sit on different
/// scales, so a page carries the floor it is counted low against. Nil is the line reading's,
/// `ScanRenderPolicy.lowConfidenceFloor`; a page the layout reading read carries
/// `RecognisedLayout.lowConfidenceFloor`.
///
/// `readingFailed` marks a page Vision did not answer for, as opposed to a page with no text: the
/// import does not keep it in its checkpoint, so a resumed import reads it again.
struct ScannedPageText: Equatable, Sendable {
    let text: String
    let confidence: Float
    let lowConfidenceFloor: Float?
    let readingFailed: Bool

    init(text: String, confidence: Float, lowConfidenceFloor: Float? = nil, readingFailed: Bool = false) {
        self.text = text
        self.confidence = confidence
        self.lowConfidenceFloor = lowConfidenceFloor
        self.readingFailed = readingFailed
    }

    static let empty = ScannedPageText(text: "", confidence: 0)
    /// Vision failed on the page: nothing read, and nothing to keep.
    static let failed = ScannedPageText(text: "", confidence: 0, readingFailed: true)
}

/// The production reader: Apple Vision through the app's existing `OCRService`. On-device only.
struct VisionScannedPageReader: ScannedPageReader {
    private let ocr: OCRService

    init(ocr: OCRService = OCRService()) { self.ocr = ocr }

    func recognise(_ image: CGImage) async -> ScannedPageText {
        let result = await ocr.recognizeText(in: image)
        if result.failed { return .failed }
        guard !result.blocks.isEmpty else { return .empty }
        let mean = result.blocks.map(\.confidence).reduce(0, +) / Float(result.blocks.count)
        return ScannedPageText(text: result.text, confidence: mean)
    }
}

/// Personal scans retain the existing capture rule: recognised secrets are removed before any
/// checkpoint or document index is written. Page images remain the user's original evidence. Only
/// the text changes: the page keeps its confidence, its floor and whether its reading failed.
struct PersonalManualPageReader: ScannedPageReader {
    let reader: any ScannedPageReader
    func recognise(_ image: CGImage) async -> ScannedPageText {
        let page = await reader.recognise(image)
        return .init(text: SecretPatterns.redact(page.text).redacted, confidence: page.confidence,
                     lowConfidenceFloor: page.lowConfidenceFloor, readingFailed: page.readingFailed)
    }
}

/// How a page is rasterised for recognition, as a function of device state. Pure.
///
/// 200 dpi is what Vision wants for body text and small table type on a letter page (about
/// 1,700 × 2,200 pixels). Under thermal pressure the import should finish rather than throttle
/// to a crawl, so the resolution steps down instead of the work stopping.
struct ScanRenderPolicy: Equatable, Sendable {
    var nominalDPI: Int = 200
    var reducedDPI: Int = 150
    /// A page whose mean block confidence is below this is kept but counted as low confidence:
    /// the line reading's floor, for a page that carries none of its own
    /// (`ScannedPageText.lowConfidenceFloor`).
    var lowConfidenceFloor: Float = 0.5

    init(nominalDPI: Int = 200, reducedDPI: Int = 150, lowConfidenceFloor: Float = 0.5) {
        self.nominalDPI = nominalDPI
        self.reducedDPI = reducedDPI
        self.lowConfidenceFloor = lowConfidenceFloor
    }

    func dpi(for thermal: ProcessInfo.ThermalState) -> Int {
        switch thermal {
        case .nominal, .fair: return nominalDPI
        case .serious, .critical: return reducedDPI
        @unknown default: return reducedDPI
        }
    }

    /// Whether `page` counts as low confidence: under its own floor when it carries one (the
    /// layout reading's), else under `lowConfidenceFloor`.
    func isLowConfidence(_ page: ScannedPageText) -> Bool {
        page.confidence < (page.lowConfidenceFloor ?? lowConfidenceFloor)
    }
}

/// Rasterises a PDF page for recognition.
enum PDFPageRasterizer {
    /// Render `page` at `dpi`, capped so a poster-sized drawing cannot allocate an absurd bitmap.
    static func image(for page: PDFPage, dpi: Int, maxPixels: Int = 4_000) -> CGImage? {
        let bounds = page.bounds(for: .mediaBox)
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        let scale = CGFloat(dpi) / 72
        var size = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        let longest = max(size.width, size.height)
        if longest > CGFloat(maxPixels) {
            let factor = CGFloat(maxPixels) / longest
            size = CGSize(width: size.width * factor, height: size.height * factor)
        }
        return page.thumbnail(of: size, for: .mediaBox).cgImage
    }
}

/// Recognised pages of one document, persisted as they arrive so a 300-page scan that is
/// interrupted (app backgrounded, phone locked, import cancelled) resumes where it stopped
/// instead of starting over. Keyed by the document's content hash, so a replaced file never
/// resumes from another file's pages.
struct OCRCheckpoint: Codable, Equatable {
    struct Page: Codable, Equatable {
        let index: Int
        let text: String
        let confidence: Float
        /// The page's own low-confidence floor (`ScannedPageText.lowConfidenceFloor`). Absent in a
        /// checkpoint written before the layout reading (Plan MA P7): those pages were read by the
        /// line reading and count against its floor. Written only when set, so a line-read page's
        /// entry is as it always was.
        var lowConfidenceFloor: Float? = nil

        init(index: Int, text: String, confidence: Float, lowConfidenceFloor: Float? = nil) {
            self.index = index
            self.text = text
            self.confidence = confidence
            self.lowConfidenceFloor = lowConfidenceFloor
        }

        private enum CodingKeys: String, CodingKey { case index, text, confidence, lowConfidenceFloor }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            index = try container.decode(Int.self, forKey: .index)
            text = try container.decode(String.self, forKey: .text)
            confidence = try container.decode(Float.self, forKey: .confidence)
            lowConfidenceFloor = try container.decodeIfPresent(Float.self, forKey: .lowConfidenceFloor)
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(index, forKey: .index)
            try container.encode(text, forKey: .text)
            try container.encode(confidence, forKey: .confidence)
            try container.encodeIfPresent(lowConfidenceFloor, forKey: .lowConfidenceFloor)
        }

        /// The page as a reader returned it.
        var scannedPageText: ScannedPageText {
            ScannedPageText(text: text, confidence: confidence, lowConfidenceFloor: lowConfidenceFloor)
        }
    }

    var contentHash: String
    var pages: [Int: Page] = [:]

    init(contentHash: String, pages: [Int: Page] = [:]) {
        self.contentHash = contentHash
        self.pages = pages
    }

    static let directoryName = "_ocr"

    static func url(in directory: URL, contentHash: String) -> URL {
        directory.appendingPathComponent(directoryName, isDirectory: true)
            .appendingPathComponent("\(contentHash).json")
    }

    static func load(from directory: URL, contentHash: String) -> OCRCheckpoint {
        let url = url(in: directory, contentHash: contentHash)
        guard let data = try? Data(contentsOf: url),
              let checkpoint = try? JSONDecoder().decode(OCRCheckpoint.self, from: data),
              checkpoint.contentHash == contentHash else {
            return OCRCheckpoint(contentHash: contentHash)
        }
        return checkpoint
    }

    func save(to directory: URL) throws {
        let url = Self.url(in: directory, contentHash: contentHash)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
    }

    static func remove(from directory: URL, contentHash: String) {
        try? FileManager.default.removeItem(at: url(in: directory, contentHash: contentHash))
    }
}
