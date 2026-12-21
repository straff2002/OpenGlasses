import Foundation

/// The stores one import screen works on, and the three things it does with them: review, keep,
/// take back (Plan NZ P1). Built by `MemoryFactServices` from the same stores the Memory screen
/// reads, so the facts an import keeps are the ones the screen then lists; and by the UI test
/// over stores of its own, so a test never touches the wearer's memory.
///
/// Nothing here holds the import: the candidates live in the screen's state until the wearer keeps
/// some or leaves, and no copy of a paste or an export is written anywhere (plan § What this plan
/// does not do).
@MainActor
struct AssistantImportSession {
    let store: SemanticMemoryStore
    /// The knowledge graph kept facts are offered to, and taken back from. Nil feeds nothing.
    let brain: BrainStore?
    /// Read each time the screen appears, so a profile or a setting that changed since is honoured.
    var availability: @MainActor () -> AssistantImportAvailability = { .current }
    /// Where a tour or a project made from one old conversation goes (P3), and the model that may
    /// be asked to find its stops. Nil: the survey's trip and project rows act on nothing, as in P2.
    var projectMaker: AssistantImportProjectMaker?
    /// Debug builds' UI test only: text already in the paste box when the screen opens.
    var initialPaste: String = ""
    #if DEBUG
    /// Debug builds' UI test only: an invented export the file button reads in place of Files,
    /// which a UI test cannot drive.
    var fixtureExport: Data?
    #endif

    /// The review of `candidates` against what the shared set holds now (decision 6: shared).
    func review(_ candidates: [ImportCandidate]) -> ImportReview {
        let store = store
        return ImportReview(candidates: candidates, existingShared: store.memories,
                            capacity: store.maxGlobalChars,
                            isTombstoned: { store.isTombstoned(key: $0, value: $1) })
    }

    /// Writes the ticked rows under a new import id and returns the id with how every row ended.
    func keep(_ review: ImportReview, ticked: Set<ImportReview.Row.ID>) -> (importID: String, counts: ImportApplier.Counts) {
        let importID = UUID().uuidString
        let feed: ImportApplier.BrainFeed = brain.map { ImportApplier.brainFeed($0) } ?? { _, _ in }
        let counts = ImportApplier.apply(review, ticked: ticked, importID: importID, to: store, brain: feed)
        return (importID, counts)
    }

    /// "Remove everything from this import."
    func takeBack(importID: String) -> ImportApplier.Removal {
        let removal: ImportApplier.BrainRemoval = brain.map { ImportApplier.brainRemoval($0) } ?? { _ in 0 }
        return ImportApplier.takeBack(importID: importID, from: store, brain: removal)
    }
}
