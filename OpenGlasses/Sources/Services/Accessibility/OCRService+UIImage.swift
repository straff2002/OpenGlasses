import UIKit

/// The phone's own pictures. Apart from `OCRService.swift`, which the Mac reading benches also build.
extension OCRService {
    /// Recognize text in a picture the way up it is shown: a photo taken upright keeps its pixels on
    /// their side and says so in its orientation, which `cgImage` alone loses.
    func recognizeText(in image: UIImage) async -> Result {
        guard let cgImage = image.cgImage else { return Result(text: "", blocks: []) }
        return await recognizeText(in: cgImage, orientation: image.imageOrientation.forImageIO)
    }
}

private extension UIImage.Orientation {
    var forImageIO: CGImagePropertyOrientation {
        switch self {
        case .up: return .up
        case .down: return .down
        case .left: return .left
        case .right: return .right
        case .upMirrored: return .upMirrored
        case .downMirrored: return .downMirrored
        case .leftMirrored: return .leftMirrored
        case .rightMirrored: return .rightMirrored
        @unknown default: return .up
        }
    }
}
