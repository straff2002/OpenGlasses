import Foundation

/// `price_watch` — "tell me if it drops under six dollars" (Plan IZ P2).
///
/// 'set' makes one web search for what the product costs now, records what it found and files the
/// watch; `PriceCheckService` then checks it twice a day. That first search is the watch's first
/// check, so the shops it saw are shops the next check knows. 'list' and 'stop' read and change the
/// list and search for nothing.
///
/// The product is named in words. The camera is `product_lookup`'s: the wearer hears what a pack
/// was read as before thirty days of checks are started on it.
@MainActor
final class PriceWatchTool: NativeTool {
    let name = "price_watch"
    let description = """
    Watches a product's price and tells the wearer when it drops. 'set' starts a watch on the \
    product named in 'product': under the price in 'below', or under what it costs now when \
    'below' is left out. 'list' says what is being watched. 'stop' ends the watch named in \
    'product'. A watch is checked by web search twice a day for 30 days, later if the app is closed. \
    Find out what a product is first, then pass its brand, name and size.
    """

    let parametersSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "action": [
                "type": "string",
                "enum": Action.allCases.map(\.rawValue),
                "description": "'set': start a watch. 'list': the watches there are. 'stop': end one."
            ],
            "product": [
                "type": "string",
                "description": "The product's brand, name and size in words, e.g. 'Whittaker's Dark Ghana 250g'. For 'stop', the watch to end."
            ],
            "barcode": [
                "type": "string",
                "description": "For 'set': the digits under the product's barcode, when they are known."
            ],
            "below": [
                "type": "number",
                "description": "For 'set': the price the wearer wants to hear about, e.g. 6 for under six dollars. Omit for any drop from the price now."
            ],
            "currency": [
                "type": "string",
                "description": "For 'set': the currency of 'below' as a three-letter code, only if the wearer named one."
            ]
        ],
        "required": ["action"]
    ]

    /// Plan LT §2: the product's name and number are model-written and go to a search service.
    var egressProfile: NativeEgressProfile? { .productLookup }

    enum Action: String, CaseIterable {
        case set, list, stop
    }

    /// Everything the tool reaches outside itself.
    struct Seams {
        /// One web search. Handed in by the registry, which is where a search tool may be made.
        var search: @MainActor (String) async -> WebSearchTool.StructuredOutcome
        /// The price watches, and where a changed list is kept. False when it could not be kept.
        var watches: @MainActor () -> [PriceWatch]
        var saveWatches: @MainActor ([PriceWatch]) -> Bool
        var homeCurrency: () -> String = { Locale.current.currency?.identifier ?? "USD" }
        var now: () -> Date = Date.init
    }

    private let seams: Seams

    init(seams: Seams) {
        self.seams = seams
    }

    static let whichAction = "Say which: 'set', 'list' or 'stop'."
    static let badPrice = "'below' takes a price above zero, as a number."
    static let whichWatch = "Say which watch to stop, as 'product'."
    static let notKept = "The price watches couldn't be saved on this phone just now, so nothing was changed. Try again once the phone has been unlocked."

    func execute(args: [String: Any]) async throws -> String {
        guard let asked = (args["action"] as? String)?.trimmingCharacters(in: .whitespaces).lowercased(), !asked.isEmpty else {
            return Self.whichAction
        }
        guard let action = Action(rawValue: asked) else {
            return "Unknown action '\(asked)'. Use 'set', 'list' or 'stop'."
        }
        switch action {
        case .list:
            return PriceWatchPhraser.listed(seams.watches(), homeCurrency: seams.homeCurrency())
        case .stop:
            return stop(named: ProductLookupTool.text(args["product"]))
        case .set:
            return await set(args)
        }
    }

    // MARK: - Set

    private func set(_ args: [String: Any]) async -> String {
        let product: ProductQuery
        switch ProductLookupTool.named(args) {
        case .failure(let problem): return problem.text
        case .success(nil): return PriceWatchPhraser.unnamed
        case .success(let named?): product = named
        }
        // A bare number is not searched for twice a day: the watch is on a product with a name.
        guard product.isNamed, let phrase = product.priceSearchPhrase else { return PriceWatchPhraser.unnamed }

        let home = seams.homeCurrency()
        let currency = Self.currency(args["currency"]) ?? home
        var wanted: Decimal?
        if let raw = args["below"] {
            guard let amount = Self.amount(raw), amount > 0 else { return Self.badPrice }
            wanted = amount
        }

        let now = seams.now()
        let observations: [PriceObservation]
        switch await seams.search(phrase) {
        case .refused(let reason):
            return reason + " No watch was set."
        case .nothing:
            observations = []
        case .results(let results):
            observations = PriceExtractor.observations(in: results, homeCurrency: home, now: now)
        }

        let condition: PriceWatch.Condition
        if let wanted {
            condition = .below(amount: wanted, currency: currency)
        } else {
            // Any drop is measured from a price a shop is asking now, not from a starting price.
            let comparable = observations.filter { $0.currency == currency && !$0.isApproximate }
            guard let cheapest = comparable.min(by: { $0.amount < $1.amount }) else { return PriceWatchPhraser.needsPrice }
            condition = .anyDrop(from: cheapest.amount, currency: currency)
        }

        let check = PriceWatchChecker.check(PriceWatch(query: product, condition: condition, createdAt: now),
                                            observations: observations, now: now)
        if case .met(let found) = check.outcome {
            return PriceWatchPhraser.alreadyMet(check.watch, at: found, homeCurrency: home)
        }
        switch PriceWatchBook.adding(check.watch, to: seams.watches()) {
        case .failure(.full):
            return PriceWatchPhraser.full
        case .success(let list):
            guard seams.saveWatches(list) else { return Self.notKept }
            return PriceWatchPhraser.set(check.watch, homeCurrency: home)
        }
    }

    // MARK: - Stop

    private func stop(named words: String?) -> String {
        let all = seams.watches()
        let running = PriceWatchBook.active(all)
        guard !running.isEmpty else { return PriceWatchPhraser.none }
        let home = seams.homeCurrency()
        let chosen: [PriceWatch]
        if let words {
            chosen = PriceWatchBook.matching(words, in: all)
            guard !chosen.isEmpty else { return PriceWatchPhraser.noMatch(words, among: all, homeCurrency: home) }
        } else {
            // With one watch there is no doubt which is meant.
            guard running.count == 1 else { return Self.whichWatch + " " + PriceWatchPhraser.listed(all, homeCurrency: home) }
            chosen = running
        }
        guard chosen.count == 1 else { return PriceWatchPhraser.ambiguous(chosen) }
        guard seams.saveWatches(PriceWatchBook.stopping(Set(chosen.map(\.id)), in: all)) else { return Self.notKept }
        return PriceWatchPhraser.stopped(chosen)
    }

    // MARK: - Arguments

    /// A price argument: a number, or text such as "6.50" or "$6".
    static func amount(_ value: Any) -> Decimal? {
        switch value {
        case let whole as Int:
            return Decimal(whole)
        case let number as Double:
            return try? MoneyText.decode(String(number))
        case let number as NSNumber:
            return try? MoneyText.decode(number.stringValue)
        case let string as String:
            let digits = string.drop { !$0.isNumber }
            return PriceExtractor.parseAmount(String(digits.prefix { $0.isNumber || $0 == "." || $0 == "," }))
        default:
            return nil
        }
    }

    /// A currency argument, when it is one the extractor reads.
    static func currency(_ value: Any?) -> String? {
        guard let code = ProductLookupTool.text(value)?.uppercased(), PriceExtractor.codes.contains(code) else { return nil }
        return code
    }
}
