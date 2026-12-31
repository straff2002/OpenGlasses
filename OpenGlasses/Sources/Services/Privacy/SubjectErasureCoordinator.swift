import Foundation

/// Who or what is being erased, in the terms the app itself models.
enum ErasureSubject: Equatable {
    /// Somebody the wearer enrolled, met or recorded, by the name the app knows them under.
    case person(String)
    /// One conversation.
    case conversationThread(id: String)
    /// One ingested document.
    case document(id: String)
    /// One remembered fact the wearer asked to forget (Plan GG), with what was confirmed.
    case memoryFact(MemoryFactErasure)

    /// The text an unstructured store has to be searched for. A person is only ever findable in
    /// free prose by their name, and saying so plainly is better than a delete that looks more
    /// precise than it is.
    var searchToken: String {
        switch self {
        case .person(let name): return name.trimmingCharacters(in: .whitespacesAndNewlines)
        case .conversationThread(let id): return id
        case .document(let id): return id
        case .memoryFact(let fact): return fact.id.rendered
        }
    }

    /// Whether the ledger should keep this erasure to replay it if a store comes back. A fact is
    /// not: the wearer may tell it again tomorrow, and a replay would then delete what they asked
    /// to keep. What stops a forgotten fact returning is its tombstone, which yields to the
    /// wearer's own word.
    var isLedgerReplayable: Bool {
        if case .memoryFact = self { return false }
        return true
    }

    var kindLabel: String {
        switch self {
        case .person: return "person"
        case .conversationThread: return "thread"
        case .document: return "document"
        case .memoryFact: return "memoryFact"
        }
    }
}

/// What forgetting one fact reaches, fixed when the wearer confirmed it.
struct MemoryFactErasure: Equatable {
    let id: MemoryFactID
    /// Exact lines of the assistant's notes to remove: the ones the wearer was shown and chose,
    /// plus the fact's own line when the fact *is* a line.
    var noteLines: [String] = []
    /// The key a gateway copy was stored under, when the fact may have been sent to one.
    var gatewayKey: String?
    /// Plan LQ §8: conversation-note points that mention the fact, the ones the wearer was shown
    /// and chose to remove with it.
    var digestPoints: [ConversationDigestPointReference] = []
}

/// What one store did about one subject.
///
/// There is deliberately no `held` field. A legal or medical hold is a real concept in the
/// roadmap, but this app has no hold mechanism today — no store can mark a record exempt from
/// erasure and no UI can set one — so a field that was always `false` would read as a control that
/// exists. When holds land, this is where they belong.
struct ErasureReceipt: Equatable {
    let store: SensitiveStore
    /// The local copy is gone, or was never there.
    let localComplete: Bool
    /// A copy exists somewhere this device cannot reach synchronously, and a tombstone has been
    /// queued for it. Never `true` on the strength of having queued nothing.
    let remotePending: Bool
    /// How many records went. Zero with `localComplete` is the ordinary case: the subject was not
    /// in that store.
    let removed: Int
    /// Set when this store cannot be erased for this subject, saying why. `localComplete` is then
    /// false, because it is not.
    let unsupported: String?

    static func complete(_ store: SensitiveStore, removed: Int = 0,
                         remotePending: Bool = false) -> ErasureReceipt {
        ErasureReceipt(store: store, localComplete: true, remotePending: remotePending,
                       removed: removed, unsupported: nil)
    }

    static func unsupported(_ store: SensitiveStore, _ reason: String) -> ErasureReceipt {
        ErasureReceipt(store: store, localComplete: false, remotePending: false,
                       removed: 0, unsupported: reason)
    }
}

/// W03.2 — erase one subject across every store that can carry them, in dependency order.
///
/// The finding this answers is that forgetting a person removed them from the store the wearer was
/// looking at and left them in the four derived from it. So the order here is not arbitrary:
/// **derived indexes go before their sources**. A recall index rebuilt from a thread that is still
/// there is a resurrection; a thread deleted before its index rows leaves those rows orphaned and
/// still searchable. The same reasoning puts the staged exports first of all — an export is a copy
/// of several stores at once, and a share sheet still holding one would outlive the erasure.
///
/// Every store gets a receipt, including the ones that cannot be erased. The ones that cannot are
/// the point: a recording is not indexed by who is audible in it, a clinical transcript is filed by
/// session rather than by patient, and pretending otherwise would be the failure. Those receipts
/// carry the reason, and `localComplete` is false for them, so a caller summarising the outcome
/// cannot report a completed erasure it did not perform.
@MainActor
final class SubjectErasureCoordinator {

    /// The store handles an erasure needs. All optional: a caller wires what it has, and anything
    /// absent produces a receipt saying the store was not reachable rather than being skipped
    /// silently.
    struct Stores {
        var stagedExports: [StagedExportCoordinator] = []
        var spotlight: SpotlightIndexService?
        var recallIndex: ConversationIndex?
        var vaultDirectories: [URL] = []
        var documents: DocumentStore?
        var brain: BrainStore?
        var semanticMemory: SemanticMemoryStore?
        var social: SocialContextStore?
        var contextualNotes: ContextualNoteStore?
        var objectMemory: ObjectMemoryStore?
        var evolvedSkills: EvolvedSkillStore?
        var agentDocuments: AgentDocumentStore?
        var recordedSessions: RecordedSessionStore?
        var conversations: ConversationStore?
        var offlineQueue: OfflineQueue?
        var capturedManuals: CapturedManualStore?
        var capturedManualDeliveryErasure: ((String) -> Void)?
        var learningCandidates: LearningCandidateStore?
        /// Experience recordings and their audio (Plan IM P1).
        var experienceRecordings: ExperienceRecordingStore?
        var learningEntries: LearningEntryStore?
        /// Each company vault's crew experience set (Plan NF).
        var companyExperience: CompanyExperienceStore?
        var goals: GoalStore?
        /// What the wearer is asked about until it is done (Plan LG).
        var keepAsking: KeepAskingStore?
        /// What the wearer asked to be told about when it turns up (Plan JO).
        var watchers: WatcherStore?
        var activity: ActivityStore?
        /// What the wearer's agents asked for (Plan OB P2).
        var agentActivity: AgentActivityLog?
        var standingApprovals: StandingApprovalStore?
        /// The My Day cards' kept state and draft edits (Plan KT P1).
        var preparedCards: PreparedCardStore?
        /// The wearer's style note for drafts (Plan KT P2).
        var writingStyle: WritingStyleStore?
        /// The phone's checks of pictured tables (Plan JN P3).
        var tableChecks: TableCheckStore?
        /// Job handovers sent to this phone's owner as an expert (Plan KM P2).
        var assistingHandovers: AssistingHandoverStore?
        /// Kept caption sessions (Plan KP P5).
        var captionSessions: CaptionSessionStore?
        /// Meeting notes the model still owes (Plan MX P6).
        var owedMeetingNotes: MeetingNotesOwedStore?
        /// Instant Replay's rolling buffer, which a person erasure clears whole.
        var instantReplay: ReplayBufferService?

        init() {}
    }

    /// The stores an erasure walks, in the order it walks them. Derived before source.
    ///
    /// `SubjectErasureTests` checks this against the registry, so a new store that gains a subject
    /// delete — or a new store holding third-party data — fails until it is wired in here.
    static let order: [SensitiveStore] = [
        // Copies of several stores at once.
        .stagedExports,
        .medicalExports,
        // Derived indexes and projections.
        .spotlightIndex,
        .conversationRecallIndex,
        // Before the ledger: a document's checks are found by the PDF hash its ledger entry holds.
        .tableChecks,
        .vaultLedger,
        // Sources.
        .capturedManuals,
        .ragDocuments,
        .brainGraph,
        .semanticMemory,
        .socialContext,
        .contextualNotes,
        .objectMemory,
        .evolvedSkills,
        .agentDocuments,
        .recordedSessions,
        .captionSessions,
        .owedMeetingNotes,
        .learningCandidates,
        .experienceRecordings,
        .learningEntries,
        .companyExperience,
        .assistingHandovers,
        .activityTrail,
        .agentActivityLog,
        .standingApprovals,
        .goals,
        .keepAsking,
        .watchers,
        .preparedCards,
        .writingStyle,
        .recordings,
        .instantReplayBuffer,
        .jobRecordingBundles,
        .jobRecordingCapture,
        .capturedPhotos,
        .clinicalTranscripts,
        .keychainClinicalCredentials,
        .conversationThreads,
        // The queue that tells a peer to do the same.
        .offlineQueue,
        // Walked so the receipt accounts for them, not because a subject erasure can reach them:
        // a scoped key covers a whole class, and the ledger is the record of this very erasure.
        .keychainScopedDataKeys,
        .erasureLedger,
    ]

    private let stores: Stores
    private let ledger: ErasureLedger?

    /// `ledger` is what makes a completed erasure survive a store coming back (W03.5). Optional
    /// because a replay runs through this same walk and must not record itself as a new erasure.
    init(stores: Stores, ledger: ErasureLedger? = nil) {
        self.stores = stores
        self.ledger = ledger
    }

    // MARK: - Erasure

    /// Erase `subject` everywhere this device can reach, and queue a tombstone for everywhere it
    /// cannot. Returns one receipt per store in `order`.
    @discardableResult
    func erase(_ subject: ErasureSubject, now: Date = Date(),
               recordInLedger: Bool = true) async -> [ErasureReceipt] {
        var receipts: [ErasureReceipt] = []
        var remotePending = false

        for store in Self.order {
            if case .memoryFact(let fact) = subject {
                let receipt = eraseMemoryFact(fact, from: store, remotePending: &remotePending, now: now)
                receipts.append(receipt)
                continue
            }
            let receipt: ErasureReceipt
            switch store {
            case .stagedExports:
                receipt = eraseStagedExports()
            case .medicalExports:
                receipt = .unsupported(store, "a clinical export is a lease, released on share or TTL, "
                                       + "not searchable by subject")
            case .spotlightIndex:
                receipt = await eraseSpotlight()
            case .conversationRecallIndex:
                receipt = eraseRecallIndex(subject)
            case .tableChecks:
                receipt = eraseTableChecks(subject)
            case .vaultLedger:
                receipt = eraseVaultLedger(subject)
            case .capturedManuals:
                receipt = eraseCapturedManuals(subject)
            case .ragDocuments:
                receipt = eraseDocuments(subject)
            case .brainGraph:
                receipt = eraseBrain(subject)
            case .semanticMemory:
                let made = eraseSemanticMemory(subject)
                if made.localComplete { remotePending = true }
                receipt = made
            case .socialContext:
                receipt = eraseSocial(subject)
            case .contextualNotes:
                receipt = eraseContextualNotes(subject)
            case .objectMemory:
                receipt = eraseObjectMemory(subject)
            case .evolvedSkills:
                receipt = eraseEvolvedSkills(subject)
            case .agentDocuments:
                receipt = eraseAgentDocuments(subject)
            case .recordedSessions:
                receipt = eraseRecordedSessions(subject)
            case .captionSessions:
                receipt = eraseCaptionSessions(subject)
            case .owedMeetingNotes:
                receipt = eraseOwedMeetingNotes(subject)
            case .learningCandidates:
                receipt = eraseLearningCandidates(subject)
            case .experienceRecordings:
                receipt = eraseExperienceRecordings(subject)
            case .learningEntries:
                receipt = eraseLearningEntries(subject)
            case .companyExperience:
                receipt = eraseCompanyExperience(subject)
            case .assistingHandovers:
                receipt = eraseAssistingHandovers(subject)
            case .activityTrail:
                receipt = eraseActivityTrail(subject)
            case .agentActivityLog:
                receipt = eraseAgentActivity(subject)
            case .standingApprovals:
                receipt = eraseStandingApprovals(subject)
            case .goals:
                receipt = eraseGoals(subject)
            case .keepAsking:
                receipt = eraseKeepAsking(subject)
            case .watchers:
                receipt = eraseWatchers(subject)
            case .preparedCards:
                receipt = erasePreparedCards(subject)
            case .writingStyle:
                receipt = eraseWritingStyle(subject)
            case .recordings:
                receipt = .unsupported(store, "a recording is not indexed by who is audible in it; "
                                       + "erasure is per file from the recordings screen")
            case .instantReplayBuffer:
                receipt = eraseInstantReplay(subject)
            case .jobRecordingBundles:
                receipt = .unsupported(store, "a recorded job is not indexed by who appears in it; "
                                       + "it is removed with its job, and its media a week after "
                                       + "the office has it")
            case .jobRecordingCapture:
                receipt = .unsupported(store, "a job being recorded is not indexed by who appears in it; "
                                       + "it is sealed into its bundle when the recording stops, "
                                       + "and removed with its job")
            case .capturedPhotos:
                receipt = .unsupported(store, "a photo is not indexed by who appears in it; "
                                       + "erasure is per file, in Photos")
            case .clinicalTranscripts:
                receipt = .unsupported(store, "transcripts are filed by session, not by patient; "
                                       + "clinical retention is what removes them")
            case .keychainClinicalCredentials:
                receipt = .unsupported(store, "clinical context is keyed by FHIR server, not by person")
            case .conversationThreads:
                receipt = eraseConversations(subject)
            case .offlineQueue:
                receipt = eraseQueue(subject, remotePending: remotePending, now: now)
            case .keychainScopedDataKeys:
                receipt = .unsupported(store, "a scoped key seals a whole class; destroying it to "
                                       + "forget one person would make everybody else's records "
                                       + "unreadable too. Use a class erasure for that")
            case .erasureLedger:
                receipt = .unsupported(store, "the ledger is the record of this erasure, and it is "
                                       + "what makes it survive a store coming back; removing the "
                                       + "entry would undo the erasure it describes")
            default:
                receipt = .unsupported(store, "not wired into the erasure walk")
            }
            receipts.append(receipt)
        }

        PrivacyLog.store(.subjectErasure, .cleared,
                         count: receipts.filter(\.localComplete).count,
                         total: receipts.count)
        if recordInLedger, subject.isLedgerReplayable, let ledger {
            // Logical coverage, and it says why: the walk unlinks files and deletes rows, and only
            // the two classes with a scoped key of their own can claim more than that.
            ledger.record(
                .subject(kind: subject.kindLabel, token: subject.searchToken),
                coverage: .logicalOnly("the walk removes rows and files; only a class with a key "
                                       + "of its own can reach a copy that already left this phone"),
                storesCompleted: receipts.filter(\.localComplete).count,
                storesWalked: receipts.count,
                now: now)
        }
        return receipts
    }

    /// A one-line, content-free summary a caller can put in front of the wearer.
    static func summary(_ receipts: [ErasureReceipt]) -> String {
        let done = receipts.filter { $0.localComplete }.count
        let removed = receipts.reduce(0) { $0 + $1.removed }
        let pending = receipts.contains { $0.remotePending }
        let blocked = receipts.filter { $0.unsupported != nil }.count
        var text = "Erased \(removed) record(s) across \(done) store(s)."
        if pending { text += " A copy on a connected peer is queued for deletion and not confirmed yet." }
        if blocked > 0 { text += " \(blocked) store(s) cannot be erased by subject; see the receipt." }
        return text
    }

    // MARK: - One remembered fact

    /// The walk for one fact. Most stores do not hold remembered facts, and say so with an empty
    /// completed receipt; the transcript is the honest exception — the fact is still in the
    /// conversation where it was said, and that is not this walk's to delete.
    private func eraseMemoryFact(_ fact: MemoryFactErasure, from store: SensitiveStore,
                                 remotePending: inout Bool, now: Date) -> ErasureReceipt {
        let id = fact.id
        switch store {
        case .stagedExports:
            // A staged archive is a copy of memory; revoke it rather than search inside it.
            return eraseStagedExports()

        case .brainGraph:
            guard [.brainEdge, .brainNeed, .projectNote].contains(id.store) else { return .complete(store) }
            guard let brain = stores.brain else {
                return .unsupported(store, "no brain store was supplied")
            }
            switch id.store {
            case .brainEdge: return .complete(store, removed: brain.forgetEdge(id: id.recordID))
            case .brainNeed: return .complete(store, removed: brain.deleteNeed(id: id.recordID) ? 1 : 0)
            default: return .complete(store, removed: brain.deleteProjectMemory(id: id.recordID) ? 1 : 0)
            }

        case .semanticMemory:
            guard [.semantic, .diary].contains(id.store) else { return .complete(store) }
            guard let memory = stores.semanticMemory else {
                return .unsupported(store, "no memory store was supplied")
            }
            if id.store == .diary {
                let existed = memory.diaryEntry(id: id.recordID) != nil
                guard memory.deleteDiary(id: id.recordID) else {
                    return .unsupported(store, "the observation could not be deleted; it is still saved")
                }
                return .complete(store, removed: existed ? 1 : 0)
            }
            let existed = memory.entry(id: id.recordID) != nil
            guard memory.forgetFact(entryID: id.recordID) else {
                return .unsupported(store, "the fact could not be deleted; it is still saved")
            }
            // The remember path copies facts to a connected gateway, which has no delete. The
            // queue below carries a deletion request and the receipt says it is unconfirmed.
            remotePending = existed && fact.gatewayKey != nil
            return ErasureReceipt(store: store, localComplete: true, remotePending: remotePending,
                                  removed: existed ? 1 : 0, unsupported: nil)

        case .objectMemory:
            guard id.store == .object else { return .complete(store) }
            guard let objects = stores.objectMemory else {
                return .unsupported(store, "no object memory was supplied")
            }
            return .complete(store, removed: objects.delete(id.recordID) ? 1 : 0)

        case .agentDocuments:
            guard !fact.noteLines.isEmpty else { return .complete(store) }
            guard let documents = stores.agentDocuments else {
                return .unsupported(store, "no agent document store was supplied")
            }
            return .complete(store, removed: documents.removeMemoryLines(exactly: fact.noteLines))

        case .conversationThreads:
            // Plan LQ: a conversation's note is the one thing in this store a forget removes as
            // itself. It is cleared and marked so it is not written again; the thread stays.
            if id.store == .conversationDigest {
                guard let conversations = stores.conversations else {
                    return .unsupported(store, "no conversation store was supplied")
                }
                guard conversations.forgetDigest(threadId: id.recordID) else {
                    return .unsupported(store, "the conversation note could not be forgotten; it is still saved")
                }
                return .complete(store, removed: 1)
            }
            let points = fact.digestPoints.isEmpty
                ? 0 : (stores.conversations?.removeDigestPoints(fact.digestPoints) ?? 0)
            return ErasureReceipt(store: store, localComplete: false, remotePending: false, removed: points,
                                  unsupported: "a conversation is not memory; the fact is still in the "
                                    + "conversation where it was said, and deleting that is offered separately")

        case .offlineQueue:
            guard remotePending, let key = fact.gatewayKey else { return .complete(store) }
            guard let queue = stores.offlineQueue else {
                return .unsupported(store, "no offline queue was supplied")
            }
            // The gateway was given the fact under its key; that is what it needs to delete it.
            queue.enqueue(QueuedOp.make(
                kind: .subjectErasure,
                sessionId: "erasure",
                json: ["subjectKind": "memoryFact",
                       "subject": key,
                       "requestedAt": now.timeIntervalSince1970]))
            return ErasureReceipt(store: store, localComplete: true, remotePending: true,
                                  removed: 0, unsupported: nil)

        default:
            // Recall indexes, documents, recordings and the rest are not where a remembered
            // fact is kept.
            return .complete(store)
        }
    }

    // MARK: - Per-store

    private func eraseStagedExports() -> ErasureReceipt {
        guard !stores.stagedExports.isEmpty else {
            return .unsupported(.stagedExports, "no export coordinator was supplied")
        }
        // An export is a copy of several stores at once and carries no index of its own, so the
        // only correct answer is to revoke every staged archive rather than search inside them.
        let removed = stores.stagedExports.reduce(0) { $0 + $1.revokeAll() }
        return .complete(.stagedExports, removed: removed)
    }

    private func eraseSpotlight() async -> ErasureReceipt {
        guard let spotlight = stores.spotlight else {
            return .unsupported(.spotlightIndex, "no Spotlight service was supplied")
        }
        // The donation is a projection of the stores below; purging and letting the next refresh
        // rebuild from what survives is what keeps the index from outliving its sources.
        await spotlight.purgeAll()
        return .complete(.spotlightIndex)
    }

    private func eraseRecallIndex(_ subject: ErasureSubject) -> ErasureReceipt {
        guard let index = stores.recallIndex else {
            return .unsupported(.conversationRecallIndex, "no recall index was supplied")
        }
        switch subject {
        case .conversationThread(let id):
            index.delete(threadID: id)
            return .complete(.conversationRecallIndex)
        case .person, .document, .memoryFact:
            // The index is full-text, so the honest reach is the same one recall itself uses:
            // find the turns that mention the subject, then delete exactly those rows.
            let hits = index.search(phrase: subject.searchToken, limit: 500)
            guard !hits.isEmpty else { return .complete(.conversationRecallIndex) }
            index.delete(messageIDs: hits.map(\.id))
            return .complete(.conversationRecallIndex, removed: hits.count)
        }
    }

    /// A document's checks go with it, found by the hash of the PDF its tables were read from; a
    /// person's go when a check names them as who checked. Both from the phone's own store and
    /// from the vault's own file in each vault directory supplied.
    private func eraseTableChecks(_ subject: ErasureSubject) -> ErasureReceipt {
        guard let store = stores.tableChecks else {
            return .unsupported(.tableChecks, "no table-check store was supplied")
        }
        switch subject {
        case .document(let id):
            // A photographed manual's tables are checked on this phone only, keyed by the captured
            // revision's identity (Plan JN P4); the revision is read before its source goes.
            if id.hasPrefix("captured:"), let captured = stores.capturedManuals {
                guard let revisions = try? captured.manifests(currentOnly: false) else {
                    return .unsupported(.tableChecks, "photographed manuals are unavailable; retry when protected data is available")
                }
                return .complete(.tableChecks, removed: CapturedManualTables.forgetChecks(
                    of: revisions.filter { $0.documentID == id }, in: store))
            }
            guard !stores.vaultDirectories.isEmpty else {
                return .unsupported(.tableChecks, "no vault directory was supplied, so the document's PDF cannot be named")
            }
            var removed = 0
            for directory in stores.vaultDirectories {
                let hashes = Set(VaultDocumentLedger.load(from: directory).entries
                    .filter { $0.documentId == id }.map(\.tablesHash))
                removed += VaultTableChecks.forget(documentHashes: hashes, vaultId: directory.lastPathComponent,
                                                   overlay: directory, baseline: nil, home: .vaultFile,
                                                   phoneStore: store)
            }
            return .complete(.tableChecks, removed: removed)
        case .person(let name):
            var removed = store.forget(checkedBy: name)
            let wanted = TableChecks.normalised(name).lowercased()
            for directory in stores.vaultDirectories where !wanted.isEmpty {
                let url = directory.appendingPathComponent(TableChecksFile.fileName)
                guard let data = try? Data(contentsOf: url) else { continue }
                let checks = TableChecksFile.parse(data).checks
                let kept = checks.filter { TableChecks.normalised($0.by).lowercased() != wanted }
                guard kept.count != checks.count else { continue }
                if (try? VaultTableChecks.writeVaultFile(kept, overlay: directory)) != nil {
                    removed += checks.count - kept.count
                }
            }
            return .complete(.tableChecks, removed: removed)
        case .conversationThread, .memoryFact:
            return .complete(.tableChecks)   // nothing in a check is keyed by either
        }
    }

    private func eraseVaultLedger(_ subject: ErasureSubject) -> ErasureReceipt {
        guard case .document(let id) = subject else {
            return .complete(.vaultLedger)   // nothing in the ledger is keyed by anything else
        }
        guard !stores.vaultDirectories.isEmpty else {
            return .unsupported(.vaultLedger, "no vault directory was supplied")
        }
        var removed = 0
        for directory in stores.vaultDirectories {
            if (try? VaultDocumentLedger.forget(documentId: id, in: directory)) ?? nil != nil {
                removed += 1
            }
        }
        return .complete(.vaultLedger, removed: removed)
    }

    private func eraseCapturedManuals(_ subject: ErasureSubject) -> ErasureReceipt {
        guard let captured = stores.capturedManuals else {
            return .unsupported(.capturedManuals, "no photographed-manual store was supplied")
        }
        if case .memoryFact = subject { return .complete(.capturedManuals) }
        do {
            let count = try captured.deleteMatching { metadata, text in
                let matches: Bool
                switch subject {
                case .document(let id): matches = id == "captured:\(metadata.key)"
                case .conversationThread(let id): matches = metadata.sessionID == id || metadata.conversationThreadID == id
                case .person:
                    let token = subject.searchToken
                    matches = !token.isEmpty && [text, metadata.title, metadata.author, metadata.jobReference,
                        metadata.statedModel, metadata.serial].contains { $0.localizedCaseInsensitiveContains(token) }
                case .memoryFact: matches = false
                }
                if matches {
                    stores.capturedManualDeliveryErasure?(metadata.captureID)
                    // The checks of its tables go with the capture, every revision's (Plan JN P4).
                    if let checks = stores.tableChecks {
                        let revisions = ((try? captured.manifests(currentOnly: false)) ?? [])
                            .filter { $0.captureID == metadata.captureID }
                        CapturedManualTables.forgetChecks(of: revisions, in: checks)
                    }
                    // Forget removes the entire capture, including retained revisions. Retract
                    // every derived revision even when source deletion needs an unlock/retry.
                    for document in stores.documents?.documents ?? []
                        where document.id.hasPrefix("captured:\(metadata.captureID):") {
                        stores.documents?.forget(documentId: document.id)
                    }
                }
                return matches
            }
            // There is no remote delete protocol for a captured report in v1.
            return .complete(.capturedManuals, removed: count)
        } catch {
            return .unsupported(.capturedManuals, "photographed-manual erasure is incomplete; retry when protected data is available")
        }
    }

    private func eraseDocuments(_ subject: ErasureSubject) -> ErasureReceipt {
        guard let documents = stores.documents else {
            return .unsupported(.ragDocuments, "no document store was supplied")
        }
        switch subject {
        case .document(let id):
            documents.forget(documentId: id)
            return .complete(.ragDocuments, removed: 1)
        case .person:
            let ids = Set(documents.passages(containingToken: subject.searchToken, limit: 500)
                .map(\.documentId))
            ids.forEach { documents.forget(documentId: $0) }
            return .complete(.ragDocuments, removed: ids.count)
        case .conversationThread, .memoryFact:
            return .complete(.ragDocuments)
        }
    }

    private func eraseBrain(_ subject: ErasureSubject) -> ErasureReceipt {
        guard let brain = stores.brain else {
            return .unsupported(.brainGraph, "no brain store was supplied")
        }
        guard case .person(let name) = subject else { return .complete(.brainGraph) }
        brain.forget(entityName: name)
        return .complete(.brainGraph, removed: 1)
    }

    private func eraseSemanticMemory(_ subject: ErasureSubject) -> ErasureReceipt {
        guard let memory = stores.semanticMemory else {
            return .unsupported(.semanticMemory, "no memory store was supplied")
        }
        // Memories are key/value and the value is free prose, so both halves have to be searched —
        // in every namespace. This used to scan only the shared cache and delete through
        // `forget(_:)`, which deletes from the *active persona's* namespace: under a persona the
        // shared row survived, and no persona's own facts were ever reached at all.
        let doomed = memory.entries(mentioning: subject.searchToken)
        doomed.forEach { memory.forget(key: $0.keyName, namespace: $0.namespace) }
        // The remember path copies to a connected gateway; this device cannot confirm that copy is
        // gone, so the receipt says pending and the queue below carries the request.
        return ErasureReceipt(store: .semanticMemory, localComplete: true, remotePending: true,
                              removed: doomed.count, unsupported: nil)
    }

    private func eraseSocial(_ subject: ErasureSubject) -> ErasureReceipt {
        guard let social = stores.social else {
            return .unsupported(.socialContext, "no social store was supplied")
        }
        guard case .person(let name) = subject else { return .complete(.socialContext) }
        let before = social.facts(for: name).count
        social.clearFacts(for: name)
        return .complete(.socialContext, removed: before)
    }

    private func eraseContextualNotes(_ subject: ErasureSubject) -> ErasureReceipt {
        guard let notes = stores.contextualNotes else {
            return .unsupported(.contextualNotes, "no note store was supplied")
        }
        return .complete(.contextualNotes, removed: notes.deleteMatching(subject.searchToken))
    }

    private func eraseObjectMemory(_ subject: ErasureSubject) -> ErasureReceipt {
        guard let objects = stores.objectMemory else {
            return .unsupported(.objectMemory, "no object memory was supplied")
        }
        let token = subject.searchToken.lowercased()
        let doomed = objects.all().filter {
            $0.objectName.lowercased().contains(token)
                || $0.locationDescription.lowercased().contains(token)
        }
        doomed.forEach { _ = objects.delete($0.objectName) }
        return .complete(.objectMemory, removed: doomed.count)
    }

    private func eraseEvolvedSkills(_ subject: ErasureSubject) -> ErasureReceipt {
        guard let skills = stores.evolvedSkills else {
            return .unsupported(.evolvedSkills, "no skill store was supplied")
        }
        return .complete(.evolvedSkills, removed: skills.deleteMatching(subject.searchToken))
    }

    private func eraseAgentDocuments(_ subject: ErasureSubject) -> ErasureReceipt {
        guard let documents = stores.agentDocuments else {
            return .unsupported(.agentDocuments, "no agent document store was supplied")
        }
        return .complete(.agentDocuments, removed: documents.removeLines(containing: subject.searchToken))
    }

    private func eraseRecordedSessions(_ subject: ErasureSubject) -> ErasureReceipt {
        guard let sessions = stores.recordedSessions else {
            return .unsupported(.recordedSessions, "no recorded session store was supplied")
        }
        let token = subject.searchToken.lowercased()
        let doomed = sessions.sessions.filter {
            $0.title.lowercased().contains(token) || $0.transcript.lowercased().contains(token)
        }
        doomed.forEach { sessions.delete($0) }
        return .complete(.recordedSessions, removed: doomed.count)
    }

    /// A kept caption session that mentions the person goes whole (Plan KP P5): what was said,
    /// its translation and the speakers' names are all searched. A thread or a document is not
    /// what a session is about, so those subjects find nothing here.
    /// A replay segment is not indexed by who appears in it, so forgetting a person clears the
    /// whole buffer: it is at most a couple of minutes of video, and it is gone from the phone
    /// within that anyway. A thread, a document or a fact is never in it.
    private func eraseInstantReplay(_ subject: ErasureSubject) -> ErasureReceipt {
        guard let replay = stores.instantReplay else {
            return .unsupported(.instantReplayBuffer, "no Instant Replay buffer was supplied to clear")
        }
        guard case .person = subject else { return .complete(.instantReplayBuffer) }
        return .complete(.instantReplayBuffer, removed: replay.deleteAll())
    }

    private func eraseOwedMeetingNotes(_ subject: ErasureSubject) -> ErasureReceipt {
        guard let owed = stores.owedMeetingNotes else {
            return .unsupported(.owedMeetingNotes, "no store of owed meeting notes was supplied")
        }
        guard case .person = subject else { return .complete(.owedMeetingNotes) }
        return .complete(.owedMeetingNotes, removed: owed.deleteMatching(subject.searchToken))
    }

    private func eraseCaptionSessions(_ subject: ErasureSubject) -> ErasureReceipt {
        guard let sessions = stores.captionSessions else {
            return .unsupported(.captionSessions, "no store of kept caption sessions was supplied")
        }
        guard case .person = subject else { return .complete(.captionSessions) }
        return .complete(.captionSessions, removed: sessions.deleteMatching(subject.searchToken))
    }

    /// A team-learning candidate that names the subject goes whole (Plan FP P1). The job record
    /// keeps that one was filed — an id, a status, a machine and a date — which names nobody.
    private func eraseLearningCandidates(_ subject: ErasureSubject) -> ErasureReceipt {
        guard let candidates = stores.learningCandidates else {
            return .unsupported(.learningCandidates, "no team-learning candidate store was supplied")
        }
        guard case .person = subject else { return .complete(.learningCandidates) }
        return .complete(.learningCandidates, removed: candidates.deleteMatching(subject.searchToken))
    }

    /// An experience recording whose transcript names the subject goes whole, its audio with it
    /// (Plan IM P1): the audio is not searchable, so the transcript is what finds it.
    private func eraseExperienceRecordings(_ subject: ErasureSubject) -> ErasureReceipt {
        guard let recordings = stores.experienceRecordings else {
            return .unsupported(.experienceRecordings, "no experience recording store was supplied")
        }
        guard case .person = subject else { return .complete(.experienceRecordings) }
        return .complete(.experienceRecordings, removed: recordings.deleteMatching(subject.searchToken))
    }

    /// An approved team learning that names the subject goes whole, history included (Plan FP
    /// P2). Its retrieval documents are in the `learning:` namespaces, which `.ragDocuments`
    /// already searches for the same name.
    private func eraseLearningEntries(_ subject: ErasureSubject) -> ErasureReceipt {
        guard let entries = stores.learningEntries else {
            return .unsupported(.learningEntries, "no team-learning entry store was supplied")
        }
        guard case .person = subject else { return .complete(.learningEntries) }
        return .complete(.learningEntries, removed: entries.deleteMatching(subject.searchToken))
    }

    /// A crew experience entry that names the subject goes (Plan NF). Its retrieval documents are
    /// in the `learning:` namespaces, which `.ragDocuments` already searches for the same name; the
    /// set's sequence stays, so the same set is not applied again over the erasure.
    private func eraseCompanyExperience(_ subject: ErasureSubject) -> ErasureReceipt {
        guard let experience = stores.companyExperience else {
            return .unsupported(.companyExperience, "no crew experience store was supplied")
        }
        guard case .person = subject else { return .complete(.companyExperience) }
        return .complete(.companyExperience, removed: experience.deleteMatching(subject.searchToken))
    }

    /// Trail rows that name the person (Plan IW P1). A thread or a document is not what a row is
    /// about, so those subjects find nothing here.
    private func eraseActivityTrail(_ subject: ErasureSubject) -> ErasureReceipt {
        guard let activity = stores.activity else {
            return .unsupported(.activityTrail, "no activity trail was supplied")
        }
        guard case .person = subject else { return .complete(.activityTrail) }
        return .complete(.activityTrail, removed: activity.forget(matching: subject.searchToken))
    }

    /// What was always allowed for the person, such as messages to them.
    private func eraseStandingApprovals(_ subject: ErasureSubject) -> ErasureReceipt {
        guard let approvals = stores.standingApprovals else {
            return .unsupported(.standingApprovals, "no list of standing approvals was supplied")
        }
        guard case .person = subject else { return .complete(.standingApprovals) }
        return .complete(.standingApprovals, removed: approvals.forget(matching: subject.searchToken))
    }

    /// Agents' calls that name the person (Plan OB P2). A note the agent sent is in the saved notes, which are not indexed by person.
    private func eraseAgentActivity(_ subject: ErasureSubject) -> ErasureReceipt {
        guard let activity = stores.agentActivity else {
            return .unsupported(.agentActivityLog, "no agent activity list was supplied")
        }
        guard case .person = subject else { return .complete(.agentActivityLog) }
        return .complete(.agentActivityLog, removed: activity.forget(matching: subject.searchToken))
    }

    /// Goals that name the person, whole (Plan IW P1).
    /// A handover sent to this phone's owner as an expert that names the subject goes whole,
    /// photos and clock included (Plan KM P2): it is another organisation's job, and half of it is
    /// not kept.
    private func eraseAssistingHandovers(_ subject: ErasureSubject) -> ErasureReceipt {
        guard let handovers = stores.assistingHandovers else {
            return .unsupported(.assistingHandovers, "no store of handovers sent to this expert was supplied")
        }
        guard case .person = subject else { return .complete(.assistingHandovers) }
        return .complete(.assistingHandovers, removed: handovers.deleteMatching(subject.searchToken))
    }

    private func eraseGoals(_ subject: ErasureSubject) -> ErasureReceipt {
        guard let goals = stores.goals else {
            return .unsupported(.goals, "no goal store was supplied")
        }
        guard case .person = subject else { return .complete(.goals) }
        guard !goals.isUnreadable else {
            return .unsupported(.goals, "the goals file could not be opened; nothing in it was changed")
        }
        return .complete(.goals, removed: goals.forget(matching: subject.searchToken))
    }

    /// Reminders that keep asking and name the person, whole (Plan LG). Their notifications go with
    /// them: the service refills its window on every change to this store.
    private func eraseKeepAsking(_ subject: ErasureSubject) -> ErasureReceipt {
        guard let asking = stores.keepAsking else {
            return .unsupported(.keepAsking, "no keep-asking store was supplied")
        }
        guard case .person = subject else { return .complete(.keepAsking) }
        guard !asking.isUnreadable else {
            return .unsupported(.keepAsking, "the keep-asking file could not be opened; nothing in it was changed")
        }
        return .complete(.keepAsking, removed: asking.forget(matching: subject.searchToken))
    }

    /// Watchers on the person, whole, and from the others what they found about them (Plan JO).
    private func eraseWatchers(_ subject: ErasureSubject) -> ErasureReceipt {
        guard let watchers = stores.watchers else {
            return .unsupported(.watchers, "no watcher store was supplied")
        }
        guard case .person = subject else { return .complete(.watchers) }
        guard !watchers.isUnreadable else {
            return .unsupported(.watchers, "the watchers file could not be opened; nothing in it was changed")
        }
        return .complete(.watchers, removed: watchers.forget(matching: subject.searchToken))
    }

    private func erasePreparedCards(_ subject: ErasureSubject) -> ErasureReceipt {
        guard let cards = stores.preparedCards else {
            return .unsupported(.preparedCards, "no card store was supplied")
        }
        guard case .person = subject else { return .complete(.preparedCards) }
        return .complete(.preparedCards, removed: cards.forget(matching: subject.searchToken))
    }

    private func eraseWritingStyle(_ subject: ErasureSubject) -> ErasureReceipt {
        guard let style = stores.writingStyle else {
            return .unsupported(.writingStyle, "no style store was supplied")
        }
        guard case .person = subject else { return .complete(.writingStyle) }
        return .complete(.writingStyle, removed: style.forget(matching: subject.searchToken))
    }

    private func eraseConversations(_ subject: ErasureSubject) -> ErasureReceipt {
        guard let conversations = stores.conversations else {
            return .unsupported(.conversationThreads, "no conversation store was supplied")
        }
        switch subject {
        case .conversationThread(let id):
            conversations.deleteThread(id)
            return .complete(.conversationThreads, removed: 1)
        case .person:
            // A thread is not about one person, so deleting whole threads because a name appears
            // in them would erase the wearer's own record of unrelated conversations. The turns
            // that mention the subject are already gone from the recall index above; the thread
            // text itself is left, and the receipt says so.
            //
            // The thread's own derived notes are another matter (Plan KK): a timeline entry is
            // re-sent on every turn, so one naming the person is cleared here, derived before
            // source, like the recall index. Cleared rather than removed, so its span stays
            // covered and the summary pass cannot write the name back from the thread text. The
            // receipt stays unsupported because the text it was made from is still there.
            // Plan LQ §8: the thread's note too — points naming them go, and a headline naming
            // them clears the note and marks it so it is not written back.
            //
            // Plan OB: an agent's message that names them goes whole. It is what an agent sent, not
            // the wearer's own record, and Agent activity has just dropped the same text.
            let agentsReached = conversations.dropAgentMessages(naming: subject.searchToken) != nil
            let notesReached = conversations.dropDigestPoints(naming: subject.searchToken) != nil && agentsReached
            guard conversations.dropTimelineEntries(naming: subject.searchToken) != nil, notesReached else {
                return .unsupported(.conversationThreads,
                                    "a thread is not about one subject; its matching turns are "
                                        + "removed from the recall index, but the conversation store "
                                        + "is locked, so its notes naming them were not reached")
            }
            return .unsupported(.conversationThreads,
                                "a thread is not about one subject; its matching turns are removed "
                                    + "from the recall index and its notes naming them are cleared "
                                    + "instead")
        case .document, .memoryFact:
            return .unsupported(.conversationThreads,
                                "a thread is not about one subject; its matching turns are removed "
                                    + "from the recall index instead")
        }
    }

    private func eraseQueue(_ subject: ErasureSubject, remotePending: Bool,
                            now: Date) -> ErasureReceipt {
        guard let queue = stores.offlineQueue else {
            return .unsupported(.offlineQueue, "no offline queue was supplied")
        }
        // Two jobs. First, anything already queued that carries the subject must not go out after
        // the wearer asked for it to be forgotten — a pending op is a copy waiting to be sent.
        let token = subject.searchToken.lowercased()
        let carriers = queue.all(limit: 5000).filter {
            String(data: $0.payload, encoding: .utf8)?.lowercased().contains(token) == true
        }
        carriers.forEach { queue.delete(id: $0.id) }

        // Second, the tombstone. It carries the subject's identity because that is what a peer
        // needs to delete, and nothing else about them. It stays pending until a sink acknowledges
        // it, which is what makes `remotePending` an honest answer rather than a hope.
        guard remotePending else {
            return .complete(.offlineQueue, removed: carriers.count)
        }
        queue.enqueue(QueuedOp.make(
            kind: .subjectErasure,
            sessionId: "erasure",
            json: ["subjectKind": subject.kindLabel,
                   "subject": subject.searchToken,
                   "requestedAt": now.timeIntervalSince1970]))
        return ErasureReceipt(store: .offlineQueue, localComplete: true, remotePending: true,
                              removed: carriers.count, unsupported: nil)
    }
}
