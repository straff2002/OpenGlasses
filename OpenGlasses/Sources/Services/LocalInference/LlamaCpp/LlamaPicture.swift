import CoreGraphics
import Foundation
import ImageIO

/// A photo as the GGUF engine takes it: plain RGB bytes, the right way up (Plan PG P3).
///
/// The engine's own file decoder is left out of the build, so the app decodes, with ImageIO, which
/// already reads what the glasses and the phone's camera send (JPEG and HEIC).
struct LlamaPicture: Hashable, Sendable {
    let width: Int
    let height: Int
    /// `width * height * 3` bytes, rows from the top.
    let rgb: Data

    /// The bytes match the size they claim, so the engine cannot read past them.
    var isWhole: Bool {
        width > 0 && height > 0 && width <= Self.longestSide && height <= Self.longestSide
            && rgb.count == width * height * 3
    }

    /// The engine shrinks a picture to its token limit itself; this only stops a full-size photo
    /// (12 megapixels, 36 MB as RGB) from being unpacked on top of a loaded model first. It is above
    /// the size the token limit leads to, so it costs no detail.
    static let longestSide = 1_536

    /// Decodes, turns the photo by its EXIF orientation and shrinks it to `longestSide`. Nil when the
    /// data is not a picture.
    static func decode(_ data: Data, longestSide: Int = LlamaPicture.longestSide) -> LlamaPicture? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard longestSide > 0, let source = CGImageSourceCreateWithData(data as CFData, sourceOptions) else {
            return nil
        }
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: min(longestSide, Self.longestSide),
        ] as [CFString: Any] as CFDictionary
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
        return LlamaPicture(image)
    }

    init(width: Int, height: Int, rgb: Data) {
        self.width = width
        self.height = height
        self.rgb = rgb
    }

    init?(_ image: CGImage) {
        let width = image.width, height = image.height
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        // Core Graphics draws no 24-bit bitmap, so it draws 32 and the spare byte is dropped.
        var rgbx = [UInt8](repeating: 255, count: width * height * 4)
        let drawn = rgbx.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            let whole = CGRect(x: 0, y: 0, width: width, height: height)
            context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
            context.fill(whole)
            context.draw(image, in: whole)
            return true
        }
        guard drawn else { return nil }
        var rgb = Data(count: width * height * 3)
        rgb.withUnsafeMutableBytes { (out: UnsafeMutableRawBufferPointer) in
            var to = 0
            for from in stride(from: 0, to: rgbx.count, by: 4) {
                out[to] = rgbx[from]
                out[to + 1] = rgbx[from + 1]
                out[to + 2] = rgbx[from + 2]
                to += 3
            }
        }
        self.init(width: width, height: height, rgb: rgb)
    }
}
