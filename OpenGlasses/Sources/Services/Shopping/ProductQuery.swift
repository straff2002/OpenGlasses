import Foundation

/// What is known about one product: a number from its barcode, words read off the pack, or both
/// (Plan IZ P0). Pure.
struct ProductQuery: Codable, Equatable, Hashable, Sendable {
    var code: ProductCode?
    var name: String?
    var brand: String?
    /// The size or flavour that tells one pack from the next: "500 g", "dark 72%".
    var variant: String?

    init(code: ProductCode? = nil, name: String? = nil, brand: String? = nil, variant: String? = nil) {
        self.code = code
        self.name = Self.cleaned(name)
        self.brand = Self.cleaned(brand)
        self.variant = Self.cleaned(variant)
    }

    /// The GTIN-14, when a barcode was read.
    var gtin: String? { code?.gtin }

    /// Nothing to search for.
    var isEmpty: Bool { code == nil && name == nil && brand == nil }

    /// Whether the product has a name to say. A number alone names nothing until a search does.
    var isNamed: Bool { name != nil || brand != nil }

    /// The product as it is said: "Whittaker's Dark Ghana, 250 g". Nil with only a number.
    var spokenName: String? {
        guard let words = nameWords else { return nil }
        return variant.map { "\(words), \($0)" } ?? words
    }

    /// The words for a search: brand, name and size, then the number as printed, which shop pages
    /// carry. A number alone is searched alone, to find out what it is.
    var searchPhrase: String {
        var parts: [String] = []
        if let words = nameWords { parts.append(words) }
        if let variant { parts.append(variant) }
        if let code { parts.append(code.retailForm) }
        return parts.joined(separator: " ")
    }

    /// The search that asks what it costs. Nil when there is nothing to search for.
    var priceSearchPhrase: String? {
        isEmpty ? nil : searchPhrase + " price"
    }

    /// Brand then name, with the brand said once when the name already starts with it.
    private var nameWords: String? {
        switch (brand, name) {
        case (nil, nil): return nil
        case (let brand?, nil): return brand
        case (nil, let name?): return name
        case (let brand?, let name?):
            return name.lowercased().hasPrefix(brand.lowercased()) ? name : "\(brand) \(name)"
        }
    }

    private static func cleaned(_ text: String?) -> String? {
        guard let text else { return nil }
        let collapsed = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return collapsed.isEmpty ? nil : collapsed
    }
}
