import Foundation

/// The words for price watches (Plan IZ P2). Pure.
///
/// Two audiences. The tool's replies go to the model, in English, to be said in the wearer's
/// language. A notice goes to the wearer as it is, on the phone and aloud, so it is localised.
enum PriceWatchPhraser {

    /// The product as it is said. A watch is only set on a product with a name.
    static func name(_ watch: PriceWatch) -> String {
        watch.query.spokenName ?? watch.query.code.map { "barcode \($0.retailForm)" } ?? "that product"
    }

    // MARK: - For the model

    /// "under $6", or "under the $6.40 it was" for a watch on any drop.
    static func condition(_ condition: PriceWatch.Condition, homeCurrency: String) -> String {
        let money = ProductPhraser.money(condition.threshold, currency: condition.currency, homeCurrency: homeCurrency)
        switch condition {
        case .below: return "under \(money)"
        case .anyDrop: return "under the \(money) it was"
        }
    }

    /// A watch was set. `best` is the cheapest price the first search found, when it found one.
    static func set(_ watch: PriceWatch, homeCurrency: String) -> String {
        var parts = ["Watching \(name(watch)) for a price \(condition(watch.condition, homeCurrency: homeCurrency))."]
        if let best = watch.lastBest {
            parts.append("The best price found now is \(price(best, homeCurrency: homeCurrency)).")
        } else {
            parts.append("No price was found just now.")
        }
        parts.append("It is checked twice a day for 30 days, and the wearer is told when it drops. With the app closed the phone decides when, so a check can be late. Say that; don't promise more.")
        return parts.joined(separator: " ")
    }

    /// The price asked for is already on offer, so there is nothing to watch for.
    static func alreadyMet(_ watch: PriceWatch, at observation: PriceObservation, homeCurrency: String) -> String {
        "\(capitalised(name(watch))) is already \(condition(watch.condition, homeCurrency: homeCurrency)): "
            + "\(price(observation, homeCurrency: homeCurrency)). No watch was set."
    }

    static let full = "There are already \(PriceWatch.limit) price watches, which is the most there can be. One has to be stopped first."
    static let unnamed = "A watch needs the product's name. Find out what it is first, with a product lookup or by asking, then pass its brand, name and size as 'product'."
    static let needsPrice = "No price was found now, so there is nothing to compare a drop with. Ask the wearer what price to watch for, and pass it as 'below'."
    static let none = "There are no price watches."

    /// Every running watch, one clause each.
    static func listed(_ watches: [PriceWatch], homeCurrency: String) -> String {
        let running = PriceWatchBook.active(watches)
        guard !running.isEmpty else { return none }
        let clauses = running.map { watch -> String in
            var clause = "\(name(watch)), \(condition(watch.condition, homeCurrency: homeCurrency))"
            if let best = watch.lastBest { clause += ", last seen at \(price(best, homeCurrency: homeCurrency))" }
            return clause
        }
        let count = running.count == 1 ? "1 price watch" : "\(running.count) price watches"
        return "\(count): \(clauses.joined(separator: "; "))."
    }

    static func stopped(_ watches: [PriceWatch]) -> String {
        "Stopped watching \(list(watches.map(name)))."
    }

    static func noMatch(_ words: String, among watches: [PriceWatch], homeCurrency: String) -> String {
        "No price watch matches '\(words)'. " + listed(watches, homeCurrency: homeCurrency)
    }

    static func ambiguous(_ watches: [PriceWatch]) -> String {
        "More than one watch matches: \(watches.map(name).joined(separator: "; ")). Ask which, and stop nothing until the wearer says."
    }

    // MARK: - For the wearer

    /// What a check has to tell the wearer, or nil when it has nothing to tell.
    struct Notice: Equatable, Sendable {
        var text: String
        /// A price under the one asked for, seen firmly enough to act on. Only this is said aloud.
        var isDrop: Bool
    }

    static func notice(for check: PriceWatchChecker.Check, homeCurrency: String) -> Notice? {
        let product = capitalised(name(check.watch))
        let wanted = wearerCondition(check.watch.condition, homeCurrency: homeCurrency)
        switch check.outcome {
        case .met(let found):
            let amount = ProductPhraser.money(found.amount, currency: found.currency, homeCurrency: homeCurrency)
            return Notice(text: String(localized: "Price drop: \(product) is \(amount) at \(found.store), \(wanted)."), isDrop: true)
        case .possibly(let found):
            let amount = ProductPhraser.money(found.amount, currency: found.currency, homeCurrency: homeCurrency)
            let text = found.isApproximate
                ? String(localized: "\(product) may be from \(amount) at \(found.store), \(wanted). That is a starting price, so I'm still watching.")
                : String(localized: "\(product) may be \(amount) at \(found.store), \(wanted). I've seen that at one shop only, so I'm still watching.")
            return Notice(text: text, isDrop: false)
        case .expired:
            return Notice(text: String(localized: "Your price watch on \(product) has ended: 30 days without a price \(wanted). Ask me to watch it again if you still want it."),
                          isDrop: false)
        case .notMet, .noPrice, .inactive:
            return nil
        }
    }

    /// The condition in the wearer's language: "under $6", "under the $6.40 it was".
    static func wearerCondition(_ condition: PriceWatch.Condition, homeCurrency: String) -> String {
        let money = ProductPhraser.money(condition.threshold, currency: condition.currency, homeCurrency: homeCurrency)
        switch condition {
        case .below: return String(localized: "under \(money)")
        case .anyDrop: return String(localized: "under the \(money) it was")
        }
    }

    // MARK: - Pieces

    /// "$6.29 at Paknsave", "from $6.29 at Paknsave" for a lower bound.
    static func price(_ observation: PriceObservation, homeCurrency: String) -> String {
        let amount = ProductPhraser.money(observation.amount, currency: observation.currency, homeCurrency: homeCurrency)
        return "\(observation.isApproximate ? "from " : "")\(amount) at \(observation.store)"
    }

    private static func list(_ names: [String]) -> String {
        switch names.count {
        case 0: return "nothing"
        case 1: return names[0]
        default: return names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
        }
    }

    private static func capitalised(_ text: String) -> String {
        text.prefix(1).uppercased() + text.dropFirst()
    }
}
