import Foundation

/// What a supplier's branch has (Plan NS §5, decision 1): read from the sheet the supplier keeps,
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

    init(service: SupplierStockService = .shared) {
        self.service = service
    }

    var isOfferedNow: Bool { service.isOffered }

    var description: String { Self.description(for: service.suppliers) }

    var parametersSchema: [String: Any] { Self.parametersSchema(for: service.suppliers) }

    static func description(for suppliers: [SupplierDefinition]) -> String {
        let names = suppliers.map(\.name)
        let who: String
        switch names.count {
        case 0: who = "a supplier"
        case 1: who = names[0]
        default: who = names.dropLast().joined(separator: ", ") + " or " + names[names.count - 1]
        }
        let branch = suppliers.compactMap(\.defaultBranch).first.map { " The company's own branch (\($0)) is answered first." } ?? ""
        return "What \(who) has at its branches, read from the stock list the supplier keeps, so a trip to the counter "
            + "finds the part. Use it whenever the technician asks whether \(names.count > 1 ? "a supplier" : who) has "
            + "a part, or what is at the supplier. Its figures are the supplier's list at a time, not a hold or a "
            + "reservation, and never the technician's own stock (van_stock keeps that): never add them together or "
            + "compare them. Pass 'action': 'check' (one part; pass 'part' and/or 'description') or 'list' (what "
            + "matches some words; pass 'description'; eight lines at most)."
            + (names.count > 1 ? " Pass 'supplier' when the technician names one; otherwise ask which." : "")
            + branch + " Read its answer back as it is, with the time it gives."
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
                                      "description": "Which supplier, when the technician names one."]
        }
        return ["type": "object", "properties": properties, "required": ["action"]]
    }

    func execute(args: [String: Any]) async throws -> String {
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
        guard let supplier = service.supplier(named: args["supplier"] as? String, words: said) else {
            let names = service.suppliers.map(\.name)
            return "Which supplier: " + names.dropLast().joined(separator: ", ") + " or " + (names.last ?? "") + "?"
        }
        guard part != nil || words != nil else {
            return action == "list" ? "Say what to look for on \(supplier.name)'s list."
                                    : "Which part? Give its number or what it is."
        }

        let answerable = await service.forQuestion(supplier)
        guard let snapshot = answerable.snapshot, let source = answerable.source else {
            let why = answerable.failure?.reason ?? SupplierStockReadFailure.unreachable.reason
            return "I couldn't read \(supplier.name)'s list (\(why)), and there's no copy of it on this phone yet."
        }
        let answer = SupplierStockAnswer(supplierName: supplier.name, defaultBranch: branch ?? supplier.defaultBranch,
                                         source: source, now: Date())
        let parts = SupplierStockMatch.parts(of: snapshot)
        var reply: String
        if action == "list" {
            reply = answer.list(Self.listed(SupplierStockMatch.find(number: part, description: words, in: parts)),
                                words: said)
        } else {
            reply = answer.check(SupplierStockMatch.find(number: part, description: words, in: parts), asked: part ?? said)
        }
        if case .saved = source, let failure = answerable.failure, failure != .slow {
            reply += " (Their list couldn't be read just now: \(failure.reason).)"
        }
        return reply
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
