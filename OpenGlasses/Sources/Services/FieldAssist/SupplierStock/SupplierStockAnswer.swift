import Foundation

// Plan NS §5 — which part of a supplier's list the technician means, and what to say about it.
// Matching is IH's (`VanStockMatcher`, `SpokenPartNumber`) over the snapshot's parts; the sentences
// always name the supplier and say it is the supplier's list, never a hold, and are never added to
// or compared with the technician's own count (nothing here reads it). Pure.

/// One part on a supplier's list, with every branch's figure for it.
struct SupplierStockPart: Equatable, Sendable {
    /// How the lines were put together: the normalised part number, or the description.
    let key: String
    let number: String?
    let description: String
    /// In the sheet's order. A nil branch is the sheet's one list.
    let figures: [Figure]

    struct Figure: Equatable, Sendable {
        let branch: String?
        let figure: SupplierStockSnapshot.Figure
    }

    /// "QMX90-12, condenser fan motor", or the description alone.
    var label: String {
        guard let number else { return description }
        return description.isEmpty || description == number ? number : "\(number), \(description)"
    }
}

enum SupplierStockMatch: Equatable, Sendable {
    case one(SupplierStockPart)
    /// More than one part fits: the technician is asked which.
    case several([SupplierStockPart])
    /// Nothing fits word for word; these would if one misheard word were what it sounds like.
    case near([SupplierStockPart])
    /// Nothing fits. `suggestions` are only ever asked about.
    case notFound(suggestions: [SupplierStockPart])

    /// The parts a snapshot lists, one per part number (or description, for a line with none),
    /// each with its branches' figures in the sheet's order.
    static func parts(of snapshot: SupplierStockSnapshot) -> [SupplierStockPart] {
        var order: [String] = []
        var grouped: [String: (number: String?, description: String, figures: [SupplierStockPart.Figure])] = [:]
        for line in snapshot.lines {
            let number = line.part.map(VaultPartsIndex.normalise).flatMap { $0.isEmpty ? nil : $0 }
            let key = number.map { "#" + $0 } ?? "=" + line.description.lowercased()
            if grouped[key] == nil {
                order.append(key)
                grouped[key] = (line.part, line.description, [])
            }
            grouped[key]?.figures.append(.init(branch: line.branch, figure: line.figure))
        }
        return order.compactMap { key in
            grouped[key].map { SupplierStockPart(key: key, number: $0.number, description: $0.description, figures: $0.figures) }
        }
    }

    /// What `number` and `description` name on the list, by `VanStockMatcher`'s rules.
    static func find(number: String?, description: String?, in parts: [SupplierStockPart]) -> SupplierStockMatch {
        let items = parts.map { part in
            VanStockItem(id: part.key, number: part.number.map(VaultPartsIndex.normalise), description: part.description,
                         createdBatch: "supplier")
        }
        let byKey = Dictionary(parts.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        func back(_ found: [VanStockItem]) -> [SupplierStockPart] { found.compactMap { byKey[$0.id] } }
        let matcher = VanStockMatcher(items: items)
        switch matcher.match(number: number, description: description) {
        case .one(let item): return byKey[item.id].map(SupplierStockMatch.one) ?? .notFound(suggestions: [])
        case .several(let found): return .several(back(found))
        case .near(let found): return .near(back(found))
        case .none: return .notFound(suggestions: back(matcher.suggestions(number: number, description: description)))
        }
    }
}

/// The sentences a supplier's figures are said in.
struct SupplierStockAnswer {

    /// Where the figures came from: a read in the last minute, or the copy saved on the phone.
    enum Source: Equatable, Sendable {
        case live
        case saved(readAt: Date)
    }

    /// The most lines `list` gives.
    static let listLimit = 8
    /// The most other branches named when the default branch has none.
    static let otherBranchesLimit = 4
    /// What every figure is followed by.
    static let notAHold = "That's their list, not a hold."

    let supplierName: String
    /// The company's own branch (decision 5), answered first.
    let defaultBranch: String?
    let source: Source
    let now: Date
    var calendar: Calendar = .current
    var locale = Locale(identifier: "en_US_POSIX")

    // MARK: check

    /// The answer to "does the supplier have …". `asked` is what the technician said, for a miss.
    func check(_ match: SupplierStockMatch, asked: String) -> String {
        let said: String
        switch match {
        case .one(let part):
            said = figures(for: part)
        case .several(let parts):
            said = "\(supplierName)'s list has \(parts.count) that fit: "
                + parts.prefix(Self.listLimit).map(\.label).joined(separator: "; ") + ". Which one?"
        case .near(let parts):
            said = "Nothing on \(supplierName)'s list is exactly that. Did you mean "
                + parts.prefix(Self.listLimit).map(\.label).joined(separator: ", or ") + "?"
        case .notFound(let suggestions):
            let spelled = Self.spelled(asked)
            var line = "\(asked)\(spelled) isn't on \(supplierName)'s list."
            if !suggestions.isEmpty {
                line += " The closest there: " + suggestions.prefix(3).map(\.label).joined(separator: "; ") + ". Is it one of those?"
            }
            said = line
        }
        return prefixForAge() + said
    }

    // MARK: list

    /// Up to eight parts with their figure at the default branch (or every branch with some).
    func list(_ parts: [SupplierStockPart], words: String) -> String {
        guard !parts.isEmpty else {
            return prefixForAge() + "Nothing on \(supplierName)'s list matches \(words)."
        }
        let shown = parts.prefix(Self.listLimit)
        var lines = shown.map { part in "\(part.label): \(shortFigures(part))" }
        if parts.count > shown.count { lines.append("and \(parts.count - shown.count) more; say which") }
        let opening = source == .live ? "\(supplierName)'s list shows" : "\(supplierName)'s list showed, \(asOf()),"
        return prefixForAge() + "\(opening) " + lines.joined(separator: "; ") + ". " + Self.notAHold
    }

    // MARK: The figure sentences

    /// "Northside Supply's Eastgate branch list shows 6 of QMX90-12. That's their list, not a hold."
    func figures(for part: SupplierStockPart) -> String {
        let atDefault = defaultBranch.flatMap { branch in
            part.figures.first { $0.branch?.caseInsensitiveCompare(branch) == .orderedSame }
        }
        // One list (no branch column) is answered as the company's branch when it has one.
        let single = part.figures.count == 1 && part.figures[0].branch == nil ? part.figures[0] : nil
        if let shown = atDefault ?? single {
            var sentence = sentence(who: who(branch: shown.branch ?? defaultBranch), shown.figure, part: part)
            if !shown.figure.hasSome {
                let others = part.figures.filter { $0 != shown && $0.figure.hasSome && $0.branch != nil }
                if !others.isEmpty { sentence += " " + otherBranches(others) }
            }
            return sentence + " " + Self.notAHold
        }
        if let branch = defaultBranch {
            let others = part.figures.filter { $0.figure.hasSome }
            var sentence = "\(supplierName)'s list \(source == .live ? "doesn't list" : "didn't list") \(part.label) at their \(branch) branch\(timeSuffix())."
            if !others.isEmpty { sentence += " " + otherBranches(others) }
            return sentence + " " + Self.notAHold
        }
        let some = part.figures.filter { $0.figure.hasSome }
        let named = (some.isEmpty ? part.figures : some).prefix(Self.otherBranchesLimit)
        let verb = source == .live ? "shows" : "showed"
        let each = named.map { "\($0.branch ?? "one branch") \(Self.short($0.figure))" }.joined(separator: ", ")
        return "\(supplierName)'s list \(verb) \(part.label) at \(each)\(timeSuffix()). " + Self.notAHold
    }

    private func who(branch: String?) -> String {
        guard let branch else { return "\(supplierName)'s list" }
        return "\(supplierName)'s \(branch) branch list"
    }

    private func sentence(who: String, _ figure: SupplierStockSnapshot.Figure, part: SupplierStockPart) -> String {
        let live = source == .live
        let shows = live ? "shows" : "showed"
        let body: String
        switch figure {
        case .count(0): body = "\(shows) none of \(part.label)"
        case .count(let n): body = "\(shows) \(n) of \(part.label)"
        case .inStock: body = "\(shows) \(part.label) in stock"
        case .out: body = "\(shows) \(part.label) out of stock"
        case .unknown: body = "\(live ? "gives" : "gave") no figure for \(part.label)"
        }
        return "\(who) \(body)\(timeSuffix())."
    }

    /// "Their Westfield branch shows 4, Harbour 2."
    private func otherBranches(_ others: [SupplierStockPart.Figure]) -> String {
        let named = others.prefix(Self.otherBranchesLimit)
        let verb = source == .live ? "shows" : "showed"
        guard let first = named.first else { return "" }
        let rest = named.dropFirst().map { "\($0.branch ?? "") \(Self.short($0.figure))" }
        let head = "Their \(first.branch ?? "") branch \(verb) \(Self.short(first.figure))"
        return ([head] + rest).joined(separator: ", ") + "."
    }

    private func shortFigures(_ part: SupplierStockPart) -> String {
        if let branch = defaultBranch,
           let here = part.figures.first(where: { $0.branch?.caseInsensitiveCompare(branch) == .orderedSame }) {
            if here.figure.hasSome || !part.figures.contains(where: { $0 != here && $0.figure.hasSome }) {
                return "\(Self.short(here.figure)) at \(branch)"
            }
            let others = part.figures.filter { $0.figure.hasSome }.prefix(Self.otherBranchesLimit)
                .map { "\($0.branch ?? "") \(Self.short($0.figure))" }.joined(separator: ", ")
            return "none at \(branch); \(others)"
        }
        if part.figures.count == 1, part.figures[0].branch == nil { return Self.short(part.figures[0].figure) }
        return part.figures.prefix(Self.otherBranchesLimit)
            .map { "\($0.branch ?? "one branch") \(Self.short($0.figure))" }.joined(separator: ", ")
    }

    static func short(_ figure: SupplierStockSnapshot.Figure) -> String {
        switch figure {
        case .count(0): return "none"
        case .count(let n): return "\(n)"
        case .inStock: return "in stock"
        case .out: return "out of stock"
        case .unknown: return "no figure"
        }
    }

    // MARK: Time

    /// Said before anything from a copy older than a day (§ Risks): the technician hears its age first.
    func prefixForAge() -> String {
        guard case .saved(let readAt) = source, now.timeIntervalSince(readAt) > SupplierStockFreshness.oldCopyAge else { return "" }
        return "The copy of \(supplierName)'s list on this phone is more than a day old: it was read \(when(readAt)). "
    }

    private func timeSuffix() -> String {
        guard case .saved = source else { return "" }
        return " " + asOf()
    }

    /// "as of 9:40 this morning", "as of yesterday at 4:15 PM", "as of Tuesday at 9:40 AM".
    func asOf() -> String {
        guard case .saved(let readAt) = source else { return "" }
        return "as of " + when(readAt)
    }

    func when(_ date: Date) -> String {
        let time = DateFormatter()
        time.locale = locale
        time.calendar = calendar
        time.timeZone = calendar.timeZone
        if calendar.isDate(date, inSameDayAs: now) {
            time.dateFormat = "h:mm"
            let hour = calendar.component(.hour, from: date)
            let part = hour < 12 ? "this morning" : hour < 17 ? "this afternoon" : "this evening"
            return "\(time.string(from: date)) \(part)"
        }
        time.dateFormat = "h:mm a"
        let clock = time.string(from: date)
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return "yesterday at \(clock)"
        }
        let day = DateFormatter()
        day.locale = locale
        day.calendar = calendar
        day.timeZone = calendar.timeZone
        day.dateFormat = now.timeIntervalSince(date) < 6 * 86_400 ? "EEEE" : "EEEE d MMMM"
        return "\(day.string(from: date)) at \(clock)"
    }

    /// A part number said back slowly, for a miss: " (Q M X nine zero, dash, one two)". Empty for
    /// words with no digit in them.
    static func spelled(_ asked: String) -> String {
        guard asked.contains(where: \.isNumber), asked.count <= 24, !asked.contains(" ") else { return "" }
        let spoken = SpokenPartNumber.spoken(asked)
        return spoken.isEmpty ? "" : " (\(spoken))"
    }
}
