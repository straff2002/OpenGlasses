import Foundation

/// The words for a product lookup: at most two sentences for the ear and one line for the lens
/// (Plan IZ P0). Pure.
///
/// A price is never said without the shop it came from, and never as more certain than it is: a
/// bare "$" read as the wearer's own money says so, and a lower bound is said as "from".
enum ProductPhraser {

    /// What to say. English, for the model to speak in the wearer's language.
    static func spoken(product: ProductQuery, prices: PriceSummary, reviews: ReviewSummary? = nil,
                       homeCurrency: String) -> String {
        let name = product.spokenName
        var sentences: [String] = []

        func money(_ amount: Decimal, _ currency: String, around: Bool = false) -> String {
            Self.money(amount, currency: currency, homeCurrency: homeCurrency, around: around)
        }
        let lead = name.map { "\($0): " } ?? ""

        switch prices.shape {
        case .none:
            sentences.append("I couldn't find a price for \(name ?? "that").")
        case .single(let only):
            let verb = only.isApproximate ? "one shop lists it from" : "one shop lists it at"
            sentences.append(capitalised("\(lead)\(verb) \(money(only.amount, only.currency)), \(only.store)\(assumption([only]))."))
        case .around(let amount, let stores):
            let currency = stores[0].currency
            sentences.append(capitalised("\(lead)around \(money(amount, currency, around: true)) at \(storeList(stores))\(assumption(stores))."))
        case .spread(let low, let high):
            sentences.append(capitalised("\(lead)prices vary, from \(money(low.amount, low.currency)) at \(low.store) to \(money(high.amount, high.currency)) at \(high.store)\(assumption([low, high]))."))
        }

        if let reviews {
            let rating = plain(reviews.rating, places: 1)
            sentences.append(reviews.count.map { "Rated \(rating) out of 5 from \($0) review\($0 == 1 ? "" : "s")." }
                ?? "Rated \(rating) out of 5.")
        }
        return sentences.joined(separator: " ")
    }

    /// One line for the lens: "Whittaker's Dark Ghana, 250 g · ~$6.50". Nil with nothing to show.
    static func hudLine(product: ProductQuery, prices: PriceSummary, homeCurrency: String) -> String? {
        let price: String?
        switch prices.shape {
        case .none: price = nil
        case .single(let only):
            price = (only.isApproximate ? "from " : "") + money(only.amount, currency: only.currency, homeCurrency: homeCurrency)
        case .around(let amount, let stores):
            price = "~" + money(amount, currency: stores[0].currency, homeCurrency: homeCurrency, around: true)
        case .spread(let low, _):
            price = "from " + money(low.amount, currency: low.currency, homeCurrency: homeCurrency)
        }
        let parts = [product.spokenName, price].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    // MARK: - Money

    /// "$12.50" in the wearer's own currency, "A$12.50" or "€12.50" in another, "12.50 CHF" for one
    /// with no symbol here. `around` rounds for the ear: to ten cents under 20, to a whole unit above.
    static func money(_ amount: Decimal, currency: String, homeCurrency: String, around: Bool = false) -> String {
        let wholeUnitsOnly = ["JPY", "KRW"].contains(currency)
        let places: Int
        if wholeUnitsOnly { places = 0 } else if around { places = amount < 20 ? 1 : 0 } else { places = 2 }
        var text = plain(amount, places: places)
        // Ten-cent rounding still reads as money: "4.5" is said "4.50".
        if places == 1 { text = text.hasSuffix(".0") ? String(text.dropLast(2)) : text + "0" }
        if text.hasSuffix(".00") { text = String(text.dropLast(3)) }

        if currency == homeCurrency, let symbol = homeSymbols[currency] { return symbol + text }
        if let symbol = foreignSymbols[currency] { return symbol + text }
        return "\(text) \(currency)"
    }

    private static let homeSymbols: [String: String] = [
        "NZD": "$", "AUD": "$", "USD": "$", "CAD": "$", "SGD": "$", "HKD": "$",
        "EUR": "€", "GBP": "£", "JPY": "¥", "CNY": "¥", "INR": "₹", "KRW": "₩",
    ]
    private static let foreignSymbols: [String: String] = [
        "NZD": "NZ$", "AUD": "A$", "USD": "US$", "CAD": "C$", "SGD": "S$", "HKD": "HK$",
        "EUR": "€", "GBP": "£", "JPY": "¥", "CNY": "CN¥", "INR": "₹", "KRW": "₩",
    ]
    private static let currencyNames: [String: String] = [
        "NZD": "New Zealand dollars", "AUD": "Australian dollars", "USD": "US dollars",
        "CAD": "Canadian dollars", "SGD": "Singapore dollars", "HKD": "Hong Kong dollars",
        "JPY": "yen", "CNY": "yuan",
    ]

    /// ", if that's in New Zealand dollars" when every price said had its currency assumed.
    private static func assumption(_ said: [PriceObservation]) -> String {
        guard let first = said.first, said.allSatisfy(\.currencyIsAssumed) else { return "" }
        return ", if that's in \(currencyNames[first.currency] ?? first.currency)"
    }

    /// "Countdown", "Countdown and New World", "Countdown, New World and one other shop".
    private static func storeList(_ stores: [PriceObservation]) -> String {
        let names = stores.map(\.store)
        switch names.count {
        case 0: return "no shop"
        case 1: return names[0]
        case 2: return "\(names[0]) and \(names[1])"
        default:
            let rest = names.count - 2
            return "\(names[0]), \(names[1]) and \(rest == 1 ? "one other shop" : "\(rest) other shops")"
        }
    }

    /// The amount with exactly `places` decimals and a full stop, whatever the phone's region.
    static func plain(_ amount: Decimal, places: Int) -> String {
        var value = amount
        var rounded = Decimal()
        NSDecimalRound(&rounded, &value, places, .plain)
        var text = MoneyText.encode(rounded)
        guard places > 0 else { return text }
        let decimals = text.split(separator: ".", omittingEmptySubsequences: false).dropFirst().first?.count ?? 0
        if decimals == 0 { text += "." }
        return text + String(repeating: "0", count: places - decimals)
    }

    private static func capitalised(_ sentence: String) -> String {
        sentence.prefix(1).uppercased() + sentence.dropFirst()
    }
}
