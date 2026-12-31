import UIKit
import XCTest
@testable import OpenGlasses

/// W03.1 — the inventory is only worth having if it cannot quietly fall behind the code.
///
/// Two claims are checked here. The first is *exhaustiveness*: the sources are scraped for every
/// file that opens SQLite, writes into the app container, encodes structured content into
/// preferences, or adds a Keychain item, and every one of them must be either a registered store's
/// owner or on a short, reasoned exempt list. The second is *truth*: for the stores that can be
/// built over a temporary directory, the protection and backup attributes are read back off a real
/// file and compared with what the registry claims, so a case cannot describe protection its owner
/// does not apply.
final class DataStoreRegistryTests: XCTestCase {

    // MARK: - Source anchor
    //
    // `#filePath` is the repo anchor: baked in at compile time, so it resolves the same on a
    // developer machine and in CI, and the simulator shares the host filesystem.

    private static var repoRoot: URL {
        URL(fileURLWithPath: #filePath)   // <repo>/OpenGlassesTests/<thisfile>.swift
            .deletingLastPathComponent()  // <repo>/OpenGlassesTests
            .deletingLastPathComponent()  // <repo>
    }

    /// Every `.swift` file under `OpenGlasses/Sources`, by its path from the repository root.
    private static var sourcePaths: [String] {
        SourceTree.appFiles.map(\.repoPath).sorted()
    }

    /// `text.contains(needle)`, with a byte search of the shared copy of an app source first: it is
    /// true wherever `contains` is, and far cheaper, so most files are ruled out without `contains`.
    private func has(_ path: String, _ text: String, _ needle: String) -> Bool {
        (SourceTree.appSource(repoPath: path)?.mentions(needle) ?? true) && text.contains(needle)
    }

    /// A file's text. An app source comes from the shared read of the tree; anything else from disk.
    private func source(_ path: String) throws -> String {
        if let file = SourceTree.appSource(repoPath: path) { return file.text }
        return try String(contentsOf: Self.repoRoot.appendingPathComponent(path), encoding: .utf8)
    }

    /// Files that persist something but are deliberately not registry entries, and why.
    ///
    /// Kept short on purpose: the reason a scrape is worth running is that "we decided this one
    /// does not count" has to be written down where the next person will read it.
    private static let exempt: [String: String] = [
        // Mechanisms, not stores. The stores that use them are registered under their own owners.
        "OpenGlasses/Sources/Services/Persistence/JSONStore.swift":
            "the shared JSON write mechanism; its callers are registered individually",
        "OpenGlasses/Sources/Services/Export/ProtectedExportFileStore.swift":
            "the shared protected-export mechanism; its families are registered",
        "OpenGlasses/Sources/Services/KeychainService.swift":
            "the Keychain wrapper itself; its item families are registered separately",
        "OpenGlasses/Sources/Services/Siri/SiriContentAdapters.swift":
            "builds the records SpotlightIndexService donates; holds nothing of its own",
        "OpenGlasses/Sources/Services/Privacy/RetentionScheduler.swift":
            "the retention run's own progress record: target ids from a closed vocabulary and "
                + "counts, so an interrupted sweep resumes without recounting. Names nothing it removed",

        // Downloaded assets, not anybody's data.
        "OpenGlasses/Sources/Services/LocalizationManager.swift":
            "downloaded language packs",
        "OpenGlasses/Sources/Services/LocalInference/LocalModelRepository.swift":
            "downloaded model weights",
        "OpenGlasses/Sources/Services/LocalInference/LocalModelSelection.swift":
            "which model is selected — a preference over downloaded assets",
        "OpenGlasses/Sources/Services/GeminiLive/GeminiLiveModelCatalog.swift":
            "cached list of the provider's own model names",
        "OpenGlasses/Sources/Services/LLM/RequestContextBudget.swift":
            "cached context-window sizes from the ChatGPT model catalog: the provider's model ids "
                + "and integers, filed under a hash of the account id, never the id itself",

        // Operational bookkeeping with no content in it.
        "OpenGlasses/Sources/Services/AgentHarness/AgentDeliveryRecordStore.swift":
            "the delivery record for an agent result: the endpoint's own run id, which revision "
                + "of the result it was, and two closed-vocabulary state tokens. It deliberately "
                + "holds none of the result — the words live in memory and are gone after a "
                + "relaunch, which is why a reloaded record can only hedge, never re-read",

        "OpenGlasses/Sources/Services/Background/BackgroundWork.swift":
            "the background wake record (Plan LM): the last 40 wakes' times, a trigger token, each "
                + "participant's fixed id, an outcome enum and seconds, and the last request's dates "
                + "with a fixed failure token. Developer-panel evidence; nothing the wearer said or did",

        "OpenGlasses/Sources/Services/Notifications/NotificationButtonTest.swift":
            "the Developer panel's notification-button test (Plan LM P4): the last 10 presses' times, "
                + "a fixed action id, an app-state token and seconds since launch. Developer-panel "
                + "evidence; nothing the wearer said or did",

        "OpenGlasses/Sources/Services/LLM/PerMinuteAllowance.swift":
            "each saved model's learned tokens-a-minute allowance (Plan KL P1): two numbers and a "
                + "fingerprint of the provider, the model id and the endpoint — nothing of the key. "
                + "Filed under the saved model's id; nothing about the wearer",
        "OpenGlasses/Sources/Services/FieldAssist/VanStock/StockPeriodReport.swift":
            "the last immunisation-export check's summary (Plan MY §8): when it ran, its first and "
                + "last day, and five finding counts. No vaccine, lot, record or person from the file",

        // UI state with no content in it.
        "OpenGlasses/Sources/Services/NativeTools/PomodoroTool.swift":
            "a timer's start time and length",
        "OpenGlasses/Sources/Services/MyDay/MyDayDismissals.swift":
            "which cards the wearer dismissed today",
        "OpenGlasses/Sources/Services/FieldAssist/VanStock/ImmunisationListReader.swift":
            "which column names of the immunisation export hold the date, vaccine and lot, and a "
                + "date-order token (Plan MY §8). Header names only, never a value from the file",
        "OpenGlasses/Sources/Services/FieldAssist/VanStock/StockCountReminder.swift":
            "the weekly count reminder's setting (Plan MY §6): on or off, a weekday and a minute",
        "OpenGlasses/Sources/Services/ShortcutsCatalog.swift":
            "the app's own shortcut definitions, not the wearer's data",
        "OpenGlasses/Sources/Services/ShortcutEntries/ShortcutEntryRecordStore.swift":
            "which of the app's own Shortcut entries the wearer added, and the version each last "
                + "answered its check with: our own ids, a flag, a number and a date",
        "OpenGlasses/Sources/Services/ShortcutEntries/ShortcutRelayRecord.swift":
            "what is known about the app's own relay Shortcut: two version numbers, when it last asked "
                + "for work and how many runs it missed. Never a Shortcut it ran, its input or its answer",
        "OpenGlasses/Sources/Services/Display/BandPractice.swift":
            "the last band check only: lessons passed, press counts, the milliseconds between "
                + "presses, the display backend and when it ended. One value, replaced by every run, "
                + "and no record of anyone",
        "OpenGlasses/Sources/Shared/WidgetGlassesStatus.swift":
            "the Home Screen widget's one glasses line: link phase, paused, the pair's name, live "
                + "battery and charging, and when it was written. One value, replaced on every "
                + "change, and no record of anyone",

        // Test-only.
        "OpenGlasses/Sources/Utils/UITestSupport.swift":
            "Debug-only UI-test seeding",
        "OpenGlasses/Sources/Glasses/MockDisplay/SimulatedDisplayWalkthrough.swift":
            "Development-only simulated-Display walkthrough (DAT_MOCK_DISPLAY, Debug Simulator builds): "
                + "screenshots of invented test pages, never in a store or TestFlight build",
        "OpenGlasses/Sources/Glasses/MockDisplay/SimulatedDisplayTallViews.swift":
            "Development-only tall-views measurement (DAT_MOCK_DISPLAY, Debug Simulator builds): "
                + "scroll offsets, focus, sizes and send times of invented test views, and snapshots "
                + "of them; never in a store or TestFlight build",
        "OpenGlasses/Sources/Glasses/MockDisplay/SimulatedDisplayCaptions.swift":
            "Development-only captions check (DAT_MOCK_DISPLAY, Debug Simulator builds): snapshots of "
                + "invented captions on the simulated lens; never in a store or TestFlight build",
        "OpenGlasses/Sources/Glasses/MockDisplay/SimulatedDisplayButtonRows.swift":
            "Development-only button-row measurement (DAT_MOCK_DISPLAY, Debug Simulator builds): "
                + "widths of invented button rows in each language, and snapshots of them; never in "
                + "a store or TestFlight build",
    ]

    // MARK: - Exhaustiveness

    private func assertRegisteredOrExempt(_ paths: [String], kind: String) {
        let registered = SensitiveStore.registeredPaths
        for path in paths {
            if registered.contains(path) || Self.exempt[path] != nil { continue }
            XCTFail("\(kind): \(path) persists data but no SensitiveStore case owns it. "
                    + "Register it in DataStoreRegistry, or add it to the exempt list with a reason.")
        }
    }

    func testEverySQLiteOwnerIsRegistered() throws {
        let openers = try Self.sourcePaths.filter { has($0, try source($0), "sqlite3_open") }
        XCTAssertGreaterThanOrEqual(openers.count, 5, "sanity: the scan should be finding databases")
        assertRegisteredOrExempt(openers, kind: "SQLite")
    }

    func testEveryContainerFileWriterIsRegistered() throws {
        let containers = ["documentDirectory", "applicationSupportDirectory", "cachesDirectory"]
        let writers = try Self.sourcePaths.filter { path in
            let text = try source(path)
            guard containers.contains(where: { has(path, text, $0) }) else { return false }
            return has(path, text, ".write(to:") || has(path, text, "createFile(atPath")
        }
        XCTAssertGreaterThanOrEqual(writers.count, 10, "sanity: the scan should be finding writers")
        assertRegisteredOrExempt(writers, kind: "container file writer")
    }

    /// Preferences that hold *content* rather than a setting. Encoding a value through
    /// `JSONEncoder` is the tell: a preference is a scalar, and anything that needs a codec is a
    /// record.
    func testEveryStructuredPreferenceOwnerIsRegistered() throws {
        let owners = try Self.sourcePaths.filter { path in
            let text = try source(path)
            return has(path, text, "UserDefaults")
                && (has(path, text, "JSONEncoder") || has(path, text, "JSONDecoder"))
        }
        XCTAssertGreaterThanOrEqual(owners.count, 10, "sanity: the scan should be finding these")
        assertRegisteredOrExempt(owners, kind: "structured preference")
    }

    func testEveryKeychainWriterIsRegistered() throws {
        let writers = try Self.sourcePaths.filter { path in
            let text = try source(path)
            return has(path, text, "SecItemAdd") || has(path, text, "SecItemUpdate")
        }
        XCTAssertGreaterThanOrEqual(writers.count, 1)
        assertRegisteredOrExempt(writers, kind: "Keychain")
    }

    func testRegisteredOwnerPathsExistAndDeclareTheirOwner() throws {
        for record in SensitiveStore.all {
            for path in record.ownerPaths {
                let url = Self.repoRoot.appendingPathComponent(path)
                XCTAssertTrue(FileManager.default.fileExists(atPath: url.path),
                              "\(record.store.rawValue): \(path) does not exist")
                let text = try source(path)
                XCTAssertTrue(text.contains(record.owner),
                              "\(record.store.rawValue): \(path) does not mention its owner \(record.owner)")
            }
        }
    }

    /// A case that names an API has to name one that exists. Otherwise the matrix reads as though
    /// erasure is covered where it is not — the precise failure W03.2 is about.
    func testNamedDeleteAPIsExistInTheirOwner() throws {
        for record in SensitiveStore.all {
            for deletion in [record.deleteAll, record.deleteSubject] {
                guard case .api(let signature) = deletion else { continue }
                // `Type.method(label:)` → look for `func method(` in the owner's sources.
                guard let call = signature.split(separator: ".").last,
                      let name = call.split(separator: "(").first else { continue }
                let bodies = try record.ownerPaths.map { try source($0) }.joined(separator: "\n")
                XCTAssertTrue(bodies.contains("func \(name)"),
                              "\(record.store.rawValue): registry names \(signature) but no "
                                  + "`func \(name)` exists in \(record.ownerPaths.joined(separator: ", "))")
            }
        }
    }

    // MARK: - Coherence

    func testEveryCaseIsRegisteredExactlyOnce() {
        let stores = SensitiveStore.all.map(\.store)
        XCTAssertEqual(Set(stores).count, SensitiveStore.allCases.count)
        for store in SensitiveStore.allCases {
            XCTAssertEqual(store.record.store, store, "\(store.rawValue) returns another case's record")
        }
    }

    func testSubjectLinkageAndSubjectDeletionAgree() {
        for record in SensitiveStore.all {
            if record.subjectLinkage == .none {
                XCTAssertEqual(record.deleteSubject, .notSubjectLinked,
                               "\(record.store.rawValue) has no subject linkage but claims a subject delete")
            }
            if case .notSubjectLinked = record.deleteSubject, record.subjectLinkage == .thirdPartySubject {
                XCTFail("\(record.store.rawValue) holds third-party data but records no subject linkage")
            }
        }
    }

    func testAtLeastOneStorePerThirdPartySubjectClassCanBeErased() {
        let thirdParty = SensitiveStore.all.filter { $0.subjectLinkage == .thirdPartySubject }
        XCTAssertFalse(thirdParty.isEmpty)
        XCTAssertTrue(thirdParty.contains { $0.deleteSubject.isAvailable },
                      "no store holding third-party data offers a subject delete")
    }

    func testRenderedTableCoversEveryCase() {
        let table = SensitiveStore.markdownTable()
        for store in SensitiveStore.allCases {
            XCTAssertTrue(table.contains("| \(store.rawValue) |"), "\(store.rawValue) missing from the matrix")
        }
        XCTAssertFalse(table.contains(FileManager.default.temporaryDirectory.path),
                       "the matrix must describe locations, never carry a live path")
    }

    // MARK: - The generated matrix

    private static let planPath = "docs/plans/ET-iso27701-privacy.md"
    private static let beginMarker = "<!-- BEGIN GENERATED: data-lifecycle-matrix -->"
    private static let endMarker = "<!-- END GENERATED: data-lifecycle-matrix -->"

    /// The privacy plan's data-lifecycle matrix is rendered from the registry, so the document
    /// cannot drift from the code. Run with `TEST_RUNNER_UPDATE_PLAN_DOCS=1` to rewrite it.
    func testPlanMatrixMatchesTheRegistry() throws {
        let url = Self.repoRoot.appendingPathComponent(Self.planPath)
        let document = try String(contentsOf: url, encoding: .utf8)
        guard let begin = document.range(of: Self.beginMarker),
              let end = document.range(of: Self.endMarker) else {
            return XCTFail("\(Self.planPath) has lost its generated-matrix markers")
        }

        let expected = "\n" + SensitiveStore.markdownTable() + "\n"
        let actual = String(document[begin.upperBound..<end.lowerBound])
        guard actual != expected else { return }

        if ProcessInfo.processInfo.environment["UPDATE_PLAN_DOCS"] != nil {
            let updated = document.replacingCharacters(
                in: begin.upperBound..<end.lowerBound, with: expected)
            try updated.write(to: url, atomically: true, encoding: .utf8)
            return
        }
        XCTFail("\(Self.planPath)'s data-lifecycle matrix is stale. Regenerate it with "
                + "TEST_RUNNER_UPDATE_PLAN_DOCS=1 on the xcodebuild invocation.")
    }

    // MARK: - Attribute truth
    //
    // The simulator does not reliably report file protection back, so protection is asserted only
    // where the platform answers. Backup exclusion is reported, so it is asserted unconditionally.

    private var workspace: URL!

    override func setUp() {
        super.setUp()
        workspace = FileManager.default.temporaryDirectory
            .appendingPathComponent("DataStoreRegistryTests_\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: workspace)
        super.tearDown()
    }

    /// Compare one real file against the case that describes it.
    private func assertAttributes(of url: URL, match store: SensitiveStore,
                                  file: StaticString = #filePath, line: UInt = #line) throws {
        let record = store.record
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path),
                      "\(store.rawValue): nothing was written to inspect", file: file, line: line)

        let excluded = (try url.resourceValues(forKeys: [.isExcludedFromBackupKey])).isExcludedFromBackup ?? false
        XCTAssertEqual(excluded, record.backupExcluded,
                       "\(store.rawValue): registry says backupExcluded=\(record.backupExcluded), "
                           + "the file says \(excluded)", file: file, line: line)

        guard let actual = try FileManager.default.attributesOfItem(atPath: url.path)[.protectionKey]
            as? FileProtectionType else { return }   // platform did not answer; nothing to compare
        let expected: FileProtectionType?
        switch record.protection {
        case .complete: expected = .complete
        case .completeUntilFirstUserAuthentication: expected = .completeUntilFirstUserAuthentication
        case .completeUnlessOpenInComplianceMode: expected = Config.hipaaMode ? .completeUnlessOpen : nil
        case .completeUnlessOpen: expected = .completeUnlessOpen
        default: expected = nil                     // the registry claims no explicit attribute
        }
        if let expected {
            XCTAssertEqual(actual, expected, "\(store.rawValue): protection disagrees with the registry",
                           file: file, line: line)
        }
    }

    /// Plan MM P2: the business's figures are protected and kept out of backup, file and folder.
    @MainActor
    func testStockSystemSnapshotAttributesMatchTheRegistry() throws {
        let store = StockSystemSnapshotStore(directory: workspace, connectorIDs: ["square"])
        XCTAssertTrue(store.replace(StockSystemConnectionSamples.snapshot()))
        try assertAttributes(of: store.currentURL("square"), match: .stockSystemSnapshot)
    }

    /// Plan MM P3: the parts noted for the system are protected and kept out of backup.
    @MainActor
    func testStagedStockUseAttributesMatchTheRegistry() throws {
        let store = StagedStockUseStore(directory: workspace)
        let use = StagedStockUse(itemID: "ITEM-1", part: "ZX-1", description: "Capacitor", quantity: .whole(1),
                                 unit: .each, source: .spoken)
        XCTAssertTrue(store.stage([StagedStockUseEntry(scope: .job("S1"), jobReference: nil, connectorID: "sample",
                                                       locationID: "L1", use: use, reason: nil, stagedAt: Date(),
                                                       call: "C1")]))
        try assertAttributes(of: store.fileURL, match: .stagedStockUse)
    }

    @MainActor
    func testConversationStoreAttributesMatchTheRegistry() throws {
        let store = ConversationStore(directory: workspace)
        _ = store.startThread(mode: "test")
        store.appendMessage(role: "user", content: "hello")
        try assertAttributes(of: workspace.appendingPathComponent("conversations.json"),
                             match: .conversationThreads)
    }

    /// Plan LN decision 4: the people tool's notes are a file beside `brain.sqlite` now, at its
    /// class and excluded from backup like it.
    func testSocialContextFileAttributesMatchTheRegistry() throws {
        let suite = "DataStoreRegistryTests.social.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SocialContextStore(directory: workspace, defaults: defaults)
        store.addFact(person: "Rangi", fact: "works the night shift at the depot")
        try assertAttributes(of: workspace.appendingPathComponent(SocialContextStore.fileName),
                             match: .socialContext)
    }

    /// The JSON stores written from voice turns run with the phone locked — the app keeps the
    /// `audio` background mode — so they hold the first-unlock class, and the registry says so.
    /// A tester's locked-phone log showed every conversation save failing with Cocoa 513 while
    /// the file was `.complete`.
    func testStoresWrittenFromLockedTurnsUseTheFirstUnlockClass() {
        let declared: [(SensitiveStore, FileProtectionType)] = [
            (.conversationThreads, ConversationStore.fileProtection),
            (.jobDeliveryQueue, DeliveryQueueStore.fileProtection),
            (.upcomingJobs, UpcomingJobStore.fileProtection),
            (.clientSiteLinks, ClientSiteLinkStore.fileProtection),
            (.learningCandidates, LearningCandidateStore.fileProtection),
            (.experienceRecordings, ExperienceRecordingStore.fileProtection),
            (.learningEntries, LearningEntryStore.fileProtection),
            (.vanStock, VanStockStore.fileProtection),
            (.stockSystemSnapshot, StockSystemSnapshotStore.fileProtection),
            (.stagedStockUse, StagedStockUseStore.fileProtection),
            (.goals, GoalStore.fileProtection),
            (.keepAsking, KeepAskingStore.fileProtection),
            (.watchers, WatcherStore.fileProtection),
            (.preparedCards, PreparedCardStore.fileProtection),
            (.writingStyle, WritingStyleStore.fileProtection),
            (.characterStickers, CharacterStore.fileProtection),
            (.conversationSounds, SoundStore.fileProtection),
            (.activityTrail, ActivityStore.fileProtection),
            (.agentAddresses, AgentRelayStore.fileProtection),
            (.agentActivityLog, AgentActivityLog.fileProtection),
            (.standingApprovals, StandingApprovalStore.fileProtection),
            (.captionSessions, CaptionSessionStore.fileProtection),
            (.owedMeetingNotes, MeetingNotesOwedStore.fileProtection),
        ]
        for (store, protection) in declared {
            XCTAssertEqual(protection, .completeUntilFirstUserAuthentication,
                           "\(store.rawValue): a .complete file refuses a locked-phone save")
            XCTAssertEqual(store.record.protection, .completeUntilFirstUserAuthentication,
                           "\(store.rawValue): the registry must describe the class the owner writes")
        }
    }

    /// Plan IM P1: the index, the audio folder and each audio file are protected and kept out of
    /// backup — a recording finished on CarPlay is saved with the phone locked.
    @MainActor
    func testExperienceRecordingAttributesMatchTheRegistry() throws {
        let store = ExperienceRecordingStore(directory: workspace)
        let audio = workspace.appendingPathComponent("capture.m4a")
        XCTAssertTrue(FileManager.default.createFile(atPath: audio.path, contents: Data("audio".utf8)))
        store.add(ExperienceRecording(createdAt: Date(), duration: 30, transcript: "Registry probe",
                                      redactions: [], vaultId: "refrigeration"), audioFrom: audio)
        let id = try XCTUnwrap(store.recordings.first?.id)
        try assertAttributes(of: store.fileLocation, match: .experienceRecordings)
        try assertAttributes(of: store.audioLocation, match: .experienceRecordings)
        try assertAttributes(of: store.audioURL(for: id), match: .experienceRecordings)
    }

    @MainActor
    func testPreparedCardStoreAttributesMatchTheRegistry() throws {
        let store = PreparedCardStore(directory: workspace)
        let card = PreparedCard(id: PreparedCardID(kind: .leaveBy, occurrence: "probe"), headline: "Registry probe",
                                subject: nil, signals: [CardSignal(source: .calendar, text: "10:00")], facts: [],
                                primary: .dismiss, urgency: .upcoming, dueAt: nil,
                                validUntil: Date().addingTimeInterval(3600))
        store.record(.dismissed, for: card, now: Date())
        try assertAttributes(of: workspace.appendingPathComponent("cards.json"), match: .preparedCards)
    }

    @MainActor
    func testWritingStyleStoreAttributesMatchTheRegistry() throws {
        let store = WritingStyleStore(directory: workspace)
        store.update { $0.signOff = "Cheers" }
        try assertAttributes(of: workspace.appendingPathComponent("style.json"), match: .writingStyle)
    }

    /// The index and each picture: both stay in the wearer's backup.
    @MainActor
    func testCharacterStoreAttributesMatchTheRegistry() async throws {
        let store = CharacterStore(directory: workspace)
        let dot = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).pngData { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        let added = await store.add(dot, to: .ready)
        XCTAssertEqual(added, .added)
        try assertAttributes(of: workspace.appendingPathComponent("character.json"), match: .characterStickers)
        let sticker = try XCTUnwrap(store.character.choice(for: .ready).stickers.first)
        try assertAttributes(of: store.pictureURL(sticker), match: .characterStickers)
    }

    /// The index and each sound: both stay in the wearer's backup.
    @MainActor
    func testSoundStoreAttributesMatchTheRegistry() throws {
        let store = SoundStore(directory: workspace)
        let tone = (0..<8_820).map { Float(sin(Double($0) / 10)) }
        XCTAssertTrue(store.add(try SoundPreparation.prepare(tone, from: 0, for: .heard), for: .heard))
        try assertAttributes(of: workspace.appendingPathComponent("sounds.json"), match: .conversationSounds)
        let sound = try XCTUnwrap(store.profile.ownSound(for: .heard))
        try assertAttributes(of: store.fileURL(sound), match: .conversationSounds)
    }

    @MainActor
    func testGoalStoreAttributesMatchTheRegistry() throws {
        let store = GoalStore(directory: workspace, hipaaRetentionDays: { nil })
        store.add(Goal(id: UUID(), title: "Registry probe", createdAt: Date(), source: .wearer))
        try assertAttributes(of: workspace.appendingPathComponent("goals.json"), match: .goals)
    }

    @MainActor
    func testKeepAskingStoreAttributesMatchTheRegistry() throws {
        let store = KeepAskingStore(directory: workspace)
        XCTAssertTrue(store.replace(with: [KeepAskingReminder(title: "Registry probe", firstAsk: 435,
                                                              days: .weekly(weekdays: KeepAskingDays.everyDay, except: []),
                                                              createdAt: Date())]))
        try assertAttributes(of: workspace.appendingPathComponent("keep-asking.json"), match: .keepAsking)
    }

    @MainActor
    func testWatcherStoreAttributesMatchTheRegistry() throws {
        let store = WatcherStore(directory: workspace)
        XCTAssertTrue(store.replace(with: [Watcher(kind: .topic, words: "Registry probe", createdAt: Date())]))
        try assertAttributes(of: workspace.appendingPathComponent("watchers.json"), match: .watchers)
    }

    @MainActor
    func testActivityStoreAttributesMatchTheRegistry() throws {
        let store = ActivityStore(directory: workspace, hipaaMode: { false }, hipaaRetentionDays: { nil })
        store.append(ActivityEntry(id: UUID(), at: Date(), kind: .action, title: "Saved a note for you",
                                   authorisation: .asked, origin: .wearer, outcome: .done))
        try assertAttributes(of: workspace.appendingPathComponent("activity.json"), match: .activityTrail)
    }

    /// Plan OB P2: the agent addresses and what the agents asked for, both out of backup.
    @MainActor
    func testAgentRelayFileAttributesMatchTheRegistry() throws {
        try AgentRelayStore.device(directory: workspace).writeFile(Data("{}".utf8))
        try assertAttributes(of: workspace.appendingPathComponent(AgentRelayStore.fileName), match: .agentAddresses)
        let log = AgentActivityLog(backing: AgentActivityLog.device(directory: workspace))
        log.append(AgentActivityEntry(at: Date(), addressID: UUID(), addressName: "desk", decision: .allowed,
                                      input: "Registry probe"))
        try assertAttributes(of: workspace.appendingPathComponent(AgentActivityLog.fileName), match: .agentActivityLog)
    }

    @MainActor
    func testStandingApprovalAttributesMatchTheRegistry() throws {
        let store = StandingApprovalStore(directory: workspace)
        XCTAssertTrue(store.allow(StandingApprovalOption(key: "probe", title: "Registry probe")))
        try assertAttributes(of: workspace.appendingPathComponent(StandingApprovalStore.fileName), match: .standingApprovals)
    }

    /// Plan KP P5: a kept caption session is other people's speech, out of backup.
    @MainActor
    func testCaptionSessionAttributesMatchTheRegistry() throws {
        let store = CaptionSessionStore(directory: workspace, isEnabled: { true }, hipaaMode: { false })
        let began = Date()
        let session = CaptionSession(id: UUID(), startedAt: began, endedAt: began,
                                     turns: [.init(at: began, said: "Registry probe")])
        XCTAssertEqual(store.keep(session), .kept)
        try assertAttributes(of: XCTUnwrap(store.fileURL(for: session)), match: .captionSessions)
    }

    /// Plan MX P6: owed meeting notes hold other people's speech, out of backup.
    @MainActor
    func testOwedMeetingNotesAttributesMatchTheRegistry() throws {
        let store = MeetingNotesOwedStore(directory: workspace, isEnabled: { true }, hipaaMode: { false })
        let began = Date()
        XCTAssertTrue(store.hold(OwedMeetingNotes(id: UUID(), startedAt: began, endedAt: began,
                                                  lines: [.init(text: "Registry probe", at: began)],
                                                  state: .owed, reason: .appInBackground)))
        try assertAttributes(of: store.fileURL, match: .owedMeetingNotes)
    }

    /// Instant Replay: a buffer segment is protected the way the registry says, and out of backup.
    /// Prepared and protected by the service's own helpers — the ones every finished segment
    /// passes through.
    func testInstantReplaySegmentAttributesMatchTheRegistry() throws {
        let directory = workspace.appendingPathComponent("InstantReplay", isDirectory: true)
        ReplayBufferService.prepareDirectory(directory)
        let segment = directory.appendingPathComponent("segment-000001.mp4")
        XCTAssertTrue(FileManager.default.createFile(atPath: segment.path, contents: Data("segment".utf8)))
        ReplayBufferService.protect(segment)
        try assertAttributes(of: segment, match: .instantReplayBuffer)
        try assertAttributes(of: directory, match: .instantReplayBuffer)
    }

    @MainActor
    func testSemanticMemoryDatabaseAttributesMatchTheRegistry() throws {
        let store = SemanticMemoryStore(directory: workspace)
        _ = store.remember("registry_probe", value: "value")
        try assertAttributes(of: workspace.appendingPathComponent("semantic_memory.sqlite"),
                             match: .semanticMemory)
    }

    @MainActor
    func testBrainGraphDatabaseAttributesMatchTheRegistry() throws {
        let store = BrainStore(directory: workspace)
        _ = store.upsertEntity(kind: "person", name: "Registry Probe")
        try assertAttributes(of: workspace.appendingPathComponent("brain.sqlite"), match: .brainGraph)
    }

    @MainActor
    func testUsageDatabaseAttributesMatchTheRegistry() throws {
        let url = workspace.appendingPathComponent("usage.sqlite")
        _ = UsageStore(path: url)
        try assertAttributes(of: url, match: .usage)
    }

    @MainActor
    func testOfflineQueueDatabaseAttributesMatchTheRegistry() throws {
        let url = workspace.appendingPathComponent("offline_queue.sqlite")
        _ = OfflineQueue(path: url)
        try assertAttributes(of: url, match: .offlineQueue)
    }

    @MainActor
    func testEvolvedSkillDatabaseAttributesMatchTheRegistry() throws {
        _ = EvolvedSkillStore(directory: workspace)
        try assertAttributes(of: workspace.appendingPathComponent("evolved_skills.sqlite"),
                             match: .evolvedSkills)
    }

    @MainActor
    func testAgentDocumentAttributesMatchTheRegistry() throws {
        let store = AgentDocumentStore(directory: workspace)
        store.save(.memory, content: "- probe")
        try assertAttributes(of: workspace.appendingPathComponent("memory.md"), match: .agentDocuments)
    }

    @MainActor
    func testOperationJournalAttributesMatchTheRegistry() throws {
        _ = ProtectedOperationJournal(directory: workspace)
        try assertAttributes(of: workspace.appendingPathComponent("operations.json"),
                             match: .operationJournal)
    }

    func testDiagnosticBreadcrumbAttributesMatchTheRegistry() throws {
        let url = workspace.appendingPathComponent("last-session.json")
        let store = DiagnosticBreadcrumbStore(url: url)
        store.schedule([.init(timestamp: Date(), category: .lifecycle, name: .app,
                              line: "[lifecycle] app event=becameActive")])
        store.waitForPendingWrites()
        try assertAttributes(of: url, match: .diagnosticBreadcrumbs)
    }

    @MainActor
    func testTurnTraceAttributesMatchTheRegistry() throws {
        let url = workspace.appendingPathComponent("turn-traces.json")
        let store = TurnTraceStore(url: url)
        var timeline = TurnTimeline()
        timeline.mark(.commit, at: Date())
        store.append(TurnTrace(timeline, sealedAt: Date()))
        store.waitForPendingWrites()
        try assertAttributes(of: url, match: .turnTraces)
    }

    @MainActor
    func testDocumentCorpusDatabaseAttributesMatchTheRegistry() throws {
        _ = DocumentStore(directory: workspace)
        try assertAttributes(of: workspace.appendingPathComponent("documents.sqlite"),
                             match: .ragDocuments)
    }

    /// A database's `-wal` carries the rows that have not been checkpointed yet, so a posture that
    /// stops at the main file is not the posture the registry claims. W03.3 covers the siblings.
    @MainActor
    func testSQLiteSiblingsCarryTheSamePostureAsTheirDatabase() throws {
        let store = SemanticMemoryStore(directory: workspace)
        _ = store.remember("sibling_probe", value: "value")
        // Re-open: the first open created the database, this one runs with the WAL already there.
        _ = SemanticMemoryStore(directory: workspace)

        let database = workspace.appendingPathComponent("semantic_memory.sqlite")
        var inspected = 0
        for suffix in StoreProtection.sqliteSiblingSuffixes {
            let sibling = URL(fileURLWithPath: database.path + suffix)
            guard FileManager.default.fileExists(atPath: sibling.path) else { continue }
            inspected += 1
            let excluded = (try sibling.resourceValues(forKeys: [.isExcludedFromBackupKey]))
                .isExcludedFromBackup ?? false
            XCTAssertTrue(excluded, "\(sibling.lastPathComponent) is still backed up")
        }
        XCTAssertGreaterThan(inspected, 0, "sanity: WAL mode should have left a sibling to inspect")
    }

    /// The migration case: a database that already exists on a device with no attributes set gets
    /// the posture by being opened, not by being written to again.
    @MainActor
    func testOpeningAnExistingUnprotectedDatabaseAppliesThePosture() throws {
        let url = workspace.appendingPathComponent("usage.sqlite")
        // Stand in for the pre-W03.3 file: created by an older build, backed up, no attribute set.
        XCTAssertTrue(FileManager.default.createFile(atPath: url.path, contents: Data()))
        var before = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = false
        try before.setResourceValues(values)
        XCTAssertFalse((try url.resourceValues(forKeys: [.isExcludedFromBackupKey]))
            .isExcludedFromBackup ?? false)

        _ = UsageStore(path: url)

        try assertAttributes(of: url, match: .usage)
    }

    /// Applying twice must not be a different answer from applying once — this is what makes the
    /// open-time call safe to run on every launch.
    func testApplyingThePostureIsIdempotent() throws {
        let url = workspace.appendingPathComponent("idempotent.sqlite")
        XCTAssertTrue(FileManager.default.createFile(atPath: url.path, contents: Data("x".utf8)))
        let first = StoreProtection.applyDatabase(at: url)
        let second = StoreProtection.applyDatabase(at: url)
        XCTAssertEqual(first, second)
        XCTAssertTrue(second.isClean)
        XCTAssertTrue((try url.resourceValues(forKeys: [.isExcludedFromBackupKey]))
            .isExcludedFromBackup ?? false)
    }

    func testApplyingThePostureToAnAbsentFileIsNotAFailure() {
        let outcome = StoreProtection.applyDatabase(
            at: workspace.appendingPathComponent("never-created.sqlite"))
        XCTAssertTrue(outcome.absent)
        XCTAssertEqual(outcome.applied, 0)
        XCTAssertEqual(outcome.failed, 0)
    }

    /// The rule W03.3 applied: a store the subject-erasure walk can reach must not also exist in a
    /// backup, because a backup is a copy the erasure cannot reach.
    @MainActor
    func testEveryFileBackedStoreTheErasureWalkReachesIsExcludedFromBackup() {
        let exemptFromTheRule: Set<SensitiveStore> = [
            // Not file-backed by the app: an OS service and preference-backed stores, whose
            // exclusion is not the app's to set. Recorded here rather than quietly skipped.
            .spotlightIndex, .contextualNotes, .objectMemory,
            // The wearer's own writing, deliberately left restorable; see the registry's note.
            .agentDocuments, .recordings, .capturedPhotos, .recordedSessions, .vaultLedger,
        ]
        for store in SubjectErasureCoordinator.order where !exemptFromTheRule.contains(store) {
            XCTAssertTrue(store.record.backupExcluded,
                          "\(store.rawValue) is reachable by a subject erasure but is still backed up")
        }
    }

    @MainActor
    func testStagedExportAttributesMatchTheRegistry() throws {
        let coordinator = StagedExportCoordinator(
            channel: .agentExport, rootDirectoryName: "unused",
            store: ProtectedExportFileStore(rootDirectoryName: "unused", root: workspace))
        let lease = try coordinator.makeLease(data: Data("x".utf8), fileExtension: "zip",
                                              displayName: "a.zip", fallbackName: "a.zip")
        try assertAttributes(of: lease.fileURL, match: .stagedExports)
        coordinator.release(lease)
    }
}
