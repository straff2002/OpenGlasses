import CryptoKit
import Foundation

/// Records which reference-tier documents a vault has ingested into `DocumentStore`, keyed by a
/// content hash, so import / re-import / delete keep the SQLite store and the vault folder in
/// agreement without the folder ever being the source of truth for chunks.
///
/// Lives in the vault's overlay directory as `_documents.json` — the overlay survives a baseline
/// re-push, which is exactly when the diff matters.
struct VaultDocumentLedger: Codable, Equatable {

    struct Entry: Codable, Equatable {
        let file: String
        let title: String
        let documentId: String
        let contentHash: String
        var chunkCount: Int
        /// Pages read by recognition rather than a text layer; nil on entries written before
        /// scanned import existed (which means zero).
        var ocrPages: Int?
        /// Of the recognised pages, how many fell below the confidence floor.
        var lowConfidencePages: Int?
        /// Section headings the extractor read off the document's type; nil on entries written
        /// before structure existed. Zero means the chunker's lexical rules are what named the
        /// sections.
        var structuredHeadings: Int?
        /// Pages that came out as drawings rather than prose.
        var diagramPages: Int?
        /// Hash of the manufacturer's original (`source`) as it was at import; nil when the
        /// document bundles none. This is what "unmodified since import" is checked against, so it
        /// is recorded even though the original is never indexed (Plan EK P3).
        let sourceContentHash: String?
        let capturedManual: CapturedManualReview?
        let capturedBinding: String?
        /// Measured physical pages, independent of OCR/text chunks; nil on older ledgers.
        let physicalPageCount: Int?
        /// Plan NY P4: the revision printed on the manual (`PrintedRevision.read`), read at import
        /// from its first pages and running footer. Nil on entries written before it was read (a
        /// sync with `Config.manualRevisionsEnabled` reads it from the stored text, without
        /// re-indexing); an empty value means it was read and nothing was printed.
        var printedRevision: PrintedRevision?
        /// Whether `printedRevision` was read from the stored chunks: a manual whose text has no
        /// page breaks (Markdown, plain text, EPUB), and one backfilled. Nil on entries that read a
        /// manual with no page breaks as a single page, before 2026-12-17: only its first
        /// characters were seen and no running footer could repeat, so a sync with
        /// `Config.manualRevisionsEnabled` reads it again, once.
        var printedRevisionReadByChunks: Bool?
        /// Pages the import could not read, by PDF page (1-based), so their text is not indexed
        /// (Plan MA P7). Nil when every page was read, and on entries written before they were
        /// recorded; never written empty. `UnreadManualPages` reads them again.
        private(set) var unreadPages: [Int]?

        mutating func setUnreadPages(_ pages: [Int]) { unreadPages = pages.isEmpty ? nil : pages }

        init(file: String, title: String, documentId: String, contentHash: String, chunkCount: Int,
             ocrPages: Int? = nil, lowConfidencePages: Int? = nil,
             structuredHeadings: Int? = nil, diagramPages: Int? = nil,
             sourceContentHash: String? = nil,capturedManual:CapturedManualReview? = nil,capturedBinding:String? = nil,
             physicalPageCount: Int? = nil, printedRevision: PrintedRevision? = nil,
             unreadPages: [Int] = []) {
            self.physicalPageCount = physicalPageCount
            self.printedRevision = printedRevision
            self.file = file
            self.title = title
            self.documentId = documentId
            self.contentHash = contentHash
            self.chunkCount = chunkCount
            self.ocrPages = ocrPages
            self.lowConfidencePages = lowConfidencePages
            self.structuredHeadings = structuredHeadings
            self.diagramPages = diagramPages
            self.sourceContentHash = sourceContentHash
            self.capturedManual = capturedManual;self.capturedBinding = capturedBinding
            setUnreadPages(unreadPages)
        }

        var usedRecognition: Bool { capturedManual != nil || (ocrPages ?? 0) > 0 }

        /// Not read yet, or a manual with no page breaks read as one page (see
        /// `printedRevisionReadByChunks`): the backfill reads it from the stored chunks.
        var needsPrintedRevisionRead: Bool {
            printedRevision == nil || (physicalPageCount == nil && printedRevisionReadByChunks != true)
        }
    }

    /// What the manifest wants installed, with the hash of the file as it is on disk now.
    struct Desired: Equatable {
        let file: String
        let title: String
        let contentHash: String
        /// Hash of the bundled original, when the document names one.
        let sourceContentHash: String?
        let capturedManual: CapturedManualReview?
        let capturedBinding: String?

        init(file: String, title: String, contentHash: String, sourceContentHash: String? = nil,
             capturedManual:CapturedManualReview? = nil,capturedBinding:String? = nil) {
            self.file = file
            self.title = title
            self.contentHash = contentHash
            self.sourceContentHash = sourceContentHash
            self.capturedManual = capturedManual;self.capturedBinding = capturedBinding
        }
    }

    /// The work a sync has to do.
    struct Plan: Equatable {
        var unchanged: [Entry] = []
        var toForget: [Entry] = []
        var toIngest: [Desired] = []
        var isNoop: Bool { toForget.isEmpty && toIngest.isEmpty }
    }

    static let filename = "_documents.json"

    var entries: [Entry] = []

    init(entries: [Entry] = []) { self.entries = entries }

    // MARK: - Persistence

    static func load(from directory: URL) -> VaultDocumentLedger {
        let url = directory.appendingPathComponent(filename)
        guard let data = try? Data(contentsOf: url),
              let ledger = try? JSONDecoder().decode(VaultDocumentLedger.self, from: data) else {
            return VaultDocumentLedger()
        }
        return ledger
    }

    /// Whether a ledger has ever been written for this vault. A never-synced vault and a vault
    /// whose ledger is unreadable both read as empty through `load`, and only one of those is safe
    /// to treat as "nothing was indexed".
    static func exists(in directory: URL) -> Bool {
        FileManager.default.fileExists(atPath: directory.appendingPathComponent(filename).path)
    }

    /// `load` that distinguishes the three states `load` collapses into one: nil when no ledger has
    /// been written, a ledger when one decodes, and a throw when a file is there but unreadable.
    ///
    /// Deletion is why this exists. `load`'s empty-on-failure behaviour is right for a sync — the
    /// worst case is re-ingesting — but a removal that read a corrupt ledger as empty would report
    /// a clean index it never looked at, and would have nothing left to identify the document by
    /// except its title.
    static func loadStrict(from directory: URL) throws -> VaultDocumentLedger? {
        let url = directory.appendingPathComponent(filename)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(VaultDocumentLedger.self, from: data)
    }

    func save(to directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: directory.appendingPathComponent(Self.filename), options: .atomic)
    }

    // MARK: - Deletion

    /// Drop one document's entry and return it, so the caller can also forget its chunks in
    /// `DocumentStore`. The ledger and the SQLite store are two halves of one record; erasing
    /// either alone leaves a sync that would resurrect the other.
    @discardableResult
    mutating func remove(documentId: String) -> Entry? {
        guard let index = entries.firstIndex(where: { $0.documentId == documentId }) else { return nil }
        return entries.remove(at: index)
    }

    /// Drop one document's entry by the manifest file it was ingested from. Removal addresses a
    /// manual by file rather than by title or document id, because the file is the one identity
    /// that exists whether or not the manual was ever indexed.
    @discardableResult
    mutating func remove(file: String) -> Entry? {
        guard let index = entries.firstIndex(where: { $0.file == file }) else { return nil }
        return entries.remove(at: index)
    }

    /// Forget one document in the ledger on disk. Returns the entry that was removed, if any.
    @discardableResult
    static func forget(documentId: String, in directory: URL) throws -> Entry? {
        var ledger = load(from: directory)
        guard let removed = ledger.remove(documentId: documentId) else { return nil }
        try ledger.save(to: directory)
        return removed
    }

    /// Empty the ledger on disk, returning how many entries went.
    @discardableResult
    static func clear(in directory: URL) throws -> Int {
        let ledger = load(from: directory)
        guard !ledger.entries.isEmpty else { return 0 }
        try VaultDocumentLedger().save(to: directory)
        return ledger.entries.count
    }

    // MARK: - Diff

    /// Unchanged hash → keep. Changed hash → forget the old id, ingest anew. Missing from the
    /// manifest → forget. New → ingest.
    static func plan(current: VaultDocumentLedger, desired: [Desired]) -> Plan {
        var plan = Plan()
        let desiredByFile = Dictionary(uniqueKeysWithValues: desired.map { ($0.file, $0) })
        for entry in current.entries {
            guard let want = desiredByFile[entry.file] else { plan.toForget.append(entry); continue }
            // The original counts as content: a swapped source PDF is a different manual to the
            // technician holding it, even when the extracted text is byte-identical, and the ledger
            // hash it is checked against has to be the one recorded for the file that is there now.
            if want.contentHash == entry.contentHash && want.title == entry.title
                && want.sourceContentHash == entry.sourceContentHash
                && want.capturedManual == entry.capturedManual && want.capturedBinding == entry.capturedBinding {
                plan.unchanged.append(entry)
            } else {
                plan.toForget.append(entry)
                plan.toIngest.append(want)
            }
        }
        let known = Set(current.entries.map(\.file))
        for want in desired where !known.contains(want.file) {
            plan.toIngest.append(want)
        }
        return plan
    }

    // MARK: - Rows the ledger does not list (Plan NY P4 item 5)

    /// The stored documents of a vault's manual namespace that the ledger does not list: what a
    /// sync that could not read its ledger, an ingest killed before its entry was written, or an
    /// uninstall that had no store to clear leaves behind. Retrieval searches the whole namespace
    /// and never asks the ledger, so such a row would answer. Pure over ids.
    static func unlisted(storedIds: [String], ledger: VaultDocumentLedger) -> [String] {
        let listed = Set(ledger.entries.map(\.documentId))
        return storedIds.filter { !listed.contains($0) }
    }

    /// Entries whose printed revision has not been read: written before it was read at import.
    var entriesMissingPrintedRevision: [Entry] { entries.filter(\.needsPrintedRevisionRead) }

    static func hash(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
