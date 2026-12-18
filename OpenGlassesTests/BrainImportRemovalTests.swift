import XCTest
@testable import OpenGlasses

/// Plan NZ P1 — taking one import back out of the knowledge graph (`BrainStore.removeImport`):
/// what the import alone put there goes; a claim heard again elsewhere, a node another source
/// uses, and a node that was there before stay; and "Remove everything from this import" reaches
/// both the saved facts and the graph.
///
/// Headless: every store is in its own temp folder; `BrainStore.shared` is never touched.
@MainActor
final class BrainImportRemovalTests: XCTestCase {

    private var tempRoot: URL!
    private var brain: BrainStore!

    private let ref = "import:A"

    override func setUp() {
        super.setUp()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("BrainImportRemoval-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        brain = BrainStore(directory: tempRoot)
    }

    override func tearDown() {
        brain = nil
        try? FileManager.default.removeItem(at: tempRoot)
        super.tearDown()
    }

    private func importClaim(_ src: String, _ relation: String, _ dst: String,
                             dstKind: String = "place", now: Date = Date()) {
        brain.addEdge(srcKind: "person", srcName: src, relation: relation, dstKind: dstKind,
                      dstName: dst, sourceRef: ref, origin: .imported, now: now)
    }

    private func knows(_ name: String, kind: String) -> Bool {
        brain.entityNames(mentionedIn: name, kind: kind).contains { $0.lowercased() == name.lowercased() }
    }

    // MARK: - Claims

    func testOnlyTheImportsOwnClaimsGo() {
        importClaim("Maria", "lives_in", "Wellington")
        brain.addEdge(srcKind: "person", srcName: "Tom", relation: "works_at", dstKind: "org",
                      dstName: "Acme", sourceRef: "memory-loop", origin: .inferred)
        brain.addEdge(srcKind: "person", srcName: "Kim", relation: "lives_in", dstKind: "place",
                      dstName: "Nelson", sourceRef: "import:B", origin: .imported)

        XCTAssertEqual(brain.removeImport(sourceRef: ref), 1)
        XCTAssertTrue(brain.neighbors(of: "Maria", includeSuperseded: true).isEmpty)
        XCTAssertEqual(brain.neighbors(of: "Tom").map(\.dstName), ["Acme"], "another source's claim stays")
        XCTAssertEqual(brain.neighbors(of: "Kim").map(\.dstName), ["Nelson"], "another import's claim stays")
        XCTAssertFalse(knows("Maria", kind: "person"), "a node only the import made goes")
        XCTAssertFalse(knows("Wellington", kind: "place"))
        XCTAssertEqual(brain.stats.edges, 2)
    }

    func testAnIngestedImportGoesWholeWithItsMentions() {
        brain.upsertEntity(kind: "person", name: "Alice")
        brain.ingest(text: "Maria lives in Wellington", sourceRef: ref, sourceKind: "import", origin: .imported)
        brain.ingest(text: "Alice presented the roadmap.", sourceRef: ref, sourceKind: "import", origin: .imported)
        XCTAssertTrue(brain.neighbors(of: "Alice").contains { $0.relation == "mentioned_in" && $0.dstName == ref })
        XCTAssertGreaterThan(brain.stats.edges, 1)

        XCTAssertGreaterThanOrEqual(brain.removeImport(sourceRef: ref), 2)
        XCTAssertEqual(brain.stats.edges, 0, "the claims and the mentions of the import are gone")
        XCTAssertFalse(knows(ref, kind: "import"), "the import's own source node is gone")
        XCTAssertTrue(knows("Alice", kind: "person"), "a person known before the import stays")
    }

    func testAClaimHeardAgainElsewhereStaysUncited() throws {
        importClaim("Maria", "lives_in", "Wellington")
        brain.addEdge(srcKind: "person", srcName: "Maria", relation: "lives_in", dstKind: "place",
                      dstName: "Wellington", sourceRef: "memory-loop", origin: .inferred)
        XCTAssertEqual(brain.neighbors(of: "Maria").first?.observations, 2)

        XCTAssertEqual(brain.removeImport(sourceRef: ref), 0)
        let kept = try XCTUnwrap(brain.neighbors(of: "Maria").first)
        XCTAssertEqual(kept.dstName, "Wellington")
        XCTAssertEqual(kept.observations, 1, "the import's observation is taken off")
        XCTAssertNil(kept.sourceRef, "it no longer cites the import")
    }

    func testAClaimTheWearerSaidSinceStays() throws {
        importClaim("Maria", "lives_in", "Wellington")
        brain.addEdge(srcKind: "person", srcName: "Maria", relation: "lives_in", dstKind: "place",
                      dstName: "Wellington", origin: .toldMe)

        brain.removeImport(sourceRef: ref)
        let kept = try XCTUnwrap(brain.neighbors(of: "Maria").first)
        XCTAssertEqual(kept.origin, .toldMe)
        XCTAssertNil(kept.sourceRef)
    }

    // MARK: - Nodes

    func testANodeAnotherSourceUsesStays() {
        brain.addEdge(srcKind: "person", srcName: "Maria", relation: "works_at", dstKind: "org",
                      dstName: "Acme", sourceRef: "memory-loop", origin: .inferred)
        importClaim("Maria", "lives_in", "Wellington")

        brain.removeImport(sourceRef: ref)
        XCTAssertTrue(knows("Maria", kind: "person"))
        XCTAssertEqual(brain.neighbors(of: "Maria").map(\.relation), ["works_at"])
        XCTAssertFalse(knows("Wellington", kind: "place"))
    }

    func testANodeAnEncounterOrAFollowUpNamesStays() {
        importClaim("Maria", "lives_in", "Wellington")
        importClaim("Sam", "lives_in", "Nelson")
        brain.logEncounter(person: "Maria")
        _ = brain.addNeed(person: "Sam", text: "Wants the bike back by Friday")

        brain.removeImport(sourceRef: ref)
        XCTAssertTrue(knows("Maria", kind: "person"), "an encounter still names her")
        XCTAssertTrue(knows("Sam", kind: "person"), "a follow-up still names him")
    }

    func testANodeThatWasThereBeforeStays() {
        brain.upsertEntity(kind: "person", name: "Ivo")
        // The claim is stamped after the node existed, as any later import's would be.
        importClaim("Ivo", "lives_in", "Kettle Bay", now: Date().addingTimeInterval(3600))

        XCTAssertEqual(brain.removeImport(sourceRef: ref), 1)
        XCTAssertTrue(knows("Ivo", kind: "person"), "a node that predates the import is not the import's")
    }

    func testNoTombstoneIsLeft() {
        importClaim("Maria", "lives_in", "Wellington")
        brain.removeImport(sourceRef: ref)
        // The memory loop hearing it again is not refused: an undo is not a forget.
        brain.addEdge(srcKind: "person", srcName: "Maria", relation: "lives_in", dstKind: "place",
                      dstName: "Wellington", sourceRef: "memory-loop", origin: .inferred)
        XCTAssertEqual(brain.neighbors(of: "Maria").map(\.dstName), ["Wellington"])
    }

    func testAnEmptyOrUnknownSourceRemovesNothing() {
        importClaim("Maria", "lives_in", "Wellington")
        XCTAssertEqual(brain.removeImport(sourceRef: ""), 0)
        XCTAssertEqual(brain.removeImport(sourceRef: "import:nobody"), 0)
        XCTAssertEqual(brain.stats.edges, 1)
    }

    // MARK: - Both stores

    func testTakingAnImportBackReachesTheFactsAndTheGraph() throws {
        let memoryDirectory = tempRoot.appendingPathComponent("memory", isDirectory: true)
        try FileManager.default.createDirectory(at: memoryDirectory, withIntermediateDirectories: true)
        let store = SemanticMemoryStore(directory: memoryDirectory)
        let session = AssistantImportSession(store: store, brain: brain)
        let candidates = PastedMemoryParser.parse("""
        - Lives in Wellington.
        - Maria lives in Wellington
        - Likes short answers.
        """).candidates
        let review = session.review(candidates)
        let kept = session.keep(review, ticked: review.defaultTicks)
        XCTAssertGreaterThan(kept.counts.kept, 0)
        let ref = ImportApplier.sourceRef(importID: kept.importID)
        XCTAssertTrue(store.allEntries().contains { $0.sourceRef == ref })

        let removal = session.takeBack(importID: kept.importID)
        XCTAssertEqual(removal.facts, kept.counts.written)
        XCTAssertFalse(store.allEntries().contains { $0.sourceRef == ref })
        XCTAssertTrue(brain.allEdges().allSatisfy { $0.sourceRef != ref })
        XCTAssertEqual(session.takeBack(importID: kept.importID), .init(), "a second take-back finds nothing")
    }
}
