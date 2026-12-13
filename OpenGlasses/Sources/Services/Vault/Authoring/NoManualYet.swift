import Foundation

/// Plan NN §5: what is said about a vault made on this phone while it has no manual.
///
/// A starter holds general safety reminders and empty files, so nothing in it can answer about one
/// model. The built-in, company and pack vaults are not covered: their core files are their content.
enum NoManualYet {

    @MainActor
    static func applies(to manifest: VaultManifest) -> Bool {
        !manifest.hasDocuments && VaultAuthoring.isOwned(manifest.id)
            && VaultAuthoringRecord.load(vaultId: manifest.id) != nil
    }

    /// English, like every prompt and tool result.
    static func sentence(vaultName: String) -> String {
        "The \(vaultName) vault has no manual for this equipment. Add one to get answers about it."
    }

    static func promptNote(vaultName: String) -> String {
        """
        NO MANUAL YET: this vault has no manuals. For a question about a particular model, unit or \
        fault code, answer only: "\(sentence(vaultName: vaultName))" Never give a figure, rating, \
        setting, refrigerant value, fault-code meaning or model-specific procedure from memory. A row \
        the technician wrote in the vault's own files may be given, citing that file. General safety \
        in safety.md still applies; always call it general.
        """
    }

    /// What a manual search answers in place of passages.
    static func lookupAnswer(vaultName: String) -> String {
        sentence(vaultName: vaultName)
            + " Say that and nothing more about the model: give no figure, setting or fault-code meaning from memory."
            + " A row in the vault's own files may be given, citing that file."
    }
}
