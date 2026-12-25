import XCTest
@testable import OpenGlasses

/// The tables `product_lookup` is entered in, and what `scan_code` now says about a retail
/// barcode (Plan IZ P1).
@MainActor
final class ProductLookupSurfacesTests: XCTestCase {

    func testTheToolIsRegisteredWithoutACamera() {
        let wasLocalOnly = Config.hipaaMode
        Config.hipaaMode = false
        defer { Config.hipaaMode = wasLocalOnly }
        let registry = NativeToolRegistry(locationService: LocationService())
        XCTAssertNotNil(registry.tool(named: "product_lookup"), "a product named in words needs no camera")
    }

    func testItsOutputIsFramedAsOutsideText() {
        XCTAssertTrue(PromptInjectionPolicy.untrustedOutputTools.contains("product_lookup"),
                      "page titles and shop names come from the web")
    }

    func testItNeedsTheNetworkAndIsOffInLocalOnly() {
        XCTAssertEqual(OfflineToolPolicy.availability(of: "product_lookup"), .needsNetwork)
        XCTAssertTrue(Config.internetRequiringTools.contains("product_lookup"))
        XCTAssertTrue(Config.hipaaDisabledTools.contains("product_lookup"))
    }

    func testAPhonePhotoIsAskedForWithItsOwnHint() {
        XCTAssertEqual(PhoneCapturePolicy.route(forTool: "product_lookup"), .askOnPhone)
        XCTAssertEqual(PhoneCapturePolicy.framingHint(forTool: "product_lookup"),
                       String(localized: "Frame the product or its barcode, then take the photo."))
    }

    func testTheStillIsOnTheRosterUnderTheCloudScope() {
        XCTAssertEqual(OutboundFrameConsumer.productLookupRead.owningType, "ProductLookupTool")
        XCTAssertEqual(OutboundFrameConsumer.productLookupRead.scope, .visionAssessment)
        XCTAssertEqual(OutboundFrameConsumer.productLookupRead.mechanism, .chokepoint)
    }

    func testAVaultOnlyJobSealsIt() {
        XCTAssertTrue(VaultOnlyPolicy.isSealed(tool: "product_lookup"))
    }

    // MARK: - scan_code

    func testARetailBarcodeIsSaidToBeAProductNumber() {
        XCTAssertEqual(BarcodeScannerTool.productNote(symbology: .ean13, payload: "9419000030107"),
                       " (a retail product number: 9419000030107)")
        // A UPC-A arrives from the scanner as an EAN-13 with a leading zero; it is given as printed.
        XCTAssertEqual(BarcodeScannerTool.productNote(symbology: .ean13, payload: "0036000291452"),
                       " (a retail product number: 036000291452)")
    }

    func testAMisreadSaysSoAndAnyOtherCodeSaysNothing() {
        XCTAssertTrue(BarcodeScannerTool.productNote(symbology: .ean13, payload: "9419000030108").contains("misread"))
        XCTAssertEqual(BarcodeScannerTool.productNote(symbology: .qr, payload: "https://example.invalid/x"), "")
        XCTAssertEqual(BarcodeScannerTool.productNote(symbology: .code128, payload: "SHELF-0042"), "")
    }
}
