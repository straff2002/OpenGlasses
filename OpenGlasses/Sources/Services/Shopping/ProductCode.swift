import Foundation

/// The kinds of code the camera can read, named without Vision so the decoder stays pure
/// (Plan IZ P0). `BarcodeScannerTool` maps `VNBarcodeSymbology` onto it.
enum BarcodeSymbology: String, Codable, Equatable, Sendable, CaseIterable {
    case ean8, ean13, upce, itf14
    case code39, code93, code128, pdf417
    case qr, aztec, dataMatrix
    case other
}

/// A retail product number read from a barcode (Plan IZ P0). Pure.
struct ProductCode: Codable, Equatable, Hashable, Sendable {
    /// The GTIN-14 the code stands for, zero-padded, check digit included.
    let gtin: String
    /// The payload exactly as the scanner read it.
    let raw: String
    let symbology: BarcodeSymbology

    /// The number as it is printed under the bars, which is the form shops and search engines
    /// list: 8 digits for an EAN-8, 12 for a UPC, 13 for an EAN-13, 14 for a carton code whose
    /// first digit says how many units it holds.
    var retailForm: String {
        if symbology == .ean8 { return String(gtin.suffix(8)) }
        if gtin.hasPrefix("00") { return String(gtin.suffix(12)) }
        if gtin.hasPrefix("0") { return String(gtin.suffix(13)) }
        return gtin
    }
}

/// Turns what the scanner read into a product number, or refuses (Plan IZ P0). Pure.
///
/// Only a code with a valid GS1 check digit is a product number. A Code 128 shelf label, a QR
/// link and a boarding pass are codes, but not products, and are refused rather than searched
/// for as if they were.
enum BarcodeDecoder {

    enum Failure: Error, Equatable, Sendable {
        /// A code that carries no product number: a link, a serial, free text.
        case notAProductCode
        /// The right shape for a product number, with a check digit that does not add up: a
        /// misread. Scan again; never look up a number one digit away from the real one.
        case badCheckDigit
    }

    /// Read one scanned code. `referenceYear` only matters to a GS1 code that carries a date.
    static func productCode(symbology: BarcodeSymbology, payload: String,
                            referenceYear: Int = Calendar.current.component(.year, from: Date()))
        -> Result<ProductCode, Failure> {
        let trimmed = payload.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .failure(.notAProductCode) }

        func code(_ gtin: String) -> Result<ProductCode, Failure> {
            .success(ProductCode(gtin: gtin, raw: payload, symbology: symbology))
        }

        switch symbology {
        case .upce:
            guard let upca = expandUPCE(trimmed) else {
                return .failure(isDigits(trimmed) && (6...8).contains(trimmed.count) ? .badCheckDigit : .notAProductCode)
            }
            guard let gtin = GS1ElementString.gtin14(upca) else { return .failure(.badCheckDigit) }
            return code(gtin)

        case .ean8, .ean13, .itf14:
            guard isDigits(trimmed), [8, 12, 13, 14].contains(trimmed.count) else {
                return .failure(.notAProductCode)
            }
            guard let gtin = GS1ElementString.gtin14(trimmed) else { return .failure(.badCheckDigit) }
            return code(gtin)

        case .qr, .dataMatrix, .code128:
            // The 2D codes now printed on retail packs: a GS1 Digital Link, or a GS1 element
            // string whose first field is the product number.
            if let gtin = digitalLinkGTIN(trimmed) {
                guard let padded = GS1ElementString.gtin14(gtin) else { return .failure(.badCheckDigit) }
                return code(padded)
            }
            guard StockScan.looksLikeGS1(trimmed) else { return .failure(.notAProductCode) }
            switch GS1ElementString.parse(trimmed, referenceYear: referenceYear) {
            case .success(let fields):
                guard let gtin = fields.gtin else { return .failure(.notAProductCode) }
                return code(gtin)
            case .failure(.badCheckDigit):
                return .failure(.badCheckDigit)
            case .failure:
                return .failure(.notAProductCode)
            }

        case .code39, .code93, .pdf417, .aztec, .other:
            return .failure(.notAProductCode)
        }
    }

    /// A number someone read out, or an earlier scan reported, with no symbology to go by: the 8,
    /// 12, 13 or 14 digits under the bars. Spaces and hyphens are ignored. Eight digits are read
    /// as an EAN-8 first and as a UPC-E when that check digit fails, since the two look alike.
    static func productCode(number: String) -> Result<ProductCode, Failure> {
        let digits = number.filter { !$0.isWhitespace && $0 != "-" }
        guard isDigits(digits) else { return .failure(.notAProductCode) }
        switch digits.count {
        case 8:
            if case .success(let code) = productCode(symbology: .ean8, payload: digits) { return .success(code) }
            return productCode(symbology: .upce, payload: digits)
        case 12, 13: return productCode(symbology: .ean13, payload: digits)
        case 14: return productCode(symbology: .itf14, payload: digits)
        default: return .failure(.notAProductCode)
        }
    }

    /// A UPC-E code as the 12-digit UPC-A it abbreviates. Takes the 8 digits printed (number
    /// system, six digits, check digit), or 7 or 6 when the scanner drops the outer ones; the
    /// check digit is then worked out. Nil for anything else, and for a number system other
    /// than 0 or 1, which UPC-E does not have.
    static func expandUPCE(_ code: String) -> String? {
        guard isDigits(code) else { return nil }
        let digits = Array(code)
        let system: Character
        let body: [Character]
        let check: Character?
        switch digits.count {
        case 6: (system, body, check) = ("0", digits, nil)
        case 7: (system, body, check) = (digits[0], Array(digits[1...6]), nil)
        case 8: (system, body, check) = (digits[0], Array(digits[1...6]), digits[7])
        default: return nil
        }
        guard system == "0" || system == "1" else { return nil }

        let d = body.map(String.init)
        let manufacturerAndProduct: String
        switch body[5] {
        case "0", "1", "2": manufacturerAndProduct = d[0] + d[1] + d[5] + "0000" + d[2] + d[3] + d[4]
        case "3": manufacturerAndProduct = d[0] + d[1] + d[2] + "00000" + d[3] + d[4]
        case "4": manufacturerAndProduct = d[0] + d[1] + d[2] + d[3] + "00000" + d[4]
        default: manufacturerAndProduct = d[0] + d[1] + d[2] + d[3] + d[4] + "0000" + d[5]
        }
        let eleven = String(system) + manufacturerAndProduct
        let computed = GS1ElementString.checkDigit(for: eleven.compactMap(\.wholeNumberValue))
        return eleven + String(check ?? Character(String(computed)))
    }

    /// The product number in a GS1 Digital Link ("https://id.gs1.org/01/09415767012345/10/AB1"):
    /// the path segment after `01`. Any host, because brands print their own.
    static func digitalLinkGTIN(_ text: String) -> String? {
        guard let components = URLComponents(string: text),
              let scheme = components.scheme?.lowercased(), scheme == "https" || scheme == "http" else { return nil }
        let segments = components.path.split(separator: "/").map(String.init)
        guard let index = segments.firstIndex(of: "01"), segments.indices.contains(index + 1) else { return nil }
        let candidate = segments[index + 1]
        return isDigits(candidate) && [8, 12, 13, 14].contains(candidate.count) ? candidate : nil
    }

    private static func isDigits(_ text: String) -> Bool {
        !text.isEmpty && text.allSatisfy { ("0"..."9").contains($0) }
    }
}
