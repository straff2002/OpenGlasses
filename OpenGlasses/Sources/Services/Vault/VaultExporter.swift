import Foundation

/// Inverse of `VaultImporter`: packages a vault's *effective* content into a folder laid out exactly
/// like an import source — `manifest.json` + the listed markdown files + an optional `procedures/`
/// directory.
///
/// Files are read through `VaultStore`, which merges the user overlay over any bundled baseline, so
/// the export captures the technician's edits rather than just the shipped files.
///
/// **Manuals are left out, deliberately** (Plan FS, owner decision 2026-09-21). Manuals never leave
/// the phone through the app: not the extracted text, not the manufacturer's original beside it —
/// and, because both are derived from those, neither the figures rendered from a page nor the
/// recognition checkpoints, which never lived in an export folder anyway. What the export carries
/// instead is the *claim*: the manifest still lists every manual the vault needs and marks them
/// `documents_included: false`, so importing that folder somewhere else stops and names the files
/// to supply rather than installing a vault that says it has manuals it has not got. This is the
/// one vault-export implementation in the app; a pack-installed vault is not exportable at all.
///
/// **Team learnings travel with it** (Plan FP P3): `learnings/team-learnings.json` holds the
/// vault's approved entries — live and retracted — as a `decisions` bundle, the same unsigned,
/// structurally validated file a reviewer sends by email. The importer stages it; nothing in it is
/// used until someone accepts it entry by entry. It is left out under HIPAA mode, without the
/// team-learnings capability, and when the vault has none. A pack vault is never exportable, so
/// its learnings move only by bundle.
///
/// **Licensing:** exporting the baseline of a *paid bundled* vault (refrigeration, IT, health) would
/// bypass the per-pack IAP gate. Export is therefore restricted to user-imported/authored vaults and
/// free vaults — see `isExportable`. (Aligns with the agent-mode / gateway gating convention.)
@MainActor
enum VaultExporter {

    enum ExportError: LocalizedError {
        case unknownVault(String)
        case notExportable(String)
        case ioError(String)

        var errorDescription: String? {
            switch self {
            case .unknownVault(let id): return String(localized: "No vault found with id \(id).")
            case .notExportable(let name): return String(localized: "“\(name)” is paid content and can't be exported.")
            case .ioError(let message): return String(localized: "Export failed: \(message)")
            }
        }
    }

    /// A vault may be exported when it's user-imported (lives in the import registry) or free
    /// (no IAP gate). Paid bundled baselines are deliberately excluded for licensing.
    static func isExportable(_ manifest: VaultManifest) -> Bool {
        // A purchased pack lives in the registry like a customer folder but is paid content;
        // exporting it would hand the pack to anyone (Plan EG).
        if manifest.isPersonalLibrary || VaultImporter.installedPack(for: manifest.id) != nil { return false }
        let isUserImported = VaultImporter.installedManifests().contains { $0.id == manifest.id }
        let isFree = manifest.gating.iap == nil
        return isUserImported || isFree
    }

    /// Build an export folder in a temp directory and return its URL. Hand the URL to a share sheet
    /// (`ShareSheet`) or `fileExporter`; the format equals the import format so the importer consumes
    /// it directly.
    /// Where an export keeps its learnings, relative to the folder.
    nonisolated static let learningsDirectory = "learnings"
    nonisolated static let learningsFile = "team-learnings.json"

    @discardableResult
    static func export(id: String,
                       learnings: @MainActor (String) -> LearningBundle? = { LearningBundleOutbox.shared.vaultExport(vaultId: $0) }) throws -> URL {
        guard let manifest = VaultRegistry.shared.manifest(id: id) else {
            throw ExportError.unknownVault(id)
        }
        guard isExportable(manifest) else {
            throw ExportError.notExportable(manifest.name)
        }

        let store = VaultRegistry.shared.store(for: manifest)
        let fm = FileManager.default
        let root = fm.temporaryDirectory
            .appendingPathComponent("VaultExport-\(UUID().uuidString.prefix(8))", isDirectory: true)
            .appendingPathComponent("\(manifest.id)-vault", isDirectory: true)

        do {
            try? fm.removeItem(at: root)
            try fm.createDirectory(at: root, withIntermediateDirectories: true)

            // manifest.json — same shape the importer/validator expects, with the manuals listed
            // as required and marked not included, and (Plan LW) the manuals it was written
            // against, by the key its index rows cite.
            let expects = VaultExpects.expects(for: manifest.documents,
                                               ledgerHashes: VaultExpects.ledgerHashes(VaultImporter.documentLedger(for: manifest.id)))
            let manifestData = try manifestJSON(manifest.markingDocumentsNotIncluded(), expects: expects)
            try manifestData.write(to: root.appendingPathComponent("manifest.json"), options: .atomic)

            // Markdown files — merged overlay-over-bundle so a tech's edits are captured.
            for filename in manifest.files {
                let contents = store.read(filename) ?? ""
                try contents.write(to: root.appendingPathComponent(filename), atomically: true, encoding: .utf8)
            }

            // Reference documents are **not** copied. See the type comment: the manifest above
            // carries the list and the not-included marker, and nothing else about a manual —
            // text, original PDF, or anything rendered from them — is written here.

            // learnings/ — the vault's approved team learnings, as an unsigned decisions bundle.
            if let bundle = learnings(manifest.id) {
                let dir = root.appendingPathComponent(learningsDirectory, isDirectory: true)
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                try bundle.encoded().write(to: dir.appendingPathComponent(learningsFile), options: .atomic)
            }

            // sites/ — the site documents (Plan HV), from the baseline: they have no overlay. They
            // can identify a customer's premises, which is why a pack refuses them and the guide
            // says what not to write; an export of a vault that has them carries them.
            for path in manifest.siteFiles {
                guard let source = store.bundleRoot?.appendingPathComponent(path),
                      fm.fileExists(atPath: source.path) else { continue }
                let dest = root.appendingPathComponent(path)
                try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fm.copyItem(at: source, to: dest)
            }

            // The fact words (Plan MV P1), from the baseline: they have no overlay. Words only, never
            // a value from a manual. A company's are in its layer, which an export doesn't carry.
            if let facts = manifest.factsFile, let source = store.bundleRoot?.appendingPathComponent(facts),
               VaultFactWords.isReadableFile(source) {
                let dest = root.appendingPathComponent(facts)
                if !fm.fileExists(atPath: dest.path) { try fm.copyItem(at: source, to: dest) }
            }

            // procedures/ — the bundle's files, with each one the overlay holds in its place (the
            // overlay wins file by file, as `ProcedureLibrary` reads them). An edited procedure
            // (Plan MN P3) is one file in the overlay; the vault's other procedures stay in the export.
            if let dir = manifest.proceduresDir {
                let dest = root.appendingPathComponent(dir, isDirectory: true)
                let sources = [store.bundleRoot?.appendingPathComponent(dir, isDirectory: true),
                               store.overlayRoot.appendingPathComponent(dir, isDirectory: true)].compactMap { $0 }
                for source in sources where fm.fileExists(atPath: source.path) {
                    let names = try fm.contentsOfDirectory(atPath: source.path).filter { !$0.hasPrefix(".") }
                    guard !names.isEmpty else { continue }
                    try fm.createDirectory(at: dest, withIntermediateDirectories: true)
                    for name in names {
                        let target = dest.appendingPathComponent(name)
                        if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
                        try fm.copyItem(at: source.appendingPathComponent(name), to: target)
                    }
                }
            }
        } catch {
            try? fm.removeItem(at: root.deletingLastPathComponent())
            throw ExportError.ioError(error.localizedDescription)
        }
        return root
    }

    /// The export's `manifest.json`: the manifest as it has always been written, plus `expects`
    /// (Plan LW §7, `VaultExpects`) when the vault has manuals. With none, these are exactly the bytes
    /// an export wrote before `expects` existed.
    nonisolated static func manifestJSON(_ manifest: VaultManifest,
                                         expects: [CompanyVaultCatalog.ExpectedManual]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard !expects.isEmpty else { return try encoder.encode(manifest) }
        return try encoder.encode(ExportedVaultManifest(manifest: manifest, expects: expects))
    }
}

/// The manifest's own keys, then `expects` in the same object. The app's `VaultManifest` does not
/// read `expects` (an import ignores it, and the next export works it out again from the same file
/// names); the portal does.
private struct ExportedVaultManifest: Encodable {
    let manifest: VaultManifest
    let expects: [CompanyVaultCatalog.ExpectedManual]

    private enum CodingKeys: String, CodingKey { case expects }

    func encode(to encoder: Encoder) throws {
        try manifest.encode(to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(expects, forKey: .expects)
    }
}
