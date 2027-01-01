import CoreGraphics
import Foundation
import ImageIO
import os
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Whether Apple's on-device model can look at a picture, and the picture it is given.
///
/// The model takes images from iOS 27. The answer is the model's own (`capabilities`), read when it
/// is needed: it is no on iOS 26, on a phone without Apple Intelligence, and while the model is off
/// or still downloading.
enum ApplePictureSupport {

    /// Longest side of the picture handed over. A picture costs the model under 200 tokens whatever
    /// its size, and small print was read no better from a twelve-megapixel one.
    static let maxLongEdge = 1536

    private static let override = OSAllocatedUnfairLock<Bool?>(initialState: nil)

    /// Tests only: the simulator's answer depends on the Mac it runs on.
    static func setForTesting(_ value: Bool?) { override.withLock { $0 = value } }

    static var seesPictures: Bool { override.withLock { $0 } ?? modelSeesPictures }

    private static var modelSeesPictures: Bool {
        #if canImport(FoundationModels) && compiler(>=6.4)
        guard #available(iOS 27.0, *) else { return false }
        let model = SystemLanguageModel.default
        guard case .available = model.availability else { return false }
        return model.capabilities.contains(.vision)
        #else
        return false
        #endif
    }

    /// The photo the right way up, no larger than the model needs. Nil when the data is not a picture.
    static func picture(from photo: Data, maxLongEdge: Int = maxLongEdge) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(photo as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxLongEdge,
        ] as CFDictionary)
    }
}
