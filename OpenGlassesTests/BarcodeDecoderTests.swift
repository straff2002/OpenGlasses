import XCTest
@testable import OpenGlasses

/// A scanned code becomes a product number only when it is one (Plan IZ P0).
final class BarcodeDecoderTests: XCTestCase {

    private func code(_ symbology: BarcodeSymbology, _ payload: String) -> ProductCode? {
        try? BarcodeDecoder.productCode(symbology: symbology, payload: payload, referenceYear: 2026).get()
    }

    private func failure(_ symbology: BarcodeSymbology, _ payload: String) -> BarcodeDecoder.Failure? {
        if case .failure(let failure) = BarcodeDecoder.productCode(symbology: symbology, payload: payload, referenceYear: 2026) {
            return failure
        }
        return nil
    }

    // MARK: - Retail barcodes

    func testAnEAN13IsPaddedToAGTIN14AndSearchedAsPrinted() {
        let product = code(.ean13, "9419000030107")
        XCTAssertEqual(product?.gtin, "09419000030107")
        XCTAssertEqual(product?.retailForm, "9419000030107")
        XCTAssertEqual(product?.raw, "9419000030107")
    }

    func testAnEAN8BecomesAGTIN14AndIsSearchedAsItsEightDigits() {
        let product = code(.ean8, "96385074")
        XCTAssertEqual(product?.gtin, "00000096385074")
        XCTAssertEqual(product?.retailForm, "96385074")
    }

    /// Vision reads a UPC-A as an EAN-13 with a zero in front; shops list the twelve digits.
    func testAUPCAReadAsEAN13IsSearchedAsTwelveDigits() {
        let product = code(.ean13, "0042100005264")
        XCTAssertEqual(product?.gtin, "00042100005264")
        XCTAssertEqual(product?.retailForm, "042100005264")
    }

    func testACartonCodeKeepsItsFourteenDigits() {
        let product = code(.itf14, "19419000030104")
        XCTAssertEqual(product?.gtin, "19419000030104")
        XCTAssertEqual(product?.retailForm, "19419000030104")
    }

    func testSurroundingWhitespaceIsNotPartOfTheCode() {
        XCTAssertEqual(code(.ean13, " 9419000030107\n")?.gtin, "09419000030107")
    }

    func testABadCheckDigitIsRefusedNotLookedUp() {
        XCTAssertEqual(failure(.ean13, "9419000030108"), .badCheckDigit)
        XCTAssertEqual(failure(.ean8, "96385075"), .badCheckDigit)
        XCTAssertEqual(failure(.itf14, "19419000030105"), .badCheckDigit)
    }

    func testDigitsOfTheWrongLengthAreNotAProduct() {
        XCTAssertEqual(failure(.ean13, "94190000301"), .notAProductCode)
        XCTAssertEqual(failure(.ean13, "9419000030l07"), .notAProductCode)
        XCTAssertEqual(failure(.ean13, ""), .notAProductCode)
    }

    // MARK: - UPC-E

    func testUPCEExpandsByItsLastDigit() {
        // Last digit 0–2: two manufacturer digits, that digit, four zeros, three product digits.
        XCTAssertEqual(BarcodeDecoder.expandUPCE("04252614"), "042100005264")
        XCTAssertEqual(BarcodeDecoder.expandUPCE("06543217"), "065100004327")
        // 3: three manufacturer digits, five zeros, two product digits.
        XCTAssertEqual(BarcodeDecoder.expandUPCE("01234531"), "012300000451")
        // 4: four manufacturer digits, five zeros, one product digit.
        XCTAssertEqual(BarcodeDecoder.expandUPCE("01234543"), "012340000053")
        // 5–9: five manufacturer digits, four zeros, that digit.
        XCTAssertEqual(BarcodeDecoder.expandUPCE("01234572"), "012345000072")
    }

    func testUPCEWithoutItsOuterDigitsHasTheCheckDigitWorkedOut() {
        XCTAssertEqual(BarcodeDecoder.expandUPCE("425261"), "042100005264")
        XCTAssertEqual(BarcodeDecoder.expandUPCE("0425261"), "042100005264")
    }

    func testUPCERefusesWhatItCannotBe() {
        XCTAssertNil(BarcodeDecoder.expandUPCE("24252614"), "number system 2 has no UPC-E")
        XCTAssertNil(BarcodeDecoder.expandUPCE("04252"))
        XCTAssertNil(BarcodeDecoder.expandUPCE("0425261a"))
    }

    func testAUPCEBecomesTheProductItAbbreviates() {
        let product = code(.upce, "04252614")
        XCTAssertEqual(product?.gtin, "00042100005264")
        XCTAssertEqual(product?.retailForm, "042100005264")
        XCTAssertEqual(product?.raw, "04252614")
    }

    func testAUPCEWithAWrongCheckDigitIsRefused() {
        XCTAssertEqual(failure(.upce, "04252615"), .badCheckDigit)
        XCTAssertEqual(failure(.upce, "24252614"), .badCheckDigit)
        XCTAssertEqual(failure(.upce, "hello"), .notAProductCode)
    }

    // MARK: - Codes that are not products

    func testACode128ShelfLabelIsNotAProduct() {
        XCTAssertEqual(failure(.code128, "SHELF-A12-0042"), .notAProductCode)
        // Thirteen digits with a good check digit, but Code 128 does not say they are a GTIN.
        XCTAssertEqual(failure(.code128, "9419000030107"), .notAProductCode)
    }

    func testOtherSymbologiesAreNotProducts() {
        for symbology in [BarcodeSymbology.code39, .code93, .pdf417, .aztec, .other] {
            XCTAssertEqual(failure(symbology, "9419000030107"), .notAProductCode, "\(symbology)")
        }
        XCTAssertEqual(failure(.qr, "https://example.com/menu"), .notAProductCode)
        XCTAssertEqual(failure(.qr, "WIFI:S:Cafe;T:WPA;P:secret;;"), .notAProductCode)
    }

    // MARK: - 2D codes on retail packs

    func testAGS1DigitalLinkCarriesTheProductNumber() {
        let product = code(.qr, "https://id.gs1.org/01/09419000030107/10/AB12?17=271130")
        XCTAssertEqual(product?.gtin, "09419000030107")
        XCTAssertEqual(code(.qr, "https://brand.example/shop/01/9419000030107")?.gtin, "09419000030107")
    }

    func testADigitalLinkWithABadCheckDigitIsRefused() {
        XCTAssertEqual(failure(.qr, "https://id.gs1.org/01/09419000030108"), .badCheckDigit)
    }

    func testAGS1ElementStringCarriesTheProductNumber() {
        XCTAssertEqual(code(.dataMatrix, "010941900003010717271130\u{1D}10AB12")?.gtin, "09419000030107")
        XCTAssertEqual(code(.code128, "(01)09419000030107(10)AB12")?.gtin, "09419000030107")
        XCTAssertEqual(failure(.dataMatrix, "010941900003010817271130"), .badCheckDigit)
    }

    // MARK: - A number with no symbology (Plan IZ P1)

    func testANumberReadOutIsDecodedByItsLength() {
        func retail(_ number: String) -> String? { try? BarcodeDecoder.productCode(number: number).get().retailForm }
        XCTAssertEqual(retail("9419000030107"), "9419000030107")
        XCTAssertEqual(retail("9 419000 030107"), "9419000030107")
        XCTAssertEqual(retail("036000291452"), "036000291452")
        XCTAssertEqual(retail("0-36000-29145-2"), "036000291452")
        XCTAssertEqual(retail("96385074"), "96385074")
        XCTAssertEqual(retail("10012345678902"), "10012345678902")
    }

    func testANumberThatIsNotAProductsIsRefused() {
        XCTAssertEqual(BarcodeDecoder.productCode(number: "9419000030108"), .failure(.badCheckDigit))
        XCTAssertEqual(BarcodeDecoder.productCode(number: "12345"), .failure(.notAProductCode))
        XCTAssertEqual(BarcodeDecoder.productCode(number: "the one on the back"), .failure(.notAProductCode))
        XCTAssertEqual(BarcodeDecoder.productCode(number: ""), .failure(.notAProductCode))
    }

    func testEightDigitsThatAreNoEAN8AreTriedAsAUPCE() throws {
        // 04252614 is the UPC-E for 042100005264; as an EAN-8 its check digit does not add up.
        let code = try BarcodeDecoder.productCode(number: "04252614").get()
        XCTAssertEqual(code.symbology, .upce)
        XCTAssertEqual(code.gtin, "00042100005264")
    }
}
