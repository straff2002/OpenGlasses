import Foundation
import UIKit

/// `product_lookup` — what a product is and what shops charge for it (Plan IZ P1).
///
/// Three stages, each behind a seam. **Which product**: the model names it ('product', 'barcode'),
/// or the camera does. One still is taken through the chokepoint under `.visionAssessment`; a
/// barcode in it is read on the device, and only when there is none are the words on the pack read
/// by the cloud model (`ProductReadSchema`). **Search**: one web search over the same route and
/// services as `web_search`. **Reply**: `ProductLookupReply` composes the price sentence from what
/// the search returned, so every amount has its shop and none comes from the model's memory.
///
/// It buys nothing, opens nothing and keeps nothing. A price watch is `price_watch`'s to set (P2).
@MainActor
final class ProductLookupTool: NativeTool {
    let name = "product_lookup"
    let description = """
    What a product is and what shops charge for it, from a web search that names each shop. \
    'identify' (default) says what the product in front of the camera is: a barcode in view is read \
    and its number searched for, and with no barcode the words on the pack are read. 'price' \
    searches for what shops list it at. Pass 'product' when the name is already known (the wearer \
    said it, or an earlier result named it) and 'barcode' for a number scan_code read; with \
    neither, the camera is used. Prices come back with their shop: say them as given, and never \
    add a price, a rating or a verdict on a deal from memory.
    """

    let parametersSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "action": [
                "type": "string",
                "enum": Action.allCases.map(\.rawValue),
                "description": "'identify' (default): what the product is. 'price': what shops charge for it."
            ],
            "product": [
                "type": "string",
                "description": "The product's brand, name and size in words, e.g. 'Whittaker's Dark Ghana 250g'. Omit to use the camera."
            ],
            "barcode": [
                "type": "string",
                "description": "The digits under a product's barcode, from scan_code or read out by the wearer."
            ]
        ],
        "required": [] as [String]
    ]

    /// Plan LT §2: the product's name and number are model-written and go to a search service.
    var egressProfile: NativeEgressProfile? { .productLookup }

    enum Action: String, CaseIterable {
        case identify, price
    }

    /// Everything the tool reaches outside itself. The live ones by default; a test replaces them,
    /// so no camera, model or network is touched.
    struct Seams {
        /// The still chokepoint. Nil when the app has no camera service.
        var camera: (any FilteredStillProviding)?
        /// A product number in a picture, read on the device.
        var findCode: @MainActor (UIImage) -> ProductCode? = { ProductBarcodeReader.productCode(in: $0) }
        /// The words on a pack, read from a JPEG by the cloud model. No card is presented.
        var readPack: @MainActor (Data) async throws -> ProductRead = { jpeg in
            ProductRead(json: try await StructuredVisionService.shared.read(ProductReadSchema(), imageData: jpeg, note: nil))
        }
        /// One web search. Handed in by the registry, which is where a search tool may be made.
        var search: @MainActor (String) async -> WebSearchTool.StructuredOutcome
        /// One line on the lens, cleared by itself.
        var showLine: @MainActor (String) -> Void = { line in
            AppStateProvider.shared?.glassesDisplay.showNotification(title: nil, body: line, icon: .info, duration: 8)
        }
        var homeCurrency: () -> String = { Locale.current.currency?.identifier ?? "USD" }
        var now: () -> Date = Date.init
    }

    private let seams: Seams

    init(seams: Seams) {
        self.seams = seams
    }

    convenience init(cameraService: (any FilteredStillProviding)?,
                     search: @escaping @MainActor (String) async -> WebSearchTool.StructuredOutcome) {
        self.init(seams: Seams(camera: cameraService, search: search))
    }

    func execute(args: [String: Any]) async throws -> String {
        var action = Action.identify
        if let asked = Self.text(args["action"])?.lowercased() {
            guard let known = Action(rawValue: asked) else {
                return "Unknown action '\(asked)'. Use 'identify' or 'price'."
            }
            action = known
        }

        let product: ProductQuery
        var tentative = false
        var seenByCamera = false
        switch Self.named(args) {
        case .failure(let problem):
            return problem.text
        case .success(let named?):
            product = named
        case .success(nil):
            switch await look() {
            case .failure(let problem):
                return problem.text
            case .success(let seen):
                product = seen.product
                tentative = seen.tentative
                seenByCamera = true
            }
        }

        // Words the camera read, and only "what is it" asked: the pack has answered, so nothing is
        // searched for.
        if action == .identify, seenByCamera, product.code == nil {
            if let name = product.spokenName { seams.showLine(name) }
            return ProductLookupReply.readOnly(product: product, tentative: tentative)
        }

        // A name the model passed has nothing left to identify, so its price is what is searched.
        let wantsPrice = action == .price || product.code == nil
        guard let phrase = wantsPrice ? product.priceSearchPhrase : product.searchPhrase, !phrase.isEmpty else {
            return ProductLookupReply.nothingFound(product: product)
        }
        switch await seams.search(phrase) {
        case .refused(let reason):
            return ProductLookupReply.known(product: product, tentative: tentative) + reason
        case .nothing:
            return ProductLookupReply.nothingFound(product: product)
        case .results(let results):
            let reply = ProductLookupReply.compose(product: product, tentative: tentative, askedForPrice: wantsPrice,
                                                   results: results, homeCurrency: seams.homeCurrency(), now: seams.now())
            if let line = reply.hudLine { seams.showLine(line) }
            return reply.text
        }
    }

    // MARK: - Which product

    struct Problem: Error, Equatable { let text: String }

    static let badNumber = "That number's check digit doesn't add up, so it is not the number on the pack. Read it again, or scan the barcode."
    static let notANumber = "'barcode' takes the 8, 12, 13 or 14 digits under a product's barcode."
    static let noCamera = "There is no camera to look with. Pass the product's name as 'product', or its barcode number as 'barcode'."
    static let noPicture = "I couldn't get a picture from the camera. Point it at the product or its barcode and try again."
    static let unreadable = "The pack didn't come back readable. Try the barcode, or say the product's name."

    /// The product the arguments name, nil when they name none, or why they cannot be used.
    static func named(_ args: [String: Any]) -> Result<ProductQuery?, Problem> {
        var code: ProductCode?
        if let number = text(args["barcode"]) {
            switch BarcodeDecoder.productCode(number: number) {
            case .success(let read): code = read
            case .failure(.badCheckDigit): return .failure(Problem(text: badNumber))
            case .failure(.notAProductCode): return .failure(Problem(text: notANumber))
            }
        }
        let name = text(args["product"])
        guard code != nil || name != nil else { return .success(nil) }
        return .success(ProductQuery(code: code, name: name))
    }

    /// An argument as text. A model may send a barcode as a number.
    static func text(_ value: Any?) -> String? {
        let raw: String?
        switch value {
        case let string as String: raw = string
        case let number as NSNumber: raw = number.stringValue
        default: raw = nil
        }
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }

    private struct Seen {
        let product: ProductQuery
        let tentative: Bool
    }

    /// One still, read for a barcode first and for the words on the pack second.
    private func look() async -> Result<Seen, Problem> {
        guard let camera = seams.camera else { return .failure(Problem(text: Self.noCamera)) }
        // Fails closed: with the filter unavailable there is no still, and nothing is read or sent.
        // A fresh still, not the stream's last frame, which is too soft for bars and small print.
        let still = await camera.filteredStill(for: .visionAssessment, source: .photoOnly)
        guard let image = still.image, let jpeg = still.jpegData(compressionQuality: SharpStillCapture.jpegQuality) else {
            return .failure(Problem(text: CameraRefusalReply.reply(Self.noPicture, refusal: await camera.cameraRefusalNotice())))
        }
        // A barcode is read here, on the device; the picture then goes nowhere.
        if let code = seams.findCode(image) {
            return .success(Seen(product: ProductQuery(code: code), tentative: false))
        }
        let read: ProductRead
        do {
            read = try await seams.readPack(jpeg)
        } catch {
            return .failure(Problem(text: Self.unreadable))
        }
        guard let query = read.query else { return .failure(Problem(text: ProductRead.unreadableLine)) }
        return .success(Seen(product: query, tentative: read.isTentative))
    }
}
