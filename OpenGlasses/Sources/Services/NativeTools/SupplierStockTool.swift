import Foundation
import CoreLocation

/// What a supplier's branch has (Plan NS §5, decision 1): read from the sheet each supplier keeps,
/// live when asked, and always said as the supplier's list at a time — never the technician's own
/// count, never a hold. Offered only while the company (or, on a phone with no company, its owner)
/// has set a supplier, so a phone without one carries no extra tool. Its description names the
/// suppliers, and is worked out each time it is read, so a supplier added on the portal is in the
/// next turn's definitions (`NativeToolRegistry.definitionSignature` keys the cache on it).
@MainActor
final class SupplierStockTool: NativeTool, ConditionallyOfferedTool {
    let name = "supplier_stock"

    static let actions = ["check", "list"]

    private let service: SupplierStockService
    /// The phone's last location, read and never asked for (when-in-use only, never background),
    /// never sent and never logged: it orders branches by distance (the owner's change of 2026-12-03).
    private let location: @MainActor () -> CLLocation?
    var clock: () -> Date = Date.init

    init(service: SupplierStockService = .shared, location: @escaping @MainActor () -> CLLocation? = { nil }) {
        self.service = service
        self.location = location
    }

    var isOfferedNow: Bool { service.isOffered }

    /// Whether the model reading the description is the small on-device one: with more than five
    /// suppliers it gets their names only, without the "supplies" lines.
    var compact: @MainActor () -> Bool = { Config.activeModel?.provider == LLMProvider.appleOnDevice.rawValue }

    var description: String { Self.description(for: service.suppliers, compact: compact()) }

    var parametersSchema: [String: Any] { Self.parametersSchema(for: service.suppliers) }

    /// Names only, without "supplies" lines, beyond this many suppliers for the on-device model.
    static let compactBeyond = 5

    static func description(for suppliers: [SupplierDefinition], compact: Bool = false) -> String {
        let namesOnly = compact && suppliers.count > compactBeyond
        let named = suppliers.map { supplier in
            namesOnly ? supplier.name : supplier.supplies.map { "\(supplier.name) (\($0))" } ?? supplier.name
        }
        let who: String
        switch named.count {
        case 0: who = "a supplier"
        case 1: who = named[0]
        default: who = "the company's suppliers: " + named.joined(separator: "; ")
        }
        let branch = suppliers.compactMap(\.defaultBranch).first.map { " The company's own branch (\($0)) is answered first." } ?? ""
        let several = suppliers.count > 1
            ? " Pass 'supplier' only when the technician names one (or the part plainly belongs to one by what it "
                + "supplies); then only that list is read. Otherwise every supplier's list is read at once and the "
                + "answer names only those whose list has the part."
            : ""
        return "What \(who) has at its branches, read from the stock list each supplier keeps, so a trip to the "
            + "counter finds the part. Use it whenever the technician asks whether a supplier has a part, or what is "
            + "at the supplier. Its figures are the supplier's list at a time, not a hold or a reservation, and never "
            + "the technician's own stock (van_stock keeps that): never add them together or compare them. Pass "
            + "'action': 'check' (one part; pass 'part' and/or 'description') or 'list' (what matches some words; "
            + "pass 'description'; eight lines at most)." + several + branch
            + " Read its answer back as it is, with the time it gives."
    }

    static func parametersSchema(for suppliers: [SupplierDefinition]) -> [String: Any] {
        var properties: [String: Any] = [
            "action": ["type": "string", "enum": actions, "description": "check or list."],
            "part": ["type": "string", "description": "The part number, as the technician said or the label prints it."],
            "description": ["type": "string", "description": "What the part is, in the technician's words: '45/5 capacitor'."],
            "branch": ["type": "string", "description": "A branch the technician named, if not the company's own."],
        ]
        if suppliers.count > 1 {
            properties["supplier"] = ["type": "string", "enum": suppliers.map(\.name),
                                      "description": "Only when the technician names a supplier; leave it out to read them all."]
        }
        return ["type": "object", "properties": properties, "required": ["action"]]
    }

    func execute(args: [String: Any]) async throws -> String {
        // A supplier added from its card and since withdrawn by its publisher is said once, first
        // (Plan NS P5), whatever the question.
        let withdrawn = service.takeWithdrawalNotices()
        let reply = await answer(args)
        return withdrawn.isEmpty ? reply : (withdrawn + [reply]).joined(separator: " ")
    }

    private func answer(_ args: [String: Any]) async -> String {
        let action = (args["action"] as? String)?.lowercased() ?? "check"
        let part = (args["part"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
        let words = (args["description"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
        let branch = (args["branch"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
        guard Self.actions.contains(action) else {
            return "Use 'action' 'check' or 'list'."
        }
        guard service.isOffered else {
            return "No supplier's stock list is set up on this phone."
        }
        let said = [part, words].compactMap { $0 }.joined(separator: " ")
        guard part != nil || words != nil else {
            return action == "list" ? "Say what to look for on the supplier's list." : "Which part? Give its number or what it is."
        }
        // A supplier named (or the only one): its list alone. None named: every list at once.
        let chosen = service.supplier(named: args["supplier"] as? String, words: said).map { [$0] } ?? service.suppliers
        let readings = await read(chosen)
        let now = clock()
        if action == "check", let here = SupplierStockNearest.usable(location(), now: now),
           let nearest = nearestAnswer(readings, part: part, words: words, said: said, here: here, now: now) {
            return nearest
        }

        if chosen.count == 1, let reading = readings.first {
            return single(reading, action: action, part: part, words: words, said: said, branch: branch, now: now)
        }
        if action == "list" {
            var found: [(SupplierStockAnswer, [SupplierStockPart], SupplierStockReadCoordinator.Answerable)] = []
            var unread: [SupplierStockRoundUp.Reply] = []
            for (supplier, answerable) in readings {
                guard let snapshot = answerable.snapshot, let source = answerable.source else {
                    unread.append(.init(supplierName: supplier.name, source: nil, said: nil, unreadable: answerable.failure?.reason))
                    continue
                }
                let parts = Self.listed(SupplierStockMatch.find(number: part, description: words,
                                                                in: SupplierStockMatch.parts(of: snapshot)))
                guard !parts.isEmpty else { continue }
                found.append((SupplierStockAnswer(supplierName: supplier.name, defaultBranch: branch ?? supplier.defaultBranch,
                                                  source: source, now: now, cities: supplier.cities), parts, answerable))
            }
            let shares = SupplierStockRoundUp.shares(found.map { $0.1.count })
            var lines = zip(found, shares).map { entry, share in
                entry.0.list(entry.1, words: said, limit: share) + Self.unreadNote(entry.2)
            }
            if found.isEmpty {
                let checked = readings.filter { $0.1.snapshot != nil }.map(\.0.name)
                if !checked.isEmpty { lines.append("Nothing on the lists of " + checked.joined(separator: ", ") + " matches \(said).") }
            }
            lines.append(SupplierStockRoundUp.check(unread, asked: said, now: now))
            return lines.filter { !$0.isEmpty }.joined(separator: " ")
        }
        let replies: [SupplierStockRoundUp.Reply] = readings.map { supplier, answerable in
            guard let snapshot = answerable.snapshot, let source = answerable.source else {
                return .init(supplierName: supplier.name, source: nil, said: nil, unreadable: answerable.failure?.reason)
            }
            let match = SupplierStockMatch.find(number: part, description: words, in: SupplierStockMatch.parts(of: snapshot))
            if case .notFound = match { return .init(supplierName: supplier.name, source: source, said: nil, unreadable: nil) }
            let answer = SupplierStockAnswer(supplierName: supplier.name, defaultBranch: branch ?? supplier.defaultBranch,
                                             source: source, now: now, cities: supplier.cities)
            return .init(supplierName: supplier.name, source: source,
                         said: answer.check(match, asked: part ?? said) + Self.unreadNote(answerable), unreadable: nil)
        }
        return SupplierStockRoundUp.check(replies, asked: part ?? said, now: now)
    }

    /// The answer ordered by distance from `here`, across every list read, when some branch with the
    /// part has a known distance; nil to answer by the company's branch instead.
    private func nearestAnswer(_ readings: [(SupplierDefinition, SupplierStockReadCoordinator.Answerable)],
                               part: String?, words: String?, said: String, here: CLLocation, now: Date) -> String? {
        var candidates: [SupplierBranchCandidate] = []
        var label: String?
        var others: [String] = []
        for (supplier, answerable) in readings {
            guard let snapshot = answerable.snapshot, let source = answerable.source else { continue }
            let match = SupplierStockMatch.find(number: part, description: words, in: SupplierStockMatch.parts(of: snapshot))
            switch match {
            case .one(let found):
                label = label ?? found.label
                for figure in found.figures {
                    guard let branch = figure.branch ?? supplier.defaultBranch else { continue }
                    let distance = service.location(of: branch, of: supplier).map { here.distance(from: $0) }
                    let isDefault = supplier.defaultBranch.map { $0.caseInsensitiveCompare(branch) == .orderedSame } ?? false
                    candidates.append(.init(supplierName: supplier.name, branch: branch, figure: figure.figure,
                                            isDefault: isDefault, source: source, distance: distance,
                                            city: supplier.city(of: branch)))
                }
            case .several, .near:
                others.append(SupplierStockAnswer(supplierName: supplier.name, defaultBranch: supplier.defaultBranch,
                                                  source: source, now: now, cities: supplier.cities).check(match, asked: part ?? said))
            case .notFound:
                continue
            }
        }
        guard let label, SupplierStockNearest.ordersByDistance(candidates) else { return nil }
        return ([SupplierStockNearest.sentence(partLabel: label, candidates, now: now)] + others).joined(separator: " ")
    }

    /// Each supplier's list, read at once: every read gets the same three seconds, so the whole
    /// question waits no longer than one read would, and each falls back to its own saved copy.
    private func read(_ suppliers: [SupplierDefinition]) async -> [(SupplierDefinition, SupplierStockReadCoordinator.Answerable)] {
        let service = self.service
        let results = await withTaskGroup(of: (Int, SupplierStockReadCoordinator.Answerable).self) { group in
            for (index, supplier) in suppliers.enumerated() {
                group.addTask { @MainActor in (index, await service.forQuestion(supplier)) }
            }
            var collected: [Int: SupplierStockReadCoordinator.Answerable] = [:]
            for await (index, answerable) in group { collected[index] = answerable }
            return collected
        }
        return suppliers.enumerated().compactMap { index, supplier in results[index].map { (supplier, $0) } }
    }

    private func single(_ reading: (SupplierDefinition, SupplierStockReadCoordinator.Answerable), action: String,
                        part: String?, words: String?, said: String, branch: String?, now: Date) -> String {
        let (supplier, answerable) = reading
        guard let snapshot = answerable.snapshot, let source = answerable.source else {
            let why = answerable.failure?.reason ?? SupplierStockReadFailure.unreachable.reason
            return "I couldn't read \(SupplierStockAnswer.possessive(supplier.name)) list (\(why)), and there's no copy of it on this phone yet."
        }
        let answer = SupplierStockAnswer(supplierName: supplier.name, defaultBranch: branch ?? supplier.defaultBranch,
                                         source: source, now: now, cities: supplier.cities)
        let parts = SupplierStockMatch.parts(of: snapshot)
        let match = SupplierStockMatch.find(number: part, description: words, in: parts)
        let reply = action == "list" ? answer.list(Self.listed(match), words: said) : answer.check(match, asked: part ?? said)
        return reply + Self.unreadNote(answerable)
    }

    /// Said after an answer from the saved copy when the live read failed (not when it was only slow).
    private static func unreadNote(_ answerable: SupplierStockReadCoordinator.Answerable) -> String {
        guard case .saved = answerable.source, let failure = answerable.failure, failure != .slow else { return "" }
        return " (Their list couldn't be read just now: \(failure.reason).)"
    }

    /// The parts a list names: every match, or the suggestions when nothing matched.
    static func listed(_ match: SupplierStockMatch) -> [SupplierStockPart] {
        switch match {
        case .one(let part): return [part]
        case .several(let parts), .near(let parts): return parts
        case .notFound(let suggestions): return suggestions
        }
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
