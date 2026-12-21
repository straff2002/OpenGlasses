import Foundation

/// What an import would do, row by row, before anything is written (Plan NZ P0). Pure: candidates,
/// the shared facts already held and a tombstone check in; rows and a character budget out.
///
/// Each row is in one of five states:
///
/// | State | Means | Ticked by default | Can be ticked |
/// |---|---|---|---|
/// | `new` | the gate keeps it as it stands | yes | yes |
/// | `alreadyKnown` | the app already holds this fact | no | no |
/// | `forgotten` | the wearer asked the app to forget it | no | no |
/// | `privateYoursToChoose` | the gate keeps it only with the wearer's tick | no | yes |
/// | `notKept(category)` | the gate refuses it, ticked or not | no | no |
///
/// Every candidate is judged by `MemoryWriteGate` as origin `.imported`, under the key it would be
/// stored with, twice: without the wearer's tick and with it (decision 3). The tick lifts two rules
/// only (a sensitive fact about the wearer, kept local only; a plain format preference); a line the
/// gate refuses even with the tick is `notKept` and can never be ticked.
///
/// **Forgotten rows cannot be kept by an import in P0.** The plan says such a row is "left
/// unticked"; this reads that as not tickable, because the store's tombstone yields only to the
/// wearer saying the fact again (`.toldMe`), and an import is not that. Letting a tick bring a
/// forgotten fact back would need a store change the plan does not ask for.
///
/// The import is additive: a candidate whose key already holds a different value is given a
/// distinct key (`ImportCandidateKeyer.distinctKey`), never written over it.
///
/// **A block of custom instructions is kept or refused whole.** When the gate refuses one line of
/// a ChatGPT custom-instructions field as an instruction to the assistant, every line of that
/// field is `notKept(.assistantInstruction)` (`refusedInstructionBlocks`). One real export's
/// custom instructions were a jailbreak template; its harmless-looking fragments ("Hey, how's it
/// going?") are no fact about the wearer either. Only custom instructions: a pasted list and a
/// memory file are separate facts, and one refused line there leaves the rest.
struct ImportReview: Sendable {

    enum State: Equatable, Sendable {
        case new
        case alreadyKnown
        case forgotten
        case privateYoursToChoose
        case notKept(MemorySensitivity.Category)
    }

    struct Row: Identifiable, Equatable, Sendable {
        /// The row's position in the review.
        let id: Int
        let candidate: ImportCandidate
        /// The key the fact would be stored under, already distinct from every other fact.
        let key: String
        let value: String
        let state: State
        /// For a `privateYoursToChoose` row: whether ticking it keeps it on this phone only (a
        /// sensitive fact about the wearer) rather than as an ordinary fact (a format preference).
        let keptLocalOnlyWhenTicked: Bool

        var isTickable: Bool { state == .new || state == .privateYoursToChoose }
        var isTickedByDefault: Bool { state == .new }
        /// What the row costs in the shared set's character budget, counted as the store counts.
        var characters: Int { key.count + value.count }
    }

    /// What the ticked rows come to against the shared set's room.
    struct Budget: Equatable, Sendable {
        /// Ticked rows that fit without evicting anything.
        let fitting: Int
        /// Ticked rows that would not fit, and would not be written.
        let notFitting: Int
        /// Characters left in the shared set after the fitting rows.
        let charactersLeft: Int
    }

    let rows: [Row]
    /// The shared set's cap (`SemanticMemoryStore.maxGlobalChars`).
    let capacity: Int
    /// Characters the shared set already holds.
    let usedCharacters: Int

    /// - Parameters:
    ///   - existingShared: the store's shared facts, key → value (`SemanticMemoryStore.memories`).
    ///   - capacity: the shared set's cap, from the store (`maxGlobalChars`), never a literal.
    ///   - isTombstoned: whether the wearer forgot this key and value
    ///     (`SemanticMemoryStore.isTombstoned(key:value:)`).
    init(candidates: [ImportCandidate], existingShared: [String: String], capacity: Int,
         isTombstoned: (_ key: String, _ value: String) -> Bool) {
        self.capacity = capacity
        usedCharacters = existingShared.reduce(0) { $0 + $1.key.count + $1.value.count }
        // One refused line takes its whole block of custom instructions with it. A row refused
        // for the block is never tickable, so it must not take a key from a later row either:
        // the rows are built again without it until no new block is refused. Blocks only grow,
        // so this ends.
        var refusedBlocks = Set<Int>()
        var built: [Row]
        repeat {
            built = Self.buildRows(candidates, existingShared: existingShared,
                                   refusedBlocks: refusedBlocks, isTombstoned: isTombstoned)
            let found = Self.refusedInstructionBlocks(built)
            if found.isSubset(of: refusedBlocks) { break }
            refusedBlocks.formUnion(found)
        } while true
        rows = built
    }

    /// Custom instructions are one block written to steer the old assistant, not a list of
    /// separate facts: when the gate refuses one line of a block as an instruction to the
    /// assistant, the rest of it (a greeting, "USER INSTRUCTIONS:", "highly creative") is a
    /// fragment of the same template, meaningless and unsafe on its own. A pasted list and a
    /// memory file are lists of separate facts, so one refused line there leaves the others.
    static func refusedInstructionBlocks(_ rows: [Row]) -> Set<Int> {
        Set(rows.filter { $0.candidate.source == .chatGPTCustomInstructions
                && $0.state == .notKept(.assistantInstruction) }
            .map(\.candidate.pieceIndex))
    }

    private static func buildRows(_ candidates: [ImportCandidate], existingShared: [String: String],
                                  refusedBlocks: Set<Int>,
                                  isTombstoned: (_ key: String, _ value: String) -> Bool) -> [Row] {
        let knownValues = Set(existingShared.values.map(MemoryTombstone.normalise))
        var taken = existingShared
        var built: [Row] = []
        for (index, candidate) in candidates.enumerated() {
            let fact = ImportCandidateKeyer.fact(for: candidate)
            let key = ImportCandidateKeyer.distinctKey(for: fact, taken: taken)
            let ticked = MemoryWriteGate.decide(key: key, value: fact.value, origin: .imported,
                                                destination: .memory, confirmedByWearer: true)
            let unticked = MemoryWriteGate.decide(key: key, value: fact.value, origin: .imported,
                                                  destination: .memory, confirmedByWearer: false)
            let state: State
            if candidate.source == .chatGPTCustomInstructions,
               refusedBlocks.contains(candidate.pieceIndex) {
                state = .notKept(.assistantInstruction)
            } else if let category = ticked.declinedCategory {
                state = .notKept(category)
            } else if isTombstoned(fact.key, fact.value) || isTombstoned(key, fact.value) {
                state = .forgotten
            } else if taken[key] == fact.value
                        || knownValues.contains(MemoryTombstone.normalise(fact.value)) {
                state = .alreadyKnown
            } else if unticked.isKept {
                state = .new
            } else {
                state = .privateYoursToChoose
            }
            if state == .new || state == .privateYoursToChoose { taken[key] = fact.value }
            built.append(Row(id: index, candidate: candidate, key: key, value: fact.value,
                             state: state,
                             keptLocalOnlyWhenTicked: state == .privateYoursToChoose
                                 && ticked == .keepLocalOnly))
        }
        return built
    }

    /// The rows ticked when the review opens: every `new` row.
    var defaultTicks: Set<Row.ID> {
        Set(rows.filter(\.isTickedByDefault).map(\.id))
    }

    /// The ticked rows, in review order, split into those that fit the shared set's remaining room
    /// without evicting anything and those that do not. A row that cannot be ticked is ignored
    /// whatever `ticked` holds. `ImportApplier` writes in this order, so the budget said before the
    /// button is what the button does.
    func plan(ticked: Set<Row.ID>) -> (fitting: [Row], notFitting: [Row]) {
        var left = max(0, capacity - usedCharacters)
        var fitting: [Row] = []
        var notFitting: [Row] = []
        for row in rows where row.isTickable && ticked.contains(row.id) {
            if row.characters <= left {
                fitting.append(row)
                left -= row.characters
            } else {
                notFitting.append(row)
            }
        }
        return (fitting, notFitting)
    }

    func budget(ticked: Set<Row.ID>) -> Budget {
        let planned = plan(ticked: ticked)
        let spent = planned.fitting.reduce(0) { $0 + $1.characters }
        return Budget(fitting: planned.fitting.count, notFitting: planned.notFitting.count,
                      charactersLeft: max(0, capacity - usedCharacters - spent))
    }

    /// How many rows are in `state`.
    func count(_ state: State) -> Int {
        rows.filter { $0.state == state }.count
    }
}
