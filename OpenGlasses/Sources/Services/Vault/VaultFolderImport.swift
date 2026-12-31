import Foundation

/// Importing a vault folder, as Settings › Tools & Skills › Custom Vaults › "Import Vault Folder…"
/// does it: the importer's validation and install under the vault's lock, the registry reloaded,
/// approved team learnings put back into the vault's namespace, and any learnings bundle the folder
/// carries staged (never applied) for acceptance. The screen shows what this returns and starts the
/// index (`VaultIndexingMonitor.sync`) when `needsSync`; the developer's retrieval run
/// (`RetrievalPhoneRun`) imports its staged folders through here too, so both take one path.
@MainActor
enum VaultFolderImport {

    struct Outcome {
        let report: VaultImporter.InstallReport
        /// What the learnings intake said about a bundle the folder carried, if it carried one.
        let learningsNote: String?
        /// The install needs its manuals indexed (`VaultImporter.needsDocumentSync`).
        let needsSync: Bool
    }

    /// Validates and installs the folder at `url`. The caller keeps the folder unchanged (and, for
    /// a picked folder, its security scope open) until this returns. Throws the importer's errors.
    static func importFolder(at url: URL) async throws -> Outcome {
        // Checked off the main thread (a folder of long manuals takes minutes), under the vault's
        // lock so nothing else changes that vault before the install replaces it.
        let report = try await VaultImporter.installReportingOffMainLocked(from: url)
        VaultRegistry.shared.reloadUserManifests()
        // Team learnings already approved for this vault come back into its namespace, and any the
        // folder carries are staged — never applied — for acceptance (Plan FP P3).
        LearningReviewService.shared.republish()
        var learningsNote: String?
        if let learnings = VaultImporter.learningsBundleData(in: url) {
            LearningBundleIntake.shared.receive(learnings, fileName: VaultExporter.learningsFile)
            learningsNote = LearningBundleIntake.shared.lastMessage
        }
        // Not `hasDocuments`: a manifest re-imported with its manuals removed still has to
        // reconcile what the previous import indexed, or those passages stay retrievable.
        return Outcome(report: report, learningsNote: learningsNote,
                       needsSync: VaultImporter.needsDocumentSync(manifest: report.manifest))
    }
}
