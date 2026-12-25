import Foundation

/// A star rating a search result quoted, and how many reviews it stands on (Plan IZ P0). Pure.
///
/// Only what is written: "4.6 (312)", "4.6 out of 5", "4.6 stars", "312 reviews". Whether the
/// reviews are favourable is never inferred from the words around them.
struct ReviewSummary: Equatable, Sendable {
    /// Out of five.
    var rating: Decimal
    var count: Int?
    /// The shop that quoted it.
    var store: String?

    /// The first result that quotes a rating out of five.
    static func find(in set: SearchResultSet) -> ReviewSummary? {
        for result in set.results {
            guard var summary = parse(result.title + ". " + result.snippet) else { continue }
            if let domain = WebSearchResultFormat.domain(of: result.url) {
                summary.store = PriceExtractor.storeName(siteName: result.siteName, title: result.title, domain: domain)
            }
            return summary
        }
        return nil
    }

    /// A rating in `text`, with the review count when one is written. Nil without a rating: a
    /// count alone says nothing about the product.
    static func parse(_ text: String) -> ReviewSummary? {
        let ns = text as NSString
        let whole = NSRange(location: 0, length: ns.length)

        var rating: Decimal?
        var count: Int?
        for (pattern, countGroup) in ratingPatterns {
            guard let match = pattern.firstMatch(in: text, range: whole),
                  let value = decimal(ns.substring(with: match.range(at: 1))),
                  value >= 1, value <= 5 else { continue }
            rating = value
            if let countGroup, match.range(at: countGroup).location != NSNotFound {
                count = integer(ns.substring(with: match.range(at: countGroup)))
            }
            break
        }
        guard let rating else { return nil }
        if count == nil, let match = countPattern.firstMatch(in: text, range: whole) {
            count = integer(ns.substring(with: match.range(at: 1)))
        }
        return ReviewSummary(rating: rating, count: count.flatMap { $0 > 0 ? $0 : nil })
    }

    /// Each pattern's first group is the rating; the second number, where there is one, the count.
    private static let ratingPatterns: [(NSRegularExpression, Int?)] = [
        (regex(#"(?<![\d.,])(\d(?:[.,]\d)?)\s*(?:out of|/)\s*5(?![\d.,])"#), nil),
        (regex(#"(?<![\d.,$€£])(\d[.,]\d)\s*(?:stars?\b|★)"#), nil),
        (regex(#"\b(?:rating|rated)\s*:?\s*(\d(?:[.,]\d)?)(?![\d.,])"#), nil),
        (regex(#"(?<![\d.,$€£])(\d[.,]\d)\s*\((\d[\d,. ]*)\)"#), 2),
    ]

    private static let countPattern = regex(#"(?<![\d.,])(\d[\d,.]*)\+?\s*(?:customer\s+|verified\s+)?(?:reviews|ratings|reviewers)\b"#)

    private static func decimal(_ text: String) -> Decimal? {
        try? MoneyText.decode(text.replacingOccurrences(of: ",", with: "."))
    }

    private static func integer(_ text: String) -> Int? {
        let digits = text.filter { ("0"..."9").contains($0) }
        return digits.count <= 9 ? Int(digits) : nil
    }

    private static func regex(_ pattern: String) -> NSRegularExpression {
        // The patterns are constants; one that does not compile is a programming error.
        // swiftlint:disable:next force_try
        try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }
}
