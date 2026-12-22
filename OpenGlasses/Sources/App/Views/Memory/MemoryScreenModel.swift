import Foundation
import SwiftUI

/// The Memory screen's presentation model: what is listed, how it is grouped and labelled, and
/// the forget / correct flows. Kept free of views so the screen's behaviour is unit-tested.
@MainActor
final class MemoryScreenModel: ObservableObject {

    struct Section: Identifiable, Equatable {
        let group: MemoryFactGroup
        let facts: [MemoryFact]
        var id: MemoryFactGroup { group }
        /// Health and the notes of conversations start folded away; the wearer opens them on purpose.
        var collapsedByDefault: Bool { group == .health || group == .conversations }
    }

    @Published private(set) var listing: MemoryFactListing = .empty
    @Published var query: String = ""
    @Published var healthExpanded = false
    /// Plan LQ: the Conversations group, collapsed by default (decision 6).
    @Published var conversationsExpanded = false
    /// The forget the wearer has asked for and not yet confirmed.
    @Published var pendingForget: MemoryForgetPlan?
    /// Whether the confirmed forget also removes the matching lines of the assistant's notes.
    @Published var removeNoteLines = true
    /// The outcome of the last forget, shown until dismissed.
    @Published var lastForget: MemoryForgetResult?
    @Published private(set) var lastCorrectionFailed = false
    /// Plan LN §6: the list is narrowed to the facts that look sensitive while the wearer reviews
    /// them.
    @Published private(set) var showingSensitiveOnly = false
    /// The facts saved before the write gate existed that it would not keep as they stand, worked
    /// out once per load (read-only — nothing is deleted or moved by it).
    @Published private(set) var sensitiveFactIDs: Set<MemoryFactID> = []

    /// Plan NZ P1: one import's facts, which the screen shows on their own when set — the way
    /// back from a Keep. Cleared by "Show everything".
    @Published private(set) var importFilter: String?
    /// Plan OK P3: one tour's facts, shown on their own from the tour's screen. Cleared by "Show
    /// everything".
    @Published private(set) var tripFilter: String?
    /// The import the wearer asked to remove and has not yet confirmed.
    @Published var pendingImportRemoval: ImportGroup?
    /// The outcome of the last import removal, shown until dismissed.
    @Published var lastImportRemoval: ImportApplier.Removal?

    /// Where "Bring memory from another assistant" reads and writes. Nil when there is no
    /// semantic store, which hides the row.
    var importSession: AssistantImportSession?

    private let repository: MemoryFactRepository
    private let forgetter: MemoryFactForgetter?
    /// The saved threads, for the "From this conversation" row. Empty when no conversation store
    /// is wired, which shows no row.
    private var savedThreads: [ConversationThread] { forgetter?.stores.conversations?.threads ?? [] }
    private let corrector: MemoryFactCorrector?
    private let personas: () -> [Persona]
    /// The personas' names by id, and which of them are tours, read with the facts.
    private var personaNames: [String: String] = [:]
    private var tourIDs: Set<String> = []
    private let reviewDefaults: UserDefaults

    /// Set once the wearer has finished the sensitive-facts review, so the prompt to review is
    /// shown once rather than on every visit.
    static let sensitiveReviewDoneKey = "memorySensitiveReviewDone"

    init(repository: MemoryFactRepository, forgetter: MemoryFactForgetter?,
         corrector: MemoryFactCorrector?, initialQuery: String = "",
         reviewDefaults: UserDefaults = .standard,
         importSession: AssistantImportSession? = nil,
         tripFilter: String? = nil,
         personas: @escaping () -> [Persona] = { Config.savedPersonas }) {
        self.repository = repository
        self.forgetter = forgetter
        self.corrector = corrector
        self.query = initialQuery
        self.reviewDefaults = reviewDefaults
        self.importSession = importSession
        self.tripFilter = tripFilter
        self.personas = personas
    }

    func reload() {
        listing = repository.load()
        let saved = personas()
        personaNames = Dictionary(saved.map { ($0.id, $0.displayName) }, uniquingKeysWith: { first, _ in first })
        tourIDs = Set(saved.filter { $0.tour != nil }.map(\.id))
        sensitiveFactIDs = Set(MemorySensitivityReview.flagged(listing.facts).map(\.id))
        if showingSensitiveOnly, sensitiveFactIDs.isEmpty { finishSensitiveReview() }
    }

    // MARK: - Sensitive facts (Plan LN §6)

    var sensitiveReviewCount: Int { sensitiveFactIDs.count }

    /// "N saved facts look sensitive — review", until the wearer has been through them once.
    var showsSensitiveReviewPrompt: Bool {
        !showingSensitiveOnly && sensitiveReviewCount > 0
            && !reviewDefaults.bool(forKey: Self.sensitiveReviewDoneKey)
    }

    func startSensitiveReview() {
        guard sensitiveReviewCount > 0 else { return }
        showingSensitiveOnly = true
    }

    /// Back to the whole list. The prompt is not offered again.
    func finishSensitiveReview() {
        showingSensitiveOnly = false
        reviewDefaults.set(true, forKey: Self.sensitiveReviewDoneKey)
    }

    static func sensitiveReviewPrompt(count: Int) -> String {
        String(localized: "\(count) saved facts look sensitive — review",
               comment: "Memory screen button: some facts saved before the assistant stopped keeping sensitive details look sensitive; opens a list of just those. The number is how many.")
    }

    // MARK: - What is shown

    var visibleFacts: [MemoryFact] {
        let pool = showingSensitiveOnly ? listing.facts.filter { sensitiveFactIDs.contains($0.id) }
                                        : listing.facts
        return MemoryFactRepository.search(pool, query: query)
    }

    /// The everyday groups. Imported facts are not here: they are listed under their import
    /// (`importGroups`), so one import can be seen, and taken back, as a whole. While the screen
    /// shows one import (`importFilter`), there are no other groups.
    var sections: [Section] {
        guard importFilter == nil, tripFilter == nil else { return [] }
        let everyday = visibleFacts.filter { Self.importID(of: $0) == nil && tripID(of: $0) == nil }
        return MemoryFactGrouper.grouped(everyday).map { Section(group: $0.group, facts: $0.facts) }
    }

    // MARK: - Trips (Plan OK P3)

    /// What was kept for one trip, under the tour's name.
    struct TripGroup: Identifiable, Equatable {
        let tourID: String
        let name: String
        /// Newest first, as every group.
        let facts: [MemoryFact]
        var id: String { tourID }
    }

    /// The tour a fact was kept for, or nil. A health fact stays under Health, folded away, unless
    /// the screen is showing that trip alone.
    private func tripID(of fact: MemoryFact) -> String? {
        guard let persona = fact.persona, tourIDs.contains(persona),
              fact.group != .health || tripFilter == persona else { return nil }
        return persona
    }

    /// One group per tour among the visible facts, by name; only the shown trip while `tripFilter`
    /// is set, and none while the screen shows one import.
    var tripGroups: [TripGroup] {
        guard importFilter == nil else { return [] }
        let tagged = visibleFacts.compactMap { fact in tripID(of: fact).map { (id: $0, fact: fact) } }
        return Dictionary(grouping: tagged, by: { $0.id }).compactMap { id, members -> TripGroup? in
            if let tripFilter, tripFilter != id { return nil }
            return TripGroup(tourID: id, name: personaNames[id] ?? "",
                             facts: MemoryFactRepository.ordered(members.map { $0.fact }))
        }
        .sorted { ($0.name, $0.tourID) < ($1.name, $1.tourID) }
    }

    /// The name a fact's persona goes by, for its detail. Nil once the persona is gone.
    func personaName(of fact: MemoryFact) -> String? { fact.persona.flatMap { personaNames[$0] } }

    func isTripFact(_ fact: MemoryFact) -> Bool { fact.persona.map(tourIDs.contains) ?? false }

    // MARK: - Imports (Plan NZ P1)

    /// The facts one import brought, from the saved facts and the knowledge graph alike.
    struct ImportGroup: Identifiable, Equatable {
        let importID: String
        /// Newest first, as every group.
        let facts: [MemoryFact]
        /// When the import was kept: its earliest fact.
        let keptAt: Date
        var id: String { importID }
    }

    /// The import a fact came from: origin `.imported` and `sourceRef` `import:<id>`. A fact the
    /// wearer corrected since is theirs (origin `.toldMe`) and belongs to no import.
    nonisolated static func importID(of fact: MemoryFact) -> String? {
        guard fact.origin == .imported, let ref = fact.sourceRef else { return nil }
        let prefix = ImportApplier.sourceRef(importID: "")
        guard ref.hasPrefix(prefix) else { return nil }
        let id = String(ref.dropFirst(prefix.count))
        return id.isEmpty ? nil : id
    }

    /// One group per import among the visible facts, the newest import first; only the shown
    /// import while `importFilter` is set.
    var importGroups: [ImportGroup] {
        guard tripFilter == nil else { return [] }
        let tagged: [(id: String, fact: MemoryFact)] = visibleFacts.compactMap { fact in
            guard let id = Self.importID(of: fact) else { return nil }
            return (id: id, fact: fact)
        }
        let byImport = Dictionary(grouping: tagged, by: { $0.id })
        return byImport.compactMap { id, members -> ImportGroup? in
            if let importFilter, importFilter != id { return nil }
            let facts = MemoryFactRepository.ordered(members.map { $0.fact })
            let keptAt = facts.map(\.createdAt).min() ?? .distantPast
            return ImportGroup(importID: id, facts: facts, keptAt: keptAt)
        }
        .sorted { $0.keptAt != $1.keptAt ? $0.keptAt > $1.keptAt : $0.importID < $1.importID }
    }

    /// Show only this import's facts: the way back from a Keep.
    func showImport(_ importID: String) {
        query = ""
        importFilter = importID
    }

    func showEverything() {
        importFilter = nil
        tripFilter = nil
    }

    /// Whether the "Bring memory from another assistant" row is offered: there is somewhere to
    /// write, and the wearer is looking at the whole list.
    var offersImport: Bool { importSession != nil && importFilter == nil && tripFilter == nil && query.isEmpty && !showingSensitiveOnly }

    func requestRemoveImport(_ group: ImportGroup) {
        guard importSession != nil else { return }
        pendingImportRemoval = group
    }

    func cancelRemoveImport() { pendingImportRemoval = nil }

    /// Remove everything the pending import wrote: its facts and what it fed the knowledge graph.
    @discardableResult
    func confirmRemoveImport() -> ImportApplier.Removal? {
        guard let group = pendingImportRemoval, let importSession else { return nil }
        pendingImportRemoval = nil
        let removal = importSession.takeBack(importID: group.importID)
        if importFilter == group.importID { importFilter = nil }
        lastImportRemoval = removal
        reload()
        return removal
    }

    /// The import group's heading: "Imported 18 Dec 2026".
    static func importTitle(_ group: ImportGroup) -> String {
        let day = group.keptAt.formatted(date: .abbreviated, time: .omitted)
        return String(localized: "Imported \(day)",
                      comment: "Memory screen: heading of the facts brought from another assistant in one import. The value is the date the import was kept.")
    }

    /// The confirmation's message: how many facts the removal takes.
    static func removeImportMessage(_ group: ImportGroup) -> String {
        String(localized: "This removes the \(group.facts.count) facts this import brought. Facts you corrected since stay.",
               comment: "Memory screen: confirmation before removing everything one import from another assistant brought. The number is how many facts it removes.")
    }

    /// What the removal did, said after it.
    static func removedImportMessage(_ removal: ImportApplier.Removal) -> String {
        String(localized: "Removed \(removal.facts + removal.connections) facts from this import.",
               comment: "Memory screen: shown after removing one import from another assistant. The number is how many facts and connections were removed.")
    }

    /// Nothing saved anywhere and nothing unreadable: the teaching empty state.
    var showsEmptyState: Bool { listing.facts.isEmpty && listing.isComplete }

    /// Facts are saved, and none matches what is shown: the search found nothing.
    var showsNoResults: Bool { !showsEmptyState && sections.isEmpty && importGroups.isEmpty && tripGroups.isEmpty }

    /// One line per source that could not be read, so a partial list never reads as the whole.
    var statusMessages: [String] {
        listing.unavailableSources.map { Self.statusMessage(for: $0) }
    }

    func fact(_ id: MemoryFactID) -> MemoryFact? { listing.fact(id) }

    // MARK: - Labels

    static func title(for group: MemoryFactGroup) -> String {
        switch group {
        case .people: return String(localized: "People & family", comment: "Memory screen group heading.")
        case .places: return String(localized: "Places", comment: "Memory screen group heading.")
        case .preferences: return String(localized: "Preferences", comment: "Memory screen group heading.")
        case .unfinished: return String(localized: "Unfinished things", comment: "Memory screen group heading.")
        case .other: return String(localized: "Other", comment: "Memory screen group heading.")
        case .conversations: return String(localized: "Conversations", comment: "Memory screen group heading, collapsed by default: a short note of each finished conversation.")
        case .health: return String(localized: "Health", comment: "Memory screen group heading, collapsed by default.")
        }
    }

    static func originLabel(_ origin: MemoryOrigin) -> String {
        switch origin {
        case .toldMe: return String(localized: "You told me", comment: "Where a remembered fact came from.")
        case .inferred: return String(localized: "Inferred", comment: "Where a remembered fact came from: the assistant drew it from a conversation.")
        case .fromAddOn: return String(localized: "From an add-on", comment: "Where a remembered fact came from.")
        case .fromMeeting: return String(localized: "From a meeting", comment: "Where a remembered fact came from.")
        case .fromScan: return String(localized: "From something you scanned or read", comment: "Where a remembered fact came from.")
        case .imported: return String(localized: "Imported", comment: "Where a remembered fact came from.")
        case .legacyUnknown: return String(localized: "Saved before sources were recorded", comment: "Where a remembered fact came from: unknown, written by an older version.")
        }
    }

    static func storeLabel(_ store: MemoryFactStore) -> String {
        switch store {
        case .semantic: return String(localized: "Saved fact", comment: "Which kind of memory a fact is.")
        case .diary: return String(localized: "Assistant's observation", comment: "Which kind of memory a fact is.")
        case .brainEdge: return String(localized: "Connection", comment: "Which kind of memory a fact is: a link between people, places or organisations.")
        case .brainNeed: return String(localized: "Follow-up", comment: "Which kind of memory a fact is.")
        case .projectNote: return String(localized: "Project note", comment: "Which kind of memory a fact is.")
        case .agentNote: return String(localized: "Assistant's notes", comment: "Which kind of memory a fact is: a line of the assistant's own notes.")
        case .object: return String(localized: "Where you left something", comment: "Which kind of memory a fact is.")
        case .savedPlace: return String(localized: "Saved place", comment: "Which kind of memory a fact is.")
        case .conversationDigest: return String(localized: "Conversation note", comment: "Which kind of memory a fact is: a short note the assistant wrote of a finished conversation.")
        }
    }

    static func statusMessage(for issue: MemorySourceIssue) -> String {
        let source: String
        switch issue.sourceID {
        case "semantic": source = String(localized: "Saved facts", comment: "Memory source name.")
        case "brain": source = String(localized: "People and connections", comment: "Memory source name.")
        case "agentNotes": source = String(localized: "The assistant's notes", comment: "Memory source name.")
        case "places": source = String(localized: "Places", comment: "Memory source name.")
        case "conversations": source = String(localized: "Notes of conversations", comment: "Memory source name.")
        default: source = issue.sourceID
        }
        switch issue.status {
        case .locked:
            return String(localized: "\(source) are locked until you unlock your iPhone.",
                          comment: "Memory screen status row: a source cannot be read while the phone is locked.")
        case .unavailable, .available:
            return String(localized: "\(source) couldn't be read just now, so this list may be incomplete.",
                          comment: "Memory screen status row: a source could not be read.")
        }
    }

    /// VoiceOver reads the fact, then where it came from and when, then the actions.
    static func accessibilityLabel(for fact: MemoryFact) -> String {
        var parts = [fact.text, originLabel(fact.origin)]
        if fact.createdAt > .distantPast {
            parts.append(fact.createdAt.formatted(date: .abbreviated, time: .omitted))
        }
        return parts.joined(separator: ". ")
    }

    // MARK: - The way back (Plan LQ §7)

    /// The conversation a fact came from, while it is still saved: its title and date, for the
    /// detail's "From this conversation" row. Nil for a fact with no live conversation.
    func originatingConversation(for fact: MemoryFact) -> OriginatingConversation? {
        guard let id = fact.conversationThreadID,
              let thread = savedThreads.first(where: { $0.id == id }) else { return nil }
        return OriginatingConversation(threadID: thread.id, title: thread.title, date: thread.updatedAt)
    }

    struct OriginatingConversation: Equatable {
        let threadID: String
        let title: String
        let date: Date
    }

    // MARK: - Forget

    func requestForget(_ fact: MemoryFact) {
        guard fact.capabilities.contains(.forget), let forgetter else { return }
        removeNoteLines = true
        pendingForget = forgetter.plan(for: fact)
    }

    func cancelForget() { pendingForget = nil }

    @discardableResult
    func confirmForget() async -> MemoryForgetResult? {
        guard let plan = pendingForget, let forgetter else { return nil }
        pendingForget = nil
        let result = await forgetter.forget(plan, removeNoteLines: removeNoteLines)
        lastForget = result
        reload()
        return result
    }

    /// Delete the conversation the forgotten fact came from — offered after a forget, never done
    /// as part of one (Plan GG decision 3).
    @discardableResult
    func deleteOriginatingConversation() async -> Bool {
        guard let thread = lastForget?.conversationThreadID, let forgetter else { return false }
        let deleted = await forgetter.deleteConversation(thread)
        lastForget = nil
        return deleted
    }

    // MARK: - Correct

    @discardableResult
    func correct(_ fact: MemoryFact, to value: String) -> MemoryCorrectionResult {
        guard let corrector else { return MemoryCorrectionResult(verified: false, newID: nil) }
        let result = corrector.correct(fact, to: value)
        lastCorrectionFailed = !result.verified
        reload()
        return result
    }
}
