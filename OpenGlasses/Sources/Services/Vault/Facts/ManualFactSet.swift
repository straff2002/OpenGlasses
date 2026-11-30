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
    init(vaultName: String, files: [(filename: String, contents: String)], template: TradeTemplate,
         vaultWords: VaultFactWords? = nil, companyWords: VaultFactWords? = nil) {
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
        facts = FactReader(vocabulary: vocabulary, models: models)
            .facts(in: sources, parts: core.flatMap { VaultPartsIndex.parts(in: $0.contents, file: $0.filename) })
    }

    /// What a core file's tables go by beside a stored manual's document id.
    static func documentID(file: String) -> String { "vault-core:\(file)" }
}
