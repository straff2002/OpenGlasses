import CoreImage
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import Vision

// Plan MA P7's Mac measurement: the line reading (`VisionScannedPageReader`, through the app's
// `OCRService`) against the layout reading (`VisionLayoutPageReader`) on born-digital pages, rendered
// as the import renders a scan (`PDFPageRasterizer`, `ScanRenderPolicy`'s 200 dpi) and then degraded
// to look like one. The page's own text layer is the reference; `WordsFoundAdded` scores each
// reading. Compiled by run.sh with the app's reader sources unchanged. See README.md.
//
// Prints counts and rates only: never a word of a page, a title or a file path. Per-page numbers
// go to a rows file in the work folder (outside every git working tree), so the report can be
// re-run without reading again (SCAN_READING_BENCH_ROWS).

// MARK: - Settings

let env = ProcessInfo.processInfo.environment

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("scan-reading-bench: \(message)\n".utf8))
    exit(1)
}

func note(_ message: String) {
    FileHandle.standardError.write(Data((message + "\n").utf8))
}

/// The degradations, in report order. `dpi150` is a render at the policy's reduced resolution, not
/// an image operation.
enum Degradation: String, CaseIterable {
    case clean, blur1, blur2, blur3, blur5, jpeg30, noise, rotate, dpi150

    var label: String {
        switch self {
        case .clean: return "clean 200 dpi"
        case .blur1: return "blur sigma 1"
        case .blur2: return "blur sigma 2"
        case .blur3: return "blur sigma 3"
        case .blur5: return "blur sigma 5"
        case .jpeg30: return "JPEG quality 30"
        case .noise: return "noise sigma 24"
        case .rotate: return "rotate 1.5 deg"
        case .dpi150: return "150 dpi"
        }
    }
}

/// One reading of one page variant: numbers only.
struct Row: Codable {
    var doc: Int          // the manual's place in the run, from 1
    var page: Int         // the sample's place within its manual, from 1 (never the page number)
    var degradation: String
    var reader: String    // line, layout, or a prototype's name
    var found: Double
    var added: Double
    var confidence: Float
    var referenceWords: Int
    var testWords: Int
    var regions: Int = 0
    var emptyRegions: Int = 0
    var regionsUnderFloor: Int = 0
    var headings: Int = 0
    var headingsChangeText: Bool = false
    var fellBack: Bool = false
    var seconds: Double = 0
}

// MARK: - Images

let ciContext = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!])

func cgImage(_ image: CIImage, extent: CGRect) -> CGImage? {
    ciContext.createCGImage(image, from: extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
}

/// A seeded generator, so every run degrades the same pages the same way.
struct SplitMix64: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

func degraded(_ source: CGImage, _ degradation: Degradation, seed: UInt64) -> CGImage? {
    let input = CIImage(cgImage: source)
    let extent = input.extent
    switch degradation {
    case .clean, .dpi150:
        return source
    case .blur1, .blur2, .blur3, .blur5:
        let sigma: Double = degradation == .blur1 ? 1 : degradation == .blur2 ? 2 : degradation == .blur3 ? 3 : 5
        return cgImage(input.clampedToExtent().applyingGaussianBlur(sigma: sigma).cropped(to: extent), extent: extent)
    case .rotate:
        let centre = CGPoint(x: extent.midX, y: extent.midY)
        let turn = CGAffineTransform(translationX: centre.x, y: centre.y)
            .rotated(by: 1.5 * .pi / 180).translatedBy(x: -centre.x, y: -centre.y)
        let white = CIImage(color: .white).cropped(to: extent)
        return cgImage(input.transformed(by: turn).composited(over: white).cropped(to: extent), extent: extent)
    case .jpeg30:
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, source, [kCGImageDestinationLossyCompressionQuality: 0.3] as CFDictionary)
        guard CGImageDestinationFinalize(destination),
              let decoded = CGImageSourceCreateWithData(data, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(decoded, 0, nil)
    case .noise:
        // Additive grey noise, sigma 24 of 255, the same offset on each channel of a pixel.
        let width = source.width, height = source.height
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = context.data else { return nil }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
        let pixels = data.bindMemory(to: UInt8.self, capacity: width * height * 4)
        var rng = SplitMix64(state: seed)
        var spare: Double?
        func gaussian() -> Double {
            if let value = spare { spare = nil; return value }
            let u1 = max(Double(rng.next() >> 11) / Double(1 << 53), 1e-12)
            let u2 = Double(rng.next() >> 11) / Double(1 << 53)
            let r = (-2 * log(u1)).squareRoot()
            spare = r * sin(2 * .pi * u2)
            return r * cos(2 * .pi * u2)
        }
        for pixel in 0..<(width * height) {
            let offset = Int((gaussian() * 24).rounded())
            for channel in 0..<3 {
                let at = pixel * 4 + channel
                pixels[at] = UInt8(clamping: Int(pixels[at]) + offset)
            }
        }
        return context.makeImage()
    }
}

// MARK: - Reading

/// A reader that returns a reading already made, so the line reading is done once per image and
/// is what `VisionLayoutPageReader` falls back to, as it would read it.
struct Fixed: ScannedPageReader {
    let page: ScannedPageText
    func recognise(_ image: CGImage) async -> ScannedPageText { page }
}

let headingsOn = LayoutHeadingPolicy(writesHeadings: true)

/// The readers reported, in order: the two the app has, then the variants (`LayoutVariants.swift`).
/// Since the switch (2026-12-19) `layout` is the app's reader with the three measured changes, so
/// `layout-h005` reads the same and is a check on it; `layout-mapfix` is it at Vision's default
/// smallest text.
let readerNames = ["line", "layout", "layout-mapfix", "layout-h0", "layout-h005", "container-h005", "layout-drop03"]
/// The readers the floor and the fallback are worked out for.
let layoutReaders = ["layout", "layout-h0", "layout-h005"]

/// Every reading of one page variant, or nil when Vision stopped answering: the document reading
/// threw twice, two seconds apart. A process can get into that state, after which every request
/// fails until it exits, so the run stops there and is resumed in a new process
/// (`SCAN_READING_BENCH_RESUME`, which run.sh sets on exit code 75); a failed page is never scored.
func readings(of image: CGImage, reference: String, doc: Int, page: Int, degradation: Degradation) async -> [Row]? {
    var layout = await VisionLayoutPageReader.documentLayout(of: image)
    if layout == nil {
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        layout = await VisionLayoutPageReader.documentLayout(of: image)
    }
    guard layout != nil else { return nil }
    var rows: [Row] = []
    func row(_ reader: String, _ text: ScannedPageText, seconds: Double) -> Row {
        let score = WordsFoundAdded(reference: reference, test: text.text)
        return Row(doc: doc, page: page, degradation: degradation.rawValue, reader: reader, found: score.found,
                   added: score.added, confidence: text.confidence, referenceWords: score.referenceWords,
                   testWords: score.testWords, seconds: seconds)
    }
    var start = Date()
    let line = await VisionScannedPageReader().recognise(image)
    rows.append(row("line", line, seconds: Date().timeIntervalSince(start)))

    /// A layout read as the production reader composes it (headings off, the line reading as its
    /// fallback), with its regions and headings counted.
    func layoutRow(_ name: String, _ layout: RecognisedLayout?, seconds: Double) async -> Row {
        let read = await VisionLayoutPageReader(fallback: Fixed(page: line), layoutSource: { _ in layout }).recognise(image)
        var made = row(name, read, seconds: seconds)
        made.fellBack = layout?.scannedPageText() == nil
        if let layout {
            let measure = RegionReadingMeasure(layout: layout)
            made.regions = measure.regions
            made.emptyRegions = measure.empty
            made.regionsUnderFloor = measure.underFloor
            made.headings = headingsOn.headings(in: layout).count
            let on = await VisionLayoutPageReader(headingPolicy: headingsOn, fallback: Fixed(page: line),
                                                  layoutSource: { _ in layout }).recognise(image)
            made.headingsChangeText = on.text != read.text
        }
        return made
    }

    start = Date()
    layout = await VisionLayoutPageReader.documentLayout(of: image)
    rows.append(await layoutRow("layout", layout, seconds: Date().timeIntervalSince(start)))

    guard let mapfix = await LayoutVariants.documentLayout(of: image, minimumTextHeight: nil) else { return nil }
    rows.append(await layoutRow("layout-mapfix", mapfix.layout, seconds: 0))
    start = Date()
    guard let h0 = await LayoutVariants.documentLayout(of: image, minimumTextHeight: 0) else { return nil }
    rows.append(await layoutRow("layout-h0", h0.layout, seconds: Date().timeIntervalSince(start)))
    start = Date()
    guard let h005 = await LayoutVariants.documentLayout(of: image, minimumTextHeight: 0.005) else { return nil }
    rows.append(await layoutRow("layout-h005", h005.layout, seconds: Date().timeIntervalSince(start)))
    rows.append(row("container-h005", ScannedPageText(text: h005.container, confidence: h005.layout.meanConfidence), seconds: 0))
    // Regions under 0.3 left out of the app's layout, as the line reading leaves out lines.
    if let layout {
        let pruned = LayoutVariants.dropping(layout, under: 0.3)
        rows.append(row("layout-drop03", await VisionLayoutPageReader(fallback: Fixed(page: line), layoutSource: { _ in pruned }).recognise(image), seconds: 0))
    }
    return rows
}

// MARK: - Sampling

/// Every PDF under the given paths, sorted so the run's order (and its sample) doesn't depend on the
/// file system's.
func pdfs(under paths: [String]) -> [URL] {
    var found: [URL] = []
    for path in paths {
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) else { fail("a given path doesn't exist") }
        if isFolder.boolValue {
            let walker = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil)
            while let item = walker?.nextObject() as? URL {
                if item.pathExtension.lowercased() == "pdf" { found.append(item) }
            }
        } else if url.pathExtension.lowercased() == "pdf" {
            found.append(url)
        }
    }
    return found.sorted { $0.path < $1.path }
}

/// Up to `count` pages of `document` whose text layer has at least `minimumWords` words, drawn with
/// a generator seeded by `seed` and the document's place, in page order.
func sample(_ document: PDFDocument, count: Int, minimumWords: Int, seed: UInt64) -> (pages: [Int], eligible: Int) {
    let eligible = (0..<document.pageCount).filter { index in
        autoreleasepool { WordsFoundAdded.words(in: document.page(at: index)?.string ?? "").count >= minimumWords }
    }
    var rng = SplitMix64(state: seed)
    return (Array(eligible.shuffled(using: &rng).prefix(count)).sorted(), eligible.count)
}

// MARK: - Report

func mean(_ values: [Double]) -> Double { values.isEmpty ? .nan : values.reduce(0, +) / Double(values.count) }

func quantile(_ sorted: [Double], _ q: Double) -> Double {
    guard !sorted.isEmpty else { return .nan }
    let position = q * Double(sorted.count - 1)
    let low = Int(position.rounded(.down)), high = Int(position.rounded(.up))
    return sorted[low] + (sorted[high] - sorted[low]) * (position - Double(low))
}

func f2(_ value: Double) -> String { value.isNaN ? "-" : String(format: "%.3f", value) }
func pct(_ n: Int, _ d: Int) -> String { d == 0 ? "-" : String(format: "%.1f%%", 100 * Double(n) / Double(d)) }

/// The mean of `differences` and its 95% percentile bootstrap interval (2,000 resamples, fixed seed).
func interval(_ differences: [Double]) -> String {
    guard !differences.isEmpty else { return "-" }
    var rng = SplitMix64(state: 2026)
    var means: [Double] = []
    for _ in 0..<2000 {
        var total = 0.0
        for _ in differences.indices { total += differences[Int(rng.next() % UInt64(differences.count))] }
        means.append(total / Double(differences.count))
    }
    means.sort()
    return String(format: "%+.3f [%+.3f, %+.3f]", mean(differences), quantile(means, 0.025), quantile(means, 0.975))
}

/// The best threshold on `score` for flagging the rows where `positive` holds, by Youden's J
/// (true-positive rate minus false-positive rate), swept in steps of 0.01.
func youden(_ points: [(score: Double, positive: Bool)]) -> (threshold: Double, j: Double, tpr: Double, fpr: Double) {
    let positives = points.filter(\.positive).count, negatives = points.count - positives
    guard positives > 0, negatives > 0 else { return (.nan, .nan, .nan, .nan) }
    var best = (threshold: Double.nan, j: -2.0, tpr: 0.0, fpr: 0.0)
    for step in 1...99 {
        let t = Double(step) / 100
        let tp = points.filter { $0.positive && $0.score < t }.count
        let fp = points.filter { !$0.positive && $0.score < t }.count
        let tpr = Double(tp) / Double(positives), fpr = Double(fp) / Double(negatives)
        if tpr - fpr > best.j { best = (t, tpr - fpr, tpr, fpr) }
    }
    return best
}

func report(_ rows: [Row], label: String) {
    let readers = readerNames
    let pagesRead = Set(rows.map { "\($0.doc)/\($0.page)" }).count
    print("[SCAN] \(label): manuals \(Set(rows.map(\.doc)).count) · pages \(pagesRead) · readings \(rows.count)")
    print("[SCAN] reference: the page's text layer; found = share of its words read, added = share of the reading not on it")
    print("[SCAN]")
    print("[SCAN] degradation       reader         n    found mean/median   added mean/median   conf<0.5   fell back")
    var keyed: [String: Row] = [:]
    for row in rows { keyed["\(row.doc)/\(row.page)/\(row.degradation)/\(row.reader)"] = row }
    for degradation in Degradation.allCases {
        for reader in readers {
            let set = rows.filter { $0.degradation == degradation.rawValue && $0.reader == reader }
            guard !set.isEmpty else { continue }
            let found = set.map(\.found).sorted(), added = set.map(\.added).sorted()
            let low = set.filter { $0.confidence < 0.5 }.count
            let fell = reader.hasPrefix("layout") && reader != "layout-drop03" ? "\(set.filter(\.fellBack).count)" : "-"
            print("[SCAN] " + degradation.label.padding(toLength: 17, withPad: " ", startingAt: 0)
                  + " " + reader.padding(toLength: 14, withPad: " ", startingAt: 0)
                  + String(format: " %4d", set.count)
                  + "    \(f2(mean(found)))/\(f2(quantile(found, 0.5)))     \(f2(mean(added)))/\(f2(quantile(added, 0.5)))"
                  + "   \(pct(low, set.count).padding(toLength: 8, withPad: " ", startingAt: 0))   \(fell)")
        }
    }

    print("[SCAN]")
    print("[SCAN] paired by page, B against the line reading: share of pages B is worse by more than 0.02, and the mean")
    print("[SCAN] difference B − line with its 95% paired bootstrap interval over pages (2,000 resamples)")
    print("[SCAN] degradation       B              pairs  found worse  added worse  either   found better  Δfound                  Δadded")
    for degradation in Degradation.allCases.map(Optional.some) + [nil] {
        for reader in readers.dropFirst() {
            var pairs = 0, foundWorse = 0, addedWorse = 0, either = 0, foundBetter = 0
            var dFound: [Double] = [], dAdded: [Double] = []
            for row in rows where (degradation == nil || row.degradation == degradation!.rawValue) && row.reader == reader {
                guard let line = keyed["\(row.doc)/\(row.page)/\(row.degradation)/line"] else { continue }
                pairs += 1
                let fw = row.found < line.found - 0.02, aw = row.added > line.added + 0.02
                if fw { foundWorse += 1 }
                if aw { addedWorse += 1 }
                if fw || aw { either += 1 }
                if row.found > line.found + 0.02 { foundBetter += 1 }
                dFound.append(row.found - line.found)
                dAdded.append(row.added - line.added)
            }
            guard pairs > 0 else { continue }
            print("[SCAN] " + (degradation?.label ?? "all, pooled").padding(toLength: 17, withPad: " ", startingAt: 0)
                  + " " + reader.padding(toLength: 14, withPad: " ", startingAt: 0)
                  + String(format: " %5d", pairs)
                  + "  \(pct(foundWorse, pairs).padding(toLength: 11, withPad: " ", startingAt: 0))"
                  + "  \(pct(addedWorse, pairs).padding(toLength: 11, withPad: " ", startingAt: 0))"
                  + "  \(pct(either, pairs).padding(toLength: 6, withPad: " ", startingAt: 0))"
                  + "   \(pct(foundBetter, pairs).padding(toLength: 11, withPad: " ", startingAt: 0))"
                  + "  \(interval(dFound).padding(toLength: 22, withPad: " ", startingAt: 0))  \(interval(dAdded))")
        }
    }

    print("[SCAN]")
    print("[SCAN] page confidence deciles (10th … 90th)")
    for degradation in Degradation.allCases {
        for reader in ["line"] + layoutReaders {
            let set = rows.filter { $0.degradation == degradation.rawValue && $0.reader == reader && !$0.fellBack }
            guard !set.isEmpty else { continue }
            let sorted = set.map { Double($0.confidence) }.sorted()
            let deciles = (1...9).map { String(format: "%.2f", quantile(sorted, Double($0) / 10)) }.joined(separator: " ")
            print("[SCAN] " + degradation.label.padding(toLength: 17, withPad: " ", startingAt: 0)
                  + " " + reader.padding(toLength: 12, withPad: " ", startingAt: 0) + " " + deciles)
        }
    }

    print("[SCAN]")
    print("[SCAN] layout regions (RegionReadingMeasure, floor 0.5) and headings found by line height")
    print("[SCAN] degradation       reader        pages   regions/page   empty   under floor   pages with a heading   headings change text")
    for degradation in Degradation.allCases { for reader in layoutReaders {
        let set = rows.filter { $0.degradation == degradation.rawValue && $0.reader == reader && !$0.fellBack }
        guard !set.isEmpty else { continue }
        let regions = set.reduce(0) { $0 + $1.regions }
        let empty = set.reduce(0) { $0 + $1.emptyRegions }, under = set.reduce(0) { $0 + $1.regionsUnderFloor }
        print("[SCAN] " + degradation.label.padding(toLength: 17, withPad: " ", startingAt: 0)
              + " " + reader.padding(toLength: 12, withPad: " ", startingAt: 0)
              + String(format: " %5d   %12.1f", set.count, Double(regions) / Double(set.count))
              + "   \(pct(empty, regions).padding(toLength: 5, withPad: " ", startingAt: 0))"
              + "   \(pct(under, regions).padding(toLength: 11, withPad: " ", startingAt: 0))"
              + "   \(pct(set.filter { $0.headings > 0 }.count, set.count).padding(toLength: 20, withPad: " ", startingAt: 0))"
              + "   \(pct(set.filter(\.headingsChangeText).count, set.count))")
    } }

    // The floor. The line reading's 0.5 floor is the import's decision today: step 1 finds the words-
    // found level it separates best (Youden's J over every degraded page the line reading read), and
    // step 2 the layout confidence that best separates the layout reading's pages at that same level.
    print("[SCAN]")
    let lineRows = rows.filter { $0.reader == "line" }
    var bestLevel = (level: Double.nan, j: -2.0, tpr: 0.0, fpr: 0.0)
    for step in 5...99 {
        let level = Double(step) / 100
        let positives = lineRows.filter { $0.found < level }, negatives = lineRows.filter { $0.found >= level }
        guard !positives.isEmpty, !negatives.isEmpty else { continue }
        let tpr = Double(positives.filter { $0.confidence < 0.5 }.count) / Double(positives.count)
        let fpr = Double(negatives.filter { $0.confidence < 0.5 }.count) / Double(negatives.count)
        if tpr - fpr > bestLevel.j { bestLevel = (level, tpr - fpr, tpr, fpr) }
    }
    let lowShareLine = lineRows.filter { $0.confidence < 0.5 }.count
    print("[FLOOR] line reading, floor 0.5: flags \(pct(lowShareLine, lineRows.count)) of \(lineRows.count) page readings; "
          + "it best separates pages with words found under \(f2(bestLevel.level)) "
          + "(J \(f2(bestLevel.j)): flags \(pct(Int((bestLevel.tpr * 1000).rounded()), 1000)) of them, "
          + "\(pct(Int((bestLevel.fpr * 1000).rounded()), 1000)) of the rest)")
    if !bestLevel.level.isNaN { for reader in layoutReaders {
        let layoutRows = rows.filter { $0.reader == reader && !$0.fellBack }
        guard !layoutRows.isEmpty else { continue }
        print("[FLOOR] \(reader):")
        let fit = youden(layoutRows.map { (Double($0.confidence), $0.found < bestLevel.level) })
        let atFloor = layoutRows.filter { $0.confidence < 0.5 }.count
        print("[FLOOR]   same words-found level: best floor \(f2(fit.threshold)) (J \(f2(fit.j)): flags "
              + "\(pct(Int((fit.tpr * 1000).rounded()), 1000)) of pages under the level, \(pct(Int((fit.fpr * 1000).rounded()), 1000)) of the rest); "
              + "at 0.5 it would flag \(pct(atFloor, layoutRows.count)) of \(layoutRows.count)")
        // The alternative: the floor that flags as many of the same page readings as the line floor does.
        let sorted = layoutRows.map { Double($0.confidence) }.sorted()
        let share = Double(lowShareLine) / Double(max(lineRows.count, 1))
        print("[FLOOR]   same share flagged as the line floor (\(String(format: "%.1f%%", 100 * share))): floor \(f2(quantile(sorted, share)))")
        for t in [0.3, 0.35, 0.4, 0.45, 0.5] {
            let flagged = layoutRows.filter { Double($0.confidence) < t }
            let clean = layoutRows.filter { $0.degradation == "clean" }
            print("[FLOOR]   layout floor \(String(format: "%.2f", t)): flags \(pct(flagged.count, layoutRows.count)) of all, "
                  + "\(pct(clean.filter { Double($0.confidence) < t }.count, clean.count)) of clean pages; "
                  + "mean found of flagged \(f2(mean(flagged.map(\.found)))), of the rest \(f2(mean(layoutRows.filter { Double($0.confidence) >= t }.map(\.found))))")
        }
    } }
    do {
        let lineFlagged = lineRows.filter { $0.confidence < 0.5 }
        print("[FLOOR]   line floor 0.50: flags \(pct(lineFlagged.count, lineRows.count)) of all, "
              + "\(pct(lineRows.filter { $0.degradation == "clean" && $0.confidence < 0.5 }.count, lineRows.filter { $0.degradation == "clean" }.count)) of clean pages; "
              + "mean found of flagged \(f2(mean(lineFlagged.map(\.found)))), of the rest \(f2(mean(lineRows.filter { $0.confidence >= 0.5 }.map(\.found))))")
    }

    // Prototype: fall back to the line reading per page when the layout reading's confidence is
    // under a threshold (simulated from the two readings already made; the cost is the share of
    // pages read twice).
    print("[SCAN]")
    print("[PROTO] a layout reader falling back to the line reading when its page confidence is under t (pages read twice in brackets)")
    for reader in layoutReaders { for t in [0.4, 0.5, 0.55, 0.6] {
        var parts: [String] = []
        for degradation in Degradation.allCases {
            var pairs = 0, worse = 0, twice = 0
            var found: [Double] = []
            for row in rows where row.degradation == degradation.rawValue && row.reader == reader {
                guard let line = keyed["\(row.doc)/\(row.page)/\(row.degradation)/line"] else { continue }
                pairs += 1
                let useLine = Double(row.confidence) < t
                if useLine { twice += 1 }
                let chosen = useLine ? line : row
                found.append(chosen.found)
                if chosen.found < line.found - 0.02 || chosen.added > line.added + 0.02 { worse += 1 }
            }
            guard pairs > 0 else { continue }
            parts.append("\(degradation.rawValue) worse \(pct(worse, pairs)) found \(f2(mean(found))) [\(pct(twice, pairs))]")
        }
        print("[PROTO] \(reader) t=\(String(format: "%.2f", t)): " + parts.joined(separator: " · "))
    } }
    let seconds = rows.filter { $0.reader == "line" }.map(\.seconds).sorted()
    let layoutSeconds = rows.filter { $0.reader == "layout" }.map(\.seconds).sorted()
    let h005Seconds = rows.filter { $0.reader == "layout-h005" }.map(\.seconds).sorted()
    print("[SCAN] seconds per reading (median, 90th): line \(f2(quantile(seconds, 0.5))), \(f2(quantile(seconds, 0.9))) · "
          + "layout \(f2(quantile(layoutSeconds, 0.5))), \(f2(quantile(layoutSeconds, 0.9))) · "
          + "layout-h005 \(f2(quantile(h005Seconds, 0.5))), \(f2(quantile(h005Seconds, 0.9)))")
}

// MARK: - Main

@main
struct ScanReadingBench {
    static func main() async {
        let label = env["SCAN_READING_BENCH_LABEL"] ?? "local manuals"
        if let rowsPath = env["SCAN_READING_BENCH_ROWS"] {
            guard let data = FileManager.default.contents(atPath: (rowsPath as NSString).expandingTildeInPath) else { fail("can't read SCAN_READING_BENCH_ROWS") }
            let rows = String(decoding: data, as: UTF8.self).split(separator: "\n")
                .compactMap { try? JSONDecoder().decode(Row.self, from: Data($0.utf8)) }
            report(rows, label: label)
            return
        }
        let paths = Array(CommandLine.arguments.dropFirst())
        guard !paths.isEmpty else { fail("give one or more PDFs or folders of PDFs") }
        guard let workPath = env["SCAN_READING_BENCH_WORKDIR"] else { fail("set SCAN_READING_BENCH_WORKDIR to a folder outside the repository") }
        let work = URL(fileURLWithPath: (workPath as NSString).expandingTildeInPath, isDirectory: true).resolvingSymlinksInPath()
        try? FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        var ancestor = work
        while ancestor.pathComponents.count > 1 {
            if FileManager.default.fileExists(atPath: ancestor.appendingPathComponent(".git").path) {
                fail("SCAN_READING_BENCH_WORKDIR must be outside every git working tree")
            }
            ancestor.deleteLastPathComponent()
        }
        let perManual = Int(env["SCAN_READING_BENCH_PAGES"] ?? "6") ?? 6
        let seed = UInt64(env["SCAN_READING_BENCH_SEED"] ?? "7") ?? 7
        let minimumWords = Int(env["SCAN_READING_BENCH_MIN_WORDS"] ?? "40") ?? 40
        let chosen: [Degradation] = env["SCAN_READING_BENCH_DEGRADATIONS"].map { list in
            list.split(separator: ",").map { name in
                guard let d = Degradation(rawValue: String(name)) else { fail("unknown degradation") }
                return d
            }
        } ?? Degradation.allCases
        let policy = ScanRenderPolicy()

        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.dateFormat = "yyyyMMdd-HHmmss"
        // SCAN_READING_BENCH_RESUME=1 carries on the newest rows file in the work folder: page variants
        // already read there are not read again.
        var rows: [Row] = []
        var rowsFile = work.appendingPathComponent("rows-\(stamp.string(from: Date())).jsonl")
        if env["SCAN_READING_BENCH_RESUME"] == "1",
           let newest = (try? FileManager.default.contentsOfDirectory(atPath: work.path))?
            .filter({ $0.hasPrefix("rows-") && $0.hasSuffix(".jsonl") }).sorted().last {
            rowsFile = work.appendingPathComponent(newest)
            let data = FileManager.default.contents(atPath: rowsFile.path) ?? Data()
            rows = String(decoding: data, as: UTF8.self).split(separator: "\n")
                .compactMap { try? JSONDecoder().decode(Row.self, from: Data($0.utf8)) }
        } else {
            FileManager.default.createFile(atPath: rowsFile.path, contents: nil)
        }
        let done = Set(rows.map { "\($0.doc)/\($0.page)/\($0.degradation)" })
        guard let out = try? FileHandle(forWritingTo: rowsFile) else { fail("can't write the rows file") }
        _ = try? out.seekToEnd()

        let files = pdfs(under: paths)
        guard !files.isEmpty else { fail("no PDFs under the given paths") }
        var skippedManuals = 0, eligiblePages = 0, totalPages = 0
        let encoder = JSONEncoder()
        for (offset, file) in files.enumerated() {
            guard let document = PDFDocument(url: file) else { skippedManuals += 1; continue }
            let picked = sample(document, count: perManual, minimumWords: minimumWords, seed: seed &+ UInt64(offset) &* 7919)
            totalPages += document.pageCount
            eligiblePages += picked.eligible
            if picked.pages.isEmpty { skippedManuals += 1 }
            for (place, index) in picked.pages.enumerated() {
                guard let page = document.page(at: index) else { continue }
                let reference = page.string ?? ""
                // The page is rendered once at each resolution; every degradation starts from it.
                let nominal = autoreleasepool { PDFPageRasterizer.image(for: page, dpi: policy.nominalDPI) }
                for degradation in chosen where !done.contains("\(offset + 1)/\(place + 1)/\(degradation.rawValue)") {
                    let image: CGImage? = autoreleasepool {
                        let rendered = degradation == .dpi150 ? PDFPageRasterizer.image(for: page, dpi: policy.reducedDPI) : nominal
                        return rendered.flatMap { degraded($0, degradation, seed: seed &+ UInt64(offset * 1000 + index)) }
                    }
                    guard let image else { continue }
                    guard let made = await readings(of: image, reference: reference, doc: offset + 1, page: place + 1, degradation: degradation) else {
                        try? out.close()
                        note("Vision stopped answering at manual \(offset + 1) sample \(place + 1); run again with SCAN_READING_BENCH_RESUME=1")
                        exit(75)
                    }
                    rows += made
                    for row in made { if let line = try? encoder.encode(row) { out.write(line + Data([10])) } }
                }
                note("manual \(offset + 1)/\(files.count) · sample \(place + 1)/\(picked.pages.count)")
            }
        }
        try? out.close()
        print("[SCAN] manuals \(files.count) (\(skippedManuals) unreadable or with no page of \(minimumWords)+ words) · "
              + "pages \(totalPages), \(eligiblePages) eligible · up to \(perManual) sampled per manual, seed \(seed)")
        report(rows, label: label)
        print("[SCAN] rows: \(rows.count) in the work folder as \(rowsFile.lastPathComponent)")
    }
}
