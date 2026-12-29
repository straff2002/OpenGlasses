import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

// Plan PI: landscape photos. The glasses only take upright ones, so a landscape photo is cut from
// the middle of an upright one: as wide as it was, with less above and below. The uncut photo is
// always kept, and is what Avenkin looks at.

/// The shape the wearer's own photos are saved in.
enum PhotoShape: String, CaseIterable, Sendable {
    case portrait, landscape
}

/// The wearer asked for this one photo in a shape: "take a landscape photo". Nil leaves it to the
/// setting.
enum PhotoShapeScope {
    @TaskLocal static var asked: PhotoShape?
}

/// Which photos are cut, and where. Pure.
enum PhotoShapePolicy {

    /// Only a photo the wearer took and keeps. One taken to answer a question loses nothing off its
    /// top and bottom, where the answer may be.
    ///
    /// The setting is for the glasses, which cannot be turned on their side. A phone can, so its
    /// photo is cut only when the wearer asked for landscape in so many words.
    static func shape(isWearersPhoto: Bool, isFromGlasses: Bool, asked: PhotoShape?,
                      setting: PhotoShape) -> PhotoShape {
        guard isWearersPhoto else { return .portrait }
        return asked ?? (isFromGlasses ? setting : .portrait)
    }

    /// 4:3, the shape of the glasses' own photo on its side. 16:9 would throw away more.
    static let landscapeAspect = 4.0 / 3.0

    /// The part of an upright photo that a landscape one keeps, in whole pixels: its full width, from
    /// the middle. Nil when the photo is that wide already.
    static func landscapeCrop(width: Int, height: Int) -> CGRect? {
        let kept = Int((Double(width) / landscapeAspect).rounded())
        guard width > 0, kept > 0, kept < height else { return nil }
        return CGRect(x: 0, y: (height - kept) / 2, width: width, height: kept)
    }

    /// What the model is asked about a photo that was saved as landscape. It is given the uncut one,
    /// so without this it answers "take a landscape photo" by saying that the photo is upright.
    static func prompt(_ words: String, savedAsLandscape: Bool) -> String {
        guard savedAsLandscape else { return words }
        return words + "\n\n(The photo is taken, and its landscape version is saved in Photos. The image here is"
            + " the whole photo it was cut from. Describe what it shows. Don't mention its shape.)"
    }
}

/// A photo as the camera took it, and its landscape version when there is one.
struct ShapedPhoto: Equatable, Sendable {
    let original: Data
    var landscape: Data?

    /// The one to show or share.
    var chosen: Data { landscape ?? original }
}

/// Cuts the landscape version. Off the main actor: a full-size photo is twelve megapixels.
enum LandscapePhotoCutter {

    /// How much a JPEG gives up. The photo was compressed once by the glasses already.
    static let quality = 0.95

    /// A JPEG of the middle of `photo`, the right way up, with what the file says about itself (when
    /// it was taken, with what). Nil when it is landscape already, or is not a picture.
    static func landscape(of photo: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(photo as CFData, nil),
              var properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let stored = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }

        // An upright photo is often stored on its side with a note saying so. It is turned first,
        // so that the cut is across what the wearer sees, and the note is taken off.
        let orientation = (properties[kCGImagePropertyOrientation] as? UInt32)
            .flatMap(CGImagePropertyOrientation.init(rawValue:)) ?? .up
        let upright = CIImage(cgImage: stored).oriented(orientation)
        guard let crop = PhotoShapePolicy.landscapeCrop(width: Int(upright.extent.width),
                                                        height: Int(upright.extent.height)) else { return nil }
        // Core Image counts from the bottom, the crop from the top.
        let kept = CGRect(x: upright.extent.minX + crop.minX, y: upright.extent.maxY - crop.maxY,
                          width: crop.width, height: crop.height)
        let space = stored.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpaceCreateDeviceRGB()
        guard let cut = CIContext(options: [.cacheIntermediates: false])
            .createCGImage(upright, from: kept, format: .RGBA8, colorSpace: space) else { return nil }

        properties[kCGImagePropertyOrientation] = 1
        properties[kCGImagePropertyPixelWidth] = nil
        properties[kCGImagePropertyPixelHeight] = nil
        if var tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            tiff[kCGImagePropertyTIFFOrientation] = 1
            properties[kCGImagePropertyTIFFDictionary] = tiff
        }
        if var exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            exif[kCGImagePropertyExifPixelXDimension] = cut.width
            exif[kCGImagePropertyExifPixelYDimension] = cut.height
            properties[kCGImagePropertyExifDictionary] = exif
        }
        properties[kCGImageDestinationLossyCompressionQuality] = quality

        let file = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(file, UTType.jpeg.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, cut, properties as CFDictionary)
        return CGImageDestinationFinalize(destination) ? file as Data : nil
    }

    /// The photo in the shape asked for.
    static func shaped(_ photo: Data, as shape: PhotoShape) async -> ShapedPhoto {
        guard shape == .landscape else { return ShapedPhoto(original: photo) }
        let cut = await Task.detached(priority: .userInitiated) { landscape(of: photo) }.value
        return ShapedPhoto(original: photo, landscape: cut)
    }
}
