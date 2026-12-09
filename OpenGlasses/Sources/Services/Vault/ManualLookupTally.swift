import Foundation

/// What manual search decided since the app started (Plan NY P7), for the support report.
///
/// Counts only, in memory: lookups by where they came from, how many answered, refusals by reason,
/// second misses in a turn, and lookups answered from an older edition. Never a question, a
/// passage, a page or a manual's name. Pure; `ManualLookupRecorder` holds the app's one.
///
/// Diagnostics, not behaviour: nothing reads these counts but the report, so they are not behind
/// a setting.
struct ManualLookupTally: Equatable, Sendable {

    /// Where a lookup came from.
    enum Path: String, CaseIterable, Sendable {
        /// The passages searched for a turn before the model is asked (`manualPassagesContext`),
        /// counted on the turn's first build only, not on each tool round's rebuild.
        case turn
        /// The model's own `manual_lookup` call.
        case tool
    }

    /// Why a lookup was refused, from the sentence the retriever or the scope check returned.
    enum Refusal: String, CaseIterable, Sendable {
        /// Nothing cleared the evidence gate (`RetrievalEvidencePolicy.insufficientSentence`).
        case noPassage
        /// Only the model's own page was found (`RetrievalEvidencePolicy.modelPageOnlySentence`).
        case modelPageOnly
        /// What was found could not fit as complete passages.
        case didNotFit
        /// The words name a machine the vault is not for, refused before any search.
        case otherMachine
        /// A refusal sentence this list doesn't know yet.
        case other

        /// The reason behind a refused outcome; nil when the outcome answers.
        static func of(_ outcome: RetrievalOutcome) -> Refusal? {
            guard case .insufficient(let reason) = outcome else { return nil }
            if reason == RetrievalEvidencePolicy.insufficientSentence { return .noPassage }
            if reason == RetrievalEvidencePolicy.modelPageOnlySentence { return .modelPageOnly }
            if reason.hasPrefix(VaultRetriever.didNotFitPrefix) { return .didNotFit }
            return .other
        }
    }

    private(set) var lookups: [Path: Int] = [:]
    private(set) var answered = 0
    private(set) var refusals: [Refusal: Int] = [:]
    /// `manual_lookup` misses that came after another miss in the same turn.
    private(set) var secondMisses = 0
    /// Answered lookups with at least one passage from an edition that does not answer by default
    /// (an older one, asked for; or a newer one a company pin set aside).
    private(set) var olderEdition = 0

    init() {}

    var lookupCount: Int { lookups.values.reduce(0, +) }

    /// One lookup: answered when `refusal` is nil.
    mutating func record(_ path: Path, refusal: Refusal?, fromOlderEdition: Bool = false) {
        lookups[path, default: 0] += 1
        if let refusal {
            refusals[refusal, default: 0] += 1
        } else {
            answered += 1
            if fromOlderEdition { olderEdition += 1 }
        }
    }

    mutating func noteSecondMiss() { secondMisses += 1 }

    /// Whether an answering outcome holds a passage from an edition other than the one its work
    /// answers from by default. Read with the vault's editions (`DocumentEditions`), keyed the way
    /// they are keyed.
    static func answersFromOlderEdition(_ outcome: RetrievalOutcome, editions: DocumentEditions) -> Bool {
        guard outcome.answers, !editions.works.isEmpty else { return false }
        return outcome.passages.contains { passage in
            let key = editions.key(documentId: passage.documentId, title: passage.documentName)
            guard let work = editions.work(of: key) else { return false }
            return work.first?.id != key
        }
    }

    /// The report line: "Manual lookups: 12 (turn 9, tool 3) · answered 8 · refused 4 (noPassage 3,
    /// otherMachine 1) · second misses in a turn 1 · answered from an older edition 0". Nothing
    /// before the first lookup.
    var reportLines: [String] {
        guard lookupCount > 0 else { return [] }
        let paths = Path.allCases.map { "\($0.rawValue) \(lookups[$0] ?? 0)" }.joined(separator: ", ")
        let refused = refusals.values.reduce(0, +)
        var parts = ["\(lookupCount) (\(paths))", "answered \(answered)"]
        let reasons = Refusal.allCases.compactMap { reason -> String? in
            guard let count = refusals[reason], count > 0 else { return nil }
            return "\(reason.rawValue) \(count)"
        }
        parts.append("refused \(refused)" + (reasons.isEmpty ? "" : " (" + reasons.joined(separator: ", ") + ")"))
        parts.append("second misses in a turn \(secondMisses)")
        parts.append("answered from an older edition \(olderEdition)")
        return ["Manual lookups: " + parts.joined(separator: " · ")]
    }
}

/// The app's one tally. Main-actor, as every lookup that feeds it is.
@MainActor
enum ManualLookupRecorder {
    static private(set) var tally = ManualLookupTally()

    /// A lookup and what it decided: the outcome as the model is given it, bounded to the
    /// passages that fit (`VaultRetriever.boundedOutcome`), so evidence too long to send is
    /// counted as the refusal it becomes.
    /// The editions are read only for an answer.
    static func record(_ path: ManualLookupTally.Path, outcome: RetrievalOutcome,
                       editions: @autoclosure () -> DocumentEditions) {
        let sent = VaultRetriever.boundedOutcome(outcome, characterLimit: VaultRetriever.promptBlockCharacterLimit).outcome
        tally.record(path, refusal: ManualLookupTally.Refusal.of(sent),
                     fromOlderEdition: sent.answers && ManualLookupTally.answersFromOlderEdition(sent, editions: editions()))
    }

    /// A lookup refused before any search because the words name another machine.
    static func recordOtherMachine(_ path: ManualLookupTally.Path) {
        tally.record(path, refusal: .otherMachine)
    }

    static func noteSecondMiss() { tally.noteSecondMiss() }

    static var reportLines: [String] { tally.reportLines }

    /// Tests start from nothing.
    static func reset() { tally = ManualLookupTally() }
}
