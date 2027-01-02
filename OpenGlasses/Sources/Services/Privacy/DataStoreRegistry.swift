import Foundation

/// W03.1 — the sensitive-store inventory, as code rather than a document.
///
/// The roadmap asks for a data-lifecycle matrix: every store the app keeps, with its data class,
/// whose data it is, what protects it, whether it is backed up, when it expires, and what can
/// delete it. A table in a plan drifts the first time somebody adds a store; this one is checked
/// by `DataStoreRegistryTests`, which scrapes the sources for anything that opens SQLite, writes
/// into the app container, encodes structured content into preferences or adds a Keychain item,
/// and fails when it finds an owner nobody registered. The rendered Markdown in
/// `docs/plans/ET-iso27701-privacy.md` is generated from here for the same reason.
///
/// The values are *descriptive*: they record what the owner actually does today, including where
/// that is the platform default and nothing more. `DataStoreRegistryTests` reads the attributes
/// back off real stores in a temporary directory wherever that is possible, so a case claiming
/// protection its owner does not set fails rather than reassuring anybody.
///
/// ## What is excluded from backup, and what is deliberately not
///
/// The rule applied in W03.3 is **a store the subject-erasure walk can reach is excluded from
/// backup**, because a copy in a backup is a copy an erasure cannot reach, and restoring it is how
/// a forgotten person comes back. That covers the conversation history and its recall index, the
/// semantic memory, the knowledge graph, the document corpus, the face database, the evolved
/// skills and the offline queue — the queue most sharply of all, since a restored copy would
/// re-send work the wearer already watched complete. `usage.sqlite` is excluded for a different
/// and smaller reason: it is local operational accounting with nothing to restore.
///
/// The stores left backed up are left backed up on purpose, and it is a product decision rather
/// than an oversight: the wearer's own writing — notes, contextual notes, teleprompter scripts,
/// study decks, playbooks, saved places, the agent's `soul`/`skills`/`memory` documents — would
/// otherwise not survive a phone migration, and losing somebody's notebook to a privacy control
/// is a worse outcome than keeping it. What makes that safe is `ErasureLedger` replay: a completed
/// erasure is re-applied when one of those stores reappears. The limits of that mechanism are
/// stated in `docs/plans/ET-iso27701-privacy.md` rather than implied away.
enum SensitiveStore: String, CaseIterable {

    // Conversation and its derived index
    case conversationThreads
    case conversationRecallIndex

    // Memory and knowledge
    case semanticMemory
    case brainGraph
    case ragDocuments
    case agentDocuments

    // People
    case socialContext

    // Wearer-authored notes and places
    case savedNotes
    case contextualNotes
    case objectMemory
    case savedLocations
    case parkingSpots
    case geofenceReminders
    case carReminders
    case voiceSkills
    case playbooks
    case teleprompterScripts
    case studyDecks
    case readingSessions
    case agentSchedule
    case agentNotificationQueue
    case notificationDigest
    /// The apps whose notifications are said aloud (Plan OW): names, switches and how the last one went.
    case notificationReadoutApps
    case goals
    /// The products whose price the wearer asked to be told about (Plan IZ P2).
    case priceWatches
    /// What the wearer asked to be asked about until it's done (Plan LG).
    case keepAsking
    /// What the wearer asked to be told about when it turns up (Plan JO).
    case watchers
    /// The shifts the wearer works (Plan PS).
    case shiftPattern
    /// The My Day cards' state and the wearer's edits of their drafts (Plan KT P1).
    case preparedCards
    /// The wearer's style note for drafts and the edit learner's counts (Plan KT P2).
    case writingStyle
    /// The wearer's own character (Plan OJ): a sticker for each mood.
    case characterStickers
    /// The sounds the wearer chose for a conversation, and any they brought (Plan OO).
    case conversationSounds

    // Media
    case recordings
    case recordedSessions
    case capturedPhotos
    /// Kept caption sessions (Plan KP P5): only while Keep caption sessions is on.
    case captionSessions
    /// Meeting notes the model still owes, with the transcript they need (Plan MX P6): only while
    /// Keep caption sessions is on.
    case owedMeetingNotes
    /// Instant Replay's rolling buffer: only while the setting is on and the glasses camera is
    /// already streaming.
    case instantReplayBuffer

    // Field Assist and vaults
    case fieldSessionLogs
    case vaultDocuments
    case vaultLedger
    case vaultLinkStaging
    case tableChecks
    case fieldDeliverySettings
    case expertList
    /// Job handovers sent to this phone's owner as an expert, and their clocks (Plan KM P2).
    case assistingHandovers
    /// The expert card this phone's owner made (Plan KM P2).
    case expertCard
    /// The time replies this phone's owner sent as an expert, as their own ledger (Plan KM P4).
    case expertLedger
    case jobDeliveryQueue
    case upcomingJobs
    /// Which documented site a connected system's client is, remembered on this phone (Plan MD §4).
    case clientSiteLinks
    case workizConnection
    /// The company secret from the activation file, which opens the profile's sealed credentials.
    case orgCompanySecret
    case vanStock
    /// The connection to the business's own stock system (Plan MM P2): its key and choices.
    case stockSystemConnection
    /// The last good stock figures pulled from that system (Plan MM P2).
    case stockSystemSnapshot
    /// Parts noted on the phone for that system and not yet confirmed (Plan MM P3).
    case stagedStockUse
    /// The clinic workbook connection (Plan NK P1): its sign-in, the workbook chosen, what this
    /// phone has sent to it by row key, and the seat its row keys are made from.
    case clinicStockWorkbook
    /// The last copy of each supplier's stock list (Plan NS §3).
    case supplierStockSnapshot
    /// The supplier a phone with no company pasted (Plan NS decision 6): its name, link and branch.
    case supplierStockPersonalLink
    /// Suppliers added on this phone from their in-store cards (Plan NS P5): what is kept of each
    /// card, without its links.
    case supplierCardSuppliers
    /// Those suppliers' sheet links, by card (Plan NS P5): one device-only Keychain item.
    case supplierCardLinks
    case learningCandidates
    /// Experience recordings (Plan IM P1): what a technician recorded of what they already know,
    /// with its audio for 30 days.
    case experienceRecordings
    case capturedManuals
    /// The My Manuals new-manual allowance (Plan JK §8): the iCloud copy of the history.
    case manualAdditionHistory
    case mcpSignIn
    case learningEntries
    /// Each company vault's crew experience set (Plan NF P1).
    case companyExperience
    case orgEnrolment
    case safetyAssessments

    // The connection to the organisation's office (the opt-in office transport build)
    case officeTransportFolders
    case officeJobIntake
    case officeCheckIn
    case officeReports
    case officeReportEvidence
    case officeManuals
    case officeJobAttachments
    case officeJobUpdates
    case officeDayRuns
    case jobRecordingBundles
    case jobRecordingCapture

    // Clinical
    case healthSummaryCache
    case clinicalTranscripts
    case clinicalAuditLog
    case clinicalConfiguration

    // Operational
    case offlineQueue
    case usage
    /// Seconds of assistant time per local day, for the daily allowance (Plan NH).
    case assistantTime
    case operationJournal
    case remoteInvokeAudit
    case debugEventLog
    case diagnosticBreadcrumbs
    case crashNotes
    case turnTraces
    /// Plan NY P2: the developer's retrieval run on the phone, off unless a launch argument sets it.
    case retrievalPhoneRun
    case pilotReports
    case activityTrail
    /// The wearer's agent addresses (Plan OB P2), without their secrets.
    case agentAddresses
    /// Each agent address's secrets (Plan OB P2): one device-only Keychain item per address.
    case agentAddressSecrets
    /// What each agent address asked for (Plan OB P2).
    case agentActivityLog
    /// What the wearer chose to always allow.
    case standingApprovals
    /// The wearer's paired computers (Plan IC): one device-only Keychain item.
    case pairedComputers
    /// Where each paired computer has this phone notified (Plan IC P8): one device-only Keychain item, shared with
    /// the app's notification extension.
    case computerNotifications
    case spotlightIndex

    // Skills
    case evolvedSkills
    case installedSkills
    case skillPacks
    /// Installed recipe add-ons (Plan GF P2), with where each came from — for a self-built one,
    /// the goal the wearer asked for, in their own words.
    case addOns
    /// Add-ons the assistant built and tested that the wearer hasn't approved yet, each with its
    /// test trace and the goal in the wearer's words, plus when building sessions started.
    case addOnDrafts

    // Exports
    case medicalExports
    case stagedExports
    case diagnosticExports

    // Preferences and licence
    case preferences
    case scenarioProgress
    case checkInDismissals
    case licence
    case licenceSeat
    /// The work account a person joined their company with (Plan QB).
    case companySignIn
    /// Which smart ring is paired and how far it has synced (Plan MZ P2). No readings.
    case ringPairing

    // Keychain, by item family
    case keychainProviderKeys
    case keychainOAuthTokens
    case keychainServiceTokens
    case keychainDeviceIdentity
    case keychainConversationKey
    case keychainClinicalCredentials
    case keychainScopedDataKeys
    case keychainManualAdditionHistory
    case keychainManualAdditionSecret

    // Trust and consent registers (tool-definition digests, versioned consent records)
    case toolDefinitionDigests
    case consentRecords

    // The record of what has already been erased, so a restore cannot undo it
    case erasureLedger

    // MARK: - Facets

    /// What kind of thing the store holds. Coarser than the inventory's data categories on
    /// purpose: this is the axis retention and erasure decisions are actually made on.
    enum DataClass: String {
        case conversationContent
        case derivedIndex
        case personalMemory
        case knowledgeGraph
        case documentCorpus
        case biometric
        case socialProfile
        case media
        case clinical
        case operationalAudit
        case credential
        case preference
        case exportArtifact
        case locationData
        case skillDefinition
    }

    /// Whose data a record is about. `thirdPartySubject` is the one that matters most: those
    /// people did not install the app and cannot open its settings.
    enum SubjectLinkage: String {
        /// About the wearer, or authored by them.
        case wearer
        /// About somebody else the wearer observed, met or recorded.
        case thirdPartySubject
        /// Not about a person at all.
        case none
    }

    /// The protection the owner actually applies — not the protection it ought to have.
    enum Protection: String {
        /// `FileProtectionType.complete`, set explicitly by the owner.
        case complete
        /// `FileProtectionType.completeUntilFirstUserAuthentication`, set explicitly.
        case completeUntilFirstUserAuthentication
        /// `FileProtectionType.completeUnlessOpen` with backup exclusion, set by the owner only
        /// while Medical Compliance mode is on (`ComplianceFileProtection`), and applied to the
        /// files already there when the mode is turned on. Used for recording artefacts, which
        /// can be finished while the phone is locked. Outside the mode the app sets no attribute,
        /// and the backup-excluded column describes that state; a file created in a folder that
        /// was protected while the mode was on still inherits the folder's class.
        case completeUnlessOpenInComplianceMode
        /// `FileProtectionType.completeUnlessOpen`, set explicitly and always: a file being
        /// written or sent when the phone locks can be finished, and nothing new can be opened.
        case completeUnlessOpen
        /// No attribute set by the app: whatever the container's default is.
        case platformDefault
        case keychainAfterFirstUnlockThisDeviceOnly
        case keychainWhenUnlockedThisDeviceOnly
        /// Keychain, `whenUnlockedThisDeviceOnly` behind a `.userPresence` access control.
        case keychainWhenUnlockedThisDeviceOnlyWithUserPresence
        /// Keychain, `afterFirstUnlock`, synchronizable: carried by iCloud Keychain (end-to-end
        /// encrypted) to the wearer's other devices.
        case keychainAfterFirstUnlockSynchronizable
        /// Held by an OS service (CoreSpotlight, Photos) under that service's own protection.
        case operatingSystemManaged
        /// Never reaches disk in production.
        case processMemoryOnly
    }

    /// When records leave, if anything makes them.
    enum Retention: Equatable {
        /// Nothing expires; records live until something deletes them.
        case none
        /// A fixed row/entry cap, oldest evicted.
        case cap(Int)
        /// Time-to-live sweep.
        case ttl
        /// A named policy that is neither a plain cap nor a plain TTL.
        case policy(String)

        var rendered: String {
            switch self {
            case .none: return "none"
            case .cap(let n): return "cap \(n)"
            case .ttl: return "TTL sweep"
            case .policy(let name): return name
            }
        }
    }

    /// Whether an erasure can reach this store, and by what.
    enum Deletion: Equatable {
        /// The API that does it.
        case api(String)
        /// Nothing does it, and why that is or is not acceptable.
        case unavailable(String)
        /// The store holds nothing about a person, so there is nothing to erase per subject.
        case notSubjectLinked

        var isAvailable: Bool { if case .api = self { return true }; return false }

        var rendered: String {
            switch self {
            case .api(let name): return "`\(name)`"
            case .unavailable(let reason): return "none — \(reason)"
            case .notSubjectLinked: return "n/a — no subject linkage"
            }
        }
    }

    /// One registered store's facts.
    struct Record {
        let store: SensitiveStore
        let dataClass: DataClass
        let subjectLinkage: SubjectLinkage
        let protection: Protection
        let backupExcluded: Bool
        let retention: Retention
        let deleteAll: Deletion
        let deleteSubject: Deletion
        /// The type that owns the bytes.
        let owner: String
        /// Repo-relative source paths the owner lives in. The exhaustiveness scrape matches on
        /// these, so a store moved to a new file fails the test until the registry follows it.
        let ownerPaths: [String]
        /// Where the bytes are, in words. Never a live path.
        let location: String
    }

    // MARK: - The inventory

    var record: Record {
        switch self {

        // Each thread may carry derived, model-written text: its timeline notes (Plan KK) and its
        // conversation note, `ConversationThread.digest` (Plan LQ). Both live in this file, so the
        // protection, retention and deletes below cover them; a person erasure clears the parts that
        // name them (`dropTimelineEntries(naming:)`, `dropDigestPoints(naming:)`).
        case .conversationThreads:
            return Record(store: self, dataClass: .conversationContent, subjectLinkage: .wearer,
                          protection: .completeUntilFirstUserAuthentication, backupExcluded: true,
                          retention: .policy("wearer history retention days; off by default"),
                          deleteAll: .api("ConversationStore.deleteAllThreads()"),
                          deleteSubject: .api("ConversationStore.deleteThread(_:)"),
                          owner: "ConversationStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/ConversationStore.swift"],
                          location: "Documents/conversations.json")

        case .conversationRecallIndex:
            return Record(store: self, dataClass: .derivedIndex, subjectLinkage: .wearer,
                          protection: .processMemoryOnly, backupExcluded: true, retention: .none,
                          deleteAll: .api("ConversationIndex.clear()"),
                          deleteSubject: .api("ConversationIndex.delete(threadID:)"),
                          owner: "ConversationIndex",
                          ownerPaths: ["OpenGlasses/Sources/Services/Memory/ConversationIndex.swift"],
                          location: "in-memory SQLite; the file-backed initialiser is test-only")

        case .semanticMemory:
            return Record(store: self, dataClass: .personalMemory, subjectLinkage: .wearer,
                          protection: .completeUntilFirstUserAuthentication, backupExcluded: true,
                          retention: .policy("expires_at purge, wearer history retention days, budget eviction"),
                          deleteAll: .api("SemanticMemoryStore.clearAll()"),
                          deleteSubject: .api("SemanticMemoryStore.forget(_:)"),
                          owner: "SemanticMemoryStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/SemanticMemoryStore.swift"],
                          location: "Documents/semantic_memory.sqlite")

        case .brainGraph:
            return Record(store: self, dataClass: .knowledgeGraph, subjectLinkage: .thirdPartySubject,
                          protection: .completeUntilFirstUserAuthentication, backupExcluded: true,
                          retention: .none,
                          deleteAll: .unavailable("no whole-graph clear; erasure is per entity"),
                          deleteSubject: .api("BrainStore.forget(entityName:)"),
                          owner: "BrainStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/Brain/BrainStore.swift"],
                          location: "Documents/brain.sqlite")

        case .ragDocuments:
            return Record(store: self, dataClass: .documentCorpus, subjectLinkage: .wearer,
                          protection: .completeUntilFirstUserAuthentication, backupExcluded: true,
                          retention: .none,
                          deleteAll: .api("DocumentStore.clearAll()"),
                          deleteSubject: .api("DocumentStore.forget(documentId:)"),
                          owner: "DocumentStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/RAG/DocumentStore.swift"],
                          location: "Documents/documents.sqlite")

        case .agentDocuments:
            return Record(store: self, dataClass: .personalMemory, subjectLinkage: .wearer,
                          protection: .platformDefault, backupExcluded: false, retention: .none,
                          deleteAll: .api("AgentDocumentStore.save(_:content:) to default content"),
                          deleteSubject: .api("AgentDocumentStore.removeLines(containing:)"),
                          owner: "AgentDocumentStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/AgentDocumentStore.swift"],
                          location: "Documents/{soul,skills,memory}.md")

        case .socialContext:
            // Plan LN decision 4: moved out of the preferences domain into a file beside
            // `brain.sqlite`, at the same class and backup exclusion; the old key is migrated once.
            return Record(store: self, dataClass: .socialProfile, subjectLinkage: .thirdPartySubject,
                          protection: .completeUntilFirstUserAuthentication, backupExcluded: true,
                          retention: .none,
                          deleteAll: .unavailable("people are forgotten one at a time"),
                          deleteSubject: .api("SocialContextStore.clearFacts(for:)"),
                          owner: "SocialContextStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/NativeTools/SocialContextTool.swift"],
                          location: "Documents/social_context.json")

        case .savedNotes:
            return Record(store: self, dataClass: .personalMemory, subjectLinkage: .wearer,
                          protection: .platformDefault, backupExcluded: false, retention: .cap(50),
                          deleteAll: .unavailable("the wearer's own notes; the cap is what expires them"),
                          deleteSubject: .unavailable("free-text notes are not indexed by person"),
                          owner: "NotesStorage",
                          ownerPaths: ["OpenGlasses/Sources/Services/NativeTools/NotesTool.swift"],
                          location: "preferences key `nativeTool_savedNotes`")

        case .contextualNotes:
            return Record(store: self, dataClass: .personalMemory, subjectLinkage: .wearer,
                          protection: .platformDefault, backupExcluded: false, retention: .policy("none; 7 days once deleted"),
                          deleteAll: .unavailable("the wearer's own notes, removed one at a time"),
                          deleteSubject: .api("ContextualNoteStore.deleteMatching(_:)"),
                          owner: "ContextualNoteStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/NativeTools/ContextualNoteTool.swift"],
                          location: "preferences keys `contextualNotes` and `contextualNotesDeleted`")

        case .objectMemory:
            return Record(store: self, dataClass: .personalMemory, subjectLinkage: .wearer,
                          protection: .platformDefault, backupExcluded: false, retention: .none,
                          deleteAll: .unavailable("entries are removed one object at a time"),
                          deleteSubject: .api("ObjectMemoryStore.delete(_:)"),
                          owner: "ObjectMemoryStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/NativeTools/ObjectMemoryTool.swift"],
                          location: "preferences key `objectMemory`")

        case .savedLocations:
            return Record(store: self, dataClass: .locationData, subjectLinkage: .wearer,
                          protection: .platformDefault, backupExcluded: false, retention: .none,
                          deleteAll: .unavailable("the wearer's own places, removed individually"),
                          deleteSubject: .notSubjectLinked,
                          owner: "SaveLocationTool",
                          ownerPaths: ["OpenGlasses/Sources/Services/NativeTools/SaveLocationTool.swift"],
                          location: "preferences key `saved_locations`")

        case .parkingSpots:
            return Record(store: self, dataClass: .locationData, subjectLinkage: .wearer,
                          protection: .completeUntilFirstUserAuthentication, backupExcluded: true,
                          retention: .policy("one active spot; the last 10 only while history is on (off by default)"),
                          deleteAll: .api("ParkingStore.clearAll()"),
                          deleteSubject: .notSubjectLinked,
                          owner: "ParkingStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/Parking/ParkingStore.swift"],
                          location: "Application Support/Parking/{parking.json,photos}")

        case .geofenceReminders:
            return Record(store: self, dataClass: .locationData, subjectLinkage: .wearer,
                          protection: .platformDefault, backupExcluded: false, retention: .none,
                          deleteAll: .unavailable("reminders are removed individually as they fire"),
                          deleteSubject: .notSubjectLinked,
                          owner: "GeofenceTool",
                          ownerPaths: ["OpenGlasses/Sources/Services/NativeTools/GeofenceTool.swift"],
                          location: "preferences key `geofence_reminders`")

        case .carReminders:
            return Record(store: self, dataClass: .personalMemory, subjectLinkage: .wearer,
                          protection: .platformDefault, backupExcluded: false,
                          retention: .policy("a once-only reminder is removed when it is said; 20 at most"),
                          deleteAll: .unavailable("removed by voice, one or all"),
                          deleteSubject: .notSubjectLinked,
                          owner: "CarReminderService",
                          ownerPaths: ["OpenGlasses/Sources/Services/CarReminders/CarReminderService.swift"],
                          location: "preferences key `car_reminders`")

        case .voiceSkills:
            return Record(store: self, dataClass: .skillDefinition, subjectLinkage: .wearer,
                          protection: .platformDefault, backupExcluded: false, retention: .none,
                          deleteAll: .unavailable("skills are removed individually by name"),
                          deleteSubject: .notSubjectLinked,
                          owner: "VoiceSkillStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/NativeTools/VoiceSkillsTool.swift"],
                          location: "preferences key `voiceSkills`")

        case .playbooks:
            return Record(store: self, dataClass: .skillDefinition, subjectLinkage: .wearer,
                          protection: .platformDefault, backupExcluded: false, retention: .none,
                          deleteAll: .unavailable("playbooks are the wearer's authored content, removed individually"),
                          deleteSubject: .notSubjectLinked,
                          owner: "PlaybookStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/PlaybookStore.swift"],
                          location: "preferences keys `playbooks`, playbook session state")

        case .teleprompterScripts:
            return Record(store: self, dataClass: .personalMemory, subjectLinkage: .wearer,
                          protection: .platformDefault, backupExcluded: false, retention: .none,
                          deleteAll: .unavailable("scripts are the wearer's authored content, removed individually"),
                          deleteSubject: .notSubjectLinked,
                          owner: "TeleprompterScriptStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/Teleprompter/TeleprompterScriptStore.swift"],
                          location: "Documents/teleprompter_scripts.json")

        case .studyDecks:
            return Record(store: self, dataClass: .personalMemory, subjectLinkage: .wearer,
                          protection: .platformDefault, backupExcluded: false, retention: .none,
                          deleteAll: .unavailable("decks are the wearer's authored content, removed individually"),
                          deleteSubject: .notSubjectLinked,
                          owner: "StudyStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/Study/StudyStore.swift"],
                          location: "Application Support/StudyDecks/{decks,reviews}.json")

        case .readingSessions:
            return Record(store: self, dataClass: .personalMemory, subjectLinkage: .wearer,
                          protection: .complete, backupExcluded: true, retention: .none,
                          deleteAll: .unavailable("sessions are removed individually"),
                          deleteSubject: .notSubjectLinked,
                          owner: "ReadingSessionStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/Reading/ReadingSessionStore.swift"],
                          location: "Application Support/ReadingSessions/{sessions,references}.json")

        case .agentSchedule:
            return Record(store: self, dataClass: .personalMemory, subjectLinkage: .wearer,
                          protection: .platformDefault, backupExcluded: false, retention: .none,
                          deleteAll: .unavailable("tasks are cancelled individually"),
                          deleteSubject: .notSubjectLinked,
                          owner: "AgentScheduler",
                          ownerPaths: ["OpenGlasses/Sources/Services/AgentScheduler.swift",
                                       "OpenGlasses/Sources/Services/Scheduling/AgentScheduleStateStore.swift"],
                          location: "preferences key `agentScheduledTasks`; run state in Application Support/AgentSchedule/state.json")

        case .agentNotificationQueue:
            return Record(store: self, dataClass: .personalMemory, subjectLinkage: .wearer,
                          protection: .platformDefault, backupExcluded: false, retention: .none,
                          deleteAll: .unavailable("entries are consumed as the agent triages them"),
                          deleteSubject: .notSubjectLinked,
                          owner: "AgentNotificationQueue",
                          ownerPaths: ["OpenGlasses/Sources/Services/AgentNotificationQueue.swift"],
                          location: "Documents/agent_notification_queue.json")

        case .notificationDigest:
            return Record(store: self, dataClass: .personalMemory, subjectLinkage: .wearer,
                          protection: .platformDefault, backupExcluded: false, retention: .none,
                          deleteAll: .unavailable("the digest is rebuilt from the current window"),
                          deleteSubject: .notSubjectLinked,
                          owner: "NotificationDigestService",
                          ownerPaths: ["OpenGlasses/Sources/Services/Digest/NotificationDigestService.swift"],
                          location: "Documents/notification_digest.json")

        case .notificationReadoutApps:
            // Read Notifications Aloud (Plan OW): the names of apps on the wearer's own phone, each
            // app's switch, and when and how its last notification went. Never a notification's
            // words, their length or a hash of them. Backed up like other preferences, because an app
            // the wearer switched off should stay off on a new phone.
            return Record(store: self, dataClass: .preference, subjectLinkage: .wearer,
                          protection: .platformDefault, backupExcluded: false,
                          retention: .policy("at most \(NotificationReadoutApps.limit) apps; the one heard from "
                                             + "longest ago that is switched on is dropped"),
                          deleteAll: .api("NotificationReadoutApps.deleteAll()"),
                          deleteSubject: .notSubjectLinked,
                          owner: "NotificationReadoutApps",
                          ownerPaths: ["OpenGlasses/Sources/Services/Notifications/NotificationReadoutApps.swift"],
                          location: "preferences key `notificationReadoutApps`")

        case .priceWatches:
            // Price watches (Plan IZ P2): a product's name, the price asked for, and the best price
            // and shop each check saw. The wearer's own list of what they may buy; nothing in it
            // is about another person. First-unlock because a watch is set by voice with the phone
            // locked.
            return Record(store: self, dataClass: .personalMemory, subjectLinkage: .wearer,
                          protection: .completeUntilFirstUserAuthentication, backupExcluded: true,
                          retention: .policy("at most \(PriceWatch.limit) running, each for 30 days; "
                                             + "the newest \(PriceWatchBook.finishedLimit) finished ones are kept"),
                          deleteAll: .api("PriceWatchStore.deleteAll()"),
                          deleteSubject: .notSubjectLinked,
                          owner: "PriceWatchStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/Shopping/PriceWatchStore.swift"],
                          location: "Application Support/Shopping/price-watches.json")

        case .goals:
            // The wearer's goals (Plan IW P1): what they want done, its steps, and what the
            // assistant may offer for each. Their own list, not inferred knowledge, so never a
            // memory fact. Excluded from backup because the erasure walk reaches it: a goal can
            // name a person ("plan Sam's party"), and forgetting that person removes the goal.
            return Record(store: self, dataClass: .personalMemory, subjectLinkage: .wearer,
                          protection: .completeUntilFirstUserAuthentication, backupExcluded: true,
                          retention: .policy("at most \(GoalStore.capacity); finished goals kept "
                                             + "\(GoalStore.finishedRetentionDays) days, or a shorter HIPAA retention"),
                          deleteAll: .api("GoalStore.deleteAll()"),
                          deleteSubject: .api("GoalStore.forget(matching:)"),
                          owner: "GoalStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/Goals/GoalStore.swift"],
                          location: "Application Support/Goals/goals.json")

        case .keepAsking:
            // What the wearer asked to be asked about until it's done (Plan LG): their words, the
            // days and times, and how each recent day ended. Written from a notification button on a
            // locked phone, so first-unlock. A title can name a person ("send Sam the form"), and
            // forgetting them removes it and its pending notifications.
            return Record(store: self, dataClass: .personalMemory, subjectLinkage: .wearer,
                          protection: .completeUntilFirstUserAuthentication, backupExcluded: true,
                          retention: .policy("at most \(KeepAskingPlanner.mostReminders); each day's outcome kept "
                                             + "\(KeepAskingReminder.outcomeDays) days; a one-off goes two days after its day"),
                          deleteAll: .api("KeepAskingStore.deleteAll()"),
                          deleteSubject: .api("KeepAskingStore.forget(matching:)"),
                          owner: "KeepAskingStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/KeepAsking/KeepAskingStore.swift"],
                          location: "Application Support/KeepAsking/keep-asking.json")

        case .watchers:
            // What the wearer asked to be told about (Plan JO): their words, and what was found: a
            // headline and who published it, or a calendar entry's or a reminder's title. Checked
            // with the phone locked, so first-unlock. Either can name a person: forgetting them
            // removes the watchers on them, and what the others found about them. Calendar entries
            // that were met and not told are kept as digests of their words, not as text. Of an email
            // or a notification only that it matched, and when, is kept: no words and no digest.
            return Record(store: self, dataClass: .personalMemory, subjectLinkage: .wearer,
                          protection: .completeUntilFirstUserAuthentication, backupExcluded: true,
                          retention: .policy("at most \(Watcher.limit), kept until the wearer removes them; "
                                             + "the newest \(Watcher.findingLimit) findings of each"),
                          deleteAll: .api("WatcherStore.deleteAll()"),
                          deleteSubject: .api("WatcherStore.forget(matching:)"),
                          owner: "WatcherStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/Watching/WatcherStore.swift"],
                          location: "Application Support/Watching/watchers.json")

        case .shiftPattern:
            // The shifts the wearer works (Plan PS): the repeating days with their times and what the
            // wearer calls each, and the dates that differ. It says when they are away from home, so it
            // is excluded from backup. First-unlock because My Day's notifications are topped up with
            // the phone locked. Nothing in it is about another person.
            return Record(store: self, dataClass: .personalMemory, subjectLinkage: .wearer,
                          protection: .completeUntilFirstUserAuthentication, backupExcluded: true,
                          retention: .policy("one pattern, kept until the wearer clears it; a changed date goes "
                                             + "\(ShiftPlan.changeKeptDays) days after it"),
                          deleteAll: .api("ShiftStore.deleteAll()"),
                          deleteSubject: .notSubjectLinked,
                          owner: "ShiftStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/MyDay/Shifts/ShiftStore.swift"],
                          location: "Application Support/Shifts/shifts.json")

        case .preparedCards:
            // What the wearer did with each My Day card (Plan KT §3.5): its state, their edit of
            // its draft and the text the edit started from, and when; plus each kind's "not
            // useful" times. No chips, facts or recipients. An edited draft can name the person
            // it is to, so the erasure walk reaches it, and so it is excluded from backup.
            return Record(store: self, dataClass: .personalMemory, subjectLinkage: .wearer,
                          protection: .completeUntilFirstUserAuthentication, backupExcluded: true,
                          retention: .policy("each card's entry until a day after the card ends; "
                                             + "\"not useful\" times for 14 days"),
                          deleteAll: .api("PreparedCardStore.deleteAll()"),
                          deleteSubject: .api("PreparedCardStore.forget(matching:)"),
                          owner: "PreparedCardStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/MyDay/PreparedCards/PreparedCardStore.swift"],
                          location: "Application Support/PreparedCards/cards.json")

        case .writingStyle:
            // How the wearer likes their drafts written (Plan KT §4.3): greeting, sign-off,
            // length, formality, emoji and a free line, all their own words; and the edit
            // learner's counts by kind of edit, never a message. A sign-off can name a person, so
            // the erasure walk reaches it, and so it is excluded from backup.
            return Record(store: self, dataClass: .personalMemory, subjectLinkage: .wearer,
                          protection: .completeUntilFirstUserAuthentication, backupExcluded: true,
                          retention: .policy("until the wearer changes it; counts reset when a suggestion is taken or ignored"),
                          deleteAll: .api("WritingStyleStore.deleteAll()"),
                          deleteSubject: .api("WritingStyleStore.forget(matching:)"),
                          owner: "WritingStyleStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/MyDay/PreparedCards/WritingStyle.swift"],
                          location: "Application Support/PreparedCards/style.json")

        case .characterStickers:
            // The pictures the wearer gave their character (Plan OJ) and which mood each is for. A
            // Memoji is a likeness of the wearer and a photo could show anyone, but nothing here says
            // who is in one, so the erasure walk can't find a person in it. Backed up: it is the
            // wearer's own choice, and it would otherwise be lost with a new phone.
            return Record(store: self, dataClass: .media, subjectLinkage: .wearer,
                          protection: .completeUntilFirstUserAuthentication, backupExcluded: false,
                          retention: .policy("until the wearer removes a sticker or the character; at most "
                                             + "\(CharacterProfile.mostPerMood) pictures a mood"),
                          deleteAll: .api("CharacterStore.deleteAll()"),
                          deleteSubject: .unavailable("a picture is not indexed by who is in it; Remove Character deletes them all"),
                          owner: "CharacterStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/Character/CharacterStore.swift"],
                          location: "Application Support/Character/")

        case .conversationSounds:
            // Which sound each moment of a conversation plays, and the wearer's own (Plan OO). A
            // recorded one may hold somebody's voice; nothing here says whose, so the erasure walk
            // can't find a person in it. Backed up for the same reason as the character.
            return Record(store: self, dataClass: .media, subjectLinkage: .wearer,
                          protection: .completeUntilFirstUserAuthentication, backupExcluded: false,
                          retention: .policy("until the wearer deletes a sound or resets them all; one of their own a moment"),
                          deleteAll: .api("SoundStore.deleteAll()"),
                          deleteSubject: .unavailable("a sound is not indexed by whose voice is in it; Reset All Sounds deletes them all"),
                          owner: "SoundStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/Audio/ConversationSounds/SoundStore.swift"],
                          location: "Application Support/ConversationSounds/")

        case .recordings:
            return Record(store: self, dataClass: .media, subjectLinkage: .thirdPartySubject,
                          protection: .completeUnlessOpenInComplianceMode, backupExcluded: false,
                          retention: .none,
                          deleteAll: .unavailable("recordings are the wearer's media, removed individually"),
                          deleteSubject: .unavailable("a recording is not indexed by who appears in it"),
                          owner: "VideoRecordingService",
                          ownerPaths: ["OpenGlasses/Sources/Services/VideoRecordingService.swift"],
                          location: "Documents/Recordings, Documents/Transcripts")

        case .recordedSessions:
            return Record(store: self, dataClass: .media, subjectLinkage: .thirdPartySubject,
                          protection: .completeUnlessOpenInComplianceMode, backupExcluded: false,
                          retention: .none,
                          deleteAll: .api("RecordedSessionStore.deleteAll()"),
                          deleteSubject: .api("RecordedSessionStore.delete(_:)"),
                          owner: "RecordedSessionStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/RecordedSessionStore.swift",
                                       "OpenGlasses/Sources/Services/Recordings/WatchRecordingInbox.swift"],
                          location: "Documents/recorded_sessions.json plus the audio it names, and the "
                              + "pieces of a watch recording still arriving in Documents/WatchRecordings")

        case .captionSessions:
            // Captions and translated captions the wearer chose to keep (Plan KP §7): each line's
            // time, what was said, its translation and the speaker's name where diarisation
            // labelled one. Other people's speech, so the linkage is third-party: walked by the
            // subject erasure (a session mentioning the subject goes whole), first-unlock (captions
            // can stop with the phone locked), out of backup, and read by nothing but its own list
            // and transcript. Written only while the switch is on (off by default) and never in
            // Medical Compliance mode; each session goes seven days after it began. The session in
            // progress is checkpointed beside them under the same rules (one file, replaced every
            // 30 s), so a crash keeps what was said; the next launch keeps or deletes it.
            return Record(store: self, dataClass: .conversationContent, subjectLinkage: .thirdPartySubject,
                          protection: .completeUntilFirstUserAuthentication, backupExcluded: true,
                          retention: .policy("\(CaptionSessionStore.retentionDays) days from when each "
                                             + "session began; written only while Keep caption sessions "
                                             + "is on, never in Medical Compliance mode"),
                          deleteAll: .api("CaptionSessionStore.deleteAll()"),
                          deleteSubject: .api("CaptionSessionStore.deleteMatching(_:)"),
                          owner: "CaptionSessionStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/CaptionSessions/CaptionSessionStore.swift"],
                          location: "Application Support/CaptionSessions/caption-session-{began}.json, "
                              + "plus caption-checkpoint.json while a kept session runs")

        case .owedMeetingNotes:
            // A saved meeting summary whose notes the model could not write yet (an on-device model
            // with the app in the background, a write cut short by a kill, a write longer than a
            // reply can wait): the meeting's caption lines, with times and speaker names, until the
            // notes are written. Other people's speech, so third-party: walked by the subject erasure
            // (a meeting mentioning the subject goes whole), first-unlock (a meeting can end with the
            // phone locked), out of backup. Held only while Keep caption sessions is on, never in
            // Medical Compliance mode, at most three meetings, each gone seven days after it began or
            // after three failed attempts; read by nothing but the notes service.
            return Record(store: self, dataClass: .conversationContent, subjectLinkage: .thirdPartySubject,
                          protection: .completeUntilFirstUserAuthentication, backupExcluded: true,
                          retention: .policy("\(MeetingNotesOwedPolicy.retentionDays) days from when the "
                                             + "meeting began, or once the notes are written; held only "
                                             + "while Keep caption sessions is on, never in Medical "
                                             + "Compliance mode"),
                          deleteAll: .api("MeetingNotesOwedStore.deleteAll()"),
                          deleteSubject: .api("MeetingNotesOwedStore.deleteMatching(_:)"),
                          owner: "MeetingNotesOwedStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/MeetingNotes/MeetingNotesOwedStore.swift"],
                          location: "Application Support/MeetingNotes/owed-meeting-notes.json")

        case .instantReplayBuffer:
            // The last minute (by default) of what the glasses camera showed, as two-second
            // segments, so a moment that has just happened can be kept. Bystanders are in it, so
            // the linkage is third-party; through the blur relay, so with Blur Bystander Faces on
            // the faces in it are blurred. Off by default. It exists only while the camera already
            // streams for something else, and is deleted when that stream stops, when the setting
            // goes off, in Medical Compliance mode, at a raised power posture, at launch and by a
            // subject erasure — a segment is not indexed by who appears in it, so forgetting a
            // person forgets the whole buffer. Never uploaded, never read by a model; a kept clip
            // becomes an ordinary recording or job clip and is covered there.
            return Record(store: self, dataClass: .media, subjectLinkage: .thirdPartySubject,
                          protection: .completeUnlessOpen, backupExcluded: true,
                          retention: .policy("while the glasses camera streams, at most the buffer "
                                             + "length (30 s, 1 min or 2 min); deleted when the stream "
                                             + "stops, the setting goes off, and at launch"),
                          deleteAll: .api("ReplayBufferService.deleteAll()"),
                          deleteSubject: .api("ReplayBufferService.deleteAll()"),
                          owner: "ReplayBufferService",
                          ownerPaths: ["OpenGlasses/Sources/Services/InstantReplay/ReplayBufferService.swift"],
                          location: "Application Support/InstantReplay/segment-{n}.mp4")

        case .capturedPhotos:
            return Record(store: self, dataClass: .media, subjectLinkage: .thirdPartySubject,
                          protection: .platformDefault, backupExcluded: false, retention: .none,
                          deleteAll: .unavailable("photos are the wearer's media, managed in Photos"),
                          deleteSubject: .unavailable("a photo is not indexed by who appears in it"),
                          owner: "AppState",
                          ownerPaths: ["OpenGlasses/Sources/App/OpenGlassesApp.swift"],
                          location: "Documents/Photos")

        case .fieldSessionLogs:
            return Record(store: self, dataClass: .operationalAudit, subjectLinkage: .wearer,
                          protection: .platformDefault, backupExcluded: false, retention: .none,
                          deleteAll: .unavailable("a session log is the engineer's compliance record"),
                          deleteSubject: .notSubjectLinked,
                          owner: "SessionLogger",
                          ownerPaths: ["OpenGlasses/Sources/Services/FieldAssist/SessionLogger.swift"],
                          // `photos/` is the visit's media, and since Plan FO P2c it also holds the
                          // customer's signature (`signature_*.png` and its stroke data) — a third
                          // party's handwriting, filed under the same compliance record the
                          // photographs are, and covered by the same posture and the same
                          // unavailable deletion. It is shown on the sign-off sheet, the work order
                          // and the past job's page, and is used for nothing else.
                          location: "Documents/FieldSessions/{id}/{session.json,log.jsonl,photos}")

        case .vaultDocuments:
            return Record(store: self, dataClass: .documentCorpus, subjectLinkage: .none,
                          protection: .platformDefault, backupExcluded: false, retention: .none,
                          deleteAll: .unavailable("vaults are removed individually by identity"),
                          deleteSubject: .notSubjectLinked,
                          owner: "VaultStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/Vault/VaultStore.swift",
                                       "OpenGlasses/Sources/Services/Vault/VaultImporter.swift",
                                       "OpenGlasses/Sources/Services/Vault/PersonalManualLibrary.swift",
                                       "OpenGlasses/Sources/Services/Vault/PersonalManualCapture.swift"],
                          location: "Documents/Vaults/{id}")

        case .vaultLedger:
            return Record(store: self, dataClass: .derivedIndex, subjectLinkage: .wearer,
                          protection: .platformDefault, backupExcluded: false, retention: .none,
                          deleteAll: .api("VaultDocumentLedger.clear(in:)"),
                          deleteSubject: .api("VaultDocumentLedger.forget(documentId:in:)"),
                          owner: "VaultDocumentLedger",
                          // The removal journal lives beside the ledger and is the same record in
                          // two halves: which manuals this vault has ingested, and which of them a
                          // removal has started on and not finished.
                          ownerPaths: ["OpenGlasses/Sources/Services/Vault/VaultDocumentLedger.swift",
                                       "OpenGlasses/Sources/Services/Vault/VaultManualRemoval.swift"],
                          location: "Documents/Vaults/{id}/_documents.json, and _removals.json beside "
                              + "it while a manual removal is in flight")

        case .vaultLinkStaging:
            return Record(store: self, dataClass: .documentCorpus, subjectLinkage: .none,
                          protection: .complete, backupExcluded: true,
                          retention: .policy("deleted when the install finishes, fails or is "
                                             + "dismissed; a directory found at launch belonged to "
                                             + "an approval that no longer exists and is swept"),
                          deleteAll: .api("VaultLinkStagingStore.removeAbandonedSessions()"),
                          deleteSubject: .notSubjectLinked,
                          owner: "VaultLinkStagingStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/Vault/VaultLinkStagingStore.swift",
                                       "OpenGlasses/Sources/Services/Vault/VaultLinkInstaller.swift",
                                       "OpenGlasses/Sources/Services/OrgProfile/CompanyVaultService.swift"],
                          // Plan LR: a company's vault packs and sealed manuals use the same store
                          // in a folder of their own, and an unsealed manual waits there for the
                          // vault it goes into; both are removed by the pass that made them.
                          location: "Caches/VaultLinkStaging/{approval}/archive.zip, and "
                              + "Caches/CompanyVaultStaging/{download}/archive.zip for a company's vaults and manuals")

        case .tableChecks:
            // The checks this phone made of tables read from a picture (Plan JN P3), for a vault it
            // did not author: what the page prints in a cell, and who checked — the phone's name for
            // whoever manages the vault there. A colleague of the organisation, not somebody the
            // wearer observed, so the linkage is the wearer's; the subject erasure still reaches a
            // check by its document and by the name it gives, so the file is kept out of backup.
            // For a vault the phone authored the same checks are written into the vault's own
            // `table-checks.json`, which is part of vaultDocuments.
            return Record(store: self, dataClass: .documentCorpus, subjectLinkage: .wearer,
                          protection: .completeUntilFirstUserAuthentication, backupExcluded: true,
                          retention: .policy("removed with the manual it checks, and with its vault"),
                          deleteAll: .api("TableCheckStore.removeAll()"),
                          deleteSubject: .api("TableCheckStore.forget(documentHashes:vaultId:)"),
                          owner: "TableCheckStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/Vault/TableCheckStore.swift"],
                          location: "Application Support/FieldAssist/table-checks/{vault}.json")

        case .fieldDeliverySettings:
            return Record(store: self, dataClass: .preference, subjectLinkage: .wearer,
                          protection: .platformDefault, backupExcluded: false, retention: .none,
                          deleteAll: .unavailable("configuration, cleared by reconfiguring"),
                          deleteSubject: .notSubjectLinked,
                          owner: "DeliverySettings",
                          ownerPaths: ["OpenGlasses/Sources/Services/FieldAssist/DeliverySettings.swift"],
                          location: "preferences key `fieldAssistDeliverySettings`; its token is in the Keychain")

        case .expertList:
            // The experts a technician can call (Plan KM P0): the device owner's list of the
            // organisation's experts (with no profile in force), the technician's own additions,
            // and the rota position. Names, numbers, FaceTime handles and specialty tags the wearer
            // entered or picked from Contacts on purpose — working contacts, as the report
            // recipients in `fieldDeliverySettings` are, not people observed — so the linkage is
            // the wearer's. A contact is a snapshot, never a Contacts identifier. Each row is
            // removed in Settings › Field Assist › Experts; a profile's list lives in the profile.
            // Plan KW: the invites sent asking for a card (an id, the name typed for the list,
            // the dates; they lapse after 30 days) and the sender's own name and reply address the
            // invite sheet remembers.
            return Record(store: self, dataClass: .preference, subjectLinkage: .wearer,
                          protection: .platformDefault, backupExcluded: false, retention: .none,
                          deleteAll: .api("ExpertListStore.removeAll()"),
                          deleteSubject: .notSubjectLinked,
                          owner: "ExpertListStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/FieldAssist/Experts/ExpertListStore.swift"],
                          location: "preferences keys `organizationExperts`, `fieldAssistPersonalExperts`, `fieldAssistExpertRotaLastCalled`, `fieldAssistExpertInvitesSent`, `expertInviteSenderName`, `expertInviteReplyTo`")

        case .assistingHandovers:
            // Job handovers another organisation's technician sent to this phone's owner as an
            // expert (Plan KM P2): the unit, the work, the readings, the technician's words and
            // the photos they chose (already blurred), and the expert's own clock on each. Held
            // under that organisation's confidentiality, so the linkage is third-party: walked by
            // the subject erasure (a handover naming the subject goes whole), protected
            // first-unlock (a clock's checkpoint can be written with the phone locked during a
            // call), kept out of backup, and never read by the assistant, its memory, search or
            // team learnings. Each handover carries its own retention period, which the retention
            // scheduler applies; the expert deletes one or all in Assisting.
            // Plan KW: the open invites asking for the expert's card sit beside them under the same
            // rules (another organisation's name, who sent it, where to reply); each lapses 30 days
            // after it was made, and answering or declining removes it.
            return Record(store: self, dataClass: .operationalAudit, subjectLinkage: .thirdPartySubject,
                          protection: .completeUntilFirstUserAuthentication, backupExcluded: true,
                          retention: .policy("each handover's own retention days after Done (30 at most); cap \(AssistingHandoverStore.entryCap)"),
                          deleteAll: .api("AssistingHandoverStore.removeAll()"),
                          deleteSubject: .api("AssistingHandoverStore.deleteMatching(_:)"),
                          owner: "AssistingHandoverStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/Assisting/AssistingHandoverStore.swift"],
                          location: "Application Support/Assisting/handovers.json, Assisting/invites.json and Assisting/photos/{digest}/NN.jpg")

        case .expertLedger:
            // The expert's own ledger (Plan KM P4): one row per time reply whose share completed —
            // the organisation's name as the handover gave it, the job reference, when, and the
            // minutes. No rate (the expert's side never has one), no customer, no unit, no words.
            // The expert's own business record, so the linkage is the wearer's and there is no
            // subject to search for; kept beside the handovers, under the same first-unlock
            // protection and out of backup (it names other organisations' jobs), longer than any
            // handover so a month can be invoiced. Read only by Assisting's ledger screen, never by
            // the assistant, its memory, search or team learnings.
            return Record(store: self, dataClass: .operationalAudit, subjectLinkage: .wearer,
                          protection: .completeUntilFirstUserAuthentication, backupExcluded: true,
                          retention: .policy("rows older than \(ExpertLedgerStore.retentionDays) days go; cap \(ExpertLedgerStore.entryCap)"),
                          deleteAll: .api("ExpertLedgerStore.removeAll()"),
                          deleteSubject: .notSubjectLinked,
                          owner: "ExpertLedgerStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/Assisting/ExpertLedger.swift"],
                          location: "Application Support/Assisting/ledger.json")

        case .expertCard:
            // The card this phone's owner made so organisations can add them as an expert (Plan
            // KM P2): their own name, number, FaceTime handle, specialties and licences, entered on
            // purpose and shared only by their own tap. The wearer's own details, so a preference;
            // deleted from Assisting › Your Expert Card.
            return Record(store: self, dataClass: .preference, subjectLinkage: .wearer,
                          protection: .platformDefault, backupExcluded: false, retention: .none,
                          deleteAll: .api("ExpertCardStore.remove()"),
                          deleteSubject: .notSubjectLinked,
                          owner: "ExpertCardStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/Assisting/ExpertCard.swift"],
                          location: "preferences key `assistingExpertCard`")

        case .jobDeliveryQueue:
            // Reports asked for by voice and waiting for a thumb (Plan FO P3b). It carries the
            // addresses each one would go to — which are **the same addresses
            // `fieldDeliverySettings` holds**, the organisation's own job-report destinations,
            // never a recipient taken from speech (`SpokenSendPolicy` refuses one outright). So the
            // linkage is the wearer's, as the settings' is, and there is nothing filed by person to
            // erase. It is protected and kept out of backup all the same: a queue restored onto
            // another phone would offer to send a report that already went.
            return Record(store: self, dataClass: .operationalAudit, subjectLinkage: .wearer,
                          protection: .completeUntilFirstUserAuthentication, backupExcluded: true,
                          retention: .cap(DeliveryQueue.entryCap),
                          deleteAll: .api("DeliveryQueueStore.removeAll()"),
                          deleteSubject: .notSubjectLinked,
                          owner: "DeliveryQueueStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/FieldAssist/Job/DeliveryQueue.swift"],
                          location: "Application Support/FieldAssist/delivery-queue.json")

        case .workizConnection:
            return Record(store: self, dataClass: .credential, subjectLinkage: .wearer,
                          protection: .keychainAfterFirstUnlockThisDeviceOnly, backupExcluded: true,
                          retention: .none, deleteAll: .api("WorkizConnection.remove()"),
                          deleteSubject: .notSubjectLinked, owner: "WorkizConnection",
                          ownerPaths: ["OpenGlasses/Sources/Services/FieldAssist/Workiz/WorkizConnection.swift"],
                          location: "Keychain workizDirectCredential: key, generation and selected technician; options in UserDefaults")
        case .orgCompanySecret:
            // The 32-byte secret a version 2 activation file carries. It opens the company
            // credentials the organisation profile carries sealed (today the Workiz key, which goes
            // to `workizConnection`); it is no record of anyone. Removed when the phone leaves the firm.
            return Record(store: self, dataClass: .credential, subjectLinkage: .wearer,
                          protection: .keychainAfterFirstUnlockThisDeviceOnly, backupExcluded: true,
                          retention: .none, deleteAll: .api("CompanySecretStore.erase()"),
                          deleteSubject: .notSubjectLinked, owner: "CompanySecretStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/OrgProfile/OrgCredential.swift"],
                          location: "Keychain orgCompanySecret: the company secret only")
        case .upcomingJobs:
            // Jobs ahead of the technician (Plan FO P3c): typed, spoken, or opened from an `.ogjob`
            // file the office sent. It carries the customer's name, the site address and a contact
            // — the same facts the visit's own record carries once the job starts, filed the same
            // way: the organisation's work order, issued to this technician. So the linkage is
            // the wearer's, as `fieldSessionLogs`' is. Unlike the session log it is not yet a
            // compliance record, so it can be cleared, and it is protected and kept out of backup
            // because a restored list would offer jobs this phone was never given.
            return Record(store: self, dataClass: .operationalAudit, subjectLinkage: .wearer,
                          protection: .completeUntilFirstUserAuthentication, backupExcluded: true,
                          retention: .cap(UpcomingJobStore.entryCap),
                          deleteAll: .api("UpcomingJobStore.removeAll()"),
                          deleteSubject: .notSubjectLinked,
                          owner: "UpcomingJobStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/FieldAssist/Job/UpcomingJobStore.swift"],
                          location: "Application Support/FieldAssist/upcoming-jobs.json")

        case .clientSiteLinks:
            // Which documented site a Workiz client is (Plan MD §4): the client's id in that
            // system, the vault and site document ids, and the site's own label. No name, address
            // or phone — the job carries those. A client id names a customer of the firm, filed as
            // `upcomingJobs` is: the organisation's work, issued to this technician, so the linkage
            // is the wearer's. Protected and kept out of backup, because a restored copy would
            // match jobs this phone never chose a site for; removed with the organisation's content.
            return Record(store: self, dataClass: .operationalAudit, subjectLinkage: .wearer,
                          protection: .completeUntilFirstUserAuthentication, backupExcluded: true,
                          retention: .cap(ClientSiteLinkStore.entryCap),
                          deleteAll: .api("ClientSiteLinkStore.removeAll()"),
                          deleteSubject: .notSubjectLinked,
                          owner: "ClientSiteLinkStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/FieldAssist/Job/ClientSiteLinkStore.swift"],
                          location: "Application Support/FieldAssist/client-site-links.json")

        case .vanStock:
            // What is on the technician's own van (Plan IH P1): lines of stock and the movements
            // recorded against them — part numbers, descriptions, quantities and job references.
            // A movement carries no free text, which is what keeps this about parts and not about
            // people, so there is no subject to erase. Protected, and deliberately left in the
            // backup: it is the wearer's own working record, like their notes, and a new phone
            // should still know what is on the truck. History older than the window is folded
            // into one opening figure per line; levels are exact either way.
            return Record(store: self, dataClass: .operationalAudit, subjectLinkage: .none,
                          protection: .completeUntilFirstUserAuthentication, backupExcluded: false,
                          retention: .policy("history folded after \(VanStockStore.historyDays) days, "
                              + "\(VaccineStockPolicy.clinicalHistoryDays) for a clinic's list"),
                          deleteAll: .api("VanStockStore.removeAll()"),
                          deleteSubject: .notSubjectLinked,
                          owner: "VanStockStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/FieldAssist/VanStock/VanStockStore.swift"],
                          location: "Application Support/FieldAssist/van-stock.json, and van-stock-previous.json "
                              + "(the list from before the last takeover, one generation)")

        case .stockSystemConnection:
            // The key pasted for the business's own stock system and the choices made with it
            // (Plan MM P2): which locations are this place, whether parts used go back and with
            // which reason. One device-only Keychain item per system, so nothing of it reaches a
            // backup or a profile; the chosen system and an unfinished erase are plain preferences.
            // Erased on Remove connection, when the phone leaves its organisation, and when the
            // office route arrives.
            return Record(store: self, dataClass: .credential, subjectLinkage: .wearer,
                          protection: .keychainAfterFirstUnlockThisDeviceOnly, backupExcluded: true,
                          retention: .none, deleteAll: .api("StockSystemConnectionStore.removeAll()"),
                          deleteSubject: .notSubjectLinked, owner: "StockSystemConnectionStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/FieldAssist/StockSystem/StockSystemConnectionStore.swift"],
                          location: "Keychain stockSystemConnection.<system>: key, environment, chosen locations and what goes back; "
                              + "the chosen system and any unfinished erase in UserDefaults")

        case .clinicStockWorkbook:
            // The clinic user's own Microsoft 365 sign-in (tokens, the account's name), the
            // workbook chosen and its name, the organisation's country, and when rows last went;
            // what this phone has sent to each workbook by row key (day, line, lot, kind and
            // quantity, never a person); and a random seat id made on this phone. Three device-only
            // Keychain items, so nothing reaches a backup or a profile. Sign out removes the first;
            // the ledger and the seat stay so the same workbook never takes a row twice.
            return Record(store: self, dataClass: .credential, subjectLinkage: .wearer,
                          protection: .keychainAfterFirstUnlockThisDeviceOnly, backupExcluded: true,
                          retention: .policy("ledger rows older than \(ClinicalStockSendPlan.windowDays) days are pruned at each send"),
                          deleteAll: .api("ClinicWorkbookConnectionStore.removeAll()"),
                          deleteSubject: .notSubjectLinked, owner: "ClinicWorkbookConnectionStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/FieldAssist/ClinicWorkbook/ClinicWorkbookConnectionStore.swift"],
                          location: "Keychain clinicStockWorkbook.connection (sign-in, workbook, country, last send), "
                              + "clinicStockWorkbook.ledger (rows sent, by key) and clinicStockWorkbook.seat; "
                              + "the clinic's own client id, if entered, in UserDefaults")

        case .stockSystemSnapshot:
            // The business's figures for the chosen locations (Plan MM §2): part numbers,
            // descriptions, units and quantities, and the locations' names. Nothing about a person.
            // Protected, and excluded from backup: a restored phone pulls fresh figures rather than
            // trusting old ones. Each pull replaces the last, keeping the one before it until the
            // new one is written; retired on Remove connection, a new key and the office route.
            return Record(store: self, dataClass: .operationalAudit, subjectLinkage: .none,
                          protection: .completeUntilFirstUserAuthentication, backupExcluded: true,
                          retention: .policy("replaced by each pull; the one before kept until then"),
                          deleteAll: .api("StockSystemSnapshotStore.retireAll()"),
                          deleteSubject: .notSubjectLinked,
                          owner: "StockSystemSnapshotStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/FieldAssist/StockSystem/StockSystemSnapshotStore.swift"],
                          location: "Application Support/FieldAssist/stock-system/<system>.json and <system>-previous.json")

        case .supplierStockSnapshot:
            // A supplier's figures (Plan NS §3): part numbers, descriptions, branches and figures, the
            // supplier's name and when it was read, and a digest of the sheet — never its link, never a
            // price; and where each supplier branch's address was placed. Nothing about a person (the
            // technician's location is never kept here). Protected, and excluded from backup: a restored phone reads
            // fresh figures rather than trusting old ones. Each read replaces the last; deleted when the
            // supplier leaves the profile or the profile is forgotten.
            return Record(store: self, dataClass: .operationalAudit, subjectLinkage: .none,
                          protection: .completeUntilFirstUserAuthentication, backupExcluded: true,
                          retention: .policy("replaced by each read; deleted when the supplier leaves the profile"),
                          deleteAll: .api("SupplierStockSnapshotStore.retireAll()"),
                          deleteSubject: .notSubjectLinked,
                          owner: "SupplierStockSnapshotStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/FieldAssist/SupplierStock/SupplierStockStore.swift"],
                          location: "Application Support/FieldAssist/supplier-stock/<supplier>.json, and branch-places.v1.json (each branch address placed, by its text)")
        case .supplierStockPersonalLink:
            // On a phone with no company only (decision 6): the supplier's name, the sheet's link and
            // the branch its owner typed. A link to a link-shared sheet is as good as a key, so it is
            // one device-only Keychain item that reaches no backup. Removed with Remove supplier.
            return Record(store: self, dataClass: .credential, subjectLinkage: .wearer,
                          protection: .keychainAfterFirstUnlockThisDeviceOnly, backupExcluded: true,
                          retention: .none, deleteAll: .api("SupplierPersonalLinkStore.removeAll()"),
                          deleteSubject: .notSubjectLinked, owner: "SupplierPersonalLinkStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/FieldAssist/SupplierStock/SupplierStockStore.swift"],
                          location: "Keychain supplierStock.personal: the supplier's name, link and branch")
        case .supplierCardSuppliers:
            // A supplier added from its in-store card (Plan NS P5): the card's id, the supplier's
            // name, supplies line, branches (with the addresses the supplier published), sheets'
            // tabs and branches covered, columns, when the card was signed, added and last checked,
            // and the branches the person chose; withdrawals not yet said, by name. Never a link.
            // The choice of branches says roughly where the person works, so it is the wearer's.
            // Protected and excluded from backup, like the links it goes with. Removed with Remove
            // supplier, or when the supplier withdraws the card.
            return Record(store: self, dataClass: .operationalAudit, subjectLinkage: .wearer,
                          protection: .completeUntilFirstUserAuthentication, backupExcluded: true,
                          retention: .policy("kept until removed or withdrawn by the supplier"),
                          deleteAll: .api("SupplierCardStore.removeAll()"),
                          deleteSubject: .notSubjectLinked, owner: "SupplierCardStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/FieldAssist/SupplierStock/SupplierCardStore.swift"],
                          location: "Application Support/FieldAssist/supplier-cards/cards.v1.json")
        case .supplierCardLinks:
            // The sheet links of the suppliers added from cards (Plan NS P5). A link to a link-shared
            // sheet is as good as a key, so they are one device-only Keychain item that reaches no
            // backup; never shown, never logged. Removed with the supplier.
            return Record(store: self, dataClass: .credential, subjectLinkage: .wearer,
                          protection: .keychainAfterFirstUnlockThisDeviceOnly, backupExcluded: true,
                          retention: .none, deleteAll: .api("SupplierCardStore.removeAll()"),
                          deleteSubject: .notSubjectLinked, owner: "SupplierCardStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/FieldAssist/SupplierStock/SupplierCardStore.swift"],
                          location: "Keychain supplierStock.cards: each card's sheet links")

        case .stagedStockUse:
            // Parts noted as used where a business's own system holds the count (Plan MM P3): the
            // system's item ids, part numbers and descriptions from its figures, quantities, the
            // job's session id and number, and when each was noted. Nothing about a person.
            // Waits on the phone for a person to confirm it; nothing here is sent until then. Since
            // Plan MM P4 each line also says where it stands (queued, sent, not sent with a reason,
            // needing a person), and a settled line is kept 30 days so the job shows where it went.
            // Protected, and excluded from backup: a restored copy of writes waiting to go could
            // send them twice. Kept when a snapshot is retired; cleared when the phone leaves its
            // organisation.
            return Record(store: self, dataClass: .operationalAudit, subjectLinkage: .none,
                          protection: .completeUntilFirstUserAuthentication, backupExcluded: true,
                          retention: .policy("kept until the parts are sent or kept on the phone for good, then 30 days"),
                          deleteAll: .api("StagedStockUseStore.removeAll()"),
                          deleteSubject: .notSubjectLinked,
                          owner: "StagedStockUseStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/FieldAssist/StockSystem/StagedStockUseStore.swift"],
                          location: "Application Support/FieldAssist/stock-system-staged.json")

        case .capturedManuals:
            return Record(store: self, dataClass: .documentCorpus, subjectLinkage: .thirdPartySubject,
                          protection: .complete, backupExcluded: true, retention: .none,
                          deleteAll: .api("CapturedManualStore.removeAll()"),
                          deleteSubject: .api("CapturedManualStore.deleteMatching(_:)"),
                          owner: "CapturedManualStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/FieldAssist/CapturedManual/CapturedManualStore.swift",
                                       "OpenGlasses/Sources/Services/Vault/PersonalManualLibrary.swift"],
                          location: "Documents/CapturedManuals (sealed revisions, staging, checkpoints, selection and tombstones)")

        case .mcpSignIn:
            // Sign-ins to MCP servers (Plan OY P2): the tokens, the scope and the sign-in server for
            // each one, and the client ids sign-in servers gave this app. Device-only Keychain items,
            // so nothing reaches a backup, a profile or an export. Removing a server, changing its
            // address or signing out deletes that server's item.
            return Record(store: self, dataClass: .credential, subjectLinkage: .wearer,
                          protection: .keychainAfterFirstUnlockThisDeviceOnly, backupExcluded: true,
                          retention: .none,
                          deleteAll: .api("MCPTokenStore.removeAll()"),
                          deleteSubject: .notSubjectLinked, owner: "MCPTokenStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/MCP/Auth/MCPTokenStore.swift"],
                          location: "Keychain mcpSignIn.tokens.<server id> (one per server), "
                              + "mcpSignIn.registrations (client ids by sign-in server) and mcpSignIn.servers")

        case .manualAdditionHistory:
            // Fingerprints (HMACs under a per-subscription secret), dates and flags; never a title,
            // a file name or the manual. Syncs so one person's devices share one allowance.
            return Record(store: self, dataClass: .operationalAudit, subjectLinkage: .wearer,
                          protection: .operatingSystemManaged, backupExcluded: false, retention: .none,
                          deleteAll: .api("ManualAdditionHistoryStore.eraseAll()"),
                          deleteSubject: .unavailable("the wearer's own additions; it holds no other person"),
                          owner: "ManualAdditionHistoryStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/Vault/ManualAdditionHistoryStore.swift"],
                          location: "iCloud key-value store key `myManuals.additions`: added-manual fingerprints and dates")

        case .learningCandidates:
            // Team-learning candidates (Plan FP P1): what a technician filed for their supervisor to
            // review, bound to a job and a machine. A finding is meant to name machines, not
            // people, but a customer's name is exactly what capture-time redaction cannot catch and
            // review exists to remove — so the store is treated as able to hold a third party, is
            // walked by the subject erasure, and is protected and kept out of backup: a restored
            // copy would put unreviewed findings, and anything they slipped, onto another phone.
            return Record(store: self, dataClass: .operationalAudit, subjectLinkage: .thirdPartySubject,
                          protection: .completeUntilFirstUserAuthentication, backupExcluded: true,
                          retention: .cap(LearningCandidateStore.entryCap),
                          deleteAll: .api("LearningCandidateStore.removeAll()"),
                          deleteSubject: .api("LearningCandidateStore.deleteMatching(_:)"),
                          owner: "LearningCandidateStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/FieldAssist/TeamLearning/LearningCandidateStore.swift"],
                          location: "Application Support/FieldAssist/team-learning-candidates.json")

        case .experienceRecordings:
            // Experience recordings (Plan IM P1): one case per recording, transcribed on the phone
            // and redacted at capture, kept here until a reviewer drafts candidates from it (P2–P3),
            // with its audio for 30 days on the phone that recorded it (decision 2). The recorder
            // asks for no customer names or addresses, but a recording of someone talking about
            // their work is exactly where one slips out, so — like the candidates — it is treated as
            // able to hold a third party, walked by the subject erasure, protected, kept out of
            // backup and cleared when the phone leaves its organisation. Nothing leaves the phone in
            // P1. A recording made while a job is open is not kept here: it files a candidate.
            return Record(store: self, dataClass: .operationalAudit, subjectLinkage: .thirdPartySubject,
                          protection: .completeUntilFirstUserAuthentication, backupExcluded: true,
                          retention: .policy("audio deleted 30 days after recording; cap \(ExperienceRecorderRules.entryCap)"),
                          deleteAll: .api("ExperienceRecordingStore.removeAll()"),
                          deleteSubject: .api("ExperienceRecordingStore.deleteMatching(_:)"),
                          owner: "ExperienceRecordingStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/FieldAssist/TeamLearning/ExperienceRecording/ExperienceRecordingStore.swift"],
                          location: "Application Support/FieldAssist/experience-recordings.json and ExperienceRecordings/ (audio)")

        case .learningEntries:
            // Approved team learnings (Plan FP P2): the live entries whose documents answer from the
            // `learning:` namespaces (inside `ragDocuments`), and the superseded and retracted ones
            // kept as review history. A reviewer removes customer details before approving, but a
            // slip is possible and the entry is read on every phone in the organisation — so, like
            // the candidates, it is treated as able to hold a third party, walked by the subject
            // erasure, protected and kept out of backup. History is kept until it is erased or the
            // phone leaves its organisation. Beside it, the bundle ledger (Plan FP P3): the newest
            // bundle applied per organisation label, and tombstones — retraction reasons — for
            // entries this phone does not hold; cleared and erased with the entries.
            return Record(store: self, dataClass: .operationalAudit, subjectLinkage: .thirdPartySubject,
                          protection: .completeUntilFirstUserAuthentication, backupExcluded: true,
                          retention: .none,
                          deleteAll: .api("LearningEntryStore.removeAll()"),
                          deleteSubject: .api("LearningEntryStore.deleteMatching(_:)"),
                          owner: "LearningEntryStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/FieldAssist/TeamLearning/LearningEntryStore.swift"],
                          location: "Application Support/FieldAssist/team-learning-entries.json and team-learning-bundle-ledger.json")

        case .companyExperience:
            // A company's crew experience (Plan NF P1): each company vault's last applied set,
            // published from the company's sheet in the portal (and, Plan NG P0b, the crew's
            // learnings its administrator approved there, carrying a candidate id and job hashes
            // only) and delivered sealed on the company-vault catalog. Its documents answer from the `learning:` namespaces (inside
            // `ragDocuments`). The portal redacts contact details and keys, but a customer's name
            // can slip past, so it is treated as able to hold a third party: walked by the subject
            // erasure, protected, kept out of backup, and cleared when the phone leaves its company
            // or the company removes the vault. Replaced whole by each newer set.
            return Record(store: self, dataClass: .operationalAudit, subjectLinkage: .thirdPartySubject,
                          protection: .completeUntilFirstUserAuthentication, backupExcluded: true,
                          retention: .none,
                          deleteAll: .api("CompanyExperienceStore.removeAll()"),
                          deleteSubject: .api("CompanyExperienceStore.deleteMatching(_:)"),
                          owner: "CompanyExperienceStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/FieldAssist/TeamLearning/CompanyExperienceStore.swift"],
                          location: "Application Support/FieldAssist/company-experience-sets.json")

        case .officeTransportFolders:
            // The embedded engine's own home, in the opt-in office transport build: its
            // certificate, and the two folders it shares with the one office the binding names.
            // Jobs the office sent are committed here as the exact files it signed; the records
            // and documents on their way to the office sit here from the moment they are
            // published until the office has them and they are withdrawn. The organisation's work
            // orders, issued to and written by this technician: the wearer's, as the session log
            // is. Nothing in the app deletes it whole; a published report is withdrawn file by
            // file, and the folders stop being served when the pairing ends.
            return Record(store: self, dataClass: .operationalAudit, subjectLinkage: .wearer,
                          protection: .completeUntilFirstUserAuthentication, backupExcluded: false,
                          retention: .policy("a published report is withdrawn once the office has all of it"),
                          deleteAll: .unavailable("the engine's home has no delete; it is emptied by withdrawing what was published and removed with the app"),
                          deleteSubject: .notSubjectLinked,
                          owner: "OfficeTransportIdentity",
                          ownerPaths: ["OpenGlasses/Sources/Services/OfficeSync/OfficeTransportIdentity.swift"],
                          location: "Application Support/AvenkinTransport/")

        case .officeJobIntake:
            // Which jobs the office sent were offered to the technician, refused, or reviewed, and
            // the receipt signature given for each. Message identifiers, digests and a bounded
            // reason: no job content, which is in `upcomingJobs` once it is accepted.
            return Record(store: self, dataClass: .operationalAudit, subjectLinkage: .none,
                          protection: .completeUntilFirstUserAuthentication, backupExcluded: false,
                          retention: .cap(OfficeManagedJobIntake.maximumEntries),
                          deleteAll: .unavailable("a receipt given to the office has to be reproducible byte for byte; the record is bounded and holds no job content"),
                          deleteSubject: .notSubjectLinked,
                          owner: "OfficeManagedJobIntake",
                          ownerPaths: ["OpenGlasses/Sources/Services/OfficeSync/OfficeManagedJobIntake+JobFiles.swift"],
                          location: "Application Support/AvenkinOffice/managed-jobs.json")

        case .officeCheckIn:
            // The one check-in this phone is waiting on (its exact bytes, nonce and signature) and
            // whether the office has removed the phone. Identifiers, digests and dates.
            return Record(store: self, dataClass: .operationalAudit, subjectLinkage: .none,
                          protection: .completeUntilFirstUserAuthentication, backupExcluded: false,
                          retention: .policy("one check-in at a time; forgotten on renewal or when its challenge expires"),
                          deleteAll: .unavailable("holds no content; a check-in is forgotten when it is answered"),
                          deleteSubject: .notSubjectLinked,
                          owner: "OfficeCheckInService",
                          ownerPaths: ["OpenGlasses/Sources/Services/OfficeSync/OfficeCheckInService.swift"],
                          location: "Application Support/AvenkinOffice/check-in.json")

        case .officeReports:
            // Each record on its way to the office: the report's signed bytes, its manifest, which
            // documents were published and what the office has said. It names the job and the
            // documents by identifier and digest; the record and the documents themselves are in
            // the queue and in `officeReportEvidence`. The wearer's, as the queue is.
            return Record(store: self, dataClass: .operationalAudit, subjectLinkage: .wearer,
                          protection: .completeUntilFirstUserAuthentication, backupExcluded: false,
                          retention: .cap(OfficeReportService.maximumEntries),
                          deleteAll: .api("OfficeReportService.forget(recordIDs:)"),
                          deleteSubject: .notSubjectLinked,
                          owner: "OfficeReportService",
                          ownerPaths: ["OpenGlasses/Sources/Services/OfficeSync/OfficeReportService.swift"],
                          location: "Application Support/AvenkinOffice/reports.json")

        case .officeReportEvidence:
            // The documents that go to the office with a job's record — the work order, the audit
            // export, and the transcript when the organisation's rule lets it leave the phone —
            // kept as the exact bytes the report named until the office has them. The same content
            // a staged export holds, for longer; the organisation's record, written by this
            // technician. Excluded from backup: a restored copy would be documents the office
            // already has, or was never sent.
            return Record(store: self, dataClass: .exportArtifact, subjectLinkage: .wearer,
                          protection: .completeUntilFirstUserAuthentication, backupExcluded: true,
                          retention: .policy("removed when the office has all of a report, or a later report replaces it"),
                          deleteAll: .api("OfficeReportEvidenceStore.removeAll()"),
                          deleteSubject: .notSubjectLinked,
                          owner: "OfficeReportEvidenceStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/OfficeSync/OfficeReportEvidenceStore.swift"],
                          location: "Application Support/AvenkinOffice/report-evidence/")

        case .officeManuals:
            // Which manuals the office assigned: each assignment's signed bytes, the publisher
            // grants held, the highest assignment taken for each manual set, and whether each was
            // installed. Identifiers, digests and dates; the manuals themselves are in
            // `vaultDocuments` once installed. It is kept apart from the installed vaults on
            // purpose: removing a manual must not let an old assignment bring it back.
            return Record(store: self, dataClass: .operationalAudit, subjectLinkage: .none,
                          protection: .completeUntilFirstUserAuthentication, backupExcluded: false,
                          retention: .cap(OfficeManualService.maximumEntries),
                          deleteAll: .unavailable("the set marks are the rollback boundary for assigned manuals; the record is bounded and holds no manual content"),
                          deleteSubject: .notSubjectLinked,
                          owner: "OfficeManualService",
                          ownerPaths: ["OpenGlasses/Sources/Services/OfficeSync/OfficeManualService.swift"],
                          location: "Application Support/AvenkinOffice/manuals.json")

        case .officeJobAttachments:
            // The attachments a signed job names by digest, as the office sent them: a site plan,
            // a drawing, a photograph. The organisation's documents about a job, issued to this
            // technician with the work order, so filed as `upcomingJobs` is. Each is kept only while a job that names it is ahead or open on
            // this phone, and is never sent anywhere. Excluded from backup: the office has them.
            return Record(store: self, dataClass: .documentCorpus, subjectLinkage: .wearer,
                          protection: .completeUntilFirstUserAuthentication, backupExcluded: true,
                          retention: .policy("removed when the job that names it is removed or finished"),
                          deleteAll: .api("OfficeJobAttachmentStore.removeAll()"),
                          deleteSubject: .notSubjectLinked,
                          owner: "OfficeJobAttachmentStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/OfficeSync/OfficeJobAttachmentStore.swift"],
                          location: "Application Support/AvenkinOffice/job-attachments/")

        case .officeJobUpdates:
            // What the office has said about jobs this phone has: each update's signed bytes —
            // a part's state, a new time, a note in the office's words — with when it arrived,
            // when the technician first had the job open with it, and the receipt given. The
            // organisation's messages about a work order issued to this technician, so filed as
            // `upcomingJobs` is. Excluded from backup: a restored copy would show updates for
            // jobs this phone was never given.
            return Record(store: self, dataClass: .operationalAudit, subjectLinkage: .wearer,
                          protection: .completeUntilFirstUserAuthentication, backupExcluded: true,
                          retention: .cap(OfficeJobUpdateService.maximumEntries),
                          deleteAll: .api("OfficeJobUpdateService.removeAll()"),
                          deleteSubject: .notSubjectLinked,
                          owner: "OfficeJobUpdateService",
                          ownerPaths: ["OpenGlasses/Sources/Services/OfficeSync/OfficeJobUpdateService.swift"],
                          location: "Application Support/AvenkinOffice/job-updates.json")

        case .officeDayRuns:
            // The runs the office has sent for this technician's days: each run's signed bytes —
            // the day's jobs in order, with their titles, site addresses and planned times — with
            // when it arrived and the receipt given. The organisation's plan for a technician's
            // day, filed as `officeJobUpdates` is. Excluded from backup: a restored copy would
            // show days this phone was never sent. A run lives two days and is dropped when it
            // runs out.
            return Record(store: self, dataClass: .operationalAudit, subjectLinkage: .wearer,
                          protection: .completeUntilFirstUserAuthentication, backupExcluded: true,
                          retention: .cap(OfficeDayRunService.maximumEntries),
                          deleteAll: .api("OfficeDayRunService.removeAll()"),
                          deleteSubject: .notSubjectLinked,
                          owner: "OfficeDayRunService",
                          ownerPaths: ["OpenGlasses/Sources/Services/OfficeSync/OfficeDayRunService.swift"],
                          location: "Application Support/AvenkinOffice/day-runs.json")

        case .jobRecordingBundles:
            // A recorded job sealed for the office: the video and sound of the job cut into chunks,
            // its timeline (which carries the words said) and transcript, the signed manifest, the
            // office's receipts, and this phone's record of where the bundle stands. Unblurred
            // unless the organisation requires otherwise, so the pictures are of whoever was
            // there. It lives under the job's own folder and goes when the job goes. The media is
            // removed a week after the office's verified receipt, and never before one; what is
            // left is the record that it was sent. It has no other way off the phone.
            return Record(store: self, dataClass: .media, subjectLinkage: .thirdPartySubject,
                          protection: .completeUnlessOpen, backupExcluded: true,
                          retention: .policy("media removed 7 days after the office's verified receipt; nothing unacknowledged is removed automatically"),
                          deleteAll: .api("JobRecordingSyncService.delete(bundleID:)"),
                          deleteSubject: .unavailable("a recording is not indexed by who appears in it"),
                          owner: "JobRecordingBundleStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/OfficeSync/JobRecordingBundleStore.swift"],
                          location: "Documents/FieldSessions/{id}/recording/bundle/")

        case .jobRecordingCapture:
            // "Record this job" as it is being made, before it is sealed: each recorded part as
            // the recorder wrote it — the glasses' pictures and the microphone's sound, unblurred —
            // and a small journal of the recording so far (its clock, its parts, what was noted
            // as it happened, which carries tool names and no words). Written straight into the
            // job's own folder, never to the temporary directory, the Recordings folder or Photos.
            // Where the organisation requires faces blurred, each part's blurred replacement is
            // made here too, beside it, and the unblurred part is removed once the replacement is
            // whole and written down in the journal.
            // It lasts as long as the recording does: stopping seals it into the bundle and the
            // parts are removed; a recording the app was closed in the middle of can be carried on
            // while its job is open, and is sealed from what it had once the job has closed. It
            // goes with its job, and has no way off the phone of its own — the bundle is the
            // only exit.
            return Record(store: self, dataClass: .media, subjectLinkage: .thirdPartySubject,
                          protection: .completeUnlessOpen, backupExcluded: true,
                          retention: .policy("removed when the recording is sealed into its bundle; one interrupted by the app closing is carried on or sealed once its job has closed"),
                          deleteAll: .api("JobRecordingCaptureStore.remove(sessionID:)"),
                          deleteSubject: .unavailable("a recording is not indexed by who appears in it"),
                          owner: "JobRecordingCaptureStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/OfficeSync/JobRecordingCaptureStore.swift"],
                          location: "Documents/FieldSessions/{id}/recording/capture/")

        case .orgEnrolment:
            // Plan CT: the organisation profile this phone is enrolled with — the signed document,
            // the lease, and what enrolment wrote and must put back — and, once the phone has left
            // the firm, what it still owes the firm (`OrgDeparture`: which session logs, and by
            // when they are erased). No content: names, ids and dates. The wearer's, as the
            // delivery settings are; removing the profile is the delete, and a departure record
            // is kept after it only until the firm's records have gone. Plan LR: the record also
            // holds which company vaults and manual revisions are installed and the catalog it
            // planned from (names, versions, hashes), and the departure lists the vaults to erase.
            // Plan ND P3: when the profile came from an MDM, when its removal was first seen, and
            // what the app reports to that MDM (profile id, version, enrolment state, build).
            return Record(store: self, dataClass: .operationalAudit, subjectLinkage: .wearer,
                          protection: .platformDefault, backupExcluded: false, retention: .none,
                          deleteAll: .api("OrgProfileManager.remove()"),
                          deleteSubject: .notSubjectLinked,
                          owner: "OrgProfileManager",
                          ownerPaths: ["OpenGlasses/Sources/Services/OrgProfile/OrgProfileManager.swift",
                                       "OpenGlasses/Sources/Services/OrgProfile/OrgDeparture.swift",
                                       "OpenGlasses/Sources/Services/OrgProfile/ManagedConfigIngress.swift"],
                          location: "preferences keys `orgProfileEnrolment`, `orgDeparture` and `managedConfigAbsence`, and the MDM feedback dictionary `com.apple.feedback.managed`")

        case .safetyAssessments:
            return Record(store: self, dataClass: .operationalAudit, subjectLinkage: .none,
                          protection: .platformDefault, backupExcluded: false, retention: .none,
                          deleteAll: .unavailable("assessment history is the site record"),
                          deleteSubject: .notSubjectLinked,
                          owner: "SafetyAssessmentStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/SafetyAssessment/SafetyAssessmentStore.swift"],
                          location: "Application Support/SafetyAssessments/history.json")

        case .healthSummaryCache:
            // Derived numbers from Apple Health, kept so a locked phone can still answer. Readable
            // after first unlock on purpose; never backed up.
            return Record(store: self, dataClass: .clinical, subjectLinkage: .wearer,
                          protection: .completeUntilFirstUserAuthentication, backupExcluded: true,
                          retention: .policy("24-hour TTL per summary, checked on every read"),
                          deleteAll: .api("HealthSummaryCache.clear()"),
                          deleteSubject: .unavailable("holds only the wearer's own numbers; cleared as a whole"),
                          owner: "HealthSummaryCache",
                          ownerPaths: ["OpenGlasses/Sources/Services/HealthSummary/HealthSummaryCache.swift"],
                          location: "Application Support/HealthSummary/summary.json")

        case .clinicalTranscripts:
            // Written at a recording's stop, which can happen while the phone is locked.
            return Record(store: self, dataClass: .clinical, subjectLinkage: .thirdPartySubject,
                          protection: .completeUnlessOpenInComplianceMode, backupExcluded: true,
                          retention: .policy("clinical retention days, whatever the mode; disabled at zero"),
                          deleteAll: .api("HIPAAComplianceService.deleteFile(at:)"),
                          deleteSubject: .unavailable("transcripts are filed by session, not by patient"),
                          owner: "HIPAAComplianceService",
                          ownerPaths: ["OpenGlasses/Sources/Services/HIPAAComplianceService.swift"],
                          location: "Documents/Transcripts")

        case .clinicalAuditLog:
            return Record(store: self, dataClass: .operationalAudit, subjectLinkage: .wearer,
                          protection: .complete, backupExcluded: true, retention: .cap(1000),
                          deleteAll: .api("HIPAAComplianceService.clearAuditLog"),
                          deleteSubject: .unavailable("an audit entry is evidence; it is content-free by design"),
                          owner: "HIPAAComplianceService",
                          // The service owns the log; FileAuditLogStore is the file it writes through.
                          ownerPaths: ["OpenGlasses/Sources/Services/HIPAAComplianceService.swift",
                                       "OpenGlasses/Sources/Services/AuditLogStore.swift"],
                          location: "Documents/hipaa_audit_log.json")

        case .clinicalConfiguration:
            return Record(store: self, dataClass: .preference, subjectLinkage: .wearer,
                          protection: .platformDefault, backupExcluded: false, retention: .none,
                          deleteAll: .unavailable("configuration, cleared by reconfiguring"),
                          deleteSubject: .notSubjectLinked,
                          owner: "FHIRConfigurationStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/Medical/FHIRConfigurationStore.swift"],
                          location: "preferences key `fhirServerConfiguration`; secrets live in the Keychain")

        case .offlineQueue:
            return Record(store: self, dataClass: .operationalAudit, subjectLinkage: .wearer,
                          protection: .completeUntilFirstUserAuthentication, backupExcluded: true,
                          retention: .policy("purgeDone plus a photo-evidence byte budget"),
                          deleteAll: .api("OfflineQueue.deleteAll()"),
                          deleteSubject: .api("OfflineQueue.delete(id:)"),
                          owner: "OfflineQueue",
                          ownerPaths: ["OpenGlasses/Sources/Services/Offline/OfflineQueue.swift"],
                          location: "Documents/offline_queue.sqlite")

        case .usage:
            return Record(store: self, dataClass: .operationalAudit, subjectLinkage: .none,
                          protection: .completeUntilFirstUserAuthentication, backupExcluded: true,
                          retention: .none,
                          deleteAll: .api("UsageStore.deleteAll()"),
                          deleteSubject: .notSubjectLinked,
                          owner: "UsageStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/Usage/UsageStore.swift"],
                          location: "Documents/usage.sqlite")

        case .assistantTime:
            // Plan NH §3: seconds of assistant time per local calendar day, for the 5-minute daily
            // allowance — day keys and whole seconds, nothing said and nobody named. The wearer's own
            // use, so a subject erasure has nothing to find. On the phone only: first-unlock (turns
            // are counted while the phone is locked), out of backup and never in iCloud, so it
            // never leaves the phone; a reinstall resets it, which decision 10 accepts.
            return Record(store: self, dataClass: .operationalAudit, subjectLinkage: .wearer,
                          protection: .completeUntilFirstUserAuthentication, backupExcluded: true,
                          retention: .policy("the last 7 days; an older day is dropped on the next write"),
                          deleteAll: .api("AssistantTimeLedger.deleteAll()"),
                          deleteSubject: .notSubjectLinked,
                          owner: "AssistantTimeLedger",
                          ownerPaths: ["OpenGlasses/Sources/Services/Allowance/AssistantTimeLedger.swift"],
                          location: "Application Support/Allowance/assistant-time.json")

        case .toolDefinitionDigests:
            return Record(store: self, dataClass: .operationalAudit, subjectLinkage: .none,
                          protection: .completeUntilFirstUserAuthentication, backupExcluded: true,
                          retention: .none,
                          deleteAll: .api("ToolDefinitionDigestStore.forget(serverID:) per server"),
                          deleteSubject: .notSubjectLinked,
                          owner: "ToolDefinitionDigestStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/Security/ToolDefinitionDigestStore.swift"],
                          location: "Application Support/ToolTrust/tool-definition-digests.json")
        case .consentRecords:
            return Record(store: self, dataClass: .operationalAudit, subjectLinkage: .wearer,
                          protection: .completeUntilFirstUserAuthentication, backupExcluded: true,
                          retention: .none,
                          deleteAll: .unavailable("a consent record is evidence of what was agreed; withdrawal is recorded, not erased"),
                          deleteSubject: .unavailable("closed-vocabulary purpose/recipient/actor fields only; no subject identity is stored"),
                          owner: "ConsentStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/Security/ConsentRecord.swift"],
                          location: "Application Support/Consent/consent-records.json")
        case .erasureLedger:
            return Record(store: self, dataClass: .operationalAudit,
                          subjectLinkage: .thirdPartySubject,
                          protection: .completeUntilFirstUserAuthentication, backupExcluded: true,
                          retention: .cap(200),
                          deleteAll: .api("ErasureLedger.clear()"),
                          deleteSubject: .unavailable("the entry is what makes the erasure survive; "
                              + "removing it would let a restore bring the subject back"),
                          owner: "ErasureLedger",
                          ownerPaths: ["OpenGlasses/Sources/Services/Privacy/ErasureLedger.swift"],
                          location: "Application Support/Erasure/erasure-ledger.json")

        case .operationJournal:
            return Record(store: self, dataClass: .operationalAudit, subjectLinkage: .wearer,
                          protection: .completeUntilFirstUserAuthentication, backupExcluded: true,
                          retention: .policy("OperationJournalRetention (age and count)"),
                          deleteAll: .unavailable("the journal is the at-most-once evidence; retention prunes it"),
                          deleteSubject: .notSubjectLinked,
                          owner: "ProtectedOperationJournal",
                          // OperationJournalStorage is the file seam the journal writes through.
                          ownerPaths: ["OpenGlasses/Sources/Services/NativeTools/OperationJournal.swift",
                                       "OpenGlasses/Sources/Services/NativeTools/OperationJournalStorage.swift"],
                          location: "Application Support/OperationJournal/operations.json")

        case .remoteInvokeAudit:
            return Record(store: self, dataClass: .operationalAudit, subjectLinkage: .wearer,
                          protection: .platformDefault, backupExcluded: false, retention: .cap(RemoteInvokeService.auditLimit),
                          deleteAll: .unavailable("the trail is what makes remote invocation reviewable"),
                          deleteSubject: .notSubjectLinked,
                          owner: "RemoteInvokeService",
                          ownerPaths: ["OpenGlasses/Sources/Services/OpenClaw/RemoteInvoke/RemoteInvokeService.swift"],
                          location: "preferences key `remoteInvokeAuditLog`")

        case .debugEventLog:
            return Record(store: self, dataClass: .operationalAudit, subjectLinkage: .wearer,
                          protection: .platformDefault, backupExcluded: false,
                          retention: .policy("ring-capped on write"),
                          deleteAll: .unavailable("the ring overwrites itself"),
                          deleteSubject: .notSubjectLinked,
                          owner: "AppState",
                          ownerPaths: ["OpenGlasses/Sources/App/OpenGlassesApp.swift",
                                       "OpenGlasses/Sources/Services/Diagnostics/DebugEventLog.swift"],
                          // The flag says the lines earlier builds wrote have been removed, once.
                          location: "Documents/debug-events.log; preferences flag `debugEventLogOldLinesCleared`")

        case .turnTraces:
            // Search queries and returned snippets can contain personal information.
            return Record(store: self, dataClass: .conversationContent, subjectLinkage: .wearer,
                          protection: .completeUntilFirstUserAuthentication, backupExcluded: true,
                          retention: .policy("up to 14 days, at most 2000 turns and 8 MB; bounded, credential-redacted search contents"),
                          deleteAll: .api("TurnTraceStore.shared.removeAll()"),
                          deleteSubject: .notSubjectLinked,
                          owner: "TurnTraceStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/Diagnostics/TurnTrace.swift"],
                          location: "Application Support/Diagnostics/turn-traces.json")

        case .retrievalPhoneRun:
            // Plan NY P2: a developer's retrieval run, switched on for one launch by a launch
            // argument. It writes which manual pages each question's search would send (document
            // title, page, section, a gate flag, the rewrite's outcome and milliseconds): never a
            // question, a rewrite or a passage's words. The questions and any staged vault folders
            // are put beside it by the developer, and go with it.
            return Record(store: self, dataClass: .operationalAudit, subjectLinkage: .none,
                          protection: .completeUntilFirstUserAuthentication, backupExcluded: true,
                          retention: .policy("one developer run, replaced by the next; staged vault folders deleted once installed"),
                          deleteAll: .api("RetrievalPhoneRun.removeAll(in:)"),
                          deleteSubject: .notSubjectLinked,
                          owner: "RetrievalPhoneRun",
                          ownerPaths: ["OpenGlasses/Sources/Services/FieldAssist/RetrievalPhoneRun.swift"],
                          location: "Documents/retrieval-phone-run/results.jsonl, beside the developer's questions.jsonl and staged vaults/")

        case .activityTrail:
            // What the assistant did for the wearer (Plan IW P1): one row per side-effecting tool
            // call, confirmation, refusal, held action, scheduled run and message spoken straight
            // away — never a read, never the conversation. A fixed title, and as detail the
            // approval line, a plan's goal or the lead of a result; in HIPAA mode the title only.
            // Links to the operation journal and a job's thread by reference, not by copy.
            return Record(store: self, dataClass: .operationalAudit, subjectLinkage: .wearer,
                          protection: .completeUntilFirstUserAuthentication, backupExcluded: true,
                          retention: .policy("\(ActivityRetention.horizonDays) days, at most "
                                             + "\(ActivityRetention.maximumEntries) entries, or a shorter HIPAA retention"),
                          deleteAll: .api("ActivityStore.deleteAll()"),
                          deleteSubject: .api("ActivityStore.forget(matching:)"),
                          owner: "ActivityStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/Activity/ActivityStore.swift"],
                          location: "Application Support/Activity/activity.json")

        case .agentAddresses:
            // The wearer's own agents (Plan OB P2, P2b): the name they gave each, its mailbox id and
            // host, what it may do, when it last checked in, whether it is signed in and what it
            // calls itself, when its last one-time code runs out, and the ids of messages waiting or
            // finished with. Never a code, a secret or a message's words.
            return Record(store: self, dataClass: .operationalAudit, subjectLinkage: .wearer,
                          protection: .completeUntilFirstUserAuthentication, backupExcluded: true,
                          retention: .policy("kept until the wearer deletes the agent"),
                          deleteAll: .api("AgentRelayStore.deleteAll()"),
                          deleteSubject: .notSubjectLinked,
                          owner: "AgentRelayStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/AgentRelay/AgentRelayStore.swift"],
                          location: "Application Support/AgentRelay/addresses.json")

        case .agentAddressSecrets:
            // The mailbox's read secret, the key its messages are sealed to and the token the phone
            // checks in with (Plan OB P2, P2b). Each works like a password, so none of it reaches a
            // backup or a log. A one-time code is never stored. Kept past a delete only until the relay confirms the mailbox is gone.
            return Record(store: self, dataClass: .credential, subjectLinkage: .wearer,
                          protection: .keychainAfterFirstUnlockThisDeviceOnly, backupExcluded: true,
                          retention: .none, deleteAll: .api("AgentRelayStore.deleteAll()"),
                          deleteSubject: .notSubjectLinked, owner: "AgentRelayStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/AgentRelay/AgentRelayStore.swift"],
                          location: "Keychain agentRelay.address.<id>: mailbox id, read secret, private key and owner token")

        case .pairedComputers:
            // Each computer's name, its addresses on the wearer's own network, its certificate's
            // fingerprint and the key it asks for. The key works like a password, so none of it
            // reaches a backup or a log.
            return Record(store: self, dataClass: .credential, subjectLinkage: .wearer,
                          protection: .keychainAfterFirstUnlockThisDeviceOnly, backupExcluded: true,
                          retention: .none, deleteAll: .api("PairedComputerStore.deleteAll()"),
                          deleteSubject: .notSubjectLinked, owner: "PairedComputerStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/SendPicture/PairedComputerStore.swift"],
                          location: "Keychain pairedComputers.v1: name, addresses, certificate fingerprint and key")

        case .computerNotifications:
            // For each paired computer: its address at the push service and that address's two keys, this
            // phone's Apple token, and the name, addresses, fingerprint and key the notification extension
            // needs to fetch the words. Emptied when notifications are turned off or the computer is removed.
            // With a shift pattern, two weeks of quiet hours too (Plan PS): replaced when the pattern
            // changes, and gone when it is removed.
            return Record(store: self, dataClass: .credential, subjectLinkage: .wearer,
                          protection: .keychainAfterFirstUnlockThisDeviceOnly, backupExcluded: true,
                          retention: .none, deleteAll: .api("ComputerPushShelf.deleteAll()"),
                          deleteSubject: .notSubjectLinked, owner: "ComputerPushShelf",
                          ownerPaths: ["OpenGlasses/Sources/Shared/ComputerNotice.swift"],
                          location: "Keychain computerNotifications.v1, in the App Group: push address, keys, Apple token and quiet hours")

        case .agentActivityLog:
            // Every call from every agent of the wearer's (Plan OB P2): the agent's name, the tool, how it was
            // decided, the agent's words and what came of it. The words can name anyone, so a
            // person erasure takes the entries that name them.
            return Record(store: self, dataClass: .operationalAudit, subjectLinkage: .wearer,
                          protection: .completeUntilFirstUserAuthentication, backupExcluded: true,
                          retention: .policy("\(Int(AgentActivityRules.horizon / AgentRelayLimits.day)) days, at most "
                                             + "\(AgentActivityRules.maxEntriesPerAddress) entries for each address"),
                          deleteAll: .api("AgentActivityLog.deleteAll()"),
                          deleteSubject: .api("AgentActivityLog.forget(matching:)"),
                          owner: "AgentActivityLog",
                          ownerPaths: ["OpenGlasses/Sources/Services/AgentRelay/AgentActivityLog.swift"],
                          location: "Application Support/AgentRelay/activity.json")

        case .standingApprovals:
            // Who and what may be acted on without asking: a title can name the person a message
            // goes to, so a person erasure takes the permissions that name them.
            return Record(store: self, dataClass: .personalMemory, subjectLinkage: .wearer,
                          protection: .completeUntilFirstUserAuthentication, backupExcluded: true,
                          retention: .policy("kept until the wearer removes it, at most "
                                             + "\(StandingApprovalStore.limit) entries"),
                          deleteAll: .api("StandingApprovalStore.deleteAll()"),
                          deleteSubject: .api("StandingApprovalStore.forget(matching:)"),
                          owner: "StandingApprovalStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/Security/StandingApprovalStore.swift"],
                          location: "Application Support/StandingApprovals/always-allowed.json")

        case .diagnosticBreadcrumbs:
            return Record(store: self, dataClass: .operationalAudit, subjectLinkage: .wearer,
                          protection: .completeUntilFirstUserAuthentication, backupExcluded: true,
                          retention: .policy("up to \(DiagnosticRing.defaultCapacity) events per run "
                                             + "and \(DiagnosticRing.retentionDays) days, earlier runs included; a run's first "
                                             + "\(DiagnosticRing.defaultLaunchLimit) events kept"),
                          deleteAll: .api("DiagnosticRing.shared.clear()"),
                          deleteSubject: .notSubjectLinked,
                          owner: "DiagnosticRing",
                          ownerPaths: ["OpenGlasses/Sources/Services/Diagnostics/DiagnosticRing.swift"],
                          location: "Application Support/Diagnostics/last-session.json")

        case .crashNotes:
            // Plan MB: what the system said about a crash (exception type, signal, the crashed
            // thread's binary offsets, an exception's format string with numeric arguments only),
            // and the screens each recent run last opened (file-name tokens). Nothing anybody said,
            // and nothing that names anybody; it leaves only inside a report the wearer sends.
            return Record(store: self, dataClass: .operationalAudit, subjectLinkage: .wearer,
                          protection: .completeUntilFirstUserAuthentication, backupExcluded: true,
                          retention: .policy("at most \(CrashNoteStore.maxNotes) crash notes and "
                                             + "\(DiagnosticRing.retentionDays) days; the last screens of "
                                             + "\(LastScreensStore.maxRuns) runs; cleared with the diagnostic ring"),
                          deleteAll: .api("CrashNoteStore.shared.clear()"),
                          deleteSubject: .notSubjectLinked,
                          owner: "CrashNoteStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/Diagnostics/CrashNoteStore.swift"],
                          location: "Application Support/Diagnostics/crash-notes.json and last-screens.json")

        case .spotlightIndex:
            return Record(store: self, dataClass: .derivedIndex, subjectLinkage: .wearer,
                          protection: .operatingSystemManaged, backupExcluded: false, retention: .none,
                          deleteAll: .api("SpotlightIndexService.purgeAll()"),
                          deleteSubject: .api("SpotlightIndexing.delete(ids:)"),
                          owner: "SpotlightIndexService",
                          ownerPaths: ["OpenGlasses/Sources/Services/Siri/SpotlightIndexService.swift"],
                          location: "CoreSpotlight, plus a snapshot in preferences")

        case .evolvedSkills:
            return Record(store: self, dataClass: .skillDefinition, subjectLinkage: .wearer,
                          protection: .completeUntilFirstUserAuthentication, backupExcluded: true,
                          retention: .none,
                          deleteAll: .api("EvolvedSkillStore.deleteAll()"),
                          deleteSubject: .api("EvolvedSkillStore.deleteMatching(_:)"),
                          owner: "EvolvedSkillStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/Skills/EvolvedSkillStore.swift"],
                          location: "Documents/evolved_skills.sqlite")

        case .installedSkills:
            return Record(store: self, dataClass: .skillDefinition, subjectLinkage: .none,
                          protection: .platformDefault, backupExcluded: false, retention: .none,
                          deleteAll: .unavailable("skills are uninstalled individually"),
                          deleteSubject: .notSubjectLinked,
                          owner: "InstalledSkillStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/ClawHubService.swift"],
                          location: "Documents/clawhub_skills.json")

        case .skillPacks:
            return Record(store: self, dataClass: .skillDefinition, subjectLinkage: .none,
                          protection: .platformDefault, backupExcluded: false, retention: .none,
                          deleteAll: .unavailable("packs are uninstalled individually"),
                          deleteSubject: .notSubjectLinked,
                          owner: "SkillPackStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/SkillPacks/SkillPackStore.swift"],
                          location: "Documents/skillpacks")

        // The files are definitions anybody may read and share. The records add where each came
        // from, and a self-built add-on's provenance carries the goal the wearer asked for in their
        // own words — about the wearer, never about anyone else, so it is the wearer's linkage with
        // no per-person erasure to run.
        case .addOns:
            return Record(store: self, dataClass: .skillDefinition, subjectLinkage: .wearer,
                          protection: .platformDefault, backupExcluded: false, retention: .none,
                          deleteAll: .api("AddOnStore.removeAll()"),
                          deleteSubject: .unavailable("add-ons are removed one by one; a self-built add-on's goal is the wearer's own request, not about another person"),
                          owner: "AddOnStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/AddOns/AddOnStore.swift"],
                          location: "Documents/addons")

        // A draft is the wearer's own request and a test against a public service, kept at most a
        // day after its test (swept on every start and when Settings opens) and deleted as soon
        // as the wearer approves or turns it down.
        case .addOnDrafts:
            return Record(store: self, dataClass: .skillDefinition, subjectLinkage: .wearer,
                          protection: .completeUntilFirstUserAuthentication, backupExcluded: true,
                          retention: .ttl,
                          deleteAll: .api("AddOnDraftStore.deleteAll()"),
                          deleteSubject: .unavailable("a draft holds the wearer's own request and a public service's answer, not anything about another person"),
                          owner: "AddOnDraftStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/AddOns/Authoring/AddOnDraftStore.swift"],
                          location: "Documents/addon-drafts")

        case .medicalExports:
            return Record(store: self, dataClass: .exportArtifact, subjectLinkage: .thirdPartySubject,
                          protection: .complete, backupExcluded: true, retention: .ttl,
                          deleteAll: .api("MedicalExportFileStore.revokeAll()"),
                          deleteSubject: .unavailable("an export is a lease, released rather than searched"),
                          owner: "MedicalExportFileStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/Medical/MedicalExportFileStore.swift"],
                          location: "Caches/MedicalExports/{session}")

        case .stagedExports:
            return Record(store: self, dataClass: .exportArtifact, subjectLinkage: .wearer,
                          protection: .complete, backupExcluded: true, retention: .ttl,
                          deleteAll: .api("StagedExportCoordinator.revokeAll()"),
                          deleteSubject: .unavailable("an export is a lease, released rather than searched"),
                          owner: "StagedExportCoordinator",
                          ownerPaths: ["OpenGlasses/Sources/Services/Export/StagedExportCoordinator.swift"],
                          location: "Caches/{Agent,Safety,FieldSession,AssistingReply,Report}Exports/{session}")

        // Where an earlier build's Export Diagnostics put its file (Plan NO). Kept only so that
        // whatever it left is removed.
        case .diagnosticExports:
            return Record(store: self, dataClass: .exportArtifact, subjectLinkage: .wearer,
                          protection: .complete, backupExcluded: true,
                          retention: .policy("nothing is written here now; emptied at every launch"),
                          deleteAll: .api("RetiredDiagnosticExports.removeAll(store:)"),
                          deleteSubject: .notSubjectLinked,
                          owner: "RetiredDiagnosticExports",
                          ownerPaths: ["OpenGlasses/Sources/Services/Export/RetiredDiagnosticExports.swift"],
                          location: "Caches/DiagnosticExports/{session}")

        case .pilotReports:
            return Record(store: self, dataClass: .preference, subjectLinkage: .wearer,
                          protection: .platformDefault, backupExcluded: false,
                          retention: .policy("recipient addresses and calendar dates only; up to eight sent-day markers pruned on successful send; cleared on organisation departure"),
                          deleteAll: .api("PilotReportStore.clear()"),
                          deleteSubject: .notSubjectLinked,
                          owner: "PilotReportStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/Diagnostics/PilotReports.swift",
                                       "OpenGlasses/Sources/App/Views/PilotReportViews.swift"],
                          location: "UserDefaults pilotReportsEnabled, pilotReportRecipients, pilotReportSentDays, pilotReportLastPromptDay")

        case .scenarioProgress:
            // Which of the app's own scenarios the wearer tried or dismissed, what they said they
            // wanted it for, a pending first turn or Set up list, and whether the Voice tab's intro card was closed
            // or how many launches showed it (Plan KH P1). Ids from the catalogue, one intent token
            // and a count: nothing they said and nobody else. Backed up like other preferences,
            // because the cards should not come back on a new phone.
            return Record(store: self, dataClass: .preference, subjectLinkage: .wearer,
                          protection: .platformDefault, backupExcluded: false, retention: .none,
                          deleteAll: .api("ScenarioProgressStore.deleteAll()"),
                          deleteSubject: .notSubjectLinked,
                          owner: "ScenarioProgressStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/Scenarios/ScenarioProgress.swift"],
                          location: "UserDefaults key scenarioProgress")

        case .checkInDismissals:
            // The Evening Check-in's day-scoped records (Plan LE P1): the loops the wearer cleared
            // from tonight's list and the loops already said today. Loop ids — a trail entry's, a
            // reminder's, a queued send's, a job session's — and a one-way digest of each loop's
            // content; no title and nobody's name, so a subject erasure has nothing to find. Both
            // lapse at midnight. Backed up like other preferences.
            return Record(store: self, dataClass: .preference, subjectLinkage: .wearer,
                          protection: .platformDefault, backupExcluded: false,
                          retention: .policy("today's records only; a record from an earlier day is never read and is replaced by the next write"),
                          deleteAll: .api("OpenLoopDismissalStore.deleteAll()"),
                          deleteSubject: .notSubjectLinked,
                          owner: "OpenLoopDismissalStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/MyDay/CheckIn/OpenLoopDismissalStore.swift"],
                          location: "UserDefaults keys checkInDismissedLoops, checkInSaidLoops")

        case .preferences:
            return Record(store: self, dataClass: .preference, subjectLinkage: .wearer,
                          protection: .platformDefault, backupExcluded: false, retention: .none,
                          deleteAll: .unavailable("settings are the wearer's configuration, changed not erased"),
                          deleteSubject: .notSubjectLinked,
                          owner: "Config",
                          ownerPaths: ["OpenGlasses/Sources/Utils/Config.swift",
                                       "OpenGlasses/Sources/Services/FieldAssist/ReportIdentity.swift",
                                       "OpenGlasses/Sources/Services/Realtime/RealtimeProviderCatalog.swift"],
                          location: "UserDefaults; the content-bearing keys are registered separately above")

        case .licence:
            return Record(store: self, dataClass: .credential, subjectLinkage: .wearer,
                          protection: .platformDefault, backupExcluded: false, retention: .none,
                          deleteAll: .unavailable("the licence is the wearer's entitlement, cleared by unlicensing"),
                          deleteSubject: .notSubjectLinked,
                          owner: "LicenseService",
                          ownerPaths: ["OpenGlasses/Sources/Services/LicenseService.swift"],
                          location: "preferences key `fieldAssistLicenseCode`")

        case .ringPairing:
            // Plan MZ P2: the paired ring. A pairing id made at pairing, the phone's Bluetooth
            // identifier for the ring, the sync cursors (dates only), the clock offset the ring was
            // last set with and the last sync time. The readings themselves live in Apple Health.
            // Forget Ring clears it.
            return Record(store: self, dataClass: .preference, subjectLinkage: .wearer,
                          protection: .platformDefault, backupExcluded: false, retention: .none,
                          deleteAll: .api("RingPairingStore.clear()"),
                          deleteSubject: .unavailable("the wearer's own pairing; Forget Ring clears it as a whole"),
                          owner: "RingPairingStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/Ring/RingPairing.swift"],
                          location: "preferences key `ringPairingRecord`: pairing id, Bluetooth identifier, sync dates, clock offset; no readings")

        case .licenceSeat:
            // Plan JS P2: this phone's seat on a seat-checked licence — the signed lease, ids and
            // dates in preferences, and the Secure Enclave key's opaque handle in the Keychain
            // (this device only, never backed up). Removing the organisation releases the seat and
            // deletes both.
            return Record(store: self, dataClass: .credential, subjectLinkage: .wearer,
                          protection: .keychainAfterFirstUnlockThisDeviceOnly, backupExcluded: true, retention: .none,
                          deleteAll: .api("DeviceSeatService.release()"),
                          deleteSubject: .notSubjectLinked,
                          owner: "DeviceSeatService",
                          ownerPaths: ["OpenGlasses/Sources/Services/Entitlement/DeviceSeat/DeviceSeatService.swift",
                                       "OpenGlasses/Sources/Services/Entitlement/DeviceSeat/DeviceSeatLease.swift",
                                       "OpenGlasses/Sources/Services/Entitlement/DeviceSeat/DeviceSeatKey.swift"],
                          location: "preferences key `licenceSeat`; Keychain item `licenceSeatDeviceKey`")

        case .companySignIn:
            // Plan QB: Microsoft's refresh token for the licence service, and the client id it belongs
            // to. The access token is never written. Removing the organisation forgets both.
            return Record(store: self, dataClass: .credential, subjectLinkage: .wearer,
                          protection: .keychainAfterFirstUnlockThisDeviceOnly, backupExcluded: true, retention: .none,
                          deleteAll: .api("CompanySignInService.forget()"),
                          deleteSubject: .notSubjectLinked,
                          owner: "CompanySignInService",
                          ownerPaths: ["OpenGlasses/Sources/Services/Entitlement/DeviceSeat/CompanySignInService.swift"],
                          location: "Keychain item `companySignIn`")

        case .keychainProviderKeys:
            return Record(store: self, dataClass: .credential, subjectLinkage: .wearer,
                          protection: .keychainAfterFirstUnlockThisDeviceOnly, backupExcluded: true,
                          retention: .none,
                          deleteAll: .unavailable("keys are removed per provider"),
                          deleteSubject: .notSubjectLinked,
                          owner: "KeychainService",
                          ownerPaths: ["OpenGlasses/Sources/Services/KeychainService.swift",
                                       "OpenGlasses/Sources/Services/Realtime/RealtimeProviderCatalog.swift"],
                          location: "Keychain: LLM (including saved realtime models), TTS and search provider API keys")

        case .keychainOAuthTokens:
            return Record(store: self, dataClass: .credential, subjectLinkage: .wearer,
                          protection: .keychainAfterFirstUnlockThisDeviceOnly, backupExcluded: true,
                          retention: .none,
                          deleteAll: .unavailable("tokens are removed per provider on sign-out"),
                          deleteSubject: .notSubjectLinked,
                          owner: "KeychainService",
                          ownerPaths: ["OpenGlasses/Sources/Services/KeychainService.swift"],
                          location: "Keychain: Google, Claude, ChatGPT and xAI OAuth credentials")

        case .keychainServiceTokens:
            return Record(store: self, dataClass: .credential, subjectLinkage: .wearer,
                          protection: .keychainAfterFirstUnlockThisDeviceOnly, backupExcluded: true,
                          retention: .none,
                          deleteAll: .unavailable("tokens are removed per service"),
                          deleteSubject: .notSubjectLinked,
                          owner: "KeychainService",
                          ownerPaths: ["OpenGlasses/Sources/Services/KeychainService.swift"],
                          location: "Keychain: gateway, bridge, broadcast, MCP, HUD and delivery tokens")

        case .keychainDeviceIdentity:
            return Record(store: self, dataClass: .credential, subjectLinkage: .none,
                          protection: .keychainAfterFirstUnlockThisDeviceOnly, backupExcluded: true,
                          retention: .none,
                          deleteAll: .unavailable("the identity is the device's, not a subject's"),
                          deleteSubject: .notSubjectLinked,
                          owner: "OpenClawDeviceIdentity",
                          ownerPaths: ["OpenGlasses/Sources/Services/OpenClaw/OpenClawDeviceIdentity.swift"],
                          location: "Keychain: the device's Ed25519 private key")

        case .keychainConversationKey:
            return Record(store: self, dataClass: .credential, subjectLinkage: .wearer,
                          protection: .keychainWhenUnlockedThisDeviceOnlyWithUserPresence,
                          backupExcluded: true, retention: .none,
                          deleteAll: .api("ConversationEncryptionService.deleteKey()"),
                          deleteSubject: .notSubjectLinked,
                          owner: "ConversationEncryptionService",
                          ownerPaths: ["OpenGlasses/Sources/Services/ConversationEncryptionService.swift"],
                          location: "Keychain: the conversation encryption key, behind user presence")

        case .keychainScopedDataKeys:
            return Record(store: self, dataClass: .credential, subjectLinkage: .thirdPartySubject,
                          protection: .keychainAfterFirstUnlockThisDeviceOnly, backupExcluded: true,
                          retention: .none,
                          deleteAll: .api("ScopedKeyring.eraseClass(_:files:)"),
                          deleteSubject: .unavailable("a scoped key covers a class, not a person; "
                              + "forgetting one person cannot destroy the key everyone else is sealed under"),
                          owner: "ScopedKeyring",
                          ownerPaths: ["OpenGlasses/Sources/Services/Privacy/ScopedKeyring.swift"],
                          location: "Keychain: one data key per erasable class")

        case .keychainManualAdditionHistory:
            return Record(store: self, dataClass: .operationalAudit, subjectLinkage: .wearer,
                          protection: .keychainAfterFirstUnlockThisDeviceOnly, backupExcluded: true,
                          retention: .policy("append-only history; holdings pruned after the undo window"),
                          deleteAll: .api("ManualAdditionHistoryStore.eraseAll()"),
                          deleteSubject: .unavailable("the wearer's own additions; it holds no other person"),
                          owner: "ManualAdditionHistoryStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/Vault/ManualAdditionHistoryStore.swift"],
                          location: "Keychain: the local copy of the My Manuals addition history and this device's recent holdings")

        case .keychainManualAdditionSecret:
            return Record(store: self, dataClass: .credential, subjectLinkage: .wearer,
                          protection: .keychainAfterFirstUnlockSynchronizable, backupExcluded: false,
                          retention: .none,
                          deleteAll: .api("ManualAdditionHistoryStore.eraseAll()"),
                          deleteSubject: .notSubjectLinked,
                          owner: "ManualAdditionHistoryStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/Vault/ManualAdditionHistoryStore.swift"],
                          location: "iCloud Keychain: one random fingerprint key per My Manuals subscription")

        case .keychainClinicalCredentials:
            return Record(store: self, dataClass: .credential, subjectLinkage: .thirdPartySubject,
                          protection: .keychainWhenUnlockedThisDeviceOnly, backupExcluded: true,
                          retention: .none,
                          deleteAll: .unavailable("credentials are removed per FHIR server"),
                          deleteSubject: .api("FHIRCredentialStore.deleteContext(serverID:)"),
                          owner: "KeychainFHIRSecretStore",
                          ownerPaths: ["OpenGlasses/Sources/Services/Medical/FHIRCredentialStore.swift"],
                          location: "Keychain: FHIR bearer token, client secret, patient and practitioner ids")
        }
    }

    // MARK: - Views over the inventory

    static var all: [Record] { allCases.map(\.record) }

    /// Stores that can hold something about a named person — the set a subject erasure has to
    /// reach, whether or not it currently can.
    static var subjectLinked: [Record] {
        all.filter { $0.subjectLinkage != .none }
    }

    /// The paths the exhaustiveness scrape resolves against.
    static var registeredPaths: Set<String> {
        Set(all.flatMap(\.ownerPaths))
    }

    // MARK: - Rendering

    /// The data-lifecycle matrix, as the Markdown that lives in the ISO 27701 plan. Generated so
    /// the document cannot disagree with the code.
    static func markdownTable() -> String {
        var lines = [
            "| Store | Owner | Data class | Subject | Protection | Backup excluded | Retention | Delete all | Delete subject |",
            "|---|---|---|---|---|---|---|---|---|",
        ]
        for record in all.sorted(by: { $0.store.rawValue < $1.store.rawValue }) {
            lines.append([
                record.store.rawValue,
                "`\(record.owner)`",
                record.dataClass.rawValue,
                record.subjectLinkage.rawValue,
                record.protection.rawValue,
                record.backupExcluded ? "yes" : "no",
                record.retention.rendered,
                record.deleteAll.rendered,
                record.deleteSubject.rendered,
            ].joined(separator: " | ").withPipes)
        }
        return lines.joined(separator: "\n")
    }
}

private extension String {
    var withPipes: String { "| \(self) |" }
}
