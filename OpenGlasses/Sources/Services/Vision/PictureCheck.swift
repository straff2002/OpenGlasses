import CoreGraphics
import UIKit

/// Plan PF: whether a picture can answer a question at all, before a model is asked.
///
/// A model given a black picture, or one from before the question, still answers, and says it as
/// surely as anything else. A wearer who cannot see the picture has no way to tell.
enum PictureCheck {

    // MARK: - From the right moment

    /// How long before the wearer asked a video frame may have arrived and still stand in for a
    /// photo the glasses didn't deliver. Frames come several times a second while the camera runs,
    /// so a second is the view they had as they finished asking.
    static let leadIn: TimeInterval = 1

    /// A frame from before the question shows what the glasses pointed at then, however few seconds
    /// ago that was. One that arrived after it is the view that was asked about.
    static func frameMayStandIn(arrivedAt: Date, askedAt: Date) -> Bool {
        arrivedAt >= askedAt.addingTimeInterval(-leadIn)
    }

    // MARK: - Not black

    /// Mean luma (0–1) below which a picture may be black. Far under `ImageBrightness.darkThreshold`,
    /// which is about a dim label: this is about a picture that holds nothing.
    static let blackMean = 0.05
    /// A pixel this bright is something: a lamp, a screen, a street light.
    static let litPixel: UInt8 = 64
    /// More lit pixels than this share and there is something to see, however dark the rest is.
    static let litShare = 0.002

    /// Whether the picture came out black: no light, or something over the camera. False for a
    /// picture that can't be decoded, which is a different failure.
    static func isBlack(_ data: Data) -> Bool {
        guard let image = UIImage(data: data)?.cgImage else { return false }
        return isBlack(image)
    }

    static func isBlack(_ image: CGImage) -> Bool {
        let side = 64
        var pixels = [UInt8](repeating: 0, count: side * side)
        let drawn = pixels.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(data: raw.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                          bytesPerRow: side, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.interpolationQuality = .low
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return false }
        let mean = pixels.reduce(0.0) { $0 + Double($1) } / Double(pixels.count) / 255
        let lit = Double(pixels.filter { $0 >= litPixel }.count) / Double(pixels.count)
        return mean < blackMean && lit <= litShare
    }

    /// For a turn that is only about the picture: a black one ends it here, with a sentence that
    /// says what to change, and no model is asked.
    static func requireSomethingToSee(_ data: Data) throws {
        if isBlack(data) { throw PictureProblem.black }
    }

    // MARK: - What the model is told

    /// Goes with every camera picture. Counts and small print are where a model fills in what it
    /// can't make out, so it has to find each thing before it says the number.
    static let evidenceLine = """
        COUNTING AND SMALL TEXT: Look before you answer. To count, find each one first, then say the number and where they are ("three: two on the shelf, one on the floor"). To read small text, say only the characters you can make out. If some are hidden, blurred or cut off, say which, and what would help, such as moving closer. Never fill in a number, a letter or a word from what is usual.
        """

    /// Goes with a black picture on a turn that may not be about the picture at all, so the
    /// question is still answered.
    static let blackLine = """
        THE PICTURE IS BLACK: The phone measured the attached picture and it holds nothing: there is no light, or something covers the camera. Don't describe it or answer from it. If the question depends on it, say the picture came out black and why that may be.
        """

    /// The same rule for a model on the phone, where the instructions and the picture are read in
    /// one pass and every line costs memory.
    static let onDeviceEvidenceLine =
        "Count only what you can find, and read only the characters you can make out. If you can't, say so."

    static func promptLine(for cameraPicture: Data, onDevice: Bool) -> String {
        if isBlack(cameraPicture) { return blackLine }
        return onDevice ? onDeviceEvidenceLine : evidenceLine
    }
}

/// A picture was taken, and there is nothing in it to answer from.
enum PictureProblem: LocalizedError, Equatable {
    case black

    var errorDescription: String? {
        switch self {
        case .black:
            return String(localized: "The picture came out black. Something may be covering the camera, or there's no light.",
                          comment: "Spoken instead of a description when the camera's picture is completely dark.")
        }
    }
}
