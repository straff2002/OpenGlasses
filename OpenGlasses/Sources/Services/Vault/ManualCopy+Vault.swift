import Foundation

// Kept apart from `ManualWork.swift` on purpose, as `VaultManifest+Editions.swift` is: the
// retrieval-eval runner compiles `ManualWork.swift` without the manifest or the ledger.
extension ManualCopy {
    /// A vault's indexed manuals as copies: each manifest document with a ledger entry, keyed by
    /// its stored document id and titled as it is stored (the title its citations carry).
    static func copies(manifest: VaultManifest, ledger: VaultDocumentLedger) -> [ManualCopy] {
        manifest.documents.compactMap { document in
            guard let entry = ledger.entries.first(where: { $0.file == document.file }) else { return nil }
            return ManualCopy(id: entry.documentId, title: entry.title, kind: document.kind, edition: document.edition,
                              printed: entry.printedRevision, contentHash: entry.contentHash,
                              pinned: document.pinned == true)
        }
    }
}

extension FieldSessionService {
    /// The editions a vault's lookups are filtered by (Plan IV P2): read off the manifest's titles,
    /// or, with `Config.manualRevisionsEnabled` (Plan NY P4), its indexed copies keyed by document
    /// id, ordered by the manifest's edition, the printed revision or the title's year, with a
    /// company's pin and duplicates. One reader for the session, the tools and the vault check.
    static func documentEditions(of manifest: VaultManifest) -> DocumentEditions {
        guard Config.manualRevisionsEnabled else { return DocumentEditions(documents: manifest.documents) }
        return DocumentEditions(copies: ManualCopy.copies(manifest: manifest,
                                                          ledger: VaultImporter.documentLedger(for: manifest.id)))
    }
}
