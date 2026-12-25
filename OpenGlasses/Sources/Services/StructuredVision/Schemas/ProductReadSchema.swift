import Foundation

/// Reading a product off its packaging when there is no barcode in view (Plan IZ P0): name, brand
/// and size as printed, for `ProductRead` to turn into a search. Not registered yet; P1 registers
/// it with the `product_lookup` tool.
///
/// It reads the pack and nothing else. It does not price, rate or judge the product: those come
/// from a search that names its shops, never from what the model remembers.
struct ProductReadSchema: AssessmentSchema {
    let kind = "product_read"
    let title = String(localized: "Product")
    var confidenceFloor: Double { ProductRead.confidenceFloor }

    var jsonSchema: [String: Any] {
        [
            "type": "object",
            "properties": [
                "name": ["type": "string", "description": "The product's name as printed, without the brand, e.g. 'Dark Ghana chocolate'"],
                "brand": ["type": "string", "description": "The brand as printed, e.g. 'Whittaker's'"],
                "variant": ["type": "string", "description": "The size, weight, count or flavour as printed, e.g. '250 g'"],
                "category": ["type": "string", "description": "What kind of thing it is, in a word or two, e.g. 'chocolate block'"],
                "visible_text": ["type": "array", "items": ["type": "string"],
                                 "description": "Other words legible on the pack, exactly as printed"],
                "confidence": ["type": "number", "description": "0.0–1.0: how sure you are of the name and brand"],
            ],
            "required": ["confidence"],
        ]
    }

    var systemPrompt: String {
        """
        You read product packaging\(GlassesSupportPolicy.forSmartGlasses). The user is holding or looking at one product \
        and wants to know what it is so it can be looked up.

        Report only what is printed on the pack: the `brand`, the `name` without the brand, and the \
        `variant` (size, weight, count or flavour). Add a short `category` and any other legible \
        words as `visible_text`. Give a `confidence` from 0.0 to 1.0 for the name and brand together.

        Never complete a name from memory. If the brand or name is cut off, blurred, turned away or \
        hidden by a hand, leave that field out and lower the confidence. If several products are in \
        view, read the one nearest the centre. If no product is in view, leave every field out and \
        return a confidence of 0. Do not state or guess a price, a rating or an opinion of the product.
        """
    }

    func makeCard(from json: [String: Any], context: String?) throws -> AssessmentCard {
        let read = ProductRead(json: json)
        guard let query = read.query, let name = query.spokenName else {
            return AssessmentCard(kind: kind, title: title, tier: .unknown, summary: ProductRead.unreadableLine,
                                  stillNeeded: ["Scan the barcode, or hold the front of the pack to the camera."],
                                  confidence: read.confidence)
        }
        return AssessmentCard(kind: kind, title: title, subtitle: read.category, tier: .ok,
                              summary: read.spokenLine,
                              findings: [AssessmentFinding(label: name, detail: read.category, severity: .ok,
                                                           confidence: read.confidence)],
                              confidence: read.confidence)
    }
}
