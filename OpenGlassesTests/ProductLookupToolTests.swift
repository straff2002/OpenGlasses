import XCTest
import UIKit
@testable import OpenGlasses

/// `product_lookup` end to end, with the camera, the pack reader and the search faked (Plan IZ P1).
@MainActor
final class ProductLookupToolTests: XCTestCase {

    // MARK: - Fakes

    private final class FakeCamera: FilteredStillProviding {
        var result: FilteredStillResult
        var refusal: String?
        private(set) var requests: [(scope: PrivacyFilterScope, source: FilteredStillSource)] = []

        init(_ result: FilteredStillResult) { self.result = result }

        func filteredStill(for scope: PrivacyFilterScope, source: FilteredStillSource) async -> FilteredStillResult {
            requests.append((scope, source))
            return result
        }

        func cameraRefusalNotice() async -> String? { refusal }
    }

    /// What the tool did, in order.
    private final class Trail {
        var searches: [String] = []
        var packReads = 0
        var lines: [String] = []
    }

    private let jpeg = Data([0xFF, 0xD8, 0xFF, 0xD9])
    private let trail = Trail()
    private let ghana = ProductCode(gtin: "09419000030107", raw: "9419000030107", symbology: .ean13)

    private let shops = SearchResultSet(backend: .brave, answer: nil, results: [
        .init(title: "Whittaker's Dark Ghana 250g | Countdown", url: "https://www.countdown.co.nz/p/1", snippet: "$6.50"),
        .init(title: "Whittaker's Dark Ghana Block 250g", url: "https://www.paknsave.co.nz/p/2", snippet: "$6.29 ea"),
    ])

    private func camera() -> FakeCamera {
        // The bytes stand in for a photograph: the fakes below never decode them.
        FakeCamera(.still(FilteredStill(image: UIImage(), scope: .visionAssessment, sourceData: jpeg)))
    }

    private func tool(camera: FakeCamera? = nil, code: ProductCode? = nil, read: ProductRead? = nil,
                      search: WebSearchTool.StructuredOutcome = .nothing) -> ProductLookupTool {
        let trail = trail
        var seams = ProductLookupTool.Seams(camera: camera, search: { query in
            trail.searches.append(query)
            return search
        })
        seams.findCode = { _ in code }
        seams.readPack = { _ in
            trail.packReads += 1
            guard let read else { throw StructuredVisionError.analysisFailed }
            return read
        }
        seams.showLine = { trail.lines.append($0) }
        seams.homeCurrency = { "NZD" }
        seams.now = { Date(timeIntervalSince1970: 1_800_000_000) }
        return ProductLookupTool(seams: seams)
    }

    // MARK: - A barcode in view

    func testABarcodeInViewIsSearchedForByItsNumberAndThePackIsNotSent() async throws {
        let camera = camera()
        let reply = try await tool(camera: camera, code: ghana, search: .results(shops)).execute(args: [:])

        XCTAssertEqual(trail.searches, ["9419000030107"])
        XCTAssertEqual(trail.packReads, 0, "a barcode read on the device needs no model")
        XCTAssertEqual(camera.requests.map(\.scope), [.visionAssessment])
        XCTAssertEqual(camera.requests.map(\.source), [.photoOnly])
        XCTAssertTrue(reply.contains("Barcode 9419000030107. Pages found for that number are titled: 1. Whittaker's Dark Ghana 250g | Countdown"), reply)
        XCTAssertTrue(reply.contains("Around $6.40 at Paknsave and Countdown."), reply)
        XCTAssertEqual(trail.lines, ["~$6.40"])
    }

    func testAskingThePriceOfABarcodeSearchesForItsPrice() async throws {
        _ = try await tool(camera: camera(), code: ghana, search: .results(shops)).execute(args: ["action": "price"])
        XCTAssertEqual(trail.searches, ["9419000030107 price"])
    }

    // MARK: - No barcode: the pack is read

    private let readGhana = ProductRead(name: "Dark Ghana", brand: "Whittaker's", variant: "250 g", confidence: 0.9)

    func testWhatIsThisWithNoBarcodeReadsThePackAndSearchesNothing() async throws {
        let reply = try await tool(camera: camera(), read: readGhana, search: .results(shops)).execute(args: [:])

        XCTAssertEqual(trail.packReads, 1)
        XCTAssertEqual(trail.searches, [], "the pack has answered what it is")
        XCTAssertEqual(reply, "The pack reads: Whittaker's Dark Ghana, 250 g. No price was looked up: don't give one from memory. "
            + "For what shops charge, call product_lookup with action 'price' and this name as 'product'.")
        XCTAssertEqual(trail.lines, ["Whittaker's Dark Ghana, 250 g"])
    }

    func testThePriceOfWhatTheCameraSeesIsOneReadAndOneSearch() async throws {
        let reply = try await tool(camera: camera(), read: readGhana, search: .results(shops)).execute(args: ["action": "price"])

        XCTAssertEqual(trail.packReads, 1)
        XCTAssertEqual(trail.searches, ["Whittaker's Dark Ghana 250 g price"])
        XCTAssertTrue(reply.hasPrefix("Product lookup: Whittaker's Dark Ghana, 250 g: around $6.40 at Paknsave and Countdown."), reply)
        XCTAssertEqual(trail.lines, ["Whittaker's Dark Ghana, 250 g · ~$6.40"])
    }

    func testAnUncertainReadIsSaidAsIThink() async throws {
        let unsure = ProductRead(name: "Dark Ghana", brand: "Whittaker's", confidence: 0.6)
        let named = try await tool(camera: camera(), read: unsure).execute(args: [:])
        XCTAssertTrue(named.hasPrefix("The pack seems to read: Whittaker's Dark Ghana. It may be wrong: say \"I think it's Whittaker's Dark Ghana\"."), named)

        let priced = try await tool(camera: camera(), read: unsure, search: .results(shops)).execute(args: ["action": "price"])
        XCTAssertTrue(priced.hasPrefix("Product lookup: The name was read off the pack and may be wrong"), priced)
    }

    func testAReadBelowTheFloorNamesNothingAndSearchesNothing() async throws {
        let blurred = ProductRead(name: "Dark Ghana", brand: "Whittaker's", confidence: 0.3)
        let reply = try await tool(camera: camera(), read: blurred, search: .results(shops)).execute(args: ["action": "price"])
        XCTAssertEqual(reply, ProductRead.unreadableLine)
        XCTAssertEqual(trail.searches, [])
        XCTAssertEqual(trail.lines, [])
    }

    func testAReadThatFailsSaysSoAndSearchesNothing() async throws {
        let reply = try await tool(camera: camera(), read: nil, search: .results(shops)).execute(args: ["action": "price"])
        XCTAssertEqual(reply, ProductLookupTool.unreadable)
        XCTAssertEqual(trail.searches, [])
    }

    // MARK: - No picture

    func testWithNoFilteredStillNothingIsReadOrSearched() async throws {
        let blocked = FakeCamera(.unavailable(.filterUnavailable))
        let reply = try await tool(camera: blocked, code: ghana, read: readGhana, search: .results(shops)).execute(args: [:])
        XCTAssertEqual(reply, ProductLookupTool.noPicture)
        XCTAssertEqual(trail.packReads, 0, "the model must not be called without a filtered still")
        XCTAssertEqual(trail.searches, [])

        blocked.refusal = "Update the companion app."
        let refused = try await tool(camera: blocked).execute(args: [:])
        XCTAssertTrue(refused.contains("Update the companion app."), refused)
    }

    func testWithNoCameraTheModelIsToldWhatToPass() async throws {
        let reply = try await tool().execute(args: [:])
        XCTAssertEqual(reply, ProductLookupTool.noCamera)
    }

    // MARK: - A product the model names

    func testANamedProductIsPricedWithoutTheCamera() async throws {
        let camera = camera()
        let reply = try await tool(camera: camera, search: .results(shops))
            .execute(args: ["action": "price", "product": "  Whittaker's Dark Ghana 250g "])
        XCTAssertEqual(camera.requests.count, 0)
        XCTAssertEqual(trail.searches, ["Whittaker's Dark Ghana 250g price"])
        XCTAssertTrue(reply.contains("around $6.40 at Paknsave and Countdown"), reply)
    }

    func testANameWithNothingLeftToIdentifyIsPriced() async throws {
        _ = try await tool(search: .results(shops)).execute(args: ["product": "Whittaker's Dark Ghana 250g"])
        XCTAssertEqual(trail.searches, ["Whittaker's Dark Ghana 250g price"])
    }

    func testABarcodeNumberIsCheckedBeforeItIsSearched() async throws {
        _ = try await tool(search: .results(shops)).execute(args: ["barcode": "9 419000 030107"])
        XCTAssertEqual(trail.searches, ["9419000030107"])

        let misread = try await tool(search: .results(shops)).execute(args: ["barcode": "9419000030108"])
        XCTAssertEqual(misread, ProductLookupTool.badNumber)
        let words = try await tool(search: .results(shops)).execute(args: ["barcode": "the one on the back"])
        XCTAssertEqual(words, ProductLookupTool.notANumber)
        XCTAssertEqual(trail.searches, ["9419000030107"], "a number that is not a product's is never searched for")
    }

    func testABarcodeSentAsANumberIsRead() async throws {
        _ = try await tool(search: .results(shops)).execute(args: ["barcode": NSNumber(value: 9_419_000_030_107 as Int64)])
        XCTAssertEqual(trail.searches, ["9419000030107"])
    }

    func testAnUnknownActionRunsNothing() async throws {
        let reply = try await tool(camera: camera(), code: ghana, search: .results(shops)).execute(args: ["action": "buy"])
        XCTAssertEqual(reply, "Unknown action 'buy'. Use 'identify' or 'price'.")
        XCTAssertEqual(trail.searches, [])
    }

    // MARK: - The search

    func testNoPriceIsSaidAsNoPrice() async throws {
        let unpriced = SearchResultSet(backend: .brave, answer: nil, results: [
            .init(title: "Whittaker's Dark Ghana", url: "https://www.whittakers.co.nz/dark-ghana", snippet: "72% cocoa."),
        ])
        let reply = try await tool(search: .results(unpriced)).execute(args: ["action": "price", "product": "Whittaker's Dark Ghana"])
        XCTAssertTrue(reply.hasPrefix("Product lookup: I couldn't find a price for Whittaker's Dark Ghana. Don't estimate a price from memory."), reply)
    }

    func testASearchThatFindsNothingNeverInvitesAGuess() async throws {
        let reply = try await tool(search: .nothing).execute(args: ["action": "price", "product": "Whittaker's Dark Ghana"])
        XCTAssertEqual(reply, ProductLookupReply.nothingFound(product: ProductQuery(name: "Whittaker's Dark Ghana")))
    }

    func testLocalOnlySaysWhatIsKnownThenTheRefusal() async throws {
        let refusal = WebSearchTool.StructuredOutcome.refused("Cloud search is unavailable in medical local-only mode.")
        let scanned = try await tool(camera: camera(), code: ghana, search: refusal).execute(args: [:])
        XCTAssertEqual(scanned, "The barcode is product number 9419000030107. Cloud search is unavailable in medical local-only mode.")
        XCTAssertEqual(trail.lines, [], "nothing was found, so nothing is shown")
    }

    // MARK: - What the tool declares

    func testTheToolDeclaresWhatItSendsAndWhatItIs() {
        let tool = tool()
        XCTAssertEqual(tool.name, "product_lookup")
        XCTAssertEqual(tool.egressProfile, .productLookup)
        XCTAssertEqual(NativeEgressProfile.productLookup.route, .webSearch)
        let properties = tool.parametersSchema["properties"] as? [String: Any] ?? [:]
        for key in NativeEgressProfile.productLookup.argumentKeys {
            XCTAssertNotNil(properties[key], "the tool sends '\(key)', which its schema does not define")
        }
        XCTAssertEqual(NativeEgressProfile.productLookup.outboundText(from: ["action": "price", "product": "milk", "barcode": "9419000030107"]),
                       ["milk", "9419000030107"])
    }
}
