import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Turns whatever the keyboard or Photos handed over into one plain picture (Plan OJ §5): decoded
/// once, no larger than it needs to be, and written again, so nothing but its pixels is kept.
enum CharacterStickerImage {
    /// The longest side kept, in pixels.
    static let longestSide = 1024
    /// Larger than any sticker or phone photo; refused before it is decoded.
    static let largestFile = 40_000_000

    struct Prepared: Equatable {
        let png: Data
        /// Some of it is see-through, so it can stand on its own. A photo without that is shown round.
        let seeThrough: Bool
    }

    static func prepare(_ data: Data) -> Prepared? {
        guard !data.isEmpty, data.count <= largestFile,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0 else { return nil }
        // An animated picture gives its first frame; a multi-size one gives its largest.
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: longestSide,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, largestIndex(source), options as CFDictionary),
              let bitmap = redrawn(image) else { return nil }
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, bitmap.image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return Prepared(png: out as Data, seeThrough: bitmap.seeThrough)
    }

    private static func largestIndex(_ source: CGImageSource) -> Int {
        // A GIF or animated PNG is many frames of one size: the first is the one to keep, which is
        // what `max` returns only when a later frame is strictly larger.
        var best = 0
        var widest = 0
        for index in 0..<min(CGImageSourceGetCount(source), 16) {
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
            let width = properties?[kCGImagePropertyPixelWidth] as? Int ?? 0
            if width > widest { best = index; widest = width }
        }
        return best
    }

    private static func redrawn(_ image: CGImage) -> (image: CGImage, seeThrough: Bool)? {
        let width = image.width, height = image.height
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        return pixels.withUnsafeMutableBytes { buffer -> (image: CGImage, seeThrough: Bool)? in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            var clear = 0
            for alpha in stride(from: 3, to: buffer.count, by: 4) where buffer[alpha] < 128 { clear += 1 }
            guard clear < width * height, let drawn = context.makeImage() else { return nil }
            // A few soft edge pixels don't make a cut-out.
            return (drawn, clear * 50 > width * height)
        }
    }
}
