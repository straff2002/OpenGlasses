import Foundation

/// The developer's retrieval run on the phone (Plan NY P2): does the manual-query rewrite find the
/// right pages more often, measured with the search a Direct Field Assist turn makes?
///
/// **Off unless `Config.retrievalPhoneRunEnabled`**, which has no setting in the app and is set for
/// one launch by the launch argument `-retrievalPhoneRunEnabled '<true/>'`. With it off nothing is
/// read, written or started. With it on, once after launch:
///
/// 1. Vault folders staged in `Documents/retrieval-phone-run/vaults/` are imported the way Custom
///    Vaults › "Import Vault Folder…" imports one (`VaultFolderImport`), one already installed is
///    left as it is, the staged copy is deleted either way once the vault is installed, and the new
///    vaults are indexed as the screen indexes them (`VaultIndexingMonitor.sync`). The run waits for
///    every vault its questions name to finish indexing, at most `indexingWait`.
/// 2. Each line of `questions.jsonl` (`{"id", "q", "vault"}`) is searched twice, one question at a
///    time, through the per-turn block's own search (`FieldSessionService.turnManualEvidence`,
///    bounded by the block's budget): as said, and as the active cloud model rewrites it, asked the
///    way the turn's step asks (`ManualQueryRewriteStep.ask`: the same prompt, `completeStateless`,
///    the same 2.5 s bound and the same guard).
/// 3. One line per question goes to `results.jsonl`, written as it finishes: the documents, pages
///    and section of the passages that would be sent, in order, whether the gate refused, how the
///    rewrite went and how long it took, and the model the vault's index is served by. **Never the
///    question, the rewrite or a passage's words.** Then `{"done": true, "count": n}`.
///
/// Nothing it does speaks, notifies, touches a conversation, starts a job or sends anything but the
/// rewrite request to the active cloud model. It logs nothing. A run refuses to start while a job
/// is open, because the open job's unit and vault would shape the search.
enum RetrievalPhoneRun {

    // MARK: - Files

    static let folderName = "retrieval-phone-run"
    static let questionsFile = "questions.jsonl"
    static let resultsFile = "results.jsonl"
    static let stagedVaultsFolder = "vaults"

    /// `Documents/retrieval-phone-run`, where `devicectl … --domain-type appDataContainer` puts
    /// the questions and the staged vault folders.
    static var folder: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(folderName, isDirectory: true)
    }

    /// Everything the run reads and writes: the questions, the results and any staged vault folders.
    /// The data registry's delete (`SensitiveStore.retrievalPhoneRun`); an organisation's content
    /// erase calls it too, since the results name the organisation's manuals.
    static func removeAll(in folder: URL = folder) {
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: - The questions

    struct Question: Decodable, Equatable {
        let id: String
        let q: String
        let vault: String
    }

    enum InputLine: Equatable {
        case question(Question)
        /// A line that is not a question: its 1-based line number.
        case malformed(line: Int)
    }

    /// The lines of `questions.jsonl`, blank lines skipped.
    static func parseQuestions(_ text: String) -> [InputLine] {
        var lines: [InputLine] = []
        for (index, raw) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            if let question = try? JSONDecoder().decode(Question.self, from: Data(line.utf8)),
               !question.id.isEmpty, !question.q.trimmingCharacters(in: .whitespaces).isEmpty {
                lines.append(.question(question))
            } else {
                lines.append(.malformed(line: index + 1))
            }
        }
        return lines
    }

    // MARK: - The results

    /// One passage that would be sent: where it is from, never what it says.
    struct SentPassage: Encodable, Equatable {
        /// The document's title as the vault's manifest gives it; nil for a team learning.
        let document: String?
        /// The physical pages the passage sits on, its own page first.
        let pages: [Int]
        /// The section label as its citation carries it ("§3.2 Priming"), or nil.
        let section: String?
        /// `manual`, `capturedManual` or `teamLearning`.
        let source: String

        private enum CodingKeys: String, CodingKey { case document, pages, section, source }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(document, forKey: .document)
            try container.encode(pages, forKey: .pages)
            try container.encode(section, forKey: .section)
            try container.encode(source, forKey: .source)
        }

        init(document: String?, pages: [Int], section: String?, source: String) {
            self.document = document
            self.pages = pages
            self.section = section
            self.source = source
        }

        init(_ passage: VaultRetriever.Passage) {
            let isManual = passage.source == .manual || passage.source == .capturedManual
            var pages: [Int] = []
            for page in [passage.page].compactMap({ $0 }) + passage.pageBreaks.map(\.page) where !pages.contains(page) {
                pages.append(page)
            }
            self.init(document: isManual ? passage.documentName : nil, pages: pages,
                      section: Self.citedSection(of: passage), source: passage.source.rawValue)
        }

        /// The "§…" part of `passage.citation`: its section, which the citation names only for prose
        /// (a table row, chart or drawing is named by its figure instead).
        static func citedSection(of passage: VaultRetriever.Passage) -> String? {
            guard passage.kind != .tableRow, passage.kind != .chart, passage.kind != .diagram,
                  let section = passage.section, !section.isEmpty else { return nil }
            return "§" + section
        }
    }

    /// What one search would send.
    struct Searched: Equatable {
        let sent: [SentPassage]
        /// The evidence gate refused, or the words were about another machine: nothing to answer from.
        let refused: Bool
    }

    /// One arm of a question.
    struct Arm: Encodable, Equatable {
        var sent: [SentPassage]?
        var refused: Bool?
        /// `model` when the active model is not a cloud model the turn's step would ask.
        var error: String?
        /// The rewrite arm only: `used`, `rejected`, `timed-out`, `failed` or `ineligible`.
        var rewriteOutcome: String?
        var rewriteMs: Int?
        var embeddingModel: String?
    }

    struct QuestionResult: Encodable, Equatable {
        let id: String
        /// `vault` (not installed), `locked`, `manuals` (nothing indexed to search), `indexing`
        /// (still indexing when the wait ran out) or `parse` (not a question line).
        var error: String?
        var asSaid: Arm?
        var rewrite: Arm?
        /// The rewrite and the words searched both and merged by rank; set only when the rewrite
        /// was used (otherwise both searches are the words, and it equals `asSaid`).
        var merged: Arm?
    }

    struct ImportResult: Encodable, Equatable {
        let vault: String
        /// `installed`, `already` or `failed`.
        let `import`: String
        var error: String?
    }

    struct Done: Encodable, Equatable {
        var done = true
        let count: Int
    }

    struct RunError: Encodable, Equatable {
        let error: String
    }

    /// One JSON line, keys sorted, ending in a newline.
    static func line<T: Encodable>(_ value: T) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var data = (try? encoder.encode(value)) ?? Data("{}".utf8)
        data.append(0x0A)
        return data
    }

    // MARK: - The two arms

    /// A vault the questions can be searched in.
    struct Vault {
        let embeddingModel: String
        /// The turn's search: the words, a rewrite to put to the guard (nil: as said), and whether
        /// to search the words beside a used rewrite and merge the two (`manualQueryRewriteMerge`).
        let search: @MainActor (_ turn: String, _ rewrite: String?, _ merge: Bool) -> Searched
    }

    enum VaultLookup {
        case found(Vault)
        /// A `QuestionResult.error` token.
        case unavailable(String)
    }

    @MainActor
    struct Seams {
        var vault: (String) -> VaultLookup
        /// Whether the turn's step would ask the active model (a cloud model, reached as itself).
        var modelAsked: () -> Bool
        var ask: (String, String) async throws -> String
        var timeout: Duration = ManualQueryRewriteStep.timeout
    }

    /// Both arms of one question, the rewrite asked as the turn's step asks it.
    @MainActor
    static func run(_ question: Question, seams: Seams) async -> QuestionResult {
        let vault: Vault
        switch seams.vault(question.vault) {
        case .unavailable(let error):
            return QuestionResult(id: question.id, error: error)
        case .found(let found):
            vault = found
        }
        let asSaid = vault.search(question.q, nil, false)
        var rewrite = Arm(embeddingModel: vault.embeddingModel)
        var merged: Arm?
        // The words the step would send: the turn without its job references, when worth a call.
        let words = ManualTurnScope.removingJobReferences(from: question.q.trimmingCharacters(in: .whitespacesAndNewlines))
        if !ManualQueryRewrite.eligible(turn: words) {
            // The step makes no call, and the turn is searched as said.
            rewrite.sent = asSaid.sent
            rewrite.refused = asSaid.refused
            rewrite.rewriteOutcome = "ineligible"
        } else if !seams.modelAsked() {
            rewrite.error = "model"
        } else {
            let asked = await ManualQueryRewriteStep.ask(words: words, timeout: seams.timeout, seams.ask)
            let searched = vault.search(question.q, asked.standIn, false)
            if asked.standIn != nil {
                let both = vault.search(question.q, asked.standIn, true)
                merged = Arm(sent: both.sent, refused: both.refused, embeddingModel: vault.embeddingModel)
            }
            rewrite.sent = searched.sent
            rewrite.refused = searched.refused
            rewrite.rewriteOutcome = asked.note.outcome.rawValue
            rewrite.rewriteMs = asked.note.milliseconds
        }
        return QuestionResult(id: question.id,
                              asSaid: Arm(sent: asSaid.sent, refused: asSaid.refused,
                                          embeddingModel: vault.embeddingModel),
                              rewrite: rewrite, merged: merged)
    }

    /// Every line, one at a time, each written as it finishes; then the done line. Returns the
    /// number of question lines written.
    @MainActor
    @discardableResult
    static func runAll(_ lines: [InputLine], seams: Seams, unindexed: Set<String> = [],
                       write: (Data) -> Void) async -> Int {
        var count = 0
        for input in lines {
            switch input {
            case .malformed(let number):
                write(line(QuestionResult(id: "line-\(number)", error: "parse")))
            case .question(let question):
                if unindexed.contains(question.vault) {
                    write(line(QuestionResult(id: question.id, error: "indexing")))
                } else {
                    write(line(await run(question, seams: seams)))
                }
            }
            count += 1
        }
        write(line(Done(count: count)))
        return count
    }

    // MARK: - The production search

    /// The per-turn block's search over `store`, as `manualPassagesContext` makes it, without its
    /// side effects: `turnManualEvidence`, bounded by the block's budget.
    @MainActor
    static func turnSearch(service: FieldSessionService, store: VaultStore) -> (String, String?, Bool) -> Searched {
        { turn, rewrite, merge in
            let evidence = service.turnManualEvidence(turn: turn.trimmingCharacters(in: .whitespacesAndNewlines),
                                                      store: store, rewrite: rewrite, mergeWithWords: merge)
            let sent = VaultRetriever.boundedOutcome(evidence.outcome,
                                                     characterLimit: VaultRetriever.promptBlockCharacterLimit).outcome
            return Searched(sent: sent.passages.map(SentPassage.init), refused: !sent.answers)
        }
    }

    /// An installed vault by id, else by name (exactly one, ignoring case), behind the same gates
    /// the per-turn block stands behind: unlocked, with something indexed to search.
    @MainActor
    static func lookUpVault(_ name: String, service: FieldSessionService,
                            registry: VaultRegistry = .shared) -> VaultLookup {
        let key = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let manifest = registry.manifest(id: key) ?? {
            let named = registry.allManifests.filter { $0.name.caseInsensitiveCompare(key) == .orderedSame }
            return named.count == 1 ? named[0] : nil
        }()
        guard let manifest else { return .unavailable("vault") }
        guard registry.isUnlocked(manifest) else { return .unavailable("locked") }
        guard let documentStore = service.documentStore else { return .unavailable("manuals") }
        let store = registry.store(for: manifest)
        guard service.retrievableCorpus(store: store, documentStore: documentStore).any else { return .unavailable("manuals") }
        let model = documentStore.servingModelId(namespace: DocumentStore.vaultNamespace(manifest.id))
        return .found(Vault(embeddingModel: model, search: turnSearch(service: service, store: store)))
    }

    // MARK: - Launch

    /// How long the run waits for the vaults it searches to finish indexing.
    static let indexingWait: Duration = .seconds(30 * 60)

    @MainActor private static var started = false

    /// Called once after launch, when the document store and Field Assist are set up. Does
    /// nothing at all unless `Config.retrievalPhoneRunEnabled`.
    @MainActor
    static func startIfEnabled(documentStore: DocumentStore, llm: LLMService) {
        guard Config.retrievalPhoneRunEnabled, !started else { return }
        started = true
        Task { @MainActor in await runFromContainer(documentStore: documentStore, llm: llm) }
    }

    @MainActor
    private static func runFromContainer(documentStore: DocumentStore, llm: LLMService) async {
        let folder = Self.folder
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(questionsFile)),
              let text = String(data: data, encoding: .utf8) else { return }
        guard let results = ResultsFile(url: folder.appendingPathComponent(resultsFile)) else { return }
        let service = FieldSessionService.shared
        guard service.activeSession == nil else {
            results.append(line(RunError(error: "job-open")))
            results.append(line(Done(count: 0)))
            return
        }

        // Staged vault folders, imported as Custom Vaults imports one, then indexed.
        var syncs: [String: SyncState] = [:]
        for staged in stagedVaultFolders(in: folder) {
            let id = VaultImporter.proposedVaultId(in: staged) ?? staged.lastPathComponent
            if VaultImporter.installedManifest(id: id) != nil {
                results.append(line(ImportResult(vault: id, import: "already")))
                try? FileManager.default.removeItem(at: staged)
                continue
            }
            do {
                let imported = try await VaultFolderImport.importFolder(at: staged)
                results.append(line(ImportResult(vault: imported.report.manifest.id, import: "installed")))
                // The installed copy is what is searched; the staged one is not kept beside it.
                try? FileManager.default.removeItem(at: staged)
                if imported.needsSync {
                    let manifest = imported.report.manifest
                    let state = SyncState()
                    syncs[manifest.id] = state
                    Task { @MainActor in
                        state.succeeded = (try? await VaultIndexingMonitor.shared.sync(manifest, into: documentStore)) != nil
                    }
                }
            } catch {
                results.append(line(ImportResult(vault: id, import: "failed", error: importErrorToken(error))))
            }
        }

        let lines = parseQuestions(text)
        let named = Set(lines.compactMap { if case .question(let q) = $0 { return q.vault } else { return nil } })
        let unindexed = await waitForIndexing(named: named, syncs: syncs)

        let seams = Seams(
            vault: { lookUpVault($0, service: service) },
            modelAsked: {
                guard let active = Config.activeModel, !active.smallContextEnabled else { return false }
                return ManualQueryRewriteStep.asksTurnModel(turnModel: active, statelessModel: llm.statelessModel())
            },
            ask: { text, system in try await llm.completeStateless(text, system: system) })
        await runAll(lines, seams: seams, unindexed: unindexed, write: results.append)
    }

    /// The staged vault folders: each directory under `vaults/` with a `manifest.json`.
    private static func stagedVaultFolders(in folder: URL) -> [URL] {
        let root = folder.appendingPathComponent(stagedVaultsFolder, isDirectory: true)
        let entries = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        return entries.filter {
            FileManager.default.fileExists(atPath: $0.appendingPathComponent("manifest.json").path)
        }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// The importer's error as a short case name, never its message (which can carry a path).
    static func importErrorToken(_ error: Error) -> String {
        switch error as? VaultImporter.ImportError {
        case .invalid?: return "invalid"
        case .ioError?: return "io"
        case .notEntitled?: return "notEntitled"
        case .documentFailed?: return "documentFailed"
        case nil: return "other"
        }
    }

    /// One index this run started: nil until it ends, then whether it succeeded.
    @MainActor
    final class SyncState {
        var succeeded: Bool?
    }

    /// Waits until the indexes this run started have ended and no vault the questions name is
    /// being indexed (by this run or by the app's own re-index), at most `indexingWait`. Returns
    /// the names (as the questions give them) of vaults still indexing then, or whose index failed.
    @MainActor
    private static func waitForIndexing(named: Set<String>, syncs: [String: SyncState],
                                        registry: VaultRegistry = .shared) async -> Set<String> {
        func vaultId(_ name: String) -> String? {
            if let manifest = registry.manifest(id: name) { return manifest.id }
            let matches = registry.allManifests.filter { $0.name.caseInsensitiveCompare(name) == .orderedSame }
            return matches.count == 1 ? matches[0].id : nil
        }
        let ids = named.compactMap { name in vaultId(name).map { (name: name, id: $0) } }
        func indexing(_ id: String) -> Bool {
            VaultIndexingMonitor.shared.run(for: id) != nil || (syncs[id] != nil && syncs[id]?.succeeded == nil)
        }
        let deadline = ContinuousClock.now + indexingWait
        while ids.contains(where: { indexing($0.id) }), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .seconds(2))
        }
        return Set(ids.filter { indexing($0.id) || syncs[$0.id]?.succeeded == false }.map(\.name))
    }

    // MARK: - The results file

    /// `results.jsonl`, replaced at the start of each run and appended a line at a time. Protected
    /// until first unlock and kept out of backups, as the registry says.
    final class ResultsFile {
        private let handle: FileHandle

        init?(url: URL) {
            let folder = url.deletingLastPathComponent()
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try Data().write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                var file = url
                try file.setResourceValues(values)
                handle = try FileHandle(forWritingTo: url)
            } catch {
                return nil
            }
        }

        deinit { try? handle.close() }

        /// Appends one line and flushes it to disk.
        func append(_ data: Data) {
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
            try? handle.synchronize()
        }
    }
}
