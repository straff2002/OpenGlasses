import Foundation
import PDFKit

// RETRIEVAL_EVAL_SCAN's reader (Plan MA P7): a PDF's text as the app's scanned import would make
// it, every page treated as a scan. The text layer is ignored; each page is rendered as the import
// renders one (`PDFPageRasterizer` at `ScanRenderPolicy`'s nominal dpi) and read by the app's own
// reader, compiled unchanged: the line reading (`VisionScannedPageReader`, through `OCRService`) or
// the layout reading (`VisionLayoutPageReader`, the line reading its fallback). Each page's text is
// trimmed as `VaultDocumentExtractor` trims a recognised page, and written in the page structure
// `Scripts/extract-manual-text.swift` writes ("# title", then "Page N" before each page, "(no text
// on this page)" for an empty one), so a scanned run and a text-layer run reach the chunker alike.
//
//   retrieval-eval-scan <manual.pdf> line <out.md>
//   retrieval-eval-scan <manual.pdf> layout <out-headings-off.md> <out-headings-on.md>
//   retrieval-eval-scan <manual.pdf> layout-candidate <out-headings-off.md> <out-headings-on.md>
//
// The layout reading is made once per page and written twice, headings off (production) and on
// (`LayoutHeadingPolicy(writesHeadings: true)`). Since the switch (2026-12-19) `layout` is the
// app's reader with the three measured changes (list items from their content, a list inside a
// table written once, the smallest text at 0.005). `layout-candidate` is the same mapping with the
// smallest text the document reading reads set to RETRIEVAL_EVAL_SCAN_MIN_TEXT (a share of the
// image height, default 0.005, which reads as `layout`), through the scan bench's
// `Scripts/scan-reading-bench/LayoutVariants.swift`.
// RETRIEVAL_EVAL_SCAN_PAGES=<n> reads only the first n pages (the rest are written as empty). Prints
// counts only, on stderr.
//
// Vision can stop answering in a long-running process: every request then fails until the process
// exits. The reader keeps the pages it has read in `<out>.partial.json` and exits 75 when the
// document reading throws twice, or when the line reading comes back empty on a page whose text
// layer has words and the document reading then throws (the line reading swallows Vision's
// errors). retrieval-eval runs it again, and it resumes from there. A page that only failed is
// never written as empty.

@main
struct RetrievalEvalScan {
    static func main() async {
        let args = Array(CommandLine.arguments.dropFirst())
        guard args.count >= 3, let document = PDFDocument(url: URL(fileURLWithPath: args[0])) else {
            fail("usage: retrieval-eval-scan <manual.pdf> line <out.md> | layout <off.md> <on.md>")
        }
        let mode = args[1]
        guard mode == "line" && args.count == 3 || ["layout", "layout-candidate"].contains(mode) && args.count == 4 else {
            fail("the reader is line, layout or layout-candidate")
        }
        let env = ProcessInfo.processInfo.environment
        let cap = env["RETRIEVAL_EVAL_SCAN_PAGES"].flatMap(Int.init) ?? Int.max
        let candidateMinimumText = env["RETRIEVAL_EVAL_SCAN_MIN_TEXT"].flatMap(Float.init) ?? VisionLayoutPageReader.minimumTextHeightFraction
        let policy = ScanRenderPolicy()
        let title = "# \(URL(fileURLWithPath: args[0]).deletingPathExtension().lastPathComponent)\n"
        let outputCount = mode == "line" ? 1 : 2
        // Pages read so far, kept beside the output so a run Vision stopped part-way resumes there.
        let checkpointURL = URL(fileURLWithPath: args[2] + ".partial.json")
        var done = (try? JSONDecoder().decode([Int: Checkpoint].self, from: Data(contentsOf: checkpointURL))) ?? [:]
        func save() {
            do { try JSONEncoder().encode(done).write(to: checkpointURL, options: .atomic) } catch { fail("can't write the checkpoint") }
        }
        let layoutOf: (CGImage) async -> RecognisedLayout? = { image in
            mode == "layout" ? await VisionLayoutPageReader.documentLayout(of: image)
                : mode == "layout-candidate" ? await LayoutVariants.documentLayout(of: image, minimumTextHeight: candidateMinimumText)?.layout : nil
        }
        for index in 0..<min(document.pageCount, cap) where done[index] == nil {
            guard let page = document.page(at: index),
                  let image = autoreleasepool(invoking: { PDFPageRasterizer.image(for: page, dpi: policy.nominalDPI) }) else {
                done[index] = Checkpoint(texts: Array(repeating: "", count: outputCount), low: true, fellBack: false)
                continue
            }
            let line = Lazy { await VisionScannedPageReader().recognise(image) }
            var pages: [ScannedPageText]
            var fell = false
            if mode == "line" {
                pages = [await line.value()]
            } else {
                var layout = await layoutOf(image)
                if layout == nil {
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    layout = await layoutOf(image)
                }
                // The document reading threw twice: Vision has stopped answering in this process.
                guard let layout else { save(); stopped(at: index) }
                fell = layout.scannedPageText() == nil
                let fallback = LazyReader(line: line)
                pages = [
                    await VisionLayoutPageReader(fallback: fallback, layoutSource: { _ in layout }).recognise(image),
                    await VisionLayoutPageReader(headingPolicy: LayoutHeadingPolicy(writesHeadings: true), fallback: fallback,
                                                 layoutSource: { _ in layout }).recognise(image),
                ]
            }
            // The line reading swallows Vision's errors (`OCRService`), so an empty reading of a page
            // whose text layer has words is checked with the document reading: if that throws too,
            // Vision has stopped answering. The text layer is used for nothing else.
            if pages[0].text.isEmpty, WordsFoundAdded.words(in: page.string ?? "").count >= 20,
               await VisionLayoutPageReader.documentLayout(of: image) == nil {
                save(); stopped(at: index)
            }
            done[index] = Checkpoint(texts: pages.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) },
                                     low: policy.isLowConfidence(pages[0]), fellBack: fell)
            if (index + 1) % 25 == 0 {
                save()
                FileHandle.standardError.write(Data("scan \(mode): page \(index + 1)/\(document.pageCount)\n".utf8))
            }
        }
        var outputs = Array(repeating: title, count: outputCount)
        for index in 0..<document.pageCount {
            let texts = done[index]?.texts ?? Array(repeating: "", count: outputCount)
            for i in outputs.indices {
                outputs[i] += "\nPage \(index + 1)\n\n" + (texts[i].isEmpty ? "(no text on this page)\n" : texts[i] + "\n")
            }
        }
        for (i, text) in outputs.enumerated() {
            do { try text.write(to: URL(fileURLWithPath: args[2 + i]), atomically: true, encoding: .utf8) } catch { fail("can't write the text") }
        }
        try? FileManager.default.removeItem(at: checkpointURL)
        let read = done.count, low = done.values.filter(\.low).count, fellBack = done.values.filter(\.fellBack).count
        let empty = done.values.filter { $0.texts[0].isEmpty }.count
        FileHandle.standardError.write(Data("scan \(mode): \(document.pageCount) pages, \(read) read, \(empty) empty, \(low) under the floor, \(fellBack) fell back to the line reading\n".utf8))
    }

    struct Checkpoint: Codable {
        let texts: [String]
        let low: Bool
        let fellBack: Bool
    }

    /// Exit code 75: the caller runs the reader again, which resumes from the checkpoint.
    static func stopped(at index: Int) -> Never {
        FileHandle.standardError.write(Data("retrieval-eval-scan: Vision stopped answering at page \(index + 1); resume in a new process\n".utf8))
        exit(75)
    }

    static func fail(_ message: String) -> Never {
        FileHandle.standardError.write(Data("retrieval-eval-scan: \(message)\n".utf8))
        exit(1)
    }
}

/// The line reading of one page, made at most once however many readers fall back to it.
final class Lazy: @unchecked Sendable {
    private let make: @Sendable () async -> ScannedPageText
    private var made: ScannedPageText?
    init(_ make: @escaping @Sendable () async -> ScannedPageText) { self.make = make }
    func value() async -> ScannedPageText {
        if let made { return made }
        let page = await make()
        made = page
        return page
    }
}

struct LazyReader: ScannedPageReader {
    let line: Lazy
    func recognise(_ image: CGImage) async -> ScannedPageText { await line.value() }
}
