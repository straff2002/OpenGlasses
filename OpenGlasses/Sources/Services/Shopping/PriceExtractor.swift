import Foundation

/// One price, at one shop, as a search result showed it (Plan IZ P0).
struct PriceObservation: Codable, Equatable, Sendable {
    var amount: Decimal
    /// ISO 4217 code.
    var currency: String
    /// The shop's name as it is said: "Countdown".
    var store: String
    /// The shop's site, without "www." or a shop subdomain: "countdown.co.nz". What "the same
    /// shop as last time" is decided on.
    var site: String
    var url: String
    var observedAt: Date
    /// A lower bound ("from $12"), or one of several prices the same result showed.
    var isApproximate: Bool
    /// A bare "$" (or "¥") read as the wearer's own currency because nothing said which.
    var currencyIsAssumed: Bool

    init(amount: Decimal, currency: String, store: String, site: String, url: String, observedAt: Date,
         isApproximate: Bool = false, currencyIsAssumed: Bool = false) {
        self.amount = amount
        self.currency = currency
        self.store = store
        self.site = site
        self.url = url
        self.observedAt = observedAt
        self.isApproximate = isApproximate
        self.currencyIsAssumed = currencyIsAssumed
    }

    private enum CodingKeys: String, CodingKey {
        case amount, currency, store, site, url, observedAt, isApproximate, currencyIsAssumed
    }

    // The amount is stored as text: a JSON number goes through a Double, and 12.49 must come back
    // as 12.49 or a watch for "under 12.49" changes its mind on reload.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        amount = try MoneyText.decode(c.decode(String.self, forKey: .amount), codingPath: c.codingPath)
        currency = try c.decode(String.self, forKey: .currency)
        store = try c.decode(String.self, forKey: .store)
        site = try c.decode(String.self, forKey: .site)
        url = try c.decode(String.self, forKey: .url)
        observedAt = try c.decode(Date.self, forKey: .observedAt)
        isApproximate = try c.decodeIfPresent(Bool.self, forKey: .isApproximate) ?? false
        currencyIsAssumed = try c.decodeIfPresent(Bool.self, forKey: .currencyIsAssumed) ?? false
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(MoneyText.encode(amount), forKey: .amount)
        try c.encode(currency, forKey: .currency)
        try c.encode(store, forKey: .store)
        try c.encode(site, forKey: .site)
        try c.encode(url, forKey: .url)
        try c.encode(observedAt, forKey: .observedAt)
        try c.encode(isApproximate, forKey: .isApproximate)
        try c.encode(currencyIsAssumed, forKey: .currencyIsAssumed)
    }
}

/// An amount as exact text, whatever the phone's region writes a decimal point as.
enum MoneyText {
    private static let posix = Locale(identifier: "en_US_POSIX")

    static func encode(_ amount: Decimal) -> String {
        NSDecimalNumber(decimal: amount).description(withLocale: posix)
    }

    static func decode(_ text: String, codingPath: [CodingKey] = []) throws -> Decimal {
        guard let amount = Decimal(string: text, locale: posix), amount.isFinite else {
            throw DecodingError.dataCorrupted(.init(codingPath: codingPath, debugDescription: "Not an amount: \(text)"))
        }
        return amount
    }
}

/// Finds the prices in a search's results (Plan IZ P0). Pure.
///
/// Conservative on purpose: a wrong price said aloud is worse than "I couldn't find a price". An
/// amount counts only with a currency written beside it, in a result's own title or snippet (never
/// the service's written answer, which names no page), and only when the words around it do not
/// make it something other than what the thing costs: a saving, an old price, a unit price, a
/// delivery charge, a spending threshold, an instalment. Nothing is converted.
enum PriceExtractor {

    // MARK: - Results → observations

    /// At most one observation per shop, in the order the search ranked them.
    static func observations(in set: SearchResultSet, homeCurrency: String, now: Date) -> [PriceObservation] {
        var seen: Set<String> = []
        var observations: [PriceObservation] = []
        for result in set.results {
            guard let domain = WebSearchResultFormat.domain(of: result.url) else { continue }
            let site = Self.site(of: domain)
            guard !notShops.contains(site), !seen.contains(site) else { continue }

            let inTitle = amounts(in: result.title, homeCurrency: homeCurrency, host: domain)
            let inSnippet = amounts(in: result.snippet, homeCurrency: homeCurrency, host: domain)
            guard let chosen = inTitle.first ?? inSnippet.first else { continue }
            let distinct = Set((inTitle + inSnippet).map { "\($0.amount) \($0.currency)" })

            seen.insert(site)
            observations.append(PriceObservation(
                amount: chosen.amount, currency: chosen.currency,
                store: storeName(siteName: result.siteName, title: result.title, domain: domain),
                site: site, url: result.url, observedAt: now,
                isApproximate: chosen.isApproximate || distinct.count > 1,
                currencyIsAssumed: chosen.currencyIsAssumed))
        }
        return observations
    }

    /// Sites whose pages talk about prices without selling at them.
    static let notShops: Set<String> = [
        "reddit.com", "wikipedia.org", "youtube.com", "facebook.com", "instagram.com", "tiktok.com",
        "twitter.com", "x.com", "quora.com", "pinterest.com", "linkedin.com", "medium.com",
    ]

    // MARK: - Text → amounts

    struct Found: Equatable {
        var amount: Decimal
        var currency: String
        var isApproximate: Bool = false
        var currencyIsAssumed: Bool = false
    }

    /// The prices written in `text`, in order. `host` settles which dollar a bare "$" is when the
    /// address ends in a country that has one.
    static func amounts(in text: String, homeCurrency: String, host: String? = nil) -> [Found] {
        let ns = text as NSString
        let matches = moneyPattern.matches(in: text, range: NSRange(location: 0, length: ns.length))
        var found: [Found] = []
        var skipNext = false

        for (index, match) in matches.enumerated() {
            if skipNext { skipNext = false; continue }

            let prefixForm = match.range(at: 1).location != NSNotFound
            let symbol = ns.substring(with: match.range(at: prefixForm ? 1 : 5))
            let number = ns.substring(with: match.range(at: prefixForm ? 2 : 4))
            let trailingCode = match.range(at: 3).location != NSNotFound ? ns.substring(with: match.range(at: 3)) : nil

            let before = ns.substring(to: match.range.location).lowercased()
            let afterStart = match.range.location + match.range.length
            let after = ns.substring(from: afterStart).lowercased()

            // "$10 – $15" and "$10 to $15": the low end, as a lower bound; the high end is not a price.
            var isRangeLow = false
            if index + 1 < matches.count {
                let gap = ns.substring(with: NSRange(location: afterStart,
                                                     length: matches[index + 1].range.location - afterStart))
                if hit(rangeJoin, in: gap) { isRangeLow = true; skipNext = true }
            }
            if hit(openRange, in: after) { isRangeLow = true }

            guard !hit(notAPriceBefore, in: before), !hit(notAPriceAfter, in: after) else { continue }
            guard let amount = parseAmount(number), amount > 0, amount < 1_000_000 else { continue }
            guard let currency = currency(symbol: symbol, trailingCode: trailingCode,
                                          homeCurrency: homeCurrency, host: host) else { continue }

            found.append(Found(amount: amount, currency: currency.code,
                               isApproximate: isRangeLow || hit(lowerBoundBefore, in: before),
                               currencyIsAssumed: currency.assumed))
        }
        return found
    }

    /// "12.50", "12,50", "1,299.00", "1.299,00", "1 299,00", "1'299" → the amount. A separator
    /// followed by one or two digits at the end is the decimal point; any other is a thousands mark.
    static func parseAmount(_ raw: String) -> Decimal? {
        let compact = raw.filter { !$0.isWhitespace && $0 != "'" && $0 != "\u{2019}" }
        guard let first = compact.first, first.isNumber, let last = compact.last, last.isNumber else { return nil }
        var whole = compact
        var fraction = ""
        if let separator = compact.lastIndex(where: { $0 == "." || $0 == "," }) {
            let tail = compact[compact.index(after: separator)...]
            if tail.count <= 2 {
                whole = String(compact[..<separator])
                fraction = String(tail)
            }
        }
        let digits = whole.filter { $0 != "." && $0 != "," }
        guard !digits.isEmpty, digits.allSatisfy({ ("0"..."9").contains($0) }),
              fraction.allSatisfy({ ("0"..."9").contains($0) }) else { return nil }
        return try? MoneyText.decode(fraction.isEmpty ? digits : "\(digits).\(fraction)")
    }

    // MARK: - Currency

    /// Currencies written as a code. A three-letter word outside this list is a word.
    static let codes: [String] = [
        "NZD", "AUD", "USD", "CAD", "EUR", "GBP", "JPY", "CNY", "CHF", "SGD", "HKD", "INR", "KRW",
        "SEK", "NOK", "DKK", "MXN", "BRL", "ZAR", "PLN", "CZK", "THB",
    ]

    private static let dollarPrefixes: [String: String] = [
        "NZ$": "NZD", "AU$": "AUD", "A$": "AUD", "US$": "USD", "CA$": "CAD", "C$": "CAD",
        "S$": "SGD", "HK$": "HKD",
    ]
    private static let symbols: [String: String] = ["€": "EUR", "£": "GBP", "₹": "INR", "₩": "KRW"]
    private static let dollarCurrencies: Set<String> = ["NZD", "AUD", "USD", "CAD", "SGD", "HKD"]
    /// Countries whose own money is written "$", by the ending of a shop's address.
    private static let dollarByCountry: [String: String] = [
        "nz": "NZD", "au": "AUD", "ca": "CAD", "sg": "SGD", "hk": "HKD", "us": "USD",
    ]

    private static func currency(symbol: String, trailingCode: String?, homeCurrency: String,
                                 host: String?) -> (code: String, assumed: Bool)? {
        if codes.contains(symbol) { return (symbol, false) }
        if let code = dollarPrefixes[symbol] ?? symbols[symbol] { return (code, false) }
        let country = host?.split(separator: ".").last.map(String.init)
        switch symbol {
        case "$":
            if let trailingCode, dollarCurrencies.contains(trailingCode) { return (trailingCode, false) }
            if let country, let code = dollarByCountry[country] { return (code, false) }
            return (dollarCurrencies.contains(homeCurrency) ? homeCurrency : "USD", true)
        case "¥":
            if country == "cn" { return ("CNY", false) }
            if country == "jp" { return ("JPY", false) }
            return (homeCurrency == "CNY" ? "CNY" : "JPY", true)
        default:
            return nil
        }
    }

    // MARK: - Shops

    /// "shop.countdown.co.nz" → "countdown.co.nz": the name the shop registered and what follows it.
    static func site(of domain: String) -> String {
        let labels = domain.split(separator: ".").map(String.init)
        guard labels.count > 2 else { return domain }
        var nameIndex = labels.count - 2
        while nameIndex > 0, genericSecondLevels.contains(labels[nameIndex]) { nameIndex -= 1 }
        return labels[nameIndex...].joined(separator: ".")
    }

    /// The shop's name to say: the service's own name for the site, else the title's last segment
    /// when it matches the address ("… | Countdown"), else the address's own word, capitalised.
    static func storeName(siteName: String?, title: String, domain: String) -> String {
        if let siteName = siteName?.trimmingCharacters(in: .whitespacesAndNewlines), !siteName.isEmpty {
            return siteName
        }
        if let fromTitle = WebSearchResultFormat.siteName(fromTitle: title, domain: domain) { return fromTitle }
        let word = site(of: domain).split(separator: ".").first.map(String.init) ?? domain
        return word.prefix(1).uppercased() + word.dropFirst()
    }

    private static let genericSecondLevels: Set<String> = ["co", "com", "org", "net", "gov", "govt", "ac", "edu"]

    // MARK: - Patterns

    private static let number = #"\d{1,3}(?:[ \u00A0\u202F]\d{3})+,\d{2}|\d{1,3}(?:[.,'’]\d{3})+(?:[.,]\d{1,2})?|\d+(?:[.,]\d{1,2})?"#

    /// Either a currency then a number ("$12.50", "NZ$12.50", "EUR 12,50", "$12.50 USD"), groups 1–3,
    /// or a number then a currency ("12,50 €", "12.50 NZD"), groups 4–5. A number run straight into
    /// a capital is a model number or a magnitude ("EUR2024X", "$2M"), not a price.
    private static let moneyPattern: NSRegularExpression = {
        let codeList = codes.joined(separator: "|")
        let prefix = #"(?<![A-Za-z0-9])(NZ\$|AU\$|A\$|US\$|CA\$|C\$|S\$|HK\$|\$|€|£|¥|₹|₩|(?:"# + codeList + #")(?![A-Za-z]))\s?("#
            + number + #")(?:\s?("# + codeList + #")(?![A-Za-z]))?(?!\d|[.,]\d|[A-Z])"#
        let suffix = #"(?<![A-Za-z0-9.,$€£¥])("# + number + #")(?!\d)\s?(€|(?:"# + codeList + #")(?![A-Za-z]))"#
        return regex(prefix + "|" + suffix, caseSensitive: true)
    }()

    /// Words before an amount that make it something other than the price.
    private static let notAPriceBefore = regex(
        #"(?:\b(?:save|saves|saving|savings(?: of)?|discount(?: of)?|was|were|rrp|r\.r\.p\.?|msrp|reg\.?|regular price|list price|"#
        + #"originally|normally|usually|compare at|up to|under|over|above|below|less than|more than|at least|orders?(?: of| over)?|"#
        + #"spend|minimum(?: of)?|win|worth|vouchers?|gift cards?|coupons?|cash ?back(?: of)?|deposit(?: of)?|"#
        + #"(?:shipping|delivery|postage|freight)(?: from| is| costs?)?|payments? of|instal?lments? of|additional))"#
        + #"\s*(?:of\s+)?[:\-–]?\s*$"#)

    /// Words after an amount that make it something other than the price.
    private static let notAPriceAfter = regex(
        #"^\s*(?:off\b|(?:in\s+)?(?:shipping|delivery|postage|freight|cash ?back|discount|deposit|vouchers?|coupons?|gift cards?|"#
        + #"credit|savings?|rebate)\b|(?:or|and) (?:more|over|above)\b|\+|"#
        + #"(?:per|/|a|each)\s*(?:week|wk|month|mo|fortnight|day|year|yr)\b|"#
        + #"(?:per|/)\s*(?:\d|kg|kilo|g\b|l\b|litre|liter|ml|lb|oz|unit|sheet|roll|wash|serve|serving|m\b|metre|meter)|"#
        + #"(?:million|billion)\b)|^(?:k|m|bn)\b"#)

    /// Words before an amount that make it a lower bound.
    private static let lowerBoundBefore = regex(#"\b(?:from|starting at|starts at|starting from|as low as)\s*[:\-–]?\s*$"#)

    /// What stands between the two ends of a range.
    private static let rangeJoin = regex(#"^\s*(?:-|–|—|to)\s*$"#)
    /// A range whose high end carries no currency: "$10–15".
    private static let openRange = regex(#"^[-–—]\d"#)

    private static func regex(_ pattern: String, caseSensitive: Bool = false) -> NSRegularExpression {
        // The patterns are constants; one that does not compile is a programming error.
        // swiftlint:disable:next force_try
        try! NSRegularExpression(pattern: pattern, options: caseSensitive ? [] : [.caseInsensitive])
    }

    private static func hit(_ pattern: NSRegularExpression, in text: String) -> Bool {
        pattern.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) != nil
    }
}

/// What a set of prices amounts to, for one sentence (Plan IZ P0). Pure.
struct PriceSummary: Equatable, Sendable {

    enum Shape: Equatable, Sendable {
        case none
        /// One shop.
        case single(PriceObservation)
        /// Most shops agree, within `PriceSummary.agreement` of each other.
        case around(amount: Decimal, stores: [PriceObservation])
        /// Shops disagree: the cheapest and the dearest.
        case spread(low: PriceObservation, high: PriceObservation)
    }

    var shape: Shape
    /// The cheapest price in each other currency found, as it was written. Nothing is converted.
    var otherCurrencies: [PriceObservation]

    /// Two prices agree when the dearer is within 15 % of the cheaper.
    static let agreement = Decimal(string: "1.15")!

    /// The wearer's own currency when any shop priced in it; otherwise the one most shops used.
    static func summarise(_ observations: [PriceObservation], homeCurrency: String) -> PriceSummary {
        guard !observations.isEmpty else { return PriceSummary(shape: .none, otherCurrencies: []) }

        var order: [String] = []
        var byCurrency: [String: [PriceObservation]] = [:]
        for observation in observations {
            if byCurrency[observation.currency] == nil { order.append(observation.currency) }
            byCurrency[observation.currency, default: []].append(observation)
        }
        let primary = byCurrency[homeCurrency] != nil ? homeCurrency
            : order.max { (byCurrency[$0]?.count ?? 0) < (byCurrency[$1]?.count ?? 0) } ?? order[0]
        let others = order.filter { $0 != primary }
            .compactMap { byCurrency[$0]?.min { $0.amount < $1.amount } }

        let sorted = (byCurrency[primary] ?? []).sorted { $0.amount < $1.amount }
        guard sorted.count > 1 else {
            return PriceSummary(shape: .single(sorted[0]), otherCurrencies: others)
        }

        // The largest run of prices that agree with its own cheapest.
        var best = 0..<1
        for start in sorted.indices {
            var end = start + 1
            while end < sorted.count, sorted[end].amount <= sorted[start].amount * agreement { end += 1 }
            if end - start > best.count { best = start..<end }
        }
        guard best.count >= 2, best.count * 2 > sorted.count else {
            return PriceSummary(shape: .spread(low: sorted[0], high: sorted[sorted.count - 1]), otherCurrencies: others)
        }
        let cluster = Array(sorted[best])
        let middle = cluster.count / 2
        let median = cluster.count % 2 == 1 ? cluster[middle].amount
            : (cluster[middle - 1].amount + cluster[middle].amount) / 2
        return PriceSummary(shape: .around(amount: median, stores: cluster), otherCurrencies: others)
    }
}
