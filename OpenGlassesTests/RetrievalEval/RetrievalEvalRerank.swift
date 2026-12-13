import Foundation
#if canImport(OpenGlasses)
@testable import OpenGlasses
#endif

/// Plan NY P3, the rerank trial, on the eval path only. Two switches on the Mac runner:
///
/// - `RETRIEVAL_EVAL_RERANK_DUMP=<file>` writes, per question, the rerank's candidates (the gated
///   retriever's evidence, after the edition filter and the job's unit, `rerankDepth` deep) with
///   stable ids and their text, and what the first stage sends. **That file holds manual text and
///   the questions**: the runner refuses a path inside any git working tree.
/// - `RETRIEVAL_EVAL_RERANK=<scores.jsonl>` reads a score per (question hash, passage id), written
///   beforehand by a scorer outside the repository, and reorders the candidates by
///   `RerankOrder.order` before the four, the six and the passages as sent are chosen.
///   `RETRIEVAL_EVAL_RERANK_BLEND=<weight>` blends the score with the first stage's place
///   (`RerankOrder.fused`).
///
/// Nothing here runs in the app.
extension RetrievalEval {

    /// Scores by question hash (`EvalOutcomes.hash`), then passage id. Nil: no rerank.
    nonisolated(unsafe) static var rerankScores: [String: [String: Double]]?
    /// The blend weight of the rerank score against the first stage's place; nil for the pure rerank.
    nonisolated(unsafe) static var rerankBlend: Double?
    /// How many candidates the rerank reads: the first `rerankDepth` of a request that deep.
    nonisolated(unsafe) static var rerankDepth = 30
    /// Set to collect the dump's lines (one JSON object per question).
    nonisolated(unsafe) static var rerankDump: [String]?
    /// A document id's place in the vault manifest (from 1), for stable passage ids.
    nonisolated(unsafe) static var documentPlace: ((String) -> Int?)?

    static var reranks: Bool { rerankScores != nil }
    static var rerankMeasures: Bool { rerankScores != nil || rerankDump != nil }

    /// A passage's stable id: its document's place in the manifest and its chunk number.
    static func passageId(_ p: VaultRetriever.Passage) -> String {
        "\(documentPlace?(p.documentId).map(String.init) ?? p.documentId):\(p.chunkIndex)"
    }

    /// The first stage's passages in a group the rerank may not reorder (rule 2): a named table's
    /// and a named clause's (`group` 2 and up), and the passages a spoken code leads with — the
    /// first `VaultRetriever.codeLeadPlaces(limit:)` of the code group in the first stage's order,
    /// or every one when the codes are numbers only. Reading "numbers only" off the passages may
    /// pin a few more than the retriever leads with, never fewer.
    static func pinnedIds(_ candidates: [VaultRetriever.RankedCandidate], limit: Int) -> Set<String> {
        let codes = candidates.filter { $0.features.group == 1 }
        let onlyNumbers = !codes.isEmpty && codes.allSatisfy { $0.passage.matchedTokens.allSatisfy(CodeTokenizer.isNumber) }
        let lead = onlyNumbers ? codes.count : VaultRetriever.codeLeadPlaces(limit: limit)
        return Set(candidates.filter { $0.features.group >= 2 }.map { passageId($0.passage) }
                   + codes.prefix(lead).map { passageId($0.passage) })
    }

    /// The rerank's pool: the gated retriever's candidates `rerankDepth` deep, the ones its gate
    /// keeps (rule 3). `gated` already searches only the edition the turn may read and carries the
    /// job's unit (rule 1).
    @MainActor
    static func rerankPool(_ gated: VaultRetriever, turn: String) -> [VaultRetriever.RankedCandidate] {
        Array(gated.rankedCandidates(.init(turn: turn, limit: rerankDepth)).prefix(rerankDepth))
    }

    /// The first stage, retrieved with its candidates, and `shape` applied (the passages as sent).
    /// With scores for the question, the outcome reordered by the rules; else the first stage as is.
    @MainActor
    static func stage(_ gated: VaultRetriever, turn: String, limit: Int, hash: String,
                      pool: [VaultRetriever.RankedCandidate],
                      shape: (RetrievalOutcome) -> RetrievalOutcome = { $0 }) -> (first: RetrievalOutcome, final: RetrievalOutcome) {
        let (raw, candidates) = gated.retrieveWithFeatures(.init(turn: turn, limit: limit))
        let first = shape(raw)
        guard let all = rerankScores, let scores = all[hash], first.isSufficient else { return (first, first) }
        let evidence = pool.filter(\.isEvidence).map(\.passage)
        let order = evidence.map(passageId)
        let used = rerankBlend.map { RerankOrder.fused(rerank: scores, firstStageOrder: order, weight: $0) } ?? scores
        let byId = Dictionary((evidence + first.passages).map { (passageId($0), $0) }, uniquingKeysWith: { a, _ in a })
        guard let ids = RerankOrder.order(firstStage: first.passages.map(passageId),
                                          pinned: pinnedIds(candidates, limit: limit),
                                          pool: evidence.map { .init(id: passageId($0), penalised: $0.modelPenalty > 0) },
                                          scores: used, limit: first.passages.count)
        else { return (first, first) }
        return (first, .sufficient(ids.compactMap { byId[$0] }))
    }

    /// One dump line: the question, its outcome hash, the turn searched, the first stage's four,
    /// six and as-sent ids (nil when refused), and the pool with each candidate's text, place,
    /// gate verdict, group, penalty and whether it holds the answer (nil out of scope).
    @MainActor
    static func dumpLine(index: Int, question q: Question, turn: String, pool: [VaultRetriever.RankedCandidate],
                         four: RetrievalOutcome, six: RetrievalOutcome, sent: RetrievalOutcome?) -> String? {
        func ids(_ o: RetrievalOutcome?) -> Any { o.map { $0.isSufficient ? $0.passages.map(passageId) as Any : NSNull() } ?? NSNull() }
        let candidates: [[String: Any]] = pool.enumerated().map { rank, c in
            let p = c.passage
            return ["id": passageId(p), "rank": rank, "evidence": c.isEvidence, "group": c.features.group,
                    "penalised": p.modelPenalty > 0, "label": q.outOfScope == true ? NSNull() : (holds(p, q) ? 1 : 0),
                    "title": p.documentName, "section": p.section ?? NSNull(), "page": p.page ?? NSNull(), "text": p.text]
        }
        let line: [String: Any] = ["q": index + 1, "h": EvalOutcomes.hash(q.q), "oos": q.outOfScope == true,
                                   "scored": q.isScorable, "turn": turn, "four": ids(four), "six": ids(six), "sent": ids(sent),
                                   "candidates": candidates]
        guard let data = try? JSONSerialization.data(withJSONObject: line, options: [.sortedKeys]) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    /// Reads a scores file: one JSON object a line, `{"h": <question hash>, "id": <passage id>, "s": <score>}`.
    static func readRerankScores(_ text: String) -> [String: [String: Double]]? {
        struct Line: Decodable { let h: String; let id: String; let s: Double }
        var out: [String: [String: Double]] = [:]
        for raw in text.split(whereSeparator: \.isNewline) where !raw.trimmingCharacters(in: .whitespaces).isEmpty {
            guard let line = try? JSONDecoder().decode(Line.self, from: Data(raw.utf8)) else { return nil }
            out[line.h, default: [:]][line.id] = line.s
        }
        return out
    }
}
