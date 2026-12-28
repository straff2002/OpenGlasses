import Foundation
import Vision
import CoreGraphics
import CoreImage
import ImageIO

/// Reusable on-device OCR over Apple Vision. Privacy-first: images never leave the device.
///
/// Shared by the Reading Accessibility feature (A1) and Field Assist's `equipment_lookup` (reading
/// nameplates/error displays). Returns text in reading order plus per-block bounding boxes.
///
/// **A tilted photo is levelled before it is read.** Lines are put in order by their height on the
/// picture, so a photo held a couple of degrees off mixes the rows of a table. The first reading says
/// which way its lines run (`TextTilt`); when that is not level, the picture is turned and read again.
/// A level photo is read once, as before.
struct OCRService {

    struct Block: Equatable {
        let text: String
        let confidence: Float
        /// Vision-normalized bounding box (origin bottom-left, 0–1), on the picture as it was read: a
        /// levelled photo's boxes are on the turned picture, not the photo handed in.
        let boundingBox: CGRect
    }

    struct Result: Equatable {
        let text: String
        let blocks: [Block]
        /// Vision threw: nothing was read, which is not the same as a page with no text.
        var failed = false
        var isEmpty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    /// Minimum per-observation confidence to keep (0–1).
    var minimumConfidence: Float = 0.3

    init(minimumConfidence: Float = 0.3) {
        self.minimumConfidence = minimumConfidence
    }

    /// Recognize text in image data (e.g. a captured JPEG), the way up its own orientation says.
    /// Returns an empty result on failure.
    func recognizeText(in data: Data) async -> Result {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return Result(text: "", blocks: []) }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let orientation = (properties?[kCGImagePropertyOrientation] as? NSNumber)
            .flatMap { CGImagePropertyOrientation(rawValue: $0.uint32Value) } ?? .up
        return await recognizeText(in: cgImage, orientation: orientation)
    }

    /// Recognize text in a CGImage, sorted top-to-bottom then left-to-right (natural reading order).
    /// `orientation` is how the pixels must be turned to be the right way up.
    func recognizeText(in cgImage: CGImage, orientation: CGImagePropertyOrientation = .up) async -> Result {
        guard let first = read(cgImage, orientation: orientation) else { return Result(text: "", blocks: [], failed: true) }
        guard let tilt = TextTilt.degrees(of: first.map(\.line)), abs(tilt) >= TextTilt.worthLevelling else {
            return Self.result(first)
        }
        if !Task.isCancelled,
           let level = autoreleasepool(invoking: { TextTilt.level(cgImage, orientation: orientation, tilt: tilt) }),
           let second = read(level, orientation: .up),
           TextTilt.keepsTheText(of: first.map(\.block.text), in: second.map(\.block.text)) {
            return Self.result(second)
        }
        // The turned picture could not be made or read less, so the first reading stands, put in
        // order along its own lines.
        return Self.result(first, tilt: tilt)
    }

    /// A recognised block, and where its line runs in pixels.
    private struct Piece {
        let block: Block
        let line: TextTilt.Line
        let imageHeight: CGFloat
    }

    /// One pass of Vision. Nil when it threw.
    private func read(_ cgImage: CGImage, orientation: CGImagePropertyOrientation) -> [Piece]? {
        // Vision's Objective-C requests and observations must drain after each page, rather
        // than accumulating for the lifetime of a multi-thousand-page import task.
        autoreleasepool {
            let handler = VNImageRequestHandler(cgImage: cgImage, orientation: orientation, options: [:])
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.automaticallyDetectsLanguage = true
            do { try handler.perform([request]) }
            catch {
                PrivacyLog.vision(.ocr, .recognitionFailed, error: SafeErrorSummary(error))
                return nil
            }
            let onItsSide = [.left, .leftMirrored, .right, .rightMirrored].contains(orientation)
            let size = onItsSide ? CGSize(width: cgImage.height, height: cgImage.width)
                                 : CGSize(width: cgImage.width, height: cgImage.height)
            func pixels(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x * size.width, y: point.y * size.height) }
            return (request.results ?? []).compactMap { observation -> Piece? in
                guard let candidate = observation.topCandidates(1).first,
                      candidate.confidence >= minimumConfidence else { return nil }
                return Piece(block: Block(text: candidate.string, confidence: candidate.confidence,
                                          boundingBox: observation.boundingBox),
                             line: TextTilt.Line(start: pixels(observation.topLeft), end: pixels(observation.topRight),
                                                 foot: pixels(observation.bottomLeft)),
                             imageHeight: size.height)
            }
        }
    }

    /// The pieces in reading order: level ones by their boxes, tilted ones along their own lines.
    private static func result(_ pieces: [Piece], tilt: Double = 0) -> Result {
        let placed = pieces.map { piece -> (block: Block, x: CGFloat, top: CGFloat) in
            guard tilt != 0 else { return (piece.block, piece.block.boundingBox.minX, piece.block.boundingBox.maxY) }
            let start = TextTilt.turned(piece.line.start, by: -tilt)
            return (piece.block, start.x / piece.imageHeight, start.y / piece.imageHeight)
        }
        let blocks = placed.sorted { a, b in
            if abs(a.top - b.top) < 0.02 { return a.x < b.x }
            return a.top > b.top
        }.map(\.block)
        return Result(text: blocks.map(\.text).joined(separator: "\n"), blocks: blocks)
    }
}

/// Which way the text on a photo runs, from the lines Vision found, and the photo turned so it runs
/// level. Points are in pixels with the origin at the bottom left, as Vision counts.
enum TextTilt {
    /// Where one line of text starts and ends along its top, and the foot of its start.
    struct Line: Equatable {
        let start: CGPoint
        let end: CGPoint
        let foot: CGPoint

        var length: CGFloat { hypot(end.x - start.x, end.y - start.y) }
        var height: CGFloat { hypot(foot.x - start.x, foot.y - start.y) }
        /// Degrees anticlockwise from level.
        var degrees: Double { Double(atan2(end.y - start.y, end.x - start.x)) * 180 / .pi }
    }

    /// Less than this and the rows of a table still come out in order, so the photo is read once.
    static let worthLevelling = 1.0
    /// Lines within this much of each other run the same way.
    static let agreement = 5.0
    /// The share of the text, by length, that has to run one way before the photo is turned for it.
    static let share: CGFloat = 0.6

    /// How far the photo's text is from level, in degrees anticlockwise; nil when the lines don't
    /// agree, or are all too short to tell (a line has to be twice as long as it is tall).
    static func degrees(of lines: [Line]) -> Double? {
        let telling = lines.filter { $0.height > 0 && $0.length >= 2 * $0.height }
        let total = telling.reduce(0) { $0 + $1.length }
        guard total > 0 else { return nil }
        var best: (length: CGFloat, tilt: Double) = (0, 0)
        for candidate in telling {
            var length: CGFloat = 0, off = 0.0
            for line in telling {
                let apart = remainder(line.degrees - candidate.degrees, 360)
                guard abs(apart) <= agreement else { continue }
                length += line.length
                off += apart * Double(line.length)
            }
            if length > best.length { best = (length, candidate.degrees + off / Double(length)) }
        }
        guard best.length >= share * total else { return nil }
        return remainder(best.tilt, 360)
    }

    /// `point` turned about the origin, anticlockwise.
    static func turned(_ point: CGPoint, by degrees: Double) -> CGPoint {
        point.applying(CGAffineTransform(rotationAngle: CGFloat(degrees * .pi / 180)))
    }

    /// The picture the right way up and turned back by `tilt`, on white where the corners open.
    static func level(_ image: CGImage, orientation: CGImagePropertyOrientation, tilt: Double) -> CGImage? {
        let turned = CIImage(cgImage: image).oriented(orientation)
            .transformed(by: CGAffineTransform(rotationAngle: CGFloat(-tilt * .pi / 180)))
        let extent = turned.extent.integral
        guard !extent.isEmpty, !extent.isInfinite else { return nil }
        return context.createCGImage(turned.composited(over: CIImage(color: CIColor(red: 1, green: 1, blue: 1)).cropped(to: extent)),
                                     from: extent)
    }

    private static let context = CIContext(options: [.cacheIntermediates: false])

    /// The second reading has about as much text as the first, so turning the photo lost nothing.
    static func keepsTheText(of first: [String], in second: [String]) -> Bool {
        func size(_ texts: [String]) -> Int { texts.reduce(0) { $0 + $1.filter { !$0.isWhitespace }.count } }
        return size(second) * 10 >= size(first) * 9
    }
}
