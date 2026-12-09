import Foundation

/// Plan NY P3, the rerank trial: how a second-stage score may reorder what manual search sends,
/// and what it may never touch. Eval only (`Scripts/retrieval-eval`, `RETRIEVAL_EVAL_RERANK`); the
/// app has no rerank. Pure: passages are ids, scores are numbers, so the rules are tested without
/// a store, a retriever or any text.
///
/// The plan's three rules, and where each is kept:
/// 1. **After the edition filter and model scoping, never before.** The caller builds `pool` from
///    the retriever that already searches only the edition the turn may read; here a passage the
///    unit's scope ranked down (`penalised`) stays below every passage it did not, whatever its score.
/// 2. **The named-table, clause and spoken-code groups are never overridden.** The first stage's
///    passages in those groups (`pinned`) keep their places at the head, in the first stage's order.
/// 3. **A refusal is never turned into an answer.** The gate is judged on the first stage: a
///    refused first stage (`firstStage` nil) stays refused, and only passages the gate keeps as
///    evidence are in `pool` at all.
enum RerankOrder {

    /// One candidate, in the first stage's order.
    struct Candidate: Equatable {
        let id: String
        /// The job's unit ranked it down: it names another model (`ModelScope`).
        var penalised = false

        init(id: String, penalised: Bool = false) {
            self.id = id
            self.penalised = penalised
        }
    }

    /// The ids to send, in order, or nil for a refusal.
    ///
    /// - `firstStage`: what the first stage sends, in its order; nil when its gate refused.
    /// - `pinned`: ids in a group the rerank may not reorder. Only those the first stage sends are
    ///   kept, so pinning never adds a passage.
    /// - `pool`: the evidence the rerank chooses from, in the first stage's order. A first-stage
    ///   passage missing from it is added at its end, so the rerank can always fall back on them.
    /// - `scores`: higher is better. A candidate without one ranks after every candidate with one,
    ///   in the first stage's order.
    /// - `limit`: how many to send; never more than the first stage sent, so a rerank changes which
    ///   passages go, not how many.
    static func order(firstStage: [String]?, pinned: Set<String>, pool: [Candidate],
                      scores: [String: Double], limit: Int) -> [String]? {
        guard let firstStage else { return nil }
        let count = min(limit, firstStage.count)
        guard count > 0 else { return firstStage }
        let head = firstStage.filter(pinned.contains)
        var seen = Set(head)
        var rest: [(candidate: Candidate, place: Int)] = []
        for candidate in pool + firstStage.map({ Candidate(id: $0) }) where !seen.contains(candidate.id) {
            seen.insert(candidate.id)
            rest.append((candidate, rest.count))
        }
        rest.sort { a, b in
            if a.candidate.penalised != b.candidate.penalised { return !a.candidate.penalised }
            switch (scores[a.candidate.id], scores[b.candidate.id]) {
            case let (x?, y?) where x != y: return x > y
            case (_?, nil): return true
            case (nil, _?): return false
            default: return a.place < b.place
            }
        }
        return Array((head + rest.map(\.candidate.id)).prefix(count))
    }

    /// Min-max normalised scores, 0 to 1 within one question; all equal gives 0.5 each.
    static func normalised(_ scores: [String: Double]) -> [String: Double] {
        guard let low = scores.values.min(), let high = scores.values.max() else { return [:] }
        guard high > low else { return scores.mapValues { _ in 0.5 } }
        return scores.mapValues { ($0 - low) / (high - low) }
    }

    /// A blend of the rerank and the first stage (one variant of P3's fusion): `weight` of the
    /// normalised rerank score and the rest of the first stage's place, read as 1 / (k + place)
    /// and normalised the same way. `weight` 1 is the pure rerank; 0 keeps the first stage's order.
    static func fused(rerank: [String: Double], firstStageOrder: [String], weight: Double, k: Double = 10) -> [String: Double] {
        let places = Dictionary(firstStageOrder.enumerated().map { ($1, 1 / (k + Double($0))) }, uniquingKeysWith: max)
        let a = normalised(rerank), b = normalised(places)
        var out: [String: Double] = [:]
        for id in Set(a.keys).union(b.keys) {
            out[id] = weight * (a[id] ?? 0) + (1 - weight) * (b[id] ?? 0)
        }
        return out
    }
}
