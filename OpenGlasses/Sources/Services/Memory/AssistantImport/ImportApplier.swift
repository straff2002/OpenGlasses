import Foundation

/// Writes the rows the wearer ticked on an import review (Plan NZ P0).
///
/// - Every write goes through `SemanticMemoryStore.storeFact` and so through `MemoryWriteGate`,
///   with origin `.imported`, `sourceRef` `import:<id>`, to shared memory (decision 6), and with
///   the wearer's tick (decision 3).
/// - **Additive.** A row is written only under a key that holds nothing, so no fact the app holds
///   is changed; and only while it fits the shared set's remaining room, so `trim` never evicts
///   anything to make room for an import. A ticked row that does not fit is counted as
///   `didNotFit` and left. The order is the review's, so `ImportReview.budget` said beforehand
///   what this does.
/// - Each kept row that is not local only is offered to the knowledge graph, if the gate keeps it
///   for the `.brain` destination too (where the tick lifts nothing). A local-only row never is.
@MainActor
enum ImportApplier {

    /// How the rows ended. Rows the wearer left unticked are not counted.
    struct Counts: Equatable, Sendable {
        var kept = 0
        var keptLocalOnly = 0
        /// Already held: shown so on the review, or found held since.
        var alreadyKnown = 0
        /// Refused by the gate: the review's `notKept` rows, or a write the gate declined.
        var refused = 0
        /// Rows the wearer asked the app to forget, which an import does not bring back.
        var forgotten = 0
        /// Ticked rows that did not fit the shared set without evicting anything.
        var didNotFit = 0
        /// Writes that did not reach the store, or a key taken by another fact since the review.
        var failed = 0

        var written: Int { kept + keptLocalOnly }
    }

    /// Hands one kept line to the knowledge graph. Injectable so tests never touch
    /// `BrainStore.shared`; the app passes `brainFeed(BrainStore.shared)`.
    typealias BrainFeed = @MainActor (_ text: String, _ sourceRef: String) -> Void

    static func brainFeed(_ brain: BrainStore) -> BrainFeed {
        { text, sourceRef in
            brain.ingest(text: text, sourceRef: sourceRef, sourceKind: "import", origin: .imported)
        }
    }

    /// The `sourceRef` every fact of one import carries, and `removeImport(id:)` takes back.
    nonisolated static func sourceRef(importID: String) -> String { "import:\(importID)" }

    /// Writes the ticked, keepable rows of `review` and returns how every row ended.
    /// `importID` is a UUID string the caller made for this import.
    static func apply(_ review: ImportReview, ticked: Set<ImportReview.Row.ID>, importID: String,
                      to store: SemanticMemoryStore, brain: BrainFeed) -> Counts {
        var counts = Counts()
        let ref = sourceRef(importID: importID)
        for row in review.rows {
            switch row.state {
            case .alreadyKnown:
                counts.alreadyKnown += 1
                continue
            case .notKept:
                counts.refused += 1
                continue
            case .forgotten:
                counts.forgotten += 1
                continue
            case .new, .privateYoursToChoose:
                guard ticked.contains(row.id) else { continue }
            }
            guard !importID.isEmpty else {
                // Without an id the import could not be taken back, so nothing is written.
                counts.failed += 1
                continue
            }
            // The store may have moved since the review; the import still never overwrites.
            if let held = store.memories[row.key] {
                if held == row.value { counts.alreadyKnown += 1 } else { counts.failed += 1 }
                continue
            }
            if store.isTombstoned(key: row.key, value: row.value) {
                counts.forgotten += 1
                continue
            }
            guard row.characters <= store.maxGlobalChars - store.globalCharUsage else {
                counts.didNotFit += 1
                continue
            }
            let decision = MemoryWriteGate.decide(key: row.key, value: row.value, origin: .imported,
                                                  destination: .memory, confirmedByWearer: true)
            switch store.storeFact(row.key, value: row.value, origin: .imported, sourceRef: ref,
                                   global: true, confirmedByWearer: true) {
            case .saved where decision == .keepLocalOnly:
                counts.keptLocalOnly += 1
            case .saved:
                counts.kept += 1
                let line = row.candidate.text
                if MemoryWriteGate.decide(key: "", value: line, origin: .imported,
                                          destination: .brain).isKept {
                    brain(line, ref)
                }
            case .declined:
                counts.refused += 1
            case .failed:
                counts.failed += 1
            }
        }
        log(counts)
        return counts
    }

    // MARK: - Taking one import back (Plan NZ P1)

    /// Takes back what one import fed the knowledge graph; returns how many edges went.
    /// Injectable like `BrainFeed`; the app passes `brainRemoval(BrainStore.shared)`.
    typealias BrainRemoval = @MainActor (_ sourceRef: String) -> Int

    static func brainRemoval(_ brain: BrainStore) -> BrainRemoval {
        { sourceRef in brain.removeImport(sourceRef: sourceRef) }
    }

    /// What taking one import back removed.
    struct Removal: Equatable, Sendable {
        /// Saved facts (`SemanticMemoryStore.removeImport(id:)`).
        var facts = 0
        /// Knowledge-graph edges (`BrainStore.removeImport(sourceRef:)`).
        var connections = 0
    }

    /// "Remove everything from this import": the facts it wrote and what it fed the knowledge
    /// graph, both by its `sourceRef`. An undo, not a forget: no tombstone is left in either store.
    static func takeBack(importID: String, from store: SemanticMemoryStore,
                         brain: BrainRemoval) -> Removal {
        guard !importID.isEmpty else { return Removal() }
        let facts = store.removeImport(id: importID)
        let connections = brain(sourceRef(importID: importID))
        return Removal(facts: facts, connections: connections)
    }

    /// Counts and outcome names only; never a line, a key or the import's id.
    private static func log(_ counts: Counts) {
        let outcomes: [(String, Int)] = [
            ("kept", counts.kept), ("keptLocalOnly", counts.keptLocalOnly),
            ("alreadyKnown", counts.alreadyKnown), ("refused", counts.refused),
            ("forgotten", counts.forgotten), ("didNotFit", counts.didNotFit),
            ("failed", counts.failed),
        ]
        for (outcome, count) in outcomes where count > 0 {
            PrivacyLog.store(.semanticMemory, .importApplied, scope: .global, count: count,
                             detail: PrivacyToken(outcome))
        }
    }
}
