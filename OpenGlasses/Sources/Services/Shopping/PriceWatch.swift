import Foundation

/// "Tell me if it drops under ten dollars": one product, one condition, checked until it is met,
/// stopped, or thirty days old (Plan IZ P0; the store and the scheduler are P2). Pure.
struct PriceWatch: Codable, Equatable, Identifiable, Sendable {

    enum Condition: Equatable, Sendable {
        /// Cheaper than this.
        case below(amount: Decimal, currency: String)
        /// Cheaper than it was when the watch was set.
        case anyDrop(from: Decimal, currency: String)

        var currency: String {
            switch self {
            case .below(_, let currency), .anyDrop(_, let currency): return currency
            }
        }

        /// The price a shop must beat.
        var threshold: Decimal {
            switch self {
            case .below(let amount, _), .anyDrop(let amount, _): return amount
            }
        }
    }

    enum State: String, Codable, Equatable, Sendable {
        case watching, met, expired, stopped
    }

    var id: UUID
    var query: ProductQuery
    var condition: Condition
    var createdAt: Date
    var expiresAt: Date
    var lastChecked: Date?
    /// The best price the last check that found one saw.
    var lastBest: PriceObservation?
    var state: State
    /// The best price of each check that found one, oldest first, at most `historyLimit`.
    var history: [PriceObservation]

    /// A watch asks again after thirty days instead of running for ever.
    static let lifetime: TimeInterval = 30 * 24 * 60 * 60
    static let historyLimit = 10
    /// How many watches the wearer can hold at once.
    static let limit = 20

    init(id: UUID = UUID(), query: ProductQuery, condition: Condition, createdAt: Date,
         expiresAt: Date? = nil, lastChecked: Date? = nil, lastBest: PriceObservation? = nil,
         state: State = .watching, history: [PriceObservation] = []) {
        self.id = id
        self.query = query
        self.condition = condition
        self.createdAt = createdAt
        self.expiresAt = expiresAt ?? createdAt.addingTimeInterval(Self.lifetime)
        self.lastChecked = lastChecked
        self.lastBest = lastBest
        self.state = state
        self.history = history
    }
}

extension PriceWatch.Condition: Codable {
    private enum CodingKeys: String, CodingKey { case kind, amount, currency }
    private enum Kind: String, Codable { case below, anyDrop }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let amount = try MoneyText.decode(c.decode(String.self, forKey: .amount), codingPath: c.codingPath)
        let currency = try c.decode(String.self, forKey: .currency)
        switch try c.decode(Kind.self, forKey: .kind) {
        case .below: self = .below(amount: amount, currency: currency)
        case .anyDrop: self = .anyDrop(from: amount, currency: currency)
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .below: try c.encode(Kind.below, forKey: .kind)
        case .anyDrop: try c.encode(Kind.anyDrop, forKey: .kind)
        }
        try c.encode(MoneyText.encode(threshold), forKey: .amount)
        try c.encode(currency, forKey: .currency)
    }
}

/// The file the watches are kept in: a version and the list, dates in ISO 8601 (Plan IZ P0).
enum PriceWatchCodec {
    static let version = 1

    enum Failure: Error, Equatable {
        /// Written by a later build. Left alone rather than rewritten without what it holds.
        case newerVersion(Int)
    }

    private struct File: Codable {
        var version: Int
        var watches: [PriceWatch]
    }

    static func encode(_ watches: [PriceWatch]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(File(version: version, watches: watches))
    }

    static func decode(_ data: Data) throws -> [PriceWatch] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let file = try decoder.decode(File.self, from: data)
        guard file.version <= version else { throw Failure.newerVersion(file.version) }
        return file.watches
    }
}

/// What one check of one watch found (Plan IZ P0). Pure: the search has already been made.
///
/// A watch is met only on evidence that would survive a second look: the cheaper price comes from
/// a shop this watch has seen before, or two shops both beat the condition. One shop the watch has
/// never seen, on its own, is "possibly": it is told as such and the watch keeps watching. A lower
/// bound ("from $9") never meets a condition by itself, and a price in another currency is not
/// compared at all.
enum PriceWatchChecker {

    enum Outcome: Equatable, Sendable {
        case met(PriceObservation)
        /// One new shop beats the condition, or only a lower bound does.
        case possibly(PriceObservation)
        case notMet(best: PriceObservation)
        /// No price in the watch's currency this time.
        case noPrice
        /// Thirty days old: ask whether to keep watching.
        case expired
        /// Already met, expired or stopped; nothing was checked.
        case inactive
    }

    struct Check: Equatable, Sendable {
        var watch: PriceWatch
        var outcome: Outcome
    }

    static func check(_ watch: PriceWatch, observations: [PriceObservation], now: Date) -> Check {
        guard watch.state == .watching else { return Check(watch: watch, outcome: .inactive) }
        var updated = watch
        guard now < watch.expiresAt else {
            updated.state = .expired
            return Check(watch: updated, outcome: .expired)
        }
        updated.lastChecked = now

        let comparable = observations
            .filter { $0.currency == watch.condition.currency }
            .sorted { ($0.amount, $0.isApproximate ? 1 : 0) < ($1.amount, $1.isApproximate ? 1 : 0) }
        // An exact price is the record when there is one; a lower bound only when there is nothing else.
        guard let best = comparable.first(where: { !$0.isApproximate }) ?? comparable.first else {
            return Check(watch: updated, outcome: .noPrice)
        }

        let knownSites = Set(watch.history.map(\.site))
        updated.lastBest = best
        updated.history = Array((watch.history + [best]).suffix(PriceWatch.historyLimit))

        let threshold = watch.condition.threshold
        let beating = comparable.filter { $0.amount < threshold }
        let firm = beating.filter { !$0.isApproximate }
        guard let cheapest = firm.first else {
            if let hint = beating.first { return Check(watch: updated, outcome: .possibly(hint)) }
            return Check(watch: updated, outcome: .notMet(best: best))
        }

        let fromKnownShop = firm.contains { knownSites.contains($0.site) }
        let twoShopsAgree = Set(firm.map(\.site)).count >= 2
        guard fromKnownShop || twoShopsAgree else {
            return Check(watch: updated, outcome: .possibly(cheapest))
        }
        updated.state = .met
        return Check(watch: updated, outcome: .met(cheapest))
    }
}
