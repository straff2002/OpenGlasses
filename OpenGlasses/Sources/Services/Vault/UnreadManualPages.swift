import Foundation

/// The pages of a scanned manual its import could not read (Plan MA P7): what the app says about
/// them, and reading them again.
///
/// Recognition can fail on a page without saying anything about the page, and a whole run of pages
/// can fail together. The import finishes with what it read, and the ledger keeps the pages it did
/// not (`VaultDocumentLedger.Entry.unreadPages`), because nothing else would look at them again: the
/// file has not changed, so a sync leaves the manual alone.
///
/// The wording and the decision are pure; `readAgain` is the one part that touches the vault.
enum UnreadManualPages {

    // MARK: - Wording

    /// How many pages and ranges a warning names before it counts the rest.
    static let namedItems = 6

    /// "PDF pages 4, 17 and 20–23 couldn't be read, so answers won't use them."
    static func warning(_ pages: [Int], locale: Locale = .current) -> String {
        if pages.count == 1 {
            return String(localized: "PDF page \(String(pages[0])) couldn't be read, so answers won't use it.",
                          comment: "Under a manual. The number is the page's place in the PDF file")
        }
        let list = items(pages).formatted(.list(type: .and).locale(locale))
        return String(localized: "PDF pages \(list) couldn't be read, so answers won't use them.",
                      comment: "Under a manual. A list of pages and ranges by their place in the PDF file: 4, 17 and 20–23")
    }

    /// `pages` as a reader writes them: three or more in a row as a range, and past `namedItems` the
    /// rest as a count.
    static func items(_ pages: [Int]) -> [String] {
        var runs: [ClosedRange<Int>] = []
        for page in Set(pages).sorted() {
            if let last = runs.last, last.upperBound + 1 == page {
                runs[runs.count - 1] = last.lowerBound...page
            } else {
                runs.append(page...page)
            }
        }
        let parts: [(text: String, pages: Int)] = runs.flatMap { run in
            run.count > 2 ? [(text: "\(run.lowerBound)–\(run.upperBound)", pages: run.count)]
                : run.map { (text: String($0), pages: 1) }
        }
        guard parts.count > namedItems else { return parts.map(\.text) }
        let rest = parts.dropFirst(namedItems).reduce(0) { $0 + $1.pages }
        return parts.prefix(namedItems).map(\.text)
            + [String(localized: "\(rest) more", comment: "Ends a list of page numbers too long to name in full: 1, 3, 5 and 12 more")]
    }

    /// What a finished index run adds when manuals in it have unread pages, or nil when none has.
    static func runNote(_ entries: [VaultDocumentLedger.Entry], locale: Locale = .current) -> String? {
        let unread = entries.filter { $0.unreadPages != nil }
        guard let first = unread.first, let pages = first.unreadPages else { return nil }
        if unread.count == 1 {
            return String(localized: "“\(first.title)” isn't complete. \(warning(pages, locale: locale))",
                          comment: "After indexing. A manual's title, then the sentence naming its unread pages")
        }
        return String(localized: "\(unread.count) manuals have pages that couldn't be read, so answers won't use those pages.")
    }

    // MARK: - What a second reading came to

    enum Outcome: Equatable {
        case allRead
        /// Some were read; these PDF pages still could not be.
        case someRead(left: [Int])
        /// Nothing more was read, and nothing was changed.
        case nothingRead

        /// `before` are the pages the ledger listed, `after` those this reading could not read. A
        /// reading that lost a page the index has is not an improvement, whatever else it read.
        static func decide(before: [Int], after: [Int]) -> Outcome {
            guard Set(after).isStrictSubset(of: before) else { return .nothingRead }
            return after.isEmpty ? .allRead : .someRead(left: after)
        }

        func message(title: String, locale: Locale = .current) -> String {
            switch self {
            case .allRead:
                return String(localized: "Every page of “\(title)” has now been read.")
            case .someRead(let left):
                return String(localized: "More of “\(title)” has been read. \(warning(left, locale: locale))",
                              comment: "A manual's title, then the sentence naming the pages still unread")
            case .nothingRead:
                return String(localized: "Nothing more of “\(title)” could be read, so nothing was changed. Closing the app and opening it again may help.")
            }
        }
    }

    enum Failure: LocalizedError, Equatable {
        case fileChanged
        case notSaved

        var errorDescription: String? {
            switch self {
            case .fileChanged:
                return String(localized: "This manual's file has changed since it was indexed, so its pages weren't read again. Index the manual again instead.")
            case .notSaved:
                return String(localized: "The pages were read but couldn't be added to the manual. Nothing was changed. Try again.")
            }
        }
    }

    // MARK: - Reading them again

    /// Whether a manual's unread pages can be read again here. A photographed manual's text is the
    /// one its reviewer approved, so it is never read over.
    static func canReadAgain(_ entry: VaultDocumentLedger.Entry?) -> Bool {
        entry?.unreadPages != nil && entry?.capturedManual == nil
    }

    /// Read one manual's unread pages again and put what was read into the manual where it stands:
    /// the same document id, so its citations, checked tables and pin still name it.
    ///
    /// The other pages come from the pages the import kept (`OCRCheckpoint`), and the text goes
    /// through the import's own extraction, so the manual is indexed as if it had all been read the
    /// first time. The store and the ledger are written only once there is more to write
    /// (`Outcome.decide`); a page read here is kept even when the write then fails.
    ///
    /// Runs under the vault's operation lock and behind the entitlement `syncDocuments` asks for.
    @MainActor
    static func readAgain(manifest: VaultManifest, file: String, into store: DocumentStore,
                          baseline: URL? = nil, ledgerDirectory: URL? = nil,
                          scanReader: ScannedPageReader? = VaultImporter.defaultScanReader,
                          renderPolicy: ScanRenderPolicy = ScanRenderPolicy(),
                          progress: VaultImporter.DocumentProgress? = nil,
                          recognitionProgress: VaultImporter.RecognitionProgress? = nil) async throws -> Outcome {
        guard FieldAssistEntitlement.shared.has(manifest.isPersonalLibrary ? .personalManuals : .ownVaults) else {
            throw VaultImporter.ImportError.notEntitled
        }
        return try await VaultOperationLock.withLock(manifest.id) {
            let installed = baseline == nil && ledgerDirectory == nil
            // As a sync does: an interrupted removal is finished first, and the manifest is the one
            // installed now, not the one this call was queued with.
            if installed { VaultManualRemoval.recoverLocked(vaultId: manifest.id, documentStore: store) }
            let manifest = (installed ? VaultImporter.installedManifest(id: manifest.id) : nil) ?? manifest
            let root = baseline ?? VaultImporter.baselineDirectory(for: manifest.id)
            let directory = ledgerDirectory ?? VaultImporter.overlayDirectory(for: manifest.id)
            guard let document = manifest.documents.first(where: { $0.file == file }),
                  let entry = VaultDocumentLedger.load(from: directory).entries.first(where: { $0.file == file }),
                  entry.capturedManual == nil, let scanReader else { return .nothingRead }
            // Already read, by a press this one queued behind.
            guard let before = entry.unreadPages else { return .allRead }

            let url = root.appendingPathComponent(manifest.documentRelativePath(document))
            let original = manifest.documentSourceRelativePath(document).map { root.appendingPathComponent($0) }
            let unchanged = await Task.detached(priority: .utility) {
                (try? Data(contentsOf: url)).map(VaultDocumentLedger.hash(of:)) == entry.contentHash
                    && original.flatMap { try? Data(contentsOf: $0) }.map(VaultDocumentLedger.hash(of:)) == entry.sourceContentHash
            }.value
            guard unchanged else { throw Failure.fileChanged }

            // Progress counts the pages being read, not the kept ones the extraction passes over.
            let kept = OCRCheckpoint.load(from: directory, contentHash: entry.contentHash)
            let missing = Set(before.map { $0 - 1 }).subtracting(kept.pages.keys)
            let needed = missing.union(kept.pages.keys).sorted()
            recognitionProgress?(entry.title, 0, missing.count)
            let extracted = try await VaultDocumentExtractor.extract(
                from: document.personalReadingCopy == true ? original ?? url : url,
                reader: document.personalCapture == true ? PersonalManualPageReader(reader: scanReader) : scanReader,
                policy: renderPolicy,
                checkpoint: (load: { kept }, save: { try $0.save(to: directory) }),
                progress: { done, _ in
                    recognitionProgress?(entry.title, needed.prefix(done).filter(missing.contains).count, missing.count)
                })
            VaultDocumentExtractor.logUnreadPages(extracted)
            let outcome = Outcome.decide(before: before, after: extracted.unreadPages)
            guard outcome != .nothingRead else { return outcome }

            guard let chunkCount = await store.replaceText(
                documentId: entry.documentId, text: extracted.indexedText,
                sourceType: VaultImporter.sourceType(of: extracted), pageLabels: extracted.pageLabels,
                progress: { done, total in progress?(entry.title, done, total) }) else { throw Failure.notSaved }

            // What the import derives from the text, on the entry as it is: every other field stays.
            var ledger = VaultDocumentLedger.load(from: directory)
            guard let index = ledger.entries.firstIndex(where: { $0.documentId == entry.documentId }) else { throw Failure.notSaved }
            ledger.entries[index].chunkCount = chunkCount
            ledger.entries[index].ocrPages = extracted.ocrPages
            ledger.entries[index].lowConfidencePages = extracted.lowConfidencePages
            ledger.entries[index].structuredHeadings = extracted.structuredHeadings
            ledger.entries[index].diagramPages = extracted.diagramPages
            ledger.entries[index].setUnreadPages(extracted.unreadPages)
            (ledger.entries[index].printedRevision, ledger.entries[index].printedRevisionReadByChunks) =
                VaultImporter.printedRevision(of: extracted, chunks: { store.chunkTexts(documentId: entry.documentId) })
            try ledger.save(to: directory)
            return outcome
        }
    }
}
