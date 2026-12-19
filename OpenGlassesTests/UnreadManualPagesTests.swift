import PDFKit
import SQLite3
import UIKit
import XCTest
@testable import OpenGlasses

/// Plan MA P7 — the pages an import could not read: recorded, said, and read again into the same
/// document without disturbing what else is stored for it.
@MainActor
final class UnreadManualPagesTests: XCTestCase {

    private var root: URL!
    private var baseline: URL!
    private var ledgerDir: URL!
    private var storeDir: URL!
    private var store: DocumentStore!
    private var previousEntitlement: FieldAssistEntitlementProvider!

    override func setUp() {
        super.setUp()
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("UnreadManualPagesTests-\(UUID().uuidString)", isDirectory: true)
        baseline = root.appendingPathComponent("baseline", isDirectory: true)
        ledgerDir = root.appendingPathComponent("ledger", isDirectory: true)
        storeDir = root.appendingPathComponent("store", isDirectory: true)
        for directory in [baseline!, ledgerDir!, storeDir!] {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        store = DocumentStore(directory: storeDir)
        previousEntitlement = EntitlementTestScope.grant()
    }

    override func tearDown() {
        EntitlementTestScope.restore(previousEntitlement)
        store = nil
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    // MARK: - Fixtures

    private enum PageSpec { case text(String), image(String) }

    private func writePDF(_ pages: [PageSpec], named name: String) throws {
        let bounds = CGRect(x: 0, y: 0, width: 400, height: 600)
        let data = UIGraphicsPDFRenderer(bounds: bounds).pdfData { context in
            for spec in pages {
                context.beginPage()
                switch spec {
                case .text(let words):
                    NSAttributedString(string: words, attributes: [.font: UIFont.systemFont(ofSize: 14)])
                        .draw(in: bounds.insetBy(dx: 20, dy: 20))
                case .image(let words):
                    // Drawn as a bitmap: no text layer on this page.
                    UIGraphicsImageRenderer(size: CGSize(width: 360, height: 120)).image { _ in
                        UIColor.white.setFill(); UIRectFill(CGRect(x: 0, y: 0, width: 360, height: 120))
                        NSAttributedString(string: words, attributes: [.font: UIFont.systemFont(ofSize: 18)])
                            .draw(in: CGRect(x: 10, y: 10, width: 340, height: 100))
                    }.draw(in: CGRect(x: 20, y: 20, width: 360, height: 120))
                }
            }
        }
        try data.write(to: baseline.appendingPathComponent(name))
    }

    /// Answers each page from a queue and counts how many it was asked to read; fails past its end.
    private final class QueueReader: ScannedPageReader, @unchecked Sendable {
        private var answers: [ScannedPageText]
        private(set) var calls = 0
        init(_ answers: [ScannedPageText]) { self.answers = answers }
        func recognise(_ image: CGImage) async -> ScannedPageText {
            calls += 1
            return answers.isEmpty ? .failed : answers.removeFirst()
        }
    }

    private func read(_ text: String) -> ScannedPageText { .init(text: text, confidence: 0.9) }

    private func manifest(personal: Bool = false) -> VaultManifest {
        VaultManifest(id: "unread_test", name: "Unread Test", version: "1.0.0", files: [],
                      documents: [VaultDocument(file: "scan.pdf", title: "Zentor Manual", personalCapture: personal ? true : nil)],
                      gating: .init(iap: personal ? "my_manuals" : "enterprise"))
    }

    /// A page long enough to be passages of its own, opening with its fault code.
    private static func page(_ code: String, _ part: String) -> String {
        "Fault code \(code) on the Zentor unit concerns the \(part). "
            + (1...30).map { "Inspection item \($0) of the \(part) is checked before the cover is refitted." }.joined(separator: " ")
    }
    private let pageOne = page("ZX9", "compressor")
    private let pageTwo = page("ZX3", "condenser fan")
    private let pageThree = page("ZX7", "evaporator coil")

    /// A three-page scan whose pages are answered by `answers`, indexed.
    private func importScan(_ answers: [ScannedPageText], personal: Bool = false) async throws -> VaultDocumentLedger.Entry {
        try writePDF([.image("one"), .image("two"), .image("three")], named: "scan.pdf")
        let ledger = try await VaultImporter.syncDocuments(manifest: manifest(personal: personal), into: store, baseline: baseline,
                                                           ledgerDirectory: ledgerDir, scanReader: QueueReader(answers), pictureReader: nil)
        return try XCTUnwrap(ledger.entries.first)
    }

    private func readAgain(_ reader: ScannedPageReader, personal: Bool = false,
                           recognition: VaultImporter.RecognitionProgress? = nil) async throws -> UnreadManualPages.Outcome {
        try await UnreadManualPages.readAgain(manifest: manifest(personal: personal), file: "scan.pdf", into: store,
                                              baseline: baseline, ledgerDirectory: ledgerDir, scanReader: reader,
                                              recognitionProgress: recognition)
    }

    private func ledgerEntry() throws -> VaultDocumentLedger.Entry {
        try XCTUnwrap(VaultDocumentLedger.load(from: ledgerDir).entries.first)
    }

    private struct Row: Equatable { let id: String, index: Int, text: String, vector: Data?, kind: String }

    private func rows() -> [Row] {
        var db: OpaquePointer?, stmt: OpaquePointer?
        sqlite3_open(storeDir.appendingPathComponent("documents.sqlite").path, &db)
        defer { sqlite3_close(db) }
        sqlite3_prepare_v2(db, "SELECT id, chunk_index, text, embedding, kind FROM doc_chunks ORDER BY chunk_index", -1, &stmt, nil)
        defer { sqlite3_finalize(stmt) }
        var out: [Row] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let vector = sqlite3_column_blob(stmt, 3).map { Data(bytes: $0, count: Int(sqlite3_column_bytes(stmt, 3))) }
            out.append(Row(id: String(cString: sqlite3_column_text(stmt, 0)), index: Int(sqlite3_column_int(stmt, 1)),
                           text: String(cString: sqlite3_column_text(stmt, 2)), vector: vector,
                           kind: sqlite3_column_text(stmt, 4).map { String(cString: $0) } ?? "prose"))
        }
        return out
    }

    private func execute(_ sql: String) {
        var db: OpaquePointer?
        sqlite3_open(storeDir.appendingPathComponent("documents.sqlite").path, &db)
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
    }

    private func found(_ token: String) -> [DocumentStore.Passage] {
        store.passages(containingToken: token, namespace: DocumentStore.vaultNamespace("unread_test"))
    }

    // MARK: - Recorded

    func testAnImportWithAPageThatFailedFinishesAndListsIt() async throws {
        let entry = try await importScan([read(pageOne), .failed, .init(text: pageThree, confidence: 0.2)])
        XCTAssertEqual(entry.unreadPages, [2])
        XCTAssertEqual(entry.lowConfidencePages, 1, "page 3 alone: the unread page is not counted twice")
        XCTAssertEqual(entry.ocrPages, 2, "nor as a page that was read")
        XCTAssertEqual(try ledgerEntry(), entry)
        XCTAssertFalse(found("ZX9").isEmpty)
        XCTAssertTrue(found("ZX7").contains { $0.page == 3 }, "the pages after it keep their numbers")
    }

    func testAPageThatWasReadAndIsBlankIsNotUnread() async throws {
        let entry = try await importScan([read(pageOne), .empty, read(pageThree)])
        XCTAssertNil(entry.unreadPages)
        XCTAssertEqual(entry.lowConfidencePages, 1)
        XCTAssertEqual(entry.ocrPages, 3)
    }

    func testAPageThatCouldNotBeDrawnIsUnread() async throws {
        try writePDF([.image("one"), .image("two")], named: "scan.pdf")
        let reader = QueueReader([read(pageOne)])
        var drawn = 0
        let extracted = try await VaultDocumentExtractor.extract(
            from: baseline.appendingPathComponent("scan.pdf"), reader: reader,
            render: { page, dpi in
                drawn += 1
                return drawn == 2 ? nil : PDFPageRasterizer.image(for: page, dpi: dpi)
            })
        XCTAssertEqual(reader.calls, 1)
        XCTAssertEqual(extracted.unreadPages, [2])
        XCTAssertEqual(extracted.lowConfidencePages, 0)
    }

    func testAFileNoPageOfWhichWasReadIsNotCalledEmpty() async throws {
        try writePDF([.image("one"), .image("two")], named: "scan.pdf")
        let url = baseline.appendingPathComponent("scan.pdf")
        do {
            _ = try await VaultDocumentExtractor.extract(from: url, reader: QueueReader([]))
            XCTFail("expected a refusal")
        } catch let error as VaultDocumentExtractor.ExtractionError {
            XCTAssertEqual(error, .pagesUnread("scan.pdf"))
            XCTAssertFalse(error.localizedDescription.contains("no text"), error.localizedDescription)
        }
        do {
            _ = try await VaultDocumentExtractor.extract(from: url, reader: QueueReader([.empty, .empty]))
            XCTFail("expected a refusal")
        } catch let error as VaultDocumentExtractor.ExtractionError {
            XCTAssertEqual(error, .empty("scan.pdf"), "every page was read, and none has text")
        }
    }

    func testALedgerFromBeforeUnreadPagesDecodesAndNothingIsWrittenWhenThereAreNone() throws {
        let json = #"{"entries":[{"file":"a.pdf","title":"A","documentId":"id","contentHash":"h","chunkCount":3,"ocrPages":2}]}"#
        let old = try JSONDecoder().decode(VaultDocumentLedger.self, from: Data(json.utf8))
        XCTAssertNil(old.entries[0].unreadPages)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(old), as: UTF8.self).contains("unreadPages"))

        var entry = old.entries[0]
        entry.setUnreadPages([])
        XCTAssertNil(entry.unreadPages)
        entry.setUnreadPages([4, 17])
        let coded = try JSONDecoder().decode(VaultDocumentLedger.Entry.self, from: JSONEncoder().encode(entry))
        XCTAssertEqual(coded.unreadPages, [4, 17])
    }

    // MARK: - Read again

    func testReadingAgainReadsOnlyTheUnreadPageAndFillsTheSameDocument() async throws {
        let before = try await importScan([read(pageOne), .failed, read(pageThree)])
        // A table and a chart stored for the manual, as an import of a typeset one leaves them.
        let table = ManualTable(label: "Table 99", title: "Ratings", page: .init(physical: 1), columns: [.init(path: ["A"])],
                                rows: [.init(path: ["QXRT"], cells: [.init(text: "30", value: 30)], page: .init(physical: 1))])
        let chart = ChartCandidate(page: .init(physical: 3), caption: .init(label: "Figure 9", title: "Charging chart"),
                                   region: .zero, plotArea: .zero, axes: [], insideWords: [], hasChartWord: true)
        await store.replaceTables([table], charts: [chart], documentId: before.documentId)
        let stored = rows()
        let appWritten = stored.filter { $0.kind != "prose" }
        XCTAssertEqual(Set(appWritten.map(\.kind)), ["table_row", "chart"])
        XCTAssertTrue(found("ZX3").isEmpty)

        let reader = QueueReader([read(pageTwo)])
        var progress: [[Int]] = []
        let outcome = try await readAgain(reader) { _, done, total in progress.append([done, total]) }
        XCTAssertEqual(outcome, .allRead)
        XCTAssertEqual(reader.calls, 1, "the pages already read come from the kept record")
        XCTAssertEqual(progress.first, [0, 1])
        XCTAssertEqual(progress.last, [1, 1], "progress counts the pages being read, not the kept ones")

        let after = try ledgerEntry()
        XCTAssertEqual(after.documentId, before.documentId)
        XCTAssertNil(after.unreadPages, "the warning is gone")
        XCTAssertEqual(after.ocrPages, 3)
        XCTAssertEqual(after.contentHash, before.contentHash)
        XCTAssertEqual(after.physicalPageCount, 3)
        XCTAssertEqual(store.list(namespace: DocumentStore.vaultNamespace("unread_test")).map(\.id), [before.documentId])
        XCTAssertTrue(found("ZX3").contains { $0.page == 2 })
        XCTAssertFalse(found("ZX9").isEmpty)
        XCTAssertFalse(found("ZX7").isEmpty)

        // The table's and the chart's passages are the same rows, after the new text.
        let now = rows()
        let kept = now.filter { $0.kind != "prose" }
        XCTAssertEqual(kept.map(\.id), appWritten.map(\.id))
        XCTAssertEqual(kept.map(\.text), appWritten.map(\.text))
        XCTAssertEqual(kept.map(\.vector), appWritten.map(\.vector))
        XCTAssertEqual(now.map(\.index), Array(0..<now.count), "no two passages share a number")
        XCTAssertEqual(now.suffix(kept.count).map(\.id), kept.map(\.id))
        XCTAssertEqual(store.tables(documentId: before.documentId), [table])
        XCTAssertEqual(after.chunkCount, now.count)
        XCTAssertEqual(store.documents.first?.chunkCount, now.count)
    }

    func testAPassageWhoseTextDidNotChangeKeepsItsVector() async throws {
        let before = try await importScan([read(pageOne), read(pageTwo), .failed])
        execute("UPDATE doc_chunks SET embedding = zeroblob(8) WHERE chunk_index = 0")
        let first = try XCTUnwrap(rows().first)
        let outcome = try await readAgain(QueueReader([read(pageThree)]))
        XCTAssertEqual(outcome, .allRead)
        let now = try XCTUnwrap(rows().first)
        XCTAssertEqual(now.text, first.text)
        XCTAssertEqual(now.vector, first.vector, "reused, not embedded again")
        XCTAssertEqual(try ledgerEntry().documentId, before.documentId)
    }

    func testReadingAgainThatFailsAgainLeavesTheStoreAndTheLedgerAsTheyWere() async throws {
        _ = try await importScan([read(pageOne), .failed, read(pageThree)])
        let stored = rows()
        let ledger = try Data(contentsOf: ledgerDir.appendingPathComponent(VaultDocumentLedger.filename))
        let reader = QueueReader([.failed])
        let outcome = try await readAgain(reader)
        XCTAssertEqual(outcome, .nothingRead)
        XCTAssertEqual(reader.calls, 1)
        XCTAssertEqual(rows(), stored)
        XCTAssertEqual(try Data(contentsOf: ledgerDir.appendingPathComponent(VaultDocumentLedger.filename)), ledger)
    }

    func testReadingSomeOfThemIndexesThoseAndKeepsWarningOfTheRest() async throws {
        let before = try await importScan([read(pageOne), .failed, .failed])
        XCTAssertEqual(before.unreadPages, [2, 3])
        let outcome = try await readAgain(QueueReader([read(pageTwo), .failed]))
        XCTAssertEqual(outcome, .someRead(left: [3]))
        XCTAssertFalse(found("ZX3").isEmpty)
        XCTAssertEqual(try ledgerEntry().unreadPages, [3])
        XCTAssertEqual(try ledgerEntry().documentId, before.documentId)

        let second = QueueReader([read(pageThree)])
        let rest = try await readAgain(second)
        XCTAssertEqual(rest, .allRead)
        XCTAssertEqual(second.calls, 1, "a page read the last time is kept")
    }

    func testAPageTheIndexHasIsNeverLostToAFailedReading() async throws {
        _ = try await importScan([read(pageOne), .failed, read(pageThree)])
        // The kept record is gone, so every page has to be read, and one the index holds fails.
        OCRCheckpoint.remove(from: ledgerDir, contentHash: try ledgerEntry().contentHash)
        let stored = rows()
        let outcome = try await readAgain(QueueReader([.failed, read(pageTwo), read(pageThree)]))
        XCTAssertEqual(outcome, .nothingRead)
        XCTAssertEqual(rows(), stored)
        XCTAssertEqual(try ledgerEntry().unreadPages, [2])
    }

    func testAWriteTheStoreRefusesLeavesTheOldTextAnswering() async throws {
        _ = try await importScan([read(pageOne), .failed, read(pageThree)])
        let stored = rows()
        execute("CREATE TRIGGER refuse BEFORE INSERT ON doc_chunks WHEN NEW.chunk_index >= 0 BEGIN SELECT RAISE(ABORT, 'refused'); END")
        do {
            _ = try await readAgain(QueueReader([read(pageTwo)]))
            XCTFail("expected a refusal")
        } catch let error as UnreadManualPages.Failure {
            XCTAssertEqual(error, .notSaved)
        }
        XCTAssertEqual(rows(), stored, "the delete was rolled back with it")
        XCTAssertEqual(try ledgerEntry().unreadPages, [2], "so the warning stands")

        execute("DROP TRIGGER refuse")
        let reader = QueueReader([])
        let outcome = try await readAgain(reader)
        XCTAssertEqual(outcome, .allRead)
        XCTAssertEqual(reader.calls, 0, "the page read before the refusal was kept")
    }

    func testAFileThatChangedIsNotReadIntoTheOldManual() async throws {
        _ = try await importScan([read(pageOne), .failed, read(pageThree)])
        let stored = rows()
        try writePDF([.image("another"), .image("manual"), .image("now")], named: "scan.pdf")
        let reader = QueueReader([read(pageTwo)])
        do {
            _ = try await readAgain(reader)
            XCTFail("expected a refusal")
        } catch let error as UnreadManualPages.Failure {
            XCTAssertEqual(error, .fileChanged)
        }
        XCTAssertEqual(reader.calls, 0)
        XCTAssertEqual(rows(), stored)
    }

    func testAManualWithNoRecognisedTextYetBecomesARecognisedOne() async throws {
        try writePDF([.text("Typeset page about the Zentor compressor."), .image("two")], named: "scan.pdf")
        let ledger = try await VaultImporter.syncDocuments(manifest: manifest(), into: store, baseline: baseline, ledgerDirectory: ledgerDir,
                                                           scanReader: QueueReader([.failed]), pictureReader: nil)
        XCTAssertEqual(ledger.entries.first?.unreadPages, [2])
        XCTAssertEqual(store.documents.first?.sourceType, "vault_document")
        let outcome = try await readAgain(QueueReader([read(pageTwo)]))
        XCTAssertEqual(outcome, .allRead)
        XCTAssertEqual(store.documents.first?.sourceType, VaultImporter.recognisedSourceType,
                       "its passages now carry the note that a scan was read")
    }

    func testAPersonalScansPagesAreRedactedWhenReadAgain() async throws {
        FieldAssistEntitlement.shared.provider = AlwaysGrantedEntitlementProvider(tier: .personal)
        _ = try await importScan([read(pageOne), .failed, read(pageThree)], personal: true)
        let outcome = try await readAgain(QueueReader([read("Fault code ZX3. Write to service@example.com for parts.")]), personal: true)
        XCTAssertEqual(outcome, .allRead)
        XCTAssertFalse(found("ZX3").isEmpty)
        XCTAssertFalse(rows().contains { $0.text.contains("service@example.com") })
        let kept = OCRCheckpoint.load(from: ledgerDir, contentHash: try ledgerEntry().contentHash)
        XCTAssertEqual(kept.pages[1]?.text.contains("service@example.com"), false, "nor in the kept record")
    }

    func testReadingAgainNeedsTheSameEntitlementAsAnImport() async throws {
        _ = try await importScan([read(pageOne), .failed, read(pageThree)])
        FieldAssistEntitlement.shared.provider = DeniedEntitlementProvider()
        let reader = QueueReader([read(pageTwo)])
        do {
            _ = try await readAgain(reader)
            XCTFail("expected a refusal")
        } catch VaultImporter.ImportError.notEntitled { }
        XCTAssertEqual(reader.calls, 0)
        XCTAssertEqual(try ledgerEntry().unreadPages, [2])
    }

    func testAReviewedPhotographedManualIsNeverReadOver() {
        let review = CapturedManualReview(version: 1, origins: [], pageCount: 3, ocrPages: 3, failedPages: 0, lowConfidencePages: 0,
                                          pages: [], organizationID: "o", technician: "t", jobReference: "j", capturedAt: 1,
                                          reviewerID: "r", reviewerName: "n", approvedAt: 2)
        XCTAssertFalse(UnreadManualPages.canReadAgain(.init(file: "a.pdf", title: "A", documentId: "d", contentHash: "h", chunkCount: 1,
                                                            capturedManual: review, unreadPages: [2])))
        XCTAssertTrue(UnreadManualPages.canReadAgain(.init(file: "a.pdf", title: "A", documentId: "d", contentHash: "h", chunkCount: 1,
                                                           unreadPages: [2])))
        XCTAssertFalse(UnreadManualPages.canReadAgain(.init(file: "a.pdf", title: "A", documentId: "d", contentHash: "h", chunkCount: 1)))
    }

    // MARK: - Said

    private let english = Locale(identifier: "en_GB")

    func testTheWarningNamesPagesAndRanges() {
        func said(_ pages: [Int]) -> String { UnreadManualPages.warning(pages, locale: english) }
        XCTAssertEqual(said([4]), "PDF page 4 couldn't be read, so answers won't use it.")
        XCTAssertEqual(said([4, 17]), "PDF pages 4 and 17 couldn't be read, so answers won't use them.")
        XCTAssertEqual(said([4, 5]), "PDF pages 4 and 5 couldn't be read, so answers won't use them.")
        XCTAssertEqual(said([4, 17, 20, 21, 22, 23]), "PDF pages 4, 17 and 20–23 couldn't be read, so answers won't use them.")
        XCTAssertEqual(said(Array(1...300)), "PDF pages 1–300 couldn't be read, so answers won't use them.")
        XCTAssertEqual(said([1204]), "PDF page 1204 couldn't be read, so answers won't use it.", "a page number takes no separator")
        XCTAssertEqual(said([1, 3, 5, 7, 9, 11]), "PDF pages 1, 3, 5, 7, 9 and 11 couldn't be read, so answers won't use them.")
        XCTAssertEqual(said([1, 3, 5, 7, 9, 11, 13, 20, 21, 22]),
                       "PDF pages 1, 3, 5, 7, 9, 11 and 4 more couldn't be read, so answers won't use them.")
    }

    func testARunsNoteNamesTheManualOrCountsThem() {
        func entry(_ title: String, _ pages: [Int]) -> VaultDocumentLedger.Entry {
            .init(file: title, title: title, documentId: title, contentHash: "h", chunkCount: 1, unreadPages: pages)
        }
        XCTAssertNil(UnreadManualPages.runNote([entry("A", [])]))
        XCTAssertEqual(UnreadManualPages.runNote([entry("A", []), entry("B", [2])], locale: english),
                       "“B” isn't complete. PDF page 2 couldn't be read, so answers won't use it.")
        XCTAssertEqual(UnreadManualPages.runNote([entry("A", [1]), entry("B", [2])], locale: english),
                       "2 manuals have pages that couldn't be read, so answers won't use those pages.")
    }

    func testWhatASecondReadingCameTo() {
        typealias Outcome = UnreadManualPages.Outcome
        XCTAssertEqual(Outcome.decide(before: [2, 3], after: []), .allRead)
        XCTAssertEqual(Outcome.decide(before: [2, 3], after: [3]), .someRead(left: [3]))
        XCTAssertEqual(Outcome.decide(before: [2, 3], after: [2, 3]), .nothingRead)
        XCTAssertEqual(Outcome.decide(before: [2, 3], after: [1]), .nothingRead, "page 1 was read before")
        XCTAssertEqual(Outcome.someRead(left: [3]).message(title: "A", locale: english),
                       "More of “A” has been read. PDF page 3 couldn't be read, so answers won't use it.")
        XCTAssertTrue(Outcome.nothingRead.message(title: "A").contains("nothing was changed"))
    }

    func testTheRowSaysItWhileTheManualIsIndexed() {
        let document = VaultDocument(file: "scan.pdf", title: "Zentor Manual")
        let entry = VaultDocumentLedger.Entry(file: "scan.pdf", title: "Zentor Manual", documentId: "d", contentHash: "h",
                                              chunkCount: 3, unreadPages: [4])
        func row(pending: Set<String> = []) -> VaultManualRowState {
            .make(document: document, ledgerEntry: entry, summary: "3 sections", pendingFiles: pending, inFlightFile: nil,
                  eligibility: .allowed, isVaultBusy: false)
        }
        XCTAssertEqual(row().unreadPages, [4])
        XCTAssertEqual(row().accessibilityLabel,
                       "Zentor Manual, 3 sections. PDF page 4 couldn't be read, so answers won't use it.")
        XCTAssertEqual(row(pending: ["scan.pdf"]).unreadPages, [], "a manual on its way out says only that")
    }
}
