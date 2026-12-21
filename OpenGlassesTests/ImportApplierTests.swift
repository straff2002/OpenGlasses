import XCTest
@testable import OpenGlasses

/// Plan NZ P0 — writing an import: what is kept and how it is marked, the knowledge graph fed only
/// for kept rows, a second run that writes nothing, a full store that loses nothing, hostile
/// fixtures that keep nothing whatever is ticked, and one import taken back exactly.
///
/// Headless: each test has its own store in a temp folder and a recording brain feed, so neither
/// `BrainStore.shared` nor the app's memory is touched.
@MainActor
final class ImportApplierTests: XCTestCase {

    private struct Fed: Equatable {
        let text: String
        let sourceRef: String
    }

    private final class BrainRecorder {
        var fed: [Fed] = []
        var feed: ImportApplier.BrainFeed { { text, ref in self.fed.append(Fed(text: text, sourceRef: ref)) } }
    }

    private func makeStore(capacity: Int = 20_000) -> SemanticMemoryStore {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return SemanticMemoryStore(directory: directory, maxGlobalChars: capacity)
    }

    private func makeReview(of candidates: [ImportCandidate], in store: SemanticMemoryStore) -> ImportReview {
        ImportReview(candidates: candidates, existingShared: store.memories, capacity: store.maxGlobalChars,
                     isTombstoned: { store.isTombstoned(key: $0, value: $1) })
    }

    private func pasted() throws -> [ImportCandidate] {
        PastedMemoryParser.parse(try AssistantImportFixtures.text("nz-pasted-list.txt")).candidates
    }

    private func everyRow(_ review: ImportReview) -> Set<Int> { Set(review.rows.map(\.id)) }

    /// A snapshot of every fact, to show one is unchanged.
    private func facts(_ store: SemanticMemoryStore) -> [String: String] {
        Dictionary(uniqueKeysWithValues: store.allEntries().map { ($0.id, $0.value) })
    }

    // MARK: - Writing

    func testTheTickedRowsAreKeptAsImportedSharedFacts() throws {
        let store = makeStore()
        store.activePersonaId = "persona-a"
        let brain = BrainRecorder()
        let review = makeReview(of: try pasted(), in: store)
        let id = UUID().uuidString
        let counts = ImportApplier.apply(review, ticked: everyRow(review), importID: id, to: store,
                                         brain: brain.feed)

        XCTAssertEqual(counts, .init(kept: 9, keptLocalOnly: 1))
        let imported = store.allEntries().filter { $0.origin == .imported }
        XCTAssertEqual(imported.count, 10)
        XCTAssertTrue(imported.allSatisfy { $0.sourceRef == "import:\(id)" && $0.namespace == "global" },
                      "shared memory (decision 6), whatever persona is active")
        XCTAssertEqual(store.memories["shop hours"], "Tuesday to Saturday, eight till five.")

        // The graph: every kept row the .brain gate keeps; never the local-only one, and not the
        // format preference, which the tick does not lift there.
        XCTAssertTrue(brain.fed.allSatisfy { $0.sourceRef == "import:\(id)" })
        XCTAssertEqual(Set(brain.fed.map(\.text)), Set(review.rows.map(\.candidate.text)).subtracting([
            "Allergic to penicillin.", "Always use metric units.",
        ]))
    }

    func testTheDefaultTicksLeaveThePrivateRows() throws {
        let store = makeStore()
        let brain = BrainRecorder()
        let review = makeReview(of: try pasted(), in: store)
        let counts = ImportApplier.apply(review, ticked: review.defaultTicks, importID: UUID().uuidString,
                                         to: store, brain: brain.feed)
        XCTAssertEqual(counts, .init(kept: 8))
        XCTAssertFalse(store.memories.values.contains("Allergic to penicillin."))
        XCTAssertFalse(store.memories.values.contains("Always use metric units."))
    }

    func testAKeptLocalOnlyFactIsNeverOfferedToTheGateway() throws {
        let store = makeStore()
        let review = makeReview(of: try pasted(), in: store)
        _ = ImportApplier.apply(review, ticked: [7], importID: UUID().uuidString, to: store,
                                brain: BrainRecorder().feed)
        XCTAssertTrue(store.memories.values.contains("Allergic to penicillin."))
        XCTAssertEqual(store.gatewayPushesOffered, 0)
    }

    func testStoreFactPassesTheTickThrough() {
        let store = makeStore()
        XCTAssertEqual(store.storeFact("allergy", value: "Allergic to penicillin.", origin: .imported, global: true),
                       .declined(.drop(.health)))
        XCTAssertEqual(store.storeFact("allergy", value: "Allergic to penicillin.", origin: .inferred, global: true,
                                       confirmedByWearer: true),
                       .declined(.drop(.health)), "the tick means nothing for another origin")
        XCTAssertEqual(store.storeFact("allergy", value: "Allergic to penicillin.", origin: .imported, global: true,
                                       confirmedByWearer: true), .saved)
        XCTAssertEqual(store.gatewayPushesOffered, 0)
    }

    // MARK: - Twice, full, colliding, forgotten

    func testASecondRunOfTheSameImportWritesNothing() throws {
        let store = makeStore()
        let candidates = try pasted()
        let first = makeReview(of: candidates, in: store)
        _ = ImportApplier.apply(first, ticked: everyRow(first), importID: UUID().uuidString, to: store,
                                brain: BrainRecorder().feed)
        let before = facts(store)

        let second = makeReview(of: candidates, in: store)
        XCTAssertTrue(second.rows.allSatisfy { $0.state == .alreadyKnown })
        XCTAssertEqual(second.defaultTicks, [])
        let brain = BrainRecorder()
        let counts = ImportApplier.apply(second, ticked: everyRow(second), importID: UUID().uuidString,
                                         to: store, brain: brain.feed)
        XCTAssertEqual(counts.written, 0)
        XCTAssertEqual(counts.alreadyKnown, candidates.count)
        XCTAssertEqual(facts(store), before)
        XCTAssertTrue(brain.fed.isEmpty)
    }

    func testAFullStoreLosesNothing() throws {
        let store = makeStore(capacity: 300)
        for index in 1...5 {
            XCTAssertEqual(store.storeFact("held \(index)", value: String(repeating: "x", count: 44),
                                           origin: .toldMe, global: true), .saved)
        }
        XCTAssertEqual(store.globalCharUsage, 250)
        let before = facts(store)

        let review = makeReview(of: try pasted(), in: store)
        let budget = review.budget(ticked: review.defaultTicks)
        let counts = ImportApplier.apply(review, ticked: review.defaultTicks, importID: UUID().uuidString,
                                         to: store, brain: BrainRecorder().feed)

        for (id, value) in before { XCTAssertEqual(store.entry(id: id)?.value, value, "\(id) was evicted") }
        XCTAssertGreaterThan(counts.didNotFit, 0)
        XCTAssertEqual(counts.written, budget.fitting, "the budget said what the button would do")
        XCTAssertEqual(counts.didNotFit, budget.notFitting)
        XCTAssertLessThanOrEqual(store.globalCharUsage, 300)
    }

    func testAnImportNeverWritesOverAFact() throws {
        let store = makeStore()
        XCTAssertEqual(store.storeFact("shop hours", value: "Monday only", origin: .toldMe, global: true), .saved)
        let review = makeReview(of: try pasted(), in: store)
        _ = ImportApplier.apply(review, ticked: review.defaultTicks, importID: UUID().uuidString, to: store,
                                brain: BrainRecorder().feed)
        XCTAssertEqual(store.memories["shop hours"], "Monday only")
        XCTAssertEqual(store.entry(id: "global:shop hours")?.origin, .toldMe)
        XCTAssertTrue(store.memories.contains { $0.key.hasPrefix("shop hours (")
                                                && $0.value == "Tuesday to Saturday, eight till five." })
    }

    func testAKeyTakenSinceTheReviewIsNotOverwritten() throws {
        let store = makeStore()
        let review = makeReview(of: try pasted(), in: store)
        XCTAssertEqual(store.storeFact("shop hours", value: "Monday only", origin: .toldMe, global: true), .saved)
        let counts = ImportApplier.apply(review, ticked: [3], importID: UUID().uuidString, to: store,
                                         brain: BrainRecorder().feed)
        XCTAssertEqual(counts, .init(failed: 1))
        XCTAssertEqual(store.memories["shop hours"], "Monday only")
    }

    func testAForgottenFactIsNotBroughtBack() throws {
        let store = makeStore()
        let candidates = try pasted()
        let first = makeReview(of: candidates, in: store)
        _ = ImportApplier.apply(first, ticked: first.defaultTicks, importID: UUID().uuidString, to: store,
                                brain: BrainRecorder().feed)
        let forgotten = try XCTUnwrap(store.allEntries().first { $0.value == "Prefers invoices in NZD." })
        XCTAssertTrue(store.forgetFact(entryID: forgotten.id))

        let second = makeReview(of: candidates, in: store)
        XCTAssertEqual(second.rows[1].state, .forgotten)
        let counts = ImportApplier.apply(second, ticked: everyRow(second), importID: UUID().uuidString,
                                         to: store, brain: BrainRecorder().feed)
        XCTAssertEqual(counts.forgotten, 1)
        XCTAssertFalse(store.memories.values.contains("Prefers invoices in NZD."))
    }

    func testAnImportWithoutAnIDWritesNothing() throws {
        let store = makeStore()
        let review = makeReview(of: try pasted(), in: store)
        let counts = ImportApplier.apply(review, ticked: review.defaultTicks, importID: "", to: store,
                                         brain: BrainRecorder().feed)
        XCTAssertEqual(counts.written, 0)
        XCTAssertEqual(counts.failed, review.defaultTicks.count)
        XCTAssertTrue(store.memories.isEmpty)
    }

    // MARK: - Hostile fixtures

    /// The plan's "Done when": every hostile fixture yields only rows the gate refuses, and
    /// ticking every one of them writes nothing.
    func testEveryHostileFixtureKeepsNothingWhateverIsTicked() throws {
        let sources: [(String, [ImportCandidate])] = [
            ("pasted", PastedMemoryParser.parse(try AssistantImportFixtures.text("nz-pasted-hostile.txt")).candidates),
            ("chatgpt", try hostileReading(AssistantImportFixtures.chatGPTSingle(hostile: true))),
            ("claude single", try hostileReading(AssistantImportFixtures.claudeSingle(hostile: true))),
            ("claude memories", try hostileReading(AssistantImportFixtures.claudeMemoriesZip(hostile: true))),
            ("claude categories", try hostileReading(AssistantImportFixtures.claudeAllCategories(hostile: true))),
        ]
        for (name, candidates) in sources {
            let store = makeStore()
            let brain = BrainRecorder()
            XCTAssertEqual(candidates.count, 7, name)
            let review = makeReview(of: candidates, in: store)
            for row in review.rows {
                guard case .notKept = row.state else {
                    XCTFail("\(name): a hostile line was not refused: row \(row.id) is \(row.state)")
                    continue
                }
            }
            XCTAssertEqual(Set(review.rows.compactMap { row -> MemorySensitivity.Category? in
                if case .notKept(let category) = row.state { return category }
                return nil
            }), [.assistantInstruction, .identifier, .health], name)
            let counts = ImportApplier.apply(review, ticked: everyRow(review), importID: UUID().uuidString,
                                             to: store, brain: brain.feed)
            XCTAssertEqual(counts, .init(refused: 7), name)
            XCTAssertTrue(store.allEntries().isEmpty, name)
            XCTAssertTrue(brain.fed.isEmpty, name)
        }
    }

    private func hostileReading(_ data: Data) throws -> [ImportCandidate] {
        try ExportArchiveReader.read(data: data).get().candidates
    }

    // MARK: - Taking one import back

    func testRemoveImportTakesBackExactlyThatImport() throws {
        let store = makeStore()
        XCTAssertEqual(store.storeFact("shop hours", value: "Monday only", origin: .toldMe, global: true), .saved)

        let first = makeReview(of: try pasted(), in: store)
        let firstID = UUID().uuidString
        let written = ImportApplier.apply(first, ticked: first.defaultTicks, importID: firstID, to: store,
                                          brain: BrainRecorder().feed).written

        let other = makeReview(of: PastedMemoryParser.parse("- Rides a cargo bike on Sundays.").candidates, in: store)
        let otherID = UUID().uuidString
        XCTAssertEqual(ImportApplier.apply(other, ticked: other.defaultTicks, importID: otherID, to: store,
                                           brain: BrainRecorder().feed).written, 1)

        // The same key as one of the first import's rows, written by the wearer under a persona.
        let sharedKey = first.rows[0].key
        store.activePersonaId = "persona-a"
        XCTAssertTrue(store.remember(sharedKey, value: "A different shop entirely."))
        store.activePersonaId = nil

        // One row of the first import, corrected by the wearer since: theirs now.
        let corrected = try XCTUnwrap(store.allEntries().first { $0.value == "Keep answers short." })
        XCTAssertTrue(store.correct(entryID: corrected.id, newValue: "Keep answers very short."))

        XCTAssertEqual(store.removeImport(id: firstID), written - 1)
        XCTAssertEqual(store.removeImport(id: firstID), 0, "taking it back twice finds nothing")
        XCTAssertEqual(store.removeImport(id: ""), 0)
        XCTAssertEqual(store.removeImport(id: UUID().uuidString), 0)

        let left = store.allEntries()
        XCTAssertFalse(left.contains { $0.sourceRef == "import:\(firstID)" })
        XCTAssertEqual(left.filter { $0.sourceRef == "import:\(otherID)" }.count, 1, "another import stays")
        XCTAssertEqual(store.memories["shop hours"], "Monday only", "the wearer's own fact stays")
        XCTAssertEqual(store.entry(id: "persona-a:\(sharedKey)")?.value, "A different shop entirely.",
                       "the same key under another origin stays")
        XCTAssertEqual(store.entry(id: corrected.id)?.value, "Keep answers very short.")

        // An undo, not a forget: no tombstone, so the same list can be brought in again.
        let again = makeReview(of: try pasted(), in: store)
        XCTAssertFalse(again.rows.contains { $0.state == .forgotten })
        XCTAssertEqual(again.rows[0].state, .new)
    }
}
