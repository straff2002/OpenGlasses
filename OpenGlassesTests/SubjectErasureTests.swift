import XCTest
@testable import OpenGlasses

/// W03.2 — the canary. One synthetic person is seeded into every store that can carry them, erased
/// through the coordinator, and then looked for again in each store's own read and search API,
/// in what prompt assembly would put in front of the model, and in what an export would carry.
///
/// The seeding matters as much as the erasing. The finding behind this work is that a forget
/// removed a person from the store the wearer was looking at and left them in the stores derived
/// from it, so a test that seeds only one store proves nothing. Every store here is a fresh
/// instance over a temporary directory or a throwaway preference domain: nothing touches the
/// wearer's own data, and nothing reaches a `.shared` service that would talk to the glasses SDK.
@MainActor
final class SubjectErasureTests: XCTestCase {

    /// A name shaped like a person's and shared by no other test. Single alphabetic word so FTS5
    /// and the document tokenizer both index it as one term.
    private let canary = "Zylkorath"

    private var workspace: URL!
    private var suiteName = ""
    private var defaults: UserDefaults!

    private var conversations: ConversationStore!
    private var recallIndex: ConversationIndex!
    private var memory: SemanticMemoryStore!
    private var brain: BrainStore!
    private var documents: DocumentStore!
    private var social: SocialContextStore!
    private var contextualNotes: ContextualNoteStore!
    private var objectMemory: ObjectMemoryStore!
    private var evolvedSkills: EvolvedSkillStore!
    private var agentDocuments: AgentDocumentStore!
    private var recordedSessions: RecordedSessionStore!
    private var queue: OfflineQueue!
    private var exports: StagedExportCoordinator!
    private var spotlight: RecordingSpotlightIndexer!
    private var learningCandidates: LearningCandidateStore!
    private var experienceRecordings: ExperienceRecordingStore!
    private var goals: GoalStore!
    private var keepAsking: KeepAskingStore!
    private var watchers: WatcherStore!
    private var activity: ActivityStore!
    private var agentActivity: AgentActivityLog!
    private var standingApprovals: StandingApprovalStore!
    private var captionSessions: CaptionSessionStore!
    private var preparedCards: PreparedCardStore!
    private var writingStyle: WritingStyleStore!

    private var queuePath: URL { workspace.appendingPathComponent("offline_queue.sqlite") }

    override func setUp() {
        super.setUp()
        workspace = FileManager.default.temporaryDirectory
            .appendingPathComponent("SubjectErasure_\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        suiteName = "SubjectErasureTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)

        conversations = ConversationStore(directory: workspace)
        recallIndex = ConversationIndex(dbURL: workspace.appendingPathComponent("recall.sqlite"))
        memory = SemanticMemoryStore(directory: workspace)
        brain = BrainStore(directory: workspace)
        documents = DocumentStore(directory: workspace)
        social = SocialContextStore(directory: workspace, defaults: defaults)
        contextualNotes = ContextualNoteStore(defaults: defaults)
        objectMemory = ObjectMemoryStore(defaults: defaults)
        evolvedSkills = EvolvedSkillStore(directory: workspace)
        agentDocuments = AgentDocumentStore(directory: workspace)
        recordedSessions = RecordedSessionStore(documentsDirectory: workspace)
        queue = OfflineQueue(path: queuePath)
        spotlight = RecordingSpotlightIndexer()
        learningCandidates = LearningCandidateStore(directory: workspace)
        experienceRecordings = ExperienceRecordingStore(directory: workspace)
        goals = GoalStore(directory: workspace, hipaaRetentionDays: { nil })
        keepAsking = KeepAskingStore(directory: workspace)
        watchers = WatcherStore(directory: workspace)
        activity = ActivityStore(directory: workspace, hipaaMode: { false }, hipaaRetentionDays: { nil })
        agentActivity = AgentActivityLog(backing: AgentActivityLog.device(directory: workspace.appendingPathComponent("AgentRelay", isDirectory: true)))
        standingApprovals = StandingApprovalStore(directory: workspace.appendingPathComponent("StandingApprovals", isDirectory: true))
        captionSessions = makeCaptionSessions()
        preparedCards = PreparedCardStore(directory: workspace.appendingPathComponent("PreparedCards", isDirectory: true))
        writingStyle = WritingStyleStore(directory: workspace.appendingPathComponent("PreparedCards", isDirectory: true))
        exports = StagedExportCoordinator(
            channel: .agentExport, rootDirectoryName: "unused",
            store: ProtectedExportFileStore(
                rootDirectoryName: "unused",
                root: workspace.appendingPathComponent("exports", isDirectory: true)))
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        // XCTest keeps the case alive until the run ends, so the SQLite-backed stores have to be
        // released here — closing their connections — before their files are unlinked.
        recallIndex = nil
        memory = nil
        brain = nil
        documents = nil
        evolvedSkills = nil
        queue = nil
        try? FileManager.default.removeItem(at: workspace)
        super.tearDown()
    }

    // MARK: - Fixtures

    private func makeCaptionSessions() -> CaptionSessionStore {
        CaptionSessionStore(directory: workspace.appendingPathComponent("CaptionSessions", isDirectory: true),
                            isEnabled: { true }, hipaaMode: { false })
    }

    private func makeStores() -> SubjectErasureCoordinator.Stores {
        var stores = SubjectErasureCoordinator.Stores()
        stores.stagedExports = [exports]
        stores.spotlight = SpotlightIndexService(indexer: spotlight, defaults: defaults)
        stores.recallIndex = recallIndex
        stores.vaultDirectories = [workspace]
        stores.documents = documents
        stores.brain = brain
        stores.semanticMemory = memory
        stores.social = social
        stores.contextualNotes = contextualNotes
        stores.objectMemory = objectMemory
        stores.evolvedSkills = evolvedSkills
        stores.agentDocuments = agentDocuments
        stores.recordedSessions = recordedSessions
        stores.conversations = conversations
        stores.offlineQueue = queue
        stores.learningCandidates = learningCandidates
        stores.experienceRecordings = experienceRecordings
        stores.goals = goals
        stores.keepAsking = keepAsking
        stores.watchers = watchers
        stores.activity = activity
        stores.agentActivity = agentActivity
        stores.standingApprovals = standingApprovals
        stores.captionSessions = captionSessions
        stores.preparedCards = preparedCards
        stores.writingStyle = writingStyle
        return stores
    }

    /// Put the subject into every store the walk can reach.
    private func seed() async {
        _ = brain.upsertEntity(kind: "person", name: canary)
        brain.addEdge(srcKind: "person", srcName: canary, relation: "works_at",
                      dstKind: "org", dstName: "Acme")

        _ = memory.remember("colleague", value: "\(canary) prefers morning meetings")
        // Plan LN: an everyday note — a health one about someone else is never kept to erase.
        social.addFact(person: canary, fact: "drives the forklift on Tuesdays")
        contextualNotes.save(ContextualNote(id: UUID().uuidString,
                                            content: "met \(canary) at the depot",
                                            tags: [], latitude: nil, longitude: nil,
                                            locationName: nil, createdAt: Date()))
        // One the wearer deleted, which could still be brought back.
        let deleted = ContextualNote(id: UUID().uuidString, content: "\(canary) parks by the gate", tags: [],
                                     latitude: nil, longitude: nil, locationName: nil, createdAt: Date())
        contextualNotes.save(deleted)
        _ = contextualNotes.delete(id: deleted.id)
        objectMemory.save(ObjectMemoryEntry(id: UUID().uuidString, objectName: "spare key",
                                            locationDescription: "\(canary)'s desk drawer",
                                            latitude: nil, longitude: nil, savedAt: Date()))
        _ = evolvedSkills.enqueue(SkillDraft(name: "greet-colleague",
                                             trigger: "when greeting somebody",
                                             instruction: "\(canary) prefers to be greeted by surname"))
        agentDocuments.save(.memory, content: "# Memory\n- \(canary) is the depot supervisor")

        recordedSessions.add(RecordedSession(
            id: UUID(), title: "site walk", startedAt: Date(), duration: 30,
            audioFileName: "walk.m4a", transcript: "\(canary) showed me the roof plant",
            state: .done, failureReason: nil))

        _ = await documents.ingest(name: "handover", text: "The depot supervisor is \(canary).")

        let thread = conversations.startThread(mode: "test")
        conversations.appendMessage(role: "user", content: "what did \(canary) say about the plant")
        recallIndex.index(IndexedTurn(id: "turn-1", threadID: thread.id, role: "user",
                                      text: "what did \(canary) say about the plant", timestamp: Date()))
        // The thread's own note about that turn, which the timeline would re-send every turn
        // (Plan KK). Saved by the next write: the erasure's.
        if let index = conversations.threads.firstIndex(where: { $0.id == thread.id }),
           let said = conversations.threads[index].messages.first {
            conversations.threads[index].timeline = [
                TimelineEntry(id: "note-1", firstMessageID: said.id, lastMessageID: said.id,
                              startedAt: said.timestamp, endedAt: said.timestamp, tier: .chunk,
                              text: "Asked what \(canary) said about the plant."),
            ]
            // Plan LQ: the conversation's note — one point naming them, and the rest kept.
            conversations.threads[index].digest = ConversationDigest(
                headline: "Roof plant fan motor",
                points: [.init(kind: .learned, text: "\(canary) said the fan motor needs replacing"),
                         .init(kind: .toDo, text: "Order a new fan motor")],
                coversThroughMessageID: said.id, writtenAt: Date(), tier: .cloud)
        }
        // ...and a note whose headline names them, which is cleared whole.
        let named = conversations.startThread(mode: "test")
        conversations.appendMessage(role: "user", content: "plan the visit")
        if let index = conversations.threads.firstIndex(where: { $0.id == named.id }),
           let said = conversations.threads[index].messages.first {
            conversations.threads[index].digest = ConversationDigest(
                headline: "Visit with \(canary) on Monday", points: [],
                coversThroughMessageID: said.id, writtenAt: Date(), tier: .cloud)
        }

        // One of the wearer's agents sent a message naming them (Plan OB).
        conversations.addAgentMessage("\(canary) moved the visit", from: "Claude", mode: "test")

        queue.enqueue(QueuedOp.make(kind: .logEntry, sessionId: "s1",
                                    json: ["note": "spoke to \(canary)"]))

        // A kept caption session in which the subject spoke (Plan KP P5).
        _ = captionSessions.keep(CaptionSession(
            id: UUID(), startedAt: Date(), endedAt: Date(),
            turns: [.init(at: Date(), said: "The roof plant is fine", speaker: canary)]))

        // A team-learning finding that slipped a customer's name past capture (Plan FP P1).
        learningCandidates.add(LearningCandidate(
            sessionId: "s1", jobReference: "1007", taskId: nil, vaultId: "refrigeration",
            equipment: nil, spokenModel: nil,
            finding: "\(canary)'s unit trips on a cold start", symptom: nil, fix: nil,
            evidence: .init(), author: "Sam Tane", createdAt: Date(), redactions: []))

        // An experience recording that slipped a customer's name past the standing line (Plan IM P1).
        experienceRecordings.add(ExperienceRecording(
            createdAt: Date(), duration: 42,
            transcript: "At \(canary)'s place the condenser fan seizes on a cold start",
            redactions: [], vaultId: "refrigeration"))

        // A goal that names them, and a trail row whose approval line does (Plan IW P1).
        goals.add(Goal(id: UUID(), title: "Plan \(canary)'s farewell", createdAt: Date(),
                       steps: [GoalStep(id: UUID(), title: "Book the hall")], source: .wearer))
        goals.add(Goal(id: UUID(), title: "Clear the garage", createdAt: Date(), source: .wearer))
        // One that keeps asking about them, and one that does not (Plan LG).
        keepAsking.replace(with: ["Send \(canary) the form", "Take the tablets"].map {
            KeepAskingReminder(title: $0, firstAsk: 435, days: .weekly(weekdays: KeepAskingDays.everyDay, except: []),
                               createdAt: Date())
        })
        // A watcher on them, and one that found something about them (Plan JO).
        var council = Watcher(kind: .expectation, words: "council letter", createdAt: Date())
        council.findings = [WatchFinding(id: UUID(), at: Date(), source: .calendar, text: "\(canary) brings the letter")]
        watchers.replace(with: [Watcher(kind: .topic, words: "\(canary)", createdAt: Date()), council])
        // A My Day card's draft the wearer edited to name them (Plan KT P1).
        let card = PreparedCard(id: PreparedCardID(kind: .leaveBy, occurrence: "erasure"), headline: "Leave by 18:15",
                                subject: nil, signals: [CardSignal(source: .calendar, text: "19:00")], facts: [],
                                primary: .dismiss, urgency: .upcoming, dueAt: nil,
                                validUntil: Date().addingTimeInterval(3600))
        preparedCards.setEdit("Hi \(canary), on my way", base: "On my way", for: card, now: Date())
        // The wearer's style note naming them (Plan KT P2).
        writingStyle.update { $0.freeLine = "Always copy \(canary) in" }
        activity.append(ActivityEntry(id: UUID(), at: Date(), kind: .action,
                                      title: "Sent a message for you",
                                      detail: "You approved: Send a message to \(canary)",
                                      tool: "send_message", authorisation: .asked,
                                      origin: .wearer, outcome: .done))
        // An agent's message that names them (Plan OB P2).
        agentActivity.append(AgentActivityEntry(at: Date(), addressID: UUID(), addressName: "desk",
                                                tool: "tell_wearer", decision: .allowed,
                                                input: "\(canary) is waiting at the depot", result: .said))
        standingApprovals.allow(StandingApprovalOption(key: "native|send_message|\(canary)", title: "messages to \(canary)"))
    }

    /// Everything a store will say about the subject after it is supposed to be gone.
    private func residue() -> [String: String] {
        var found: [String: String] = [:]
        func note(_ store: String, _ text: String?) {
            guard let text, text.localizedCaseInsensitiveContains(canary) else { return }
            found[store] = text
        }
        note("brain.neighbors", brain.neighbors(of: canary).map(\.dstName).joined(separator: ","))
        note("brain.entityNames", brain.entityNames(mentionedIn: "did \(canary) call").joined(separator: ","))
        note("memory.values", memory.memories.map { "\($0.key)=\($0.value)" }.joined(separator: ","))
        note("memory.prompt", memory.systemPromptContext(query: canary))
        note("social", social.facts(for: canary).joined(separator: ","))
        note("social.people", social.allPeople().joined(separator: ","))
        note("social.prompt", social.promptContext())
        note("contextualNotes", contextualNotes.all().map(\.content).joined(separator: ","))
        note("contextualNotes.deleted", contextualNotes.recentlyDeleted().map(\.content).joined(separator: ","))
        note("contextualNotes.search", contextualNotes.search(canary).map(\.content).joined(separator: ","))
        note("objectMemory", objectMemory.all().map { "\($0.objectName)@\($0.locationDescription)" }
            .joined(separator: ","))
        note("evolvedSkills", evolvedSkills.all().map(\.draft.instruction).joined(separator: ","))
        note("agentDocuments", agentDocuments.content(for: .memory))
        note("agentDocuments.prompt", agentDocuments.agentContext())
        note("recordedSessions", recordedSessions.sessions.map(\.transcript).joined(separator: ","))
        note("captionSessions", captionSessions.sessions.flatMap(\.turns)
            .map { "\($0.speaker ?? "") \($0.said)" }.joined(separator: ","))
        note("learningCandidates", learningCandidates.candidates.map(\.finding).joined(separator: ","))
        note("experienceRecordings", experienceRecordings.recordings.map(\.transcript).joined(separator: ","))
        note("preparedCards", preparedCards.entries.values.compactMap(\.memory.editedText).joined(separator: ","))
        note("writingStyle", "\(writingStyle.style.signOff) \(writingStyle.style.freeLine)")
        note("goals", goals.goals.map { "\($0.title) \($0.steps.map(\.title))" }.joined(separator: ","))
        note("keepAsking", keepAsking.reminders.map(\.title).joined(separator: ","))
        note("watchers", watchers.watchers.map { "\($0.words) \($0.findings.map(\.text))" }.joined(separator: ","))
        note("activityTrail", activity.entries.map { "\($0.title) \($0.detail ?? "")" }.joined(separator: ","))
        note("agentActivityLog", agentActivity.entries.compactMap(\.input).joined(separator: ","))
        note("standingApprovals", standingApprovals.rules.map { "\($0.key) \($0.title)" }.joined(separator: ","))
        note("recallIndex", recallIndex.search(phrase: canary, limit: 50).map(\.text).joined(separator: ","))
        note("conversationDigest", conversations.threads.compactMap { $0.digest?.searchableText }
            .joined(separator: ","))
        note("conversationTimeline", conversations.threads.flatMap { $0.timeline ?? [] }
            .map(\.text).joined(separator: ","))
        note("agentMessages", conversations.threads.flatMap(\.messages).filter(\.isFromAgent)
            .map(\.content).joined(separator: ","))
        note("documents", documents.passages(containingToken: canary, limit: 50)
            .map(\.text).joined(separator: ","))
        note("documents.query", documents.query(canary, limit: 5).map(\.text).joined(separator: ","))
        // The erasure tombstone names the subject on purpose — a peer cannot delete a record it
        // has not been told to delete — so it is excluded here and asserted on directly instead.
        note("offlineQueue", queue.all().filter { $0.kind != .subjectErasure }
            .compactMap { String(data: $0.payload, encoding: .utf8) }.joined(separator: ","))
        return found
    }

    /// Rebuild every disk-backed store from its files, so what is asserted is what survived a
    /// restart rather than what happens to be in memory.
    private func reopenFromDisk() {
        conversations = ConversationStore(directory: workspace)
        memory = SemanticMemoryStore(directory: workspace)
        brain = BrainStore(directory: workspace)
        documents = DocumentStore(directory: workspace)
        evolvedSkills = EvolvedSkillStore(directory: workspace)
        agentDocuments = AgentDocumentStore(directory: workspace)
        recordedSessions = RecordedSessionStore(documentsDirectory: workspace)
        queue = OfflineQueue(path: queuePath)
        learningCandidates = LearningCandidateStore(directory: workspace)
        experienceRecordings = ExperienceRecordingStore(directory: workspace)
        goals = GoalStore(directory: workspace, hipaaRetentionDays: { nil })
        keepAsking = KeepAskingStore(directory: workspace)
        watchers = WatcherStore(directory: workspace)
        activity = ActivityStore(directory: workspace, hipaaMode: { false }, hipaaRetentionDays: { nil })
        agentActivity = AgentActivityLog(backing: AgentActivityLog.device(directory: workspace.appendingPathComponent("AgentRelay", isDirectory: true)))
        standingApprovals = StandingApprovalStore(directory: workspace.appendingPathComponent("StandingApprovals", isDirectory: true))
        captionSessions = makeCaptionSessions()
        preparedCards = PreparedCardStore(directory: workspace.appendingPathComponent("PreparedCards", isDirectory: true))
        writingStyle = WritingStyleStore(directory: workspace.appendingPathComponent("PreparedCards", isDirectory: true))
        social = SocialContextStore(directory: workspace, defaults: defaults)
        contextualNotes = ContextualNoteStore(defaults: defaults)
        objectMemory = ObjectMemoryStore(defaults: defaults)
    }

    // MARK: - The canary

    func testSubjectIsAbsentFromEveryStoreAfterErasure() async throws {
        await seed()
        XCTAssertFalse(residue().isEmpty, "sanity: the seed must actually reach the stores")

        let receipts = await SubjectErasureCoordinator(stores: makeStores()).erase(.person(canary))
        XCTAssertFalse(receipts.isEmpty)

        reopenFromDisk()
        let survivors = residue()
        XCTAssertTrue(survivors.isEmpty,
                      "the subject survived in: \(survivors.keys.sorted().joined(separator: ", "))")
        XCTAssertEqual(goals.goals.map(\.title), ["Clear the garage"],
                       "a goal that does not name the subject is the wearer's, and stays")
        XCTAssertEqual(keepAsking.reminders.map(\.title), ["Take the tablets"])
        XCTAssertEqual(watchers.watchers.map(\.words), ["council letter"])

        // The one place the name may still appear, and why: the queued request a peer needs in
        // order to delete its own copy.
        let tombstones = queue.all().filter { $0.kind == .subjectErasure }
        XCTAssertEqual(tombstones.count, 1)
        XCTAssertTrue(String(data: try XCTUnwrap(tombstones.first).payload, encoding: .utf8)?
            .contains(canary) == true)
    }

    func testPromptAssemblyNoLongerCarriesTheSubject() async throws {
        await seed()
        // Sanity: before the erasure the subject really is in what a prompt would be built from.
        XCTAssertTrue([memory.systemPromptContext(query: canary),
                       agentDocuments.agentContext(),
                       social.promptContext()]
            .contains { $0?.localizedCaseInsensitiveContains(canary) == true })

        _ = await SubjectErasureCoordinator(stores: makeStores()).erase(.person(canary))
        reopenFromDisk()

        for fragment in [memory.systemPromptContext(query: canary),
                         agentDocuments.agentContext(),
                         social.promptContext()] {
            XCTAssertFalse(fragment?.localizedCaseInsensitiveContains(canary) == true,
                           "a prompt fragment still names the subject: \(fragment ?? "")")
        }
    }

    func testStagedExportOfTheSubjectDoesNotSurviveTheErasure() async throws {
        await seed()
        // An archive made before the erasure is a copy of several of these stores at once.
        let lease = try AgentDataExporter.exportAll(agentDocs: agentDocuments, memoryStore: memory,
                                                    conversationStore: conversations,
                                                    coordinator: exports)
        XCTAssertTrue(FileManager.default.fileExists(atPath: lease.fileURL.path))

        let receipts = await SubjectErasureCoordinator(stores: makeStores()).erase(.person(canary))

        XCTAssertFalse(FileManager.default.fileExists(atPath: lease.fileURL.path),
                       "an archive containing the subject must not outlive their erasure")
        let exportReceipt = try XCTUnwrap(receipts.first { $0.store == .stagedExports })
        XCTAssertTrue(exportReceipt.localComplete)
        XCTAssertEqual(exportReceipt.removed, 1)
    }

    // MARK: - Receipts

    func testEveryWalkedStoreProducesExactlyOneReceipt() async {
        let receipts = await SubjectErasureCoordinator(stores: makeStores()).erase(.person(canary))
        XCTAssertEqual(receipts.map(\.store), SubjectErasureCoordinator.order)
    }

    func testUnsupportedStoresSayWhyAndAreNotReportedComplete() async {
        let receipts = await SubjectErasureCoordinator(stores: makeStores()).erase(.person(canary))
        let blocked = receipts.filter { $0.unsupported != nil }
        XCTAssertFalse(blocked.isEmpty, "some stores genuinely cannot be erased by subject")
        for receipt in blocked {
            XCTAssertFalse(receipt.localComplete, "\(receipt.store.rawValue) claims completion it did not do")
            XCTAssertEqual(receipt.removed, 0)
            XCTAssertGreaterThan(receipt.unsupported?.count ?? 0, 20,
                                 "\(receipt.store.rawValue): a refusal needs a reason worth reading")
        }
        // The refusals a wearer must be told about, by name.
        for store in [SensitiveStore.recordings, .jobRecordingBundles, .jobRecordingCapture, .capturedPhotos,
                      .clinicalTranscripts] {
            XCTAssertNotNil(receipts.first { $0.store == store }?.unsupported)
        }
    }

    func testAbsentStoreIsReportedUnsupportedRatherThanSkipped() async {
        // A coordinator wired to nothing must still account for every store.
        let receipts = await SubjectErasureCoordinator(stores: .init()).erase(.person(canary))
        XCTAssertEqual(receipts.count, SubjectErasureCoordinator.order.count)
        XCTAssertTrue(receipts.allSatisfy { !$0.localComplete || $0.removed == 0 })
        XCTAssertTrue(receipts.contains { $0.unsupported?.contains("no social store") == true })
    }

    func testSummaryIsContentFree() async {
        await seed()
        let receipts = await SubjectErasureCoordinator(stores: makeStores()).erase(.person(canary))
        let summary = SubjectErasureCoordinator.summary(receipts)
        XCTAssertFalse(summary.localizedCaseInsensitiveContains(canary),
                       "the summary of an erasure must not name who was erased")
        XCTAssertTrue(summary.contains("queued for deletion"),
                      "a gateway copy is pending and the wearer has to be told: \(summary)")
    }

    func testCoordinatorWalksEveryStoreTheRegistrySaysCanCarryASubject() {
        let walked = Set(SubjectErasureCoordinator.order)
        for record in SensitiveStore.all {
            if record.deleteSubject.isAvailable {
                XCTAssertTrue(walked.contains(record.store),
                              "\(record.store.rawValue) has a subject delete but the erasure never calls it")
            }
            if record.subjectLinkage == .thirdPartySubject {
                XCTAssertTrue(walked.contains(record.store),
                              "\(record.store.rawValue) holds third-party data but the erasure "
                                  + "never accounts for it")
            }
        }
    }

    // MARK: - Offline queue and restart

    func testQueuedOpCarryingTheSubjectIsRemovedAndTheTombstoneSurvivesARestart() async throws {
        await seed()
        XCTAssertTrue(queue.all().contains { String(data: $0.payload, encoding: .utf8)?
            .contains(canary) == true }, "sanity: the queue holds a copy before the erasure")

        let receipts = await SubjectErasureCoordinator(stores: makeStores()).erase(.person(canary))
        let queueReceipt = try XCTUnwrap(receipts.first { $0.store == .offlineQueue })
        XCTAssertTrue(queueReceipt.remotePending, "a gateway copy exists and is not confirmed gone")
        XCTAssertEqual(queueReceipt.removed, 1, "the pending op carrying the subject must be dropped")

        // Restart: a brand new queue over the same database file.
        queue = OfflineQueue(path: queuePath)
        let survivors = queue.all()
        XCTAssertTrue(survivors.contains { $0.kind == .subjectErasure },
                      "the deletion request must survive a restart to reach the peer")
        XCTAssertFalse(survivors.contains { $0.kind == .logEntry },
                       "the op carrying the subject must not come back")
    }

    func testRetryingTheQueueAfterARestartDoesNotResurrectTheSubject() async throws {
        await seed()
        _ = await SubjectErasureCoordinator(stores: makeStores()).erase(.person(canary))

        queue = OfflineQueue(path: queuePath)
        // A retry re-arms every pending op. Nothing it would send may carry the subject: the
        // tombstone names them because a peer must be told what to delete, and that is the only
        // place the name may appear.
        for op in queue.pending() {
            queue.mark(op.id, state: .pending, attempts: op.attempts + 1)
        }
        reopenFromDisk()

        let payloads = queue.pending().filter { $0.kind != .subjectErasure }
            .compactMap { String(data: $0.payload, encoding: .utf8) }
        XCTAssertFalse(payloads.contains { $0.localizedCaseInsensitiveContains(canary) })

        let survivors = residue().filter { $0.key != "offlineQueue" }
        XCTAssertTrue(survivors.isEmpty,
                      "a retry resurrected the subject in: \(survivors.keys.sorted().joined(separator: ", "))")
    }

    // MARK: - Persona namespaces

    /// A person erased while a persona is selected must leave no global fact behind. The walk used
    /// to pick keys from the global cache and delete them through `forget(_:)`, which deletes from
    /// the *active persona's* namespace — so the global row it had just found survived.
    func testGlobalFactErasedWhilePersonaActive() async throws {
        XCTAssertTrue(memory.rememberGlobal("colleague", value: "\(canary) prefers morning meetings"))
        memory.activePersonaId = "docent"

        _ = await SubjectErasureCoordinator(stores: makeStores()).erase(.person(canary))

        reopenFromDisk()
        XCTAssertFalse(memory.memories.values.contains { $0.contains(canary) },
                       "a global fact naming the subject survived an erasure made under a persona")
        XCTAssertNil(memory.systemPromptContext(query: canary)?.range(of: canary))
    }

    /// The same erasure reaches persona-scoped facts — the active persona's and any other's.
    func testPersonaScopedFactsAreErasedWhicheverPersonaIsActive() async throws {
        memory.activePersonaId = "coach"
        XCTAssertTrue(memory.remember("gym buddy", value: "\(canary) spots on Tuesdays"))
        memory.activePersonaId = "docent"
        XCTAssertTrue(memory.remember("guide", value: "\(canary) runs the Thursday tour"))

        let receipts = await SubjectErasureCoordinator(stores: makeStores()).erase(.person(canary))
        XCTAssertEqual(try XCTUnwrap(receipts.first { $0.store == .semanticMemory }).removed, 2)

        reopenFromDisk()
        for persona in ["coach", "docent"] {
            memory.activePersonaId = persona
            XCTAssertFalse(memory.personaMemories.values.contains { $0.contains(canary) },
                           "a fact in persona '\(persona)' survived")
        }
    }

    // MARK: - Other subject kinds

    func testErasingAThreadRemovesItAndItsIndexRows() async throws {
        let thread = conversations.startThread(mode: "test")
        conversations.appendMessage(role: "user", content: "about the plant")
        recallIndex.index(IndexedTurn(id: "t1", threadID: thread.id, role: "user",
                                      text: "about the plant", timestamp: Date()))

        let receipts = await SubjectErasureCoordinator(stores: makeStores())
            .erase(.conversationThread(id: thread.id))

        XCTAssertTrue(try XCTUnwrap(receipts.first { $0.store == .conversationThreads }).localComplete)
        reopenFromDisk()
        XCTAssertFalse(conversations.threads.contains { $0.id == thread.id })
        XCTAssertTrue(recallIndex.search(phrase: "plant", limit: 10).isEmpty)
    }

    /// Plan KK: a person erasure leaves the thread's text, as before, but its timeline is derived
    /// text re-sent on every turn, so an entry naming them is cleared. One that does not name them
    /// is the wearer's own record of the job, and stays. Cleared rather than removed (P2): the
    /// emptied entry keeps covering its span, so the summary pass never writes the name back.
    func testTimelineEntriesNamingThePersonAreClearedAndOthersStay() async throws {
        let thread = conversations.startThread(mode: "test")
        conversations.appendMessage(role: "user", content: "what did \(canary) say about the plant")
        conversations.appendMessage(role: "assistant", content: "That it needs a new fan motor.")
        conversations.appendMessage(role: "user", content: "and the roof unit?")
        conversations.appendMessage(role: "assistant", content: "Its filters are clogged.")
        let messages = try XCTUnwrap(conversations.threads.first { $0.id == thread.id }).messages
        let index = try XCTUnwrap(conversations.threads.firstIndex { $0.id == thread.id })
        conversations.threads[index].timeline = [
            TimelineEntry(id: "naming", firstMessageID: messages[0].id, lastMessageID: messages[1].id,
                          startedAt: messages[0].timestamp, endedAt: messages[1].timestamp,
                          tier: .chunk, text: "\(canary.uppercased()) said the plant needs a new fan motor."),
            TimelineEntry(id: "other", firstMessageID: messages[2].id, lastMessageID: messages[3].id,
                          startedAt: messages[2].timestamp, endedAt: messages[3].timestamp,
                          tier: .chunk, text: "The roof unit's filters are clogged."),
        ]

        let receipts = await SubjectErasureCoordinator(stores: makeStores()).erase(.person(canary))

        let receipt = try XCTUnwrap(receipts.first { $0.store == .conversationThreads })
        XCTAssertFalse(receipt.localComplete, "the thread text naming them is still there")
        XCTAssertEqual(receipt.removed, 0)
        XCTAssertTrue(receipt.unsupported?.contains("notes naming them are cleared") == true,
                      receipt.unsupported ?? "")

        reopenFromDisk()
        let saved = try XCTUnwrap(conversations.threads.first { $0.id == thread.id })
        XCTAssertEqual(saved.timeline?.map(\.id), ["naming", "other"])
        XCTAssertEqual(saved.timeline?.map(\.isRedacted), [true, false])
        XCTAssertFalse(saved.timeline?.contains { $0.text.localizedCaseInsensitiveContains(canary) } ?? true)
        XCTAssertTrue(saved.messages.contains { $0.content.contains(canary) },
                      "the receipt says the text is left, and it is")
    }

    /// Plan KK P2: after the erasure, the summary pass reads the same thread text the erasure
    /// left — and must not write the name back. The cleared entry still covers its span, so the
    /// pass finds nothing there to summarise; the model is never asked.
    func testTheSummaryPassDoesNotBringAnErasedNameBack() async throws {
        let thread = conversations.startThread(mode: "test")
        var said: [String] = []
        for turn in 0..<3 {
            let asked = turn == 0 ? "what did \(canary) say about the plant" : "question \(turn)"
            said.append(try XCTUnwrap(conversations.appendMessage(role: "user", content: asked)))
            said.append(try XCTUnwrap(conversations.appendMessage(role: "assistant", content: "answer \(turn)")))
        }
        let index = try XCTUnwrap(conversations.threads.firstIndex { $0.id == thread.id })
        let messages = conversations.threads[index].messages
        conversations.threads[index].timeline = [
            TimelineEntry(id: "naming", firstMessageID: said[0], lastMessageID: said[3],
                          startedAt: messages[0].timestamp, endedAt: messages[3].timestamp,
                          tier: .chunk, text: "Asked what \(canary) said about the plant."),
        ]
        _ = await SubjectErasureCoordinator(stores: makeStores()).erase(.person(canary))

        var asked = 0
        let name = canary
        let pass = TimelineSummaryPass(store: conversations, summarise: { _ in
            asked += 1
            return TimelineSummaryCompletion(text: "- \(name) again", finishedNormally: true)
        })
        // The request kept only the last turn: the first two have left, and the cleared entry
        // covers exactly them.
        let reading = TimelineRequestReading(keptUserTurns: 1, historyUserTurns: 3, floorDate: nil)
        let report = await pass.run(.init(threadID: thread.id, answeringMessageID: said[4], reading: reading),
                                    settings: .init(enabled: true, hipaaMode: false, provider: .anthropic,
                                                    atSpendCap: false))

        XCTAssertEqual(report, .skipped(.nothingEligible))
        XCTAssertEqual(asked, 0, "the model is never shown the erased person's turn again")
        XCTAssertTrue(residue().isEmpty, "\(residue())")
    }

    func testErasingADocumentRemovesItFromTheStoreAndTheVaultLedger() async throws {
        let ingested = await documents.ingest(name: "manual", text: "The unit is a \(canary).")
        let ref = try XCTUnwrap(ingested)
        let ledger = VaultDocumentLedger(entries: [
            .init(file: "manual.pdf", title: "manual", documentId: ref.id,
                  contentHash: "abc", chunkCount: 1),
        ])
        try ledger.save(to: workspace)

        let receipts = await SubjectErasureCoordinator(stores: makeStores())
            .erase(.document(id: ref.id))

        XCTAssertTrue(try XCTUnwrap(receipts.first { $0.store == .ragDocuments }).localComplete)
        XCTAssertEqual(try XCTUnwrap(receipts.first { $0.store == .vaultLedger }).removed, 1)

        reopenFromDisk()
        XCTAssertTrue(documents.passages(containingToken: canary, limit: 10).isEmpty)
        XCTAssertTrue(VaultDocumentLedger.load(from: workspace).entries.isEmpty)
    }
}

/// Records what the erasure asked Spotlight to do, without touching the device's own index.
private final class RecordingSpotlightIndexer: SpotlightIndexing, @unchecked Sendable {
    private(set) var deletedAll = false
    private(set) var deletedIDs: [String] = []

    func upsert(_ entities: [GlassesContentEntity]) async throws {}
    func delete(ids: [String]) async throws { deletedIDs.append(contentsOf: ids) }
    func deleteAll() async throws { deletedAll = true }
}
