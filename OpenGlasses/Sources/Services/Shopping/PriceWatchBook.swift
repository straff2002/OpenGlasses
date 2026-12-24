import Foundation

/// The list of price watches and the few things done to it (Plan IZ P2). Pure.
enum PriceWatchBook {

    enum AddFailure: Error, Equatable {
        /// `PriceWatch.limit` are running already.
        case full
    }

    /// Finished watches are kept so the phone can show what happened to them: the newest twenty.
    static let finishedLimit = 20

    /// The watches still being checked.
    static func active(_ watches: [PriceWatch]) -> [PriceWatch] {
        watches.filter { $0.state == .watching }
    }

    /// Whether two watches are on one product: the same barcode, or the same name.
    static func sameProduct(_ a: ProductQuery, _ b: ProductQuery) -> Bool {
        if let x = a.gtin, let y = b.gtin { return x == y }
        guard let x = a.spokenName, let y = b.spokenName else { return false }
        return key(x) == key(y)
    }

    /// The list with `watch` added. A watch already running on the same product is replaced, so
    /// asking twice changes the price watched for and not the number of watches.
    static func adding(_ watch: PriceWatch, to watches: [PriceWatch]) -> Result<[PriceWatch], AddFailure> {
        var kept = watches.filter { !($0.state == .watching && sameProduct($0.query, watch.query)) }
        guard active(kept).count < PriceWatch.limit else { return .failure(.full) }
        kept.append(watch)
        return .success(trimmed(kept))
    }

    /// The list with one watch swapped for its newer self, after a check.
    static func replacing(_ watch: PriceWatch, in watches: [PriceWatch]) -> [PriceWatch] {
        trimmed(watches.map { $0.id == watch.id ? watch : $0 })
    }

    /// The running watches among `ids`, stopped.
    static func stopping(_ ids: Set<UUID>, in watches: [PriceWatch]) -> [PriceWatch] {
        trimmed(watches.map { watch in
            guard ids.contains(watch.id), watch.state == .watching else { return watch }
            var stopped = watch
            stopped.state = .stopped
            return stopped
        })
    }

    /// The running watches a spoken name could mean: the one named exactly, else every one whose
    /// name holds the words or is held by them ("the chocolate" finds nothing; "dark ghana" does).
    static func matching(_ words: String, in watches: [PriceWatch]) -> [PriceWatch] {
        let wanted = key(words)
        guard !wanted.isEmpty else { return [] }
        let named = active(watches).compactMap { watch in watch.query.spokenName.map { (watch, key($0)) } }
        let exact = named.filter { $0.1 == wanted }
        if !exact.isEmpty { return exact.map(\.0) }
        return named.filter { !$0.1.isEmpty && ($0.1.contains(wanted) || wanted.contains($0.1)) }.map(\.0)
    }

    /// Running watches past their thirty days, marked expired; and which they were.
    static func expiring(_ watches: [PriceWatch], now: Date) -> (watches: [PriceWatch], expired: [PriceWatch]) {
        var expired: [PriceWatch] = []
        let updated = watches.map { watch -> PriceWatch in
            guard watch.state == .watching, now >= watch.expiresAt else { return watch }
            var ended = watch
            ended.state = .expired
            expired.append(ended)
            return ended
        }
        return (expired.isEmpty ? watches : trimmed(updated), expired)
    }

    /// Every running watch, and the newest `finishedLimit` of the rest, in their order.
    static func trimmed(_ watches: [PriceWatch]) -> [PriceWatch] {
        let finished = watches.filter { $0.state != .watching }
        guard finished.count > finishedLimit else { return watches }
        let dropped = Set(finished.sorted { $0.createdAt < $1.createdAt }
            .prefix(finished.count - finishedLimit).map(\.id))
        return watches.filter { !dropped.contains($0.id) }
    }

    /// A name with case, spacing and punctuation taken out: "250 g" and "250g" are one size.
    private static func key(_ text: String) -> String {
        String(text.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }
}
