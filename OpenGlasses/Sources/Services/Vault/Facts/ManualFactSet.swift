import Foundation

/// The facts in a vault's core files, with the words and the models they were read by (Plan MV P0).
/// Pure over the merged core's text, as `VaultModelIndex` and `VaultPartsIndex` are. Nothing in the
/// app builds one yet.
struct ManualFactSet: Equatable {

    let vocabulary: FactVocabulary
    let models: FactModelList
    let facts: [ManualFact]

    var resolver: FactResolver { FactResolver(facts: facts, vocabulary: vocabulary, models: models) }

    /// `files` are the core files as the prompt would read them, any company layer's included. The
    /// checks of photographed tables and the rule chains are files for the app, not the manual's
    /// tables, and are left out.
    ///
    /// `manualTables` are the tables stored for the vault's imported manuals (Plan MV P2), read by
    /// the same reader, words and models as the core's. Their facts come after the core's, so a
    /// vault with none has exactly the facts it had.
    init(vaultName: String, files: [(filename: String, contents: String)], template: TradeTemplate,
         vaultWords: VaultFactWords? = nil, companyWords: VaultFactWords? = nil,
         manualTables: [TableLookup.Source] = []) {
        let core = files.filter { !VaultChains.isChainsFile($0.filename) && !TableChecksFile.isChecksFile($0.filename) }
        var vocabulary = FactVocabulary(template: template, vault: vaultWords, company: companyWords)
        vocabulary.learnAbbreviations(from: core.map(\.contents))
        let models = FactModelList(index: VaultModelIndex(vaultName: vaultName, files: core))
        let sources = core.flatMap { file in
            CoreTableReader.tables(in: file.contents, file: file.filename).map {
                TableLookup.Source(documentId: Self.documentID(file: file.filename), documentName: file.filename, table: $0)
            }
        }
        self.vocabulary = vocabulary
        self.models = models
        let parts = core.flatMap { VaultPartsIndex.parts(in: $0.contents, file: $0.filename) }
        // A stored manual's id can't be taken for a core file's.
        let manuals = manualTables.filter { !Self.isCore(document: $0.documentId) }
        // The vault's annotations, and its company layer's, which add and never change one (Plan MV P2).
        let reader = FactReader(vocabulary: vocabulary, models: models, annotations: vaultWords?.annotations ?? [],
                                companyAnnotations: companyWords?.annotations ?? [])
        facts = reader.facts(in: sources + manuals, parts: parts)
    }

    private static let corePrefix = "vault-core:"

    /// What a core file's tables go by beside a stored manual's document id.
    static func documentID(file: String) -> String { corePrefix + file }

    /// Whether a fact's document is one of the vault's own files rather than an imported manual.
    static func isCore(document: String) -> Bool { document.hasPrefix(corePrefix) }
}
