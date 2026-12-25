import UIKit
import Vision

extension BarcodeSymbology {
    /// The scanner's symbology as the pure decoder names it. Anything it does not read as a
    /// product number is `.other`.
    init(_ symbology: VNBarcodeSymbology) {
        switch symbology {
        case .ean8: self = .ean8
        case .ean13: self = .ean13
        case .upce: self = .upce
        case .itf14: self = .itf14
        case .code39: self = .code39
        case .code93: self = .code93
        case .code128: self = .code128
        case .pdf417: self = .pdf417
        case .qr: self = .qr
        case .aztec: self = .aztec
        case .dataMatrix: self = .dataMatrix
        default: self = .other
        }
    }
}

/// Finds a retail product number in a picture, on the device (Plan IZ P1).
///
/// The picture is handed in already taken, so this type reads no camera. Only a code
/// `BarcodeDecoder` accepts is returned: a link, a shelf label or a misread is not a product.
enum ProductBarcodeReader {

    /// The first product number among the codes in `image`, or nil.
    static func productCode(in image: UIImage) -> ProductCode? {
        guard let cgImage = image.cgImage else { return nil }
        let request = VNDetectBarcodesRequest()
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        guard (try? handler.perform([request])) != nil else { return nil }
        for observation in request.results ?? [] {
            guard let payload = observation.payloadStringValue else { continue }
            if case .success(let code) = BarcodeDecoder.productCode(symbology: BarcodeSymbology(observation.symbology),
                                                                    payload: payload) {
                return code
            }
        }
        return nil
    }
}
