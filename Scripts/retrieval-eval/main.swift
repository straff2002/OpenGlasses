import CryptoKit
import Foundation
import NaturalLanguage
import PDFKit

// The local retrieval eval on a Mac, on the device's embedding model. Compiled by run.sh with the
// app's own DocumentStore, DocumentChunker and VaultRetriever and the shared eval core in
// OpenGlassesTests/RetrievalEval, so what it measures is what the app ships. See README.md.

@main
struct RetrievalEvalMain {
    @MainActor
    static func main() async {
        let env = ProcessInfo.processInfo.environment
        guard let vaultPath = env["RETRIEVAL_EVAL_VAULT"], let keyPath = env["RETRIEVAL_EVAL_ANSWER_KEY"] else {
            fail("set RETRIEVAL_EVAL_VAULT (a vault folder) and RETRIEVAL_EVAL_ANSWER_KEY (a JSON-lines file)")
        }
        let vault = URL(fileURLWithPath: vaultPath, isDirectory: true)
        guard let keyText = try? String(contentsOfFile: keyPath, encoding: .utf8) else { fail("can't read the answer key") }
        let questions = RetrievalEval.loadAnswerKey(keyText)
        guard !questions.isEmpty else { fail("the answer key has no questions") }
        // Plan KN P1: RETRIEVAL_EVAL_FEATURES=<path> writes every candidate's ranking features, one
        // JSON line each, to a file outside the repository. Checked before anything is indexed.
        let featuresFile = env["RETRIEVAL_EVAL_FEATURES"].map { featuresDestination($0) }
        let family: Int = env["RETRIEVAL_EVAL_FAMILY"].map { value in
            guard let number = Int(value), number >= 0 else { fail("RETRIEVAL_EVAL_FAMILY is a whole number") }
            return number
        } ?? 0
        // Plan KN P2: RETRIEVAL_EVAL_FEATURES_FROM=shipped exports the shipped request instead (the
        // shipped gate, asked for 4, every candidate it gathers), so the fit reads the shipped hit@4
        // back off the lines and any other order against the same gate. `open`, the default, is P1's.
        let featuresFromShipped: Bool = {
            switch env["RETRIEVAL_EVAL_FEATURES_FROM"] {
            case nil, "open": return false
            case "shipped": return true
            default: fail("RETRIEVAL_EVAL_FEATURES_FROM is \"open\" or \"shipped\"")
            }
        }()

        // RETRIEVAL_EVAL_BASELINE=<an earlier run's outcomes file>: pair this run's questions with
        // that run's by hash and print each metric's paired difference. Read before anything is
        // indexed, so a wrong path fails at once.
        let baseline: [EvalOutcome]? = env["RETRIEVAL_EVAL_BASELINE"].map { path in
            do {
                return try EvalOutcomes.read(from: URL(fileURLWithPath: (path as NSString).expandingTildeInPath))
            } catch {
                fail("can't read RETRIEVAL_EVAL_BASELINE as an outcomes file")
            }
        }

        // Plan IV P5: estimate how often one guided retry (the book's index, or the nearest
        // headings) would find what a missed question was after.
        RetrievalEval.retry = env["RETRIEVAL_EVAL_RETRY"].flatMap(RetrievalEval.Retry.init(rawValue:))
        // Plan JJ P1: which routes search a table's row passages (1, 0, token or table).
        if let rows = env["RETRIEVAL_EVAL_TABLE_ROWS"] {
            guard let mode = RetrievalEval.TableRows(rawValue: rows) else { fail("RETRIEVAL_EVAL_TABLE_ROWS is 1, 0, token or table") }
            RetrievalEval.tableRows = mode
        }
        // Plan NY P2: RETRIEVAL_EVAL_VARIANTS=1 retrieves as the app does with its manual search
        // variants setting on: a question that found little also searches other wordings of itself,
        // and the report counts the questions they were tried on and those sent a passage only a
        // variant found.
        if let variants = env["RETRIEVAL_EVAL_VARIANTS"] {
            guard variants == "1" || variants == "0" else { fail("RETRIEVAL_EVAL_VARIANTS is 1 or 0") }
            RetrievalEval.queryVariants = variants == "1"
        }
        // Plan NY P2: RETRIEVAL_EVAL_REWRITES=<file> is a JSON object of question → rewrites written
        // beforehand. They are searched as the app would search a model-written rewrite: only when
        // the question found little, and judged on the question's own words.
        if let path = env["RETRIEVAL_EVAL_REWRITES"] {
            guard let data = FileManager.default.contents(atPath: path),
                  let table = try? JSONDecoder().decode([String: [String]].self, from: data)
            else { fail("RETRIEVAL_EVAL_REWRITES is a JSON file of question to rewrites") }
            RetrievalEval.queryRewrites = table
        }
        // Plan NY P2: RETRIEVAL_EVAL_STANDIN=<file> is a JSON object of question → rewrites written
        // beforehand. A question whose first rewrite passes the app's guard
        // (`ManualQueryRewrite.standIn`) is retrieved with it in place of the question, search and
        // gate both, as the app does with "Reword spoken questions" on. Scoring is unchanged.
        // RETRIEVAL_EVAL_MERGE=1: a used stand-in is merged with the question searched as asked.
        RetrievalEval.mergeWithWords = env["RETRIEVAL_EVAL_MERGE"] == "1"
        if let path = env["RETRIEVAL_EVAL_STANDIN"] {
            guard let data = FileManager.default.contents(atPath: (path as NSString).expandingTildeInPath),
                  let table = try? JSONDecoder().decode([String: [String]].self, from: data)
            else { fail("RETRIEVAL_EVAL_STANDIN is a JSON file of question to rewrites") }
            RetrievalEval.standIns = table
        }
        // Plan NY P3, the rerank trial (`RetrievalEvalRerank.swift`): RETRIEVAL_EVAL_RERANK_DUMP=<file>
        // writes each question's candidates with their text (outside every git working tree);
        // RETRIEVAL_EVAL_RERANK=<scores.jsonl> reorders them by scores written beforehand, under
        // the plan's rules; RETRIEVAL_EVAL_RERANK_BLEND=<weight> blends the score with the first
        // stage's place; RETRIEVAL_EVAL_RERANK_DEPTH=<n> (30) is how deep the rerank reads.
        let rerankDumpFile = env["RETRIEVAL_EVAL_RERANK_DUMP"].map { featuresDestination($0, variable: "RETRIEVAL_EVAL_RERANK_DUMP") }
        if rerankDumpFile != nil { RetrievalEval.rerankDump = [] }
        if let depth = env["RETRIEVAL_EVAL_RERANK_DEPTH"] {
            guard let n = Int(depth), n > 0 else { fail("RETRIEVAL_EVAL_RERANK_DEPTH is a whole number") }
            RetrievalEval.rerankDepth = n
        }
        if let path = env["RETRIEVAL_EVAL_RERANK"] {
            guard let text = try? String(contentsOfFile: (path as NSString).expandingTildeInPath, encoding: .utf8),
                  let scores = RetrievalEval.readRerankScores(text) else { fail("RETRIEVAL_EVAL_RERANK is a JSON-lines file of {h, id, s}") }
            guard !RetrievalEval.mergeWithWords else { fail("RETRIEVAL_EVAL_RERANK is not measured with RETRIEVAL_EVAL_MERGE") }
            RetrievalEval.rerankScores = scores
            if let blend = env["RETRIEVAL_EVAL_RERANK_BLEND"] {
                guard let weight = Double(blend), (0...1).contains(weight) else { fail("RETRIEVAL_EVAL_RERANK_BLEND is between 0 and 1") }
                RetrievalEval.rerankBlend = weight
            }
        }
        // Plan NY P1: RETRIEVAL_EVAL_NEIGHBOURS=1 sends each prose passage's chunks either side from
        // its own section as well; RETRIEVAL_EVAL_NEIGHBOUR_BUDGET=<characters> caps a turn's total.
        RetrievalEval.neighbours = env["RETRIEVAL_EVAL_NEIGHBOURS"].flatMap(Int.init) ?? 0
        RetrievalEval.neighbourBudget = env["RETRIEVAL_EVAL_NEIGHBOUR_BUDGET"].flatMap(Int.init)
        // RETRIEVAL_EVAL_MODELS_CHECK=1 with RETRIEVAL_EVAL_MODELS: print what the app reads from the
        // models file (each section's name, spellings and the manuals it names) and whether every
        // question's unit is found, then stop before indexing. For writing a models file.
        if env["RETRIEVAL_EVAL_MODELS_CHECK"] == "1", let path = env["RETRIEVAL_EVAL_MODELS"] {
            guard let text = try? String(contentsOfFile: (path as NSString).expandingTildeInPath, encoding: .utf8) else {
                fail("RETRIEVAL_EVAL_MODELS is the vault's models file")
            }
            let index = VaultModelIndex(vaultName: "check", files: [(filename: "models.md", contents: text)])
            let titles = manifestDocuments(in: vault).map { (id: $0.title, title: $0.title) }
            print("models \(index.models.count)")
            for model in index.models {
                let assigned = model.assignedDocumentIds(among: titles).sorted()
                print("- \(model.name) | spellings \(model.tokens.joined(separator: " ")) | manuals \(assigned.count)")
                assigned.forEach { print("    \($0)") }
            }
            for title in titles where VaultModelIndex.documentIdentifiers(title: title.title).isEmpty {
                print("no document number in the title: \(title.title)")
            }
            let units = questions.compactMap(\.unit)
            let missing = Set(units.filter { unit in
                let wanted = VaultModelIndex.key(unit.uppercased())
                return !index.models.contains { $0.keys.contains(wanted) || $0.name.caseInsensitiveCompare(unit) == .orderedSame }
            })
            print("questions with a unit \(units.count) of \(questions.count) · units not found: \(missing.sorted().joined(separator: ", "))")
            exit(0)
        }
        // Plan KQ P1: RETRIEVAL_EVAL_EMBEDDER=eg2[:<dimension>] is the search-trained model.
        let embedder = SearchModelEval.embedder()
        guard embedder.isAvailable else { fail("no embedding model on this Mac") }

        // The store lives in a work folder the developer names (and deletes), so a long document is
        // embedded once, not on every run. Never inside the repository.
        let work = URL(fileURLWithPath: env["RETRIEVAL_EVAL_WORKDIR"]
                       ?? NSTemporaryDirectory() + "retrieval-eval-store", isDirectory: true)
        try? FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let store = DocumentStore(directory: work, chunker: RetrievalEval.chunker(named: env["RETRIEVAL_EVAL_CHUNKER"]),
                                  embedder: embedder)

        // Plan JN P1: tables printed as pictures read too, by the document grid or the words
        // reading (off by default, as the text layer alone). Give each its own work folder.
        let pictures: PictureTableReading.Context?
        switch env["RETRIEVAL_EVAL_RECOGNISE"] ?? "off" {
        case "off": pictures = nil
        case "grid": pictures = .init(reader: VisionTableReader(), reading: .documentGrid)
        case "words": pictures = .init(reader: VisionTableReader(), reading: .words)
        default: fail("RETRIEVAL_EVAL_RECOGNISE is off, grid or words")
        }
        // Plan MA P7: RETRIEVAL_EVAL_SCAN=line|layout|layout-headings indexes every PDF as the app's
        // scanned import would read it if it had no text layer: each page rendered and read by the
        // app's line reading or its layout reading (headings off, or written), the text layer
        // ignored, so no table is read from it either. `layout-candidate[-headings]` is the layout
        // reading with the scan bench's candidate changes. `off`, the default, is the text layer.
        let scan = env["RETRIEVAL_EVAL_SCAN"] ?? "off"
        guard ["off", "line", "layout", "layout-headings", "layout-candidate", "layout-candidate-headings"].contains(scan) else {
            fail("RETRIEVAL_EVAL_SCAN is off, line, layout, layout-headings, layout-candidate or layout-candidate-headings")
        }
        guard scan == "off" || pictures == nil else { fail("RETRIEVAL_EVAL_SCAN reads no text layer, so it is not measured with RETRIEVAL_EVAL_RECOGNISE") }
        // Plan JY P5a: RETRIEVAL_EVAL_RELOCATE=1 re-chunks an indexed document's text and, where it
        // chunks as stored, rewrites only its pages, sections and figures (`writeLocations`, the
        // app's location migration), so a change that moves only citations is measured on the
        // same index and vectors. A document whose text no longer chunks the same is reported.
        let relocate = env["RETRIEVAL_EVAL_RELOCATE"] == "1"
        var relocated = 0, notRelocated = 0
        for document in manifestDocuments(in: vault) {
            if let existing = store.document(named: document.title) {
                if relocate {
                    let isPDF = document.url.pathExtension.lowercased() == "pdf"
                    let file = isPDF ? extractedText(of: document.url, into: work, scan: scan) : document.url
                    let raw = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
                    let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                    let chunks = RetrievalEval.chunker(named: env["RETRIEVAL_EVAL_CHUNKER"])
                        .sized(for: DocumentLanguageProfile.detect(text), text: text).chunk(text)
                    if store.writeLocations(documentId: existing.id, chunks: chunks) { relocated += 1 } else { notRelocated += 1 }
                }
                continue
            }
            let file = document.url
            // A PDF is indexed as the phone indexes it: its text, here as the Mac extractor writes
            // it (into the work folder, once), and its tables, read by the app's own table reader
            // (Plan JJ P1). A text document gets the tables of the original it names, if any.
            let isPDF = file.pathExtension.lowercased() == "pdf"
            let pdf = isPDF ? file : document.source.flatMap { $0.pathExtension.lowercased() == "pdf" ? $0 : nil }
            let textFile: URL
            if isPDF {
                textFile = extractedText(of: file, into: work, scan: scan)
            } else {
                guard ["md", "txt"].contains(file.pathExtension.lowercased()) else {
                    fail("document \(store.documents.count + 1): the Mac runner reads a PDF or extracted text")
                }
                textFile = file
            }
            guard let text = try? String(contentsOf: textFile, encoding: .utf8) else { fail("can't read document \(store.documents.count + 1)") }
            FileHandle.standardError.write("indexing document \(store.documents.count + 1)…\n".data(using: .utf8)!)
            var tables: [ManualTable] = []
            if scan == "off", let pdf, let doc = PDFDocument(url: pdf) {
                tables = await PDFTableReader.read(document: doc, printedLabels: printedLabels(of: doc), pictures: pictures).stored
            }
            _ = await store.ingest(name: document.title, text: text, sourceType: "vault_document", tables: tables)
        }

        // Plan JY P3: what each document was detected as, counted by script, language and rule —
        // codes only, so the line is as safe to paste as the counts.
        var profiles: [String: Int] = [:]
        for document in store.documents {
            let profile = store.languageProfile(documentId: document.id)
            profiles["\(profile.script.rawValue)/\(profile.language ?? "?")/\(profile.termRule)", default: 0] += 1
        }
        // Plan JY P3: RETRIEVAL_EVAL_VECTORS=pending measures a document in another script as it is
        // searched while its script's model is missing (decision 6): the index keeps its vectors,
        // but no script model answers, so every such passage is judged by its words alone.
        if let vectors = env["RETRIEVAL_EVAL_VECTORS"] {
            guard vectors == "pending" else { fail("RETRIEVAL_EVAL_VECTORS is pending") }
            store.scriptEmbedderProvider = { _ in nil }
        }

        // Plan KQ P1: a work folder copied from another model's run keeps its chunks, so a new model is
        // measured on the same passages. Every chunk stamped by another model is re-embedded here,
        // through the store's own migration, before anything is asked.
        let reembedded = await store.reindexOutdated()
        if reembedded > 0 { FileHandle.standardError.write("re-embedded \(reembedded) chunks\n".data(using: .utf8)!) }

        // The shipped gate for this embedder, or a candidate one to calibrate a gate against both
        // sets: RETRIEVAL_EVAL_GATE="<min shared terms>,<shared fraction>" (floor 0.30), or "floor".
        // Plan NY P7: the CI gate's hashed embedder runs under the sentence model's shipped rule.
        var policy = RetrievalEvidencePolicy.default(
            for: env["RETRIEVAL_EVAL_EMBEDDER"] == "hash" ? HashEmbeddingBackend.gatePolicyModelId : embedder.modelId)
        if let gate = env["RETRIEVAL_EVAL_GATE"] {
            let parts = gate.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }
            if gate == "floor" {
                policy = RetrievalEvidencePolicy()
            } else if parts.count == 2, let terms = Int(parts[0]), let fraction = Double(parts[1]) {
                policy = RetrievalEvidencePolicy(similarityFloor: 0.30, minSharedTerms: terms, sharedFraction: fraction)
            } else {
                fail("RETRIEVAL_EVAL_GATE is \"floor\" or \"<terms>,<fraction>\"")
            }
        }
        // A candidate lower floor for a passage sharing every content term of the question:
        // RETRIEVAL_EVAL_FULL_MATCH="<floor>[,<fewest question terms>]" (terms: the policy's, 2
        // unless given), or "off". `RETRIEVAL_EVAL_GATE` builds a policy without one.
        if let full = env["RETRIEVAL_EVAL_FULL_MATCH"] {
            let parts = full.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }
            if full == "off" {
                policy.fullMatchFloor = nil
            } else if let floor = Float(parts[0]), parts.count <= 2 {
                policy.fullMatchFloor = floor
                if parts.count == 2 {
                    guard let terms = Int(parts[1]) else { fail("RETRIEVAL_EVAL_FULL_MATCH is \"<floor>[,<terms>]\" or \"off\"") }
                    policy.fullMatchMinTerms = terms
                }
            } else {
                fail("RETRIEVAL_EVAL_FULL_MATCH is \"<floor>[,<terms>]\" or \"off\"")
            }
        }
        // Plan KQ P1: a candidate similarity floor, RETRIEVAL_EVAL_FLOOR="<floor>", over the gate above;
        // a new model's cosines sit on their own scale.
        if let floor = env["RETRIEVAL_EVAL_FLOOR"] {
            guard let value = Float(floor) else { fail("RETRIEVAL_EVAL_FLOOR is a number") }
            policy.similarityFloor = value
        }
        // Plan JY P3: a language group's candidate criterion and pending-passage increase
        // (RETRIEVAL_EVAL_GATE_GROUP, RETRIEVAL_EVAL_PENDING), over whatever the gate above is.
        for (group, criterion) in RetrievalEvalTuning.groupCriteria { policy.groupCriteria[group] = criterion }
        for (group, increase) in RetrievalEvalTuning.pendingIncrease { policy.pendingIncrease[group] = increase }
        // A vault holding a work in more than one edition answers from the newest unless the
        // question reaches past it, as the app's retrieval factory does.
        let documents = manifestDocuments(in: vault)
        var editions = DocumentEditions(entries: documents.map { (title: $0.title, kind: $0.kind, edition: $0.edition) })
        // Plan NY P4: RETRIEVAL_EVAL_REVISIONS="1" orders copies as the app does with its manual
        // revisions setting on: by the manifest's edition, else the revision printed on the
        // document, else the title's year; the same text twice is one copy, and a `pinned` copy
        // answers for its work. Keyed by title here, since an eval vault's titles are unique.
        if env["RETRIEVAL_EVAL_REVISIONS"] == "1" {
            let copies = documents.map { document -> ManualCopy in
                let stored = store.documents.first { $0.name == document.title }
                let printed = stored.map { PrintedRevision.read(chunks: store.chunkTexts(documentId: $0.id)) }
                let hash = (try? Data(contentsOf: document.url)).map { SHA256.hash(data: $0).map { String(format: "%02x", $0) }.joined() }
                return ManualCopy(id: document.title, title: document.title, kind: document.kind, edition: document.edition,
                                  printed: printed, contentHash: hash, pinned: document.pinned)
            }
            editions = DocumentEditions(copies: copies)
            for copy in copies {
                let label = editions.labels[copy.id] ?? "no revision read"
                let role = editions.duplicates[copy.id].map { _ in "duplicate" }
                    ?? (editions.work(of: copy.id)?.first?.id == copy.id ? "answers" : editions.work(of: copy.id) == nil ? "alone" : "older")
                print("revision: \(copy.title) — \(label) — \(role)")
            }
        }
        let open = RetrievalEvidencePolicy(similarityFloor: 0)
        // Plan NY P0: RETRIEVAL_EVAL_SUPERSEDED="1" or "1,3" names the documents a newer copy has
        // replaced, by their place in the manifest (from 1). The run then counts the passages sent
        // from them on questions that do not ask for an older edition (`asksOlder` in the key).
        var superseded: Set<String>?
        if let places = env["RETRIEVAL_EVAL_SUPERSEDED"] {
            let chosen = places.split(separator: ",").map { Int($0.trimmingCharacters(in: .whitespaces)) }
            guard !chosen.isEmpty, chosen.allSatisfy({ $0.map { documents.indices.contains($0 - 1) } ?? false }) else {
                fail("RETRIEVAL_EVAL_SUPERSEDED is the manifest places of the superseded documents, from 1: \"1\" or \"1,3\"")
            }
            superseded = Set(chosen.compactMap { $0 }.map { documents[$0 - 1].title })
        }
        // Plan NY, the job's unit: RETRIEVAL_EVAL_MODELS=<models.md> is the vault's models file,
        // read as the app reads a vault's core files. A question with a `unit` is then retrieved
        // the way a job on that unit retrieves it (`RetrievalEval.scope`); one without stays as it was.
        if let path = env["RETRIEVAL_EVAL_MODELS"] {
            guard let text = try? String(contentsOfFile: (path as NSString).expandingTildeInPath, encoding: .utf8) else {
                fail("RETRIEVAL_EVAL_MODELS is the vault's models file (markdown, one ## heading per model)")
            }
            let index = VaultModelIndex(vaultName: "eval", files: [(filename: "models.md", contents: text)])
            guard !index.isEmpty else { fail("RETRIEVAL_EVAL_MODELS names no model in a ## heading") }
            RetrievalEval.spareUnnumbered = env["RETRIEVAL_EVAL_SPARE_UNNUMBERED"] == "1"
            RetrievalEval.jobUnit = { question, retriever in
                let titles = editions.searchableTitles(for: EditionRequest.parse(question.q, editions: editions),
                                                       among: store.documents.map(\.name))
                let ids = titles.map { titles in store.documents.filter { titles.contains($0.name) }.map(\.id) }
                return RetrievalEval.scope(&retriever, toUnit: question.unit ?? "", index: index, store: store, documentIds: ids)
            }
        }
        let places = Dictionary(documents.enumerated().compactMap { offset, document in
            store.document(named: document.title).map { ($0.id, offset + 1) }
        }, uniquingKeysWith: min)
        RetrievalEval.documentPlace = { places[$0] }
        let report = RetrievalEval.run(questions,
                                       gatedFor: { RetrievalEval.retriever(over: store, policy: policy, editions: editions, turn: $0) },
                                       openFor: { RetrievalEval.retriever(over: store, policy: open, editions: editions, turn: $0) },
                                       store: store,
                                       passageLimit: env["RETRIEVAL_EVAL_PASSAGES"] == "4" ? nil
                                           // Plan JY P4: RETRIEVAL_EVAL_PROSE_PASSAGES=5 measures a prose budget.
                                           : ManualPassageLimit(prose: env["RETRIEVAL_EVAL_PROSE_PASSAGES"].flatMap(Int.init) ?? 4),
                                       superseded: superseded)
        let label = (env["RETRIEVAL_EVAL_LABEL"] ?? "local vault") + (env["RETRIEVAL_EVAL_GATE"].map { " gate=\($0)" } ?? "")
            + (env["RETRIEVAL_EVAL_FULL_MATCH"].map { " full_match=\($0)" } ?? "")
            + (env["RETRIEVAL_EVAL_FLOOR"].map { " floor=\($0)" } ?? "")
            + (env["RETRIEVAL_EVAL_VECTORS"].map { " vectors=\($0)" } ?? "")
            + ["RETRIEVAL_EVAL_GATE_GROUP", "RETRIEVAL_EVAL_PENDING", "RETRIEVAL_EVAL_PREFIX", "RETRIEVAL_EVAL_MINLEN", "RETRIEVAL_EVAL_ENDINGS", "RETRIEVAL_EVAL_FOLD", "RETRIEVAL_EVAL_CJK",
               "RETRIEVAL_EVAL_CHUNK_SCALE", "RETRIEVAL_EVAL_P4_OFF", "RETRIEVAL_EVAL_PROSE_PASSAGES", "RETRIEVAL_EVAL_VARIANTS",
               "RETRIEVAL_EVAL_NEIGHBOURS", "RETRIEVAL_EVAL_NEIGHBOUR_BUDGET"]
                .compactMap { name in env[name].map { " \(name.dropFirst(15).lowercased())=\($0)" } }.joined()
            + " table_rows=\(RetrievalEval.tableRows.rawValue)"
            + (scan == "off" ? "" : " scan=\(scan)")
            + (env["RETRIEVAL_EVAL_SCAN_PAGES"].map { scan == "off" ? "" : " scan_pages=\($0)" } ?? "")
        for line in report.lines(label: label, embedder: embedder.modelId) {
            print(line)
        }
        // Plan NY P6: RETRIEVAL_EVAL_SYMPTOM_ASK=1 puts every question to the app's symptom
        // classifier first (`SymptomClarifier`, with the key's `unit` as the job's unit), as a turn
        // would be with the setting on. Counted: questions sent to a clarifying question, those
        // the key does not mark `clarify` (wrong), and on `symptom` questions the passes before
        // (hit@4) and after (a clarifying question where `clarify` is marked, else hit@4).
        // Numbers and key line places only, never a question.
        if env["RETRIEVAL_EVAL_SYMPTOM_ASK"] == "1" {
            let hit4 = Dictionary(report.outcomes.map { ($0.q, $0.metrics["hit4"] == 1) }, uniquingKeysWith: { first, _ in first })
            var asked: [Int] = [], wrong: [Int] = [], wrongOutOfScope = 0
            var symptoms = 0, before = 0, after = 0
            for (index, q) in questions.enumerated() {
                let clarifies = SymptomClarifier.decide(turn: q.q, unitKnown: q.unit != nil).isClarifying
                if clarifies {
                    asked.append(index + 1)
                    if q.clarify != true { wrong.append(index + 1); if q.outOfScope == true { wrongOutOfScope += 1 } }
                }
                guard q.symptom == true, q.outOfScope != true, q.isScorable else { continue }
                symptoms += 1
                let hit = hit4[index + 1] ?? false
                if hit { before += 1 }
                if clarifies ? q.clarify == true : hit { after += 1 }
            }
            print("[EVAL]   symptom ask: \(asked.count) of \(questions.count) questions sent to a clarifying question, "
                  + "\(wrong.count) wrongly (\(wrongOutOfScope) of them out of scope)"
                  + (asked.isEmpty ? "" : " · asked on key questions \(asked.map(String.init).joined(separator: ","))"))
            if symptoms > 0 {
                print("[EVAL]   symptom ask: symptom questions passing \(before) of \(symptoms) before (hit@4), "
                      + "\(after) of \(symptoms) after (a correct clarifying question counts)")
            }
        }
        if let rerankDumpFile, let lines = RetrievalEval.rerankDump {
            do { try (lines.joined(separator: "\n") + "\n").write(to: rerankDumpFile, atomically: true, encoding: .utf8) } catch {
                fail("can't write the rerank dump")
            }
            print("[EVAL]   rerank dump: \(lines.count) questions, \(RetrievalEval.rerankDepth) deep")
        }
        if let blend = RetrievalEval.rerankBlend { print("[EVAL]   rerank blend \(blend)") }
        // One outcome per scored question into the work folder (never a repository), named for
        // the run's time so every run keeps its own: the baseline a later run is paired with.
        if EvalOutcomes.isInsideGitWorkingTree(work) {
            print("[EVAL]   outcomes: not written, the work folder is inside a git working tree")
        } else {
            let stamp = DateFormatter()
            stamp.locale = Locale(identifier: "en_US_POSIX")
            stamp.dateFormat = "yyyyMMdd-HHmmss"
            let name = "outcomes-\(stamp.string(from: Date())).jsonl"
            do {
                try EvalOutcomes.write(report.outcomes, to: work.appendingPathComponent(name))
                print("[EVAL]   outcomes: \(report.outcomes.count) questions in the work folder as \(name)")
            } catch {
                print("[EVAL]   outcomes: could not be written to the work folder")
            }
        }
        if let baseline {
            let pairing = EvalOutcomes.pair(baseline: baseline, current: report.outcomes)
            for line in EvalOutcomes.comparisonLines(prefix: "[EVAL]  ", pairing: pairing, metrics: RetrievalEval.Report.metrics) {
                print(line)
            }
        }
        // RETRIEVAL_EVAL_DETAIL=1: each question by its line number in the key, with the pages it
        // expects and the pages of the four passages it got — numbers only, for a local look at
        // the misses. Never a question's text.
        if env["RETRIEVAL_EVAL_DETAIL"] == "1" {
            // With a job unit, each page is prefixed by its document's standing with the unit:
            // A assigned to it, U no document number (so not assigned), O assigned elsewhere.
            let numbers = Dictionary(store.documents.map {
                ($0.name, !VaultModelIndex.documentIdentifiers(title: $0.name).isEmpty) }, uniquingKeysWith: { a, _ in a })
            let idsByName = Dictionary(store.documents.map { ($0.name, $0.id) }, uniquingKeysWith: { a, _ in a })
            for (index, q) in questions.enumerated() {
                var retriever = RetrievalEval.retriever(over: store, policy: policy, editions: editions, turn: q.q)
                if let jobUnit = RetrievalEval.jobUnit, q.unit != nil { _ = jobUnit(q, &retriever) }
                let assigned = retriever.modelScope?.assignedDocumentIds
                func standing(_ name: String) -> String {
                    guard let assigned, !assigned.isEmpty else { return "" }
                    if let id = idsByName[name], assigned.contains(id) { return "A" }
                    return numbers[name] == true ? "O" : "U"
                }
                let outcome = retriever.retrieve(.init(turn: q.q, limit: 4))
                let got = outcome.passages.prefix(4).map { p in standing(p.documentName) + (p.page.map(String.init) ?? "-") }
                    .joined(separator: ",")
                let expected = (q.pages ?? [:]).flatMap { name, pages in pages.map { standing(name) + String($0) } }
                    .joined(separator: ",")
                let hit = outcome.passages.prefix(4).contains { RetrievalEval.holds($0, q) }
                print("[DETAIL] \(index + 1) \(q.outOfScope == true ? "oos" : "in") expect [\(expected)] got [\(got)] "
                      + (outcome.isSufficient ? "answered" : "refused") + (hit ? " hit" : ""))
            }
        }
        if let featuresFile {
            let index = Dictionary(documents.enumerated().compactMap { offset, document in
                store.document(named: document.title).map { ($0.id, offset + 1) }
            }, uniquingKeysWith: min)
            let lines = featuresFromShipped
                ? RetrievalEval.featureLines(
                    questions, retrieverFor: { RetrievalEval.retriever(over: store, policy: policy, editions: editions, turn: $0) },
                    limit: 4, depth: nil, family: family, embedder: embedder.modelId, documentIndex: { index[$0] })
                : RetrievalEval.featureLines(
                    questions, retrieverFor: { RetrievalEval.retriever(over: store, policy: open, editions: editions, turn: $0) },
                    family: family, embedder: embedder.modelId, documentIndex: { index[$0] })
            do {
                let text = try lines.map { try $0.encoded() }.joined(separator: "\n") + (lines.isEmpty ? "" : "\n")
                try text.write(to: featuresFile, atomically: true, encoding: .utf8)
            } catch {
                fail("can't write the features file")
            }
            print("[EVAL]   features: \(lines.count) candidate lines, \(lines.filter { $0.label == 1 }.count) holding the answer, "
                  + "\(Set(lines.map(\.q)).count) questions, schema \(RankingFeatures.schemaVersion)"
                  + (featuresFromShipped ? ", from the shipped request, \(lines.filter(\.evidence).count) kept by its gate" : ""))
        }
        if relocate { print("[EVAL]   relocated \(relocated), not relocated (text changed) \(notRelocated)") }
        print("[EVAL]   documents: " + profiles.sorted { $0.key < $1.key }.map { "\($0.key) ×\($0.value)" }.joined(separator: ", "))
        // Plan NY P7: RETRIEVAL_EVAL_MINIMUMS=<minimums.json> checks the run against a recorded
        // floor and exits 1 below it: the CI gate (ci-gate.sh). Counts only.
        if let path = env["RETRIEVAL_EVAL_MINIMUMS"] {
            guard let data = FileManager.default.contents(atPath: (path as NSString).expandingTildeInPath),
                  let minimums = try? JSONDecoder().decode(RetrievalEvalMinimums.self, from: data)
            else { fail("RETRIEVAL_EVAL_MINIMUMS is a minimums file (see fixtures/ci-gate/minimums.json)") }
            let measured = RetrievalEvalMinimums.measured(report, questions: questions, embedder: embedder.modelId)
            print("[GATE] measured: hit@1 \(measured.hit1) · hit@4 \(measured.hit4) of \(measured.scored) · "
                  + "out-of-scope refused \(measured.outOfScopeRefused) of \(measured.outOfScope) · "
                  + "false-premise hit@4 \(measured.falsePremiseHit4) of \(measured.falsePremise) · "
                  + "in-scope refused \(measured.inScopeRefused) · superseded passages sent "
                  + (measured.supersededPassages.map(String.init) ?? "not measured"))
            print("[GATE] floor: hit@1 \(minimums.hit1) · hit@4 \(minimums.hit4) · out-of-scope refused \(minimums.outOfScopeRefused) · "
                  + "false-premise hit@4 \(minimums.falsePremiseHit4) · in-scope refused at most \(minimums.inScopeRefusedMax) · "
                  + "superseded passages at most \(minimums.supersededPassagesMax)")
            let failures = minimums.failures(measured)
            guard failures.isEmpty else {
                failures.forEach { print("[GATE] FAIL: \($0)") }
                exit(1)
            }
            print("[GATE] pass")
        }
    }

    /// Where `RETRIEVAL_EVAL_FEATURES` writes, refused inside this repository or any other git
    /// working tree: the lines are numbers, but a features file is per-question results, which
    /// never go in a repository. The folder must exist; links in it are resolved before the check.
    static func featuresDestination(_ path: String, variable: String = "RETRIEVAL_EVAL_FEATURES") -> URL {
        let given = URL(fileURLWithPath: (path as NSString).expandingTildeInPath).standardizedFileURL
        let folder = given.deletingLastPathComponent().resolvingSymlinksInPath()
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isFolder), isFolder.boolValue else {
            fail("\(variable): its folder does not exist")
        }
        let file = folder.appendingPathComponent(given.lastPathComponent)
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().resolvingSymlinksInPath()
        if file.pathComponents.starts(with: root.pathComponents) {
            fail("\(variable) must name a file outside the repository")
        }
        var ancestor = folder
        while ancestor.pathComponents.count > 1 {
            if FileManager.default.fileExists(atPath: ancestor.appendingPathComponent(".git").path) {
                fail("\(variable) must name a file outside every git working tree")
            }
            ancestor.deleteLastPathComponent()
        }
        return file
    }

    struct Document { let title: String; let url: URL; let kind: String?; let edition: String?; let source: URL?; var pinned = false }

    /// The text of a PDF as `Scripts/extract-manual-text.swift` writes it, extracted once into the
    /// work folder (never the repository) and reused. With `scan` other than `off`, the text the
    /// app's scanned import would make (`ScanExtract.swift`), cached in RETRIEVAL_EVAL_SCAN_CACHE
    /// (the work folder unless given), so a layout run and a layout-headings run share one reading.
    static func extractedText(of pdf: URL, into work: URL, scan: String = "off") -> URL {
        if scan != "off" { return scannedText(of: pdf, into: work, scan: scan) }
        let digest = pdf.lastPathComponent.unicodeScalars.reduce(UInt32(5381)) { ($0 &* 33) &+ $1.value }
        let out = work.appendingPathComponent("text-\(String(digest, radix: 16)).md")
        if FileManager.default.fileExists(atPath: out.path) { return out }
        let here = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
        let script = ProcessInfo.processInfo.environment["RETRIEVAL_EVAL_EXTRACTOR"].map { URL(fileURLWithPath: $0) }
            ?? here.appendingPathComponent("extract-manual-text.swift")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["swift", script.path, pdf.path, out.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        FileHandle.standardError.write("extracting text…\n".data(using: .utf8)!)
        do { try process.run() } catch { fail("can't run the text extractor") }
        process.waitUntilExit()
        guard process.terminationStatus == 0, FileManager.default.fileExists(atPath: out.path) else {
            fail("the text extractor failed")
        }
        return out
    }

    static func scannedText(of pdf: URL, into work: URL, scan: String) -> URL {
        let env = ProcessInfo.processInfo.environment
        let cache = env["RETRIEVAL_EVAL_SCAN_CACHE"].map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath, isDirectory: true) } ?? work
        try? FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        if EvalOutcomes.isInsideGitWorkingTree(cache) { fail("RETRIEVAL_EVAL_SCAN_CACHE must be outside every git working tree") }
        let key = pdf.standardizedFileURL.path + "|" + (env["RETRIEVAL_EVAL_SCAN_PAGES"] ?? "all")
            + (scan.hasPrefix("layout-candidate") ? "|" + (env["RETRIEVAL_EVAL_SCAN_MIN_TEXT"] ?? "0.005") : "")
        let digest = String(key.unicodeScalars.reduce(UInt32(5381)) { ($0 &* 33) &+ $1.value }, radix: 16)
        func named(_ mode: String) -> URL { cache.appendingPathComponent("scan-\(mode)-\(digest).md") }
        let out = named(scan)
        if FileManager.default.fileExists(atPath: out.path) { return out }
        let reader = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().appendingPathComponent("retrieval-eval-scan")
        let reading = scan.hasPrefix("layout-candidate") ? "layout-candidate" : scan.hasPrefix("layout") ? "layout" : "line"
        FileHandle.standardError.write("reading every page (\(scan))…\n".data(using: .utf8)!)
        // Vision can stop answering in a long-running process; the reader then exits 75 and is run
        // again, resuming from its checkpoint.
        for attempt in 0..<30 {
            let process = Process()
            process.executableURL = reader
            process.arguments = reading == "line" ? [pdf.path, "line", out.path]
                : [pdf.path, reading, named(reading).path, named(reading + "-headings").path]
            process.standardOutput = FileHandle.nullDevice
            do { try process.run() } catch { fail("can't run the scan reader (build it with run.sh)") }
            process.waitUntilExit()
            if process.terminationStatus == 75 {
                FileHandle.standardError.write("scan reader restarted (\(attempt + 1))\n".data(using: .utf8)!)
                Thread.sleep(forTimeInterval: 5)
                continue
            }
            guard process.terminationStatus == 0, FileManager.default.fileExists(atPath: out.path) else { fail("the scan reader failed") }
            return out
        }
        fail("the scan reader stopped 30 times")
    }

    /// The printed page numbers, read as the phone reads them (`VaultDocumentExtractor.pageLabels`,
    /// its decision `PrintedPageBand.labels`).
    static func printedLabels(of document: PDFDocument) -> [Int: String] {
        var pdfLabels: [Int: String] = [:]
        var bands: [String] = []
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { bands.append(""); continue }
            let physical = index + 1
            if let label = page.label?.trimmingCharacters(in: .whitespaces), !label.isEmpty, label != String(physical) {
                pdfLabels[physical] = label
                bands.append("")
                continue
            }
            let bounds = page.bounds(for: .mediaBox)
            guard bounds.height > 0 else { bands.append(""); continue }
            let band = bounds.height * 0.09
            let bottom = CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: band)
            let top = CGRect(x: bounds.minX, y: bounds.maxY - band, width: bounds.width, height: band)
            bands.append([top, bottom].compactMap { page.selection(for: $0)?.string }.joined(separator: "\n"))
        }
        return Dictionary(PrintedPageBand.labels(bands: bands, pdfLabels: pdfLabels).map { ($0.page, $0.label) },
                          uniquingKeysWith: { first, _ in first })
    }

    /// The manifest's documents, read with only the fields this needs.
    static func manifestDocuments(in vault: URL) -> [Document] {
        struct Manifest: Decodable {
            struct Entry: Decodable { let file: String; let title: String; let kind: String?; let edition: String?; let source: String?; let pinned: Bool? }
            let documents: [Entry]?
            let documents_dir: String?
        }
        guard let data = try? Data(contentsOf: vault.appendingPathComponent("manifest.json")),
              let manifest = try? JSONDecoder().decode(Manifest.self, from: data) else {
            fail("no readable manifest.json in the vault folder")
        }
        let dir = manifest.documents_dir.map { vault.appendingPathComponent($0, isDirectory: true) } ?? vault
        return (manifest.documents ?? []).map {
            Document(title: $0.title, url: dir.appendingPathComponent($0.file), kind: $0.kind, edition: $0.edition,
                     source: $0.source.map { dir.appendingPathComponent($0) }, pinned: $0.pinned == true)
        }
    }

    static func fail(_ message: String) -> Never {
        FileHandle.standardError.write("retrieval-eval: \(message)\n".data(using: .utf8)!)
        exit(1)
    }
}
