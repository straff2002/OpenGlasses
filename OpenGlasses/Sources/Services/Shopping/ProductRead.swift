import Foundation

/// What the camera made of a product with no barcode in view: the words on the pack, and how sure
/// the model was of them (Plan IZ P0). Pure.
struct ProductRead: Equatable, Sendable {
    var name: String?
    var brand: String?
    var variant: String?
    var category: String?
    /// Words legible on the pack, exactly as printed.
    var visibleText: [String]
    /// 0.0–1.0 as the model reported it; nil when it reported none.
    var confidence: Double?

    /// Below this, the product is not named: the wearer is asked for the barcode instead.
    static let confidenceFloor = 0.5

    static let unreadableLine = "I can't make out the product. Try the barcode."

    init(name: String? = nil, brand: String? = nil, variant: String? = nil, category: String? = nil,
         visibleText: [String] = [], confidence: Double? = nil) {
        self.name = name
        self.brand = brand
        self.variant = variant
        self.category = category
        self.visibleText = visibleText
        self.confidence = confidence
    }

    /// From the model's JSON. A field sent empty, or as something other than text, is absent.
    init(json: [String: Any]) {
        func text(_ key: String) -> String? {
            guard let raw = json[key] as? String else { return nil }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        self.init(name: text("name"), brand: text("brand"), variant: text("variant"), category: text("category"),
                  visibleText: (json["visible_text"] as? [Any] ?? []).compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
                      .filter { !$0.isEmpty },
                  confidence: (json["confidence"] as? NSNumber)?.doubleValue)
    }

    /// Whether the read names a product firmly enough to search for. A confidence the model did
    /// not report counts as low: an unreported rating is not a good one.
    var isEstablished: Bool {
        (name != nil || brand != nil) && (confidence ?? 0) >= Self.confidenceFloor
    }

    /// Sure enough to search, not sure enough to say without "I think".
    var isTentative: Bool {
        isEstablished && (confidence ?? 0) < 0.75
    }

    /// The product to look up, or nil when the read is not established.
    var query: ProductQuery? {
        isEstablished ? ProductQuery(name: name, brand: brand, variant: variant) : nil
    }

    /// "Whittaker's Dark Ghana, 250 g", with "I think it's" when tentative; the unreadable line
    /// when not established.
    var spokenLine: String {
        guard let query, let name = query.spokenName else { return Self.unreadableLine }
        return isTentative ? "I think it's \(name)." : "\(name)."
    }
}
