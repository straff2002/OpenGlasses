import Foundation

// Plan NY P7: the CI gate's recorded floor, `RETRIEVAL_EVAL_MINIMUMS=<minimums.json>`.
//
// The run is checked against the file after it prints its lines, and the process exits 1 when any
// count falls below its floor (or a ceiling is passed). The file also names the embedder and the
// key's size it was recorded on: a run on another embedder, or on a key that gained or lost
// questions, is refused rather than compared, because its floor would mean nothing. Counts only.
struct RetrievalEvalMinimums: Decodable {
    /// The embedder the floor was recorded with (`Embedder.modelId`).
    let embedder: String
    /// The key's size when the floor was recorded: scored and out-of-scope questions.
    let scored: Int
    let outOfScope: Int
    /// Floors: the run fails below any of them.
    let hit1: Int
    let hit4: Int
    let outOfScopeRefused: Int
    let falsePremiseHit4: Int
    /// Ceilings: the run fails above any of them.
    let inScopeRefusedMax: Int
    let supersededPassagesMax: Int

    /// What one run measured, in the file's terms.
    struct Measured: Equatable {
        var embedder: String
        var scored = 0, outOfScope = 0
        var hit1 = 0, hit4 = 0, outOfScopeRefused = 0, falsePremiseHit4 = 0, falsePremise = 0
        var inScopeRefused = 0
        /// Nil when the run was not told which documents are superseded.
        var supersededPassages: Int?
    }

    /// Each way `measured` misses this floor, as a line for the log; empty when it passes.
    func failures(_ measured: Measured) -> [String] {
        if measured.embedder != embedder {
            return ["the floor was recorded with \(embedder), this run used \(measured.embedder)"]
        }
        if measured.scored != scored || measured.outOfScope != outOfScope {
            return ["the key changed (\(measured.scored) scored and \(measured.outOfScope) out of scope; the floor was "
                    + "recorded on \(scored) and \(outOfScope)): record a new floor with the key"]
        }
        var out: [String] = []
        func floor(_ name: String, _ value: Int, _ minimum: Int) {
            if value < minimum { out.append("\(name) \(value) is below the floor \(minimum)") }
        }
        func ceiling(_ name: String, _ value: Int, _ maximum: Int) {
            if value > maximum { out.append("\(name) \(value) is above the ceiling \(maximum)") }
        }
        floor("hit@1", measured.hit1, hit1)
        floor("hit@4", measured.hit4, hit4)
        floor("out-of-scope refused", measured.outOfScopeRefused, outOfScopeRefused)
        floor("false-premise hit@4", measured.falsePremiseHit4, falsePremiseHit4)
        ceiling("in-scope refused", measured.inScopeRefused, inScopeRefusedMax)
        if let superseded = measured.supersededPassages {
            ceiling("superseded passages sent", superseded, supersededPassagesMax)
        } else {
            out.append("the run was not told the superseded document (RETRIEVAL_EVAL_SUPERSEDED)")
        }
        return out
    }

    /// The counts the file holds, read off a run's report and its key.
    static func measured(_ report: RetrievalEval.Report, questions: [RetrievalEval.Question],
                         embedder: String) -> Measured {
        var m = Measured(embedder: embedder)
        m.scored = report.scored
        m.outOfScope = report.outOfScope
        m.hit1 = report.hit1
        m.hit4 = report.hit4
        m.outOfScopeRefused = report.refused
        m.inScopeRefused = report.inScopeRefused
        m.supersededPassages = report.supersededMeasured ? report.supersededPassages : nil
        let hit4 = Dictionary(report.outcomes.map { ($0.q, $0.metrics["hit4"] == 1) }, uniquingKeysWith: { first, _ in first })
        for (index, q) in questions.enumerated() where q.falsePremise == true && q.outOfScope != true && q.isScorable {
            m.falsePremise += 1
            if hit4[index + 1] == true { m.falsePremiseHit4 += 1 }
        }
        return m
    }
}
