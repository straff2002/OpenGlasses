#if DEBUG
import Foundation
import UIKit

/// Deterministic launch state for the UI-test target (Plan DF P4).
///
/// **This exists only inside a Debug build.** The whole file is behind `#if DEBUG`, so a Release
/// binary contains none of it, and every path is inert unless the process was launched with
/// `-OGUITest`. Nothing here changes how the app *behaves*: it seeds state a screen would
/// otherwise need a real account, a real device, or a real conversation to reach, so an audit can
/// stand in front of a known screen instead of whatever the last run left behind. There is no
/// branch that skips a check, shortens an animation, or fakes a result.
///
/// The seam is deliberately narrow — two call sites, both in `OpenGlassesApp`:
/// `applyLaunchState()` before anything reads a default, and `seedRuntime(_:)` once `AppState`
/// exists for the state that has no defaults key.
enum UITestSupport {
    /// Present on the launch arguments of a UI-test run, and nowhere else.
    static let activation = "-OGUITest"

    enum Flag: String, CaseIterable {
        /// A never-launched install: onboarding is the first thing on screen.
        case workizFixture = "-UITestWorkizFixture"
        case freshInstall = "-OGUITestFreshInstall"
        /// Past onboarding.
        case configured = "-OGUITestConfigured"
        /// Lets the question about cloud services appear, which every other run keeps out of the way.
        case cloudSharingReview = "-OGUITestCloudSharingReview"
        /// Render the shipping App Store policy for screenshots on a simulator. The real
        /// installation channel still decides this in Release and on physical devices.
        case storePresentation = "-OGUITestStorePresentation"
        /// Captions overlay on screen with a short history and a live line.
        case seedCaptions = "-OGUITestSeedCaptions"
        /// My Day set up and loaded with a full card's worth of rows — the state that needs a
        /// calendar, a permission grant and a real morning to reach otherwise.
        case seedMyDay = "-OGUITestSeedMyDay"
        /// Stored conversations, one of them long — the state the dock's conversation page needs
        /// to be looked at at all, and which otherwise takes a real session per thread to reach.
        case seedConversations = "-OGUITestSeedConversations"
        /// Five short conversations from today, so the Chat list has one section with enough rows to
        /// delete one and then another below it.
        case seedConversationList = "-OGUITestSeedConversationList"
        /// A delete-and-reinstall: the Keychain kept a provider key, `UserDefaults` kept nothing.
        case reinstall = "-OGUITestReinstall"
        /// Field Assist entitled and switched on, with no job open — the Job tab present, showing
        /// its empty state.
        case fieldAssist = "-OGUITestFieldAssist"
        /// Field Assist as above, plus one finished job in the history, so the past-job list and
        /// the past-job page have something in them.
        case seedFieldHistory = "-OGUITestSeedFieldHistory"
        /// Field Assist as above, plus a job open with a number, a machine and two tasks on it.
        case seedFieldJob = "-OGUITestSeedFieldJob"
        /// A **modifier**, not a state of its own: it puts photographs on whichever jobs the
        /// flags above seeded — the finished one, the open one, or both — which is what the
        /// past-job Photos section and the close-job evidence review need in order to have
        /// anything to show. The pictures are drawn in-process, so no camera, no photo library
        /// and no permission is involved.
        case seedFieldPhotos = "-OGUITestSeedFieldPhotos"
        /// A modifier like the one above, for clips (Plan FO P2b): it puts one length-capped clip
        /// on the open job so the Photos-and-clips section, the duration badge and the review's
        /// clip row have something to measure. The clip's bytes are a placeholder and its poster
        /// frame is drawn in-process — no camera and no relay is involved, which is the point: the
        /// audit is about the labels and the touch targets, not about video.
        case seedFieldClips = "-OGUITestSeedFieldClips"
        /// A modifier for Plan FO P2c: the finished job carries a customer's signature, so the
        /// past job's Customer acceptance block — the summary that was agreed to, the name, the
        /// time and the drawing — is on screen for the audit. The signature is drawn in-process
        /// and the sign-off goes through the shipping `recordSignOff`, so what is seeded is what a
        /// real hand-over writes.
        case seedFieldSignOff = "-OGUITestSeedFieldSignOff"
        /// A modifier for Plan FO P3b: the finished job carries a saved debrief, and three
        /// reports are staged in the delivery queue — so the past job's Debrief section and the
        /// Job tab's "reports ready to send" card are both on screen for an audit. The debrief
        /// goes through the shipping `recordDebrief` and the queue through the shipping store, so
        /// what is seeded is what a real drive writes. Nothing is sent: a staged send is staged.
        case seedFieldSends = "-OGUITestSeedFieldSends"
        /// A modifier for Plan HB: two jobs ahead scheduled later today and one tomorrow, so the
        /// home screen's job-day card and the day view have a day to show. Written through the
        /// shipping upcoming-job store; nothing is started.
        case seedFieldDay = "-OGUITestSeedFieldDay"
        /// Plan FS PR2: the review sheet for a vault offered by a link, in its **signed** state.
        /// The archive is built in-process and goes through the whole pipeline — zip reader,
        /// header, per-file checksums, signature, publisher lookup. Only the transport is
        /// replaced, so nothing here is a bypass of a check.
        case vaultLinkSigned = "-OGUITestVaultLinkSigned"
        /// …and in its **unverified** state: the same archive with no signature, which is what
        /// raises the highlighted warning block and the second acknowledgement.
        case vaultLinkUnverified = "-OGUITestVaultLinkUnverified"
        /// A vault already installed from a link, unsigned — so the Custom Vaults row can be seen
        /// with its "Unverified source" badge.
        case vaultReceivedBadge = "-OGUITestVaultReceivedBadge"
        /// Dark appearance, for the half of a screenshot pass that is about the dark palette.
        case darkAppearance = "-OGUITestDarkAppearance"
        /// Plan IW P2: one goal part-way through, and a morning's activity trail — what the Goals
        /// and Activity screens need to have rows at all. Written through the shipping stores; the
        /// titles are invented.
        case seedGoals = "-OGUITestSeedGoals"
        /// Plan KT P1: with `seedMyDay`, one ready card with a drafted text to an invented person,
        /// built as a rule would build it and joined through the real card store.
        case seedPreparedCard = "-OGUITestSeedPreparedCard"
        /// A simulator has no Messages or Mail composer. This puts a plain stand-in sheet where the
        /// platform composer would be, with Send and Cancel, so the hand-off and the composer's
        /// result can be driven. Nothing is sent by it, as nothing is sent by the real one.
        case standInComposer = "-OGUITestStandInComposer"
        /// Plan LV: a published vault's row as it stands under *Managed by ⟨org⟩* — the partner, the
        /// partner's version and the manual checklist — shown on a sheet of its own. A profile is
        /// signed by a key this build cannot hold, so no enrolment is faked: the rows are made by
        /// the shipping `CompanyVaultRow.rows` from fixture state and drawn by the shipping view.
        case publishedVaultRows = "-OGUITestPublishedVaultRows"
        /// Plan MN P2: a modifier on `seedFieldJob` — the open job runs the example bottling-line
        /// check, read from the repository's `examples/` folder (a simulator reads the host's
        /// files), answered through its first step so the step screen shows a number pad, a spec
        /// hint and a trail. Every answer goes through the shipping session calls.
        case seedProcedure = "-OGUITestSeedProcedure"
        /// Plan LW P1: a vault made by the shipping New Vault path with one invented manual added,
        /// and its draft review screen drawn over the app, so a pasted reply can be checked and a row
        /// kept into the vault's file.
        case vaultAuthoring = "-OGUITestVaultAuthoring"
        /// Plan NN P1: a subscriber's phone with no vault, showing the shipping rows that say so and
        /// the setup they open, in place of the app's screens.
        case vaultSetup = "-OGUITestVaultSetup"
        /// Plan NZ P1: the Memory screen over stores of the run's own, with an invented answer from
        /// an old assistant in the import screen's paste box, drawn in place of the app's screens.
        case assistantImport = "-OGUITestAssistantImport"
        /// Plan NZ P6: with `assistantImport`, tours already on the phone (one an import made for a
        /// planted trip, one made by hand, one received and one signed), so a trip can join one.
        case assistantImportTours = "-OGUITestAssistantImportTours"
        /// Plan MN P3: the procedure review screen on an invented procedure, with a reply from an
        /// author's own AI already read, so a suggested rule shows beside its sentence. Drawn in
        /// place of the app's screens; nothing is saved (there is no vault behind it).
        case procedureRules = "-OGUITestProcedureRules"
        /// Plan NO P2: the report screen on made-up reports, opened by a button in place of the
        /// app's screens. Nothing is read, and nothing can be sent (`UITestReportScreen`).
        case reportScreen = "-OGUITestReportScreen"
        /// Plan OG P1: buttons that hand the app an invented tour file, as a messenger would, in
        /// place of the app's screens. Its review and everything after are the shipping ones.
        case tourFile = "-OGUITestTourFile"
        /// Plan OK P2: with `tourFile`, two buttons in place of the seven. One adds an invented tour
        /// and opens the booking email, the other opens the trip reminders. Both screens are the
        /// shipping ones.
        case tripReminders = "-OGUITestTripReminders"
        /// Plan ND P2: with `freshInstall`, the first run walks the managed route for an invented
        /// company that offers ChatGPT and the on-device model and pins no model. A profile is signed
        /// by a key this build cannot hold, so no enrolment is faked: only the route's inputs are the
        /// fixture's, and every page is the shipping one. Debug builds only.
        case managedOnboarding = "-OGUITestManagedOnboarding"
        /// The live-hints demo asks its first question and then stays as it is. The full script
        /// adds a hint every ten seconds and ends itself, so a screen an audit was walking moved
        /// under it: the first hint landed two seconds into the audit, and was measured against a
        /// picture taken before it arrived. The session, the search and the hint are the shipping
        /// ones; only the script is shorter (`LiveHintsDemo.script`).
        case liveHintsDemoHeld = "-OGUITestLiveHintsDemoHeld"
    }

    #if DEBUG
    /// The company and its decisions behind `managedOnboarding`.
    static var managedOnboardingFixture: (organization: String, inputs: ManagedOnboardingPlan.Inputs)? {
        guard isSet(.managedOnboarding) else { return nil }
        return ("Northbridge Mechanical",
                ManagedOnboardingPlan.Inputs(organisationChoseModel: false,
                                             aiChoices: ["chatgpt", "local"],
                                             editionUsesGlasses: GlassesSupportPolicy.isSupported))
    }
    #endif

    /// Whether a vault-link review is being staged for a screenshot.
    static var wantsVaultLinkReview: Bool { isSet(.vaultLinkSigned) || isSet(.vaultLinkUnverified) }

    /// The link service the app runs with under a vault-link flag: the real pipeline with a
    /// fixture archive handed to it instead of a network response, and the publisher list the
    /// fixture's key belongs to. Nil — and the app builds its own — on every other launch.
    @MainActor
    static func vaultLinkService(isOnCellular: @escaping () -> Bool) -> VaultLinkService? {
        guard wantsVaultLinkReview else { return nil }
        let signed = isSet(.vaultLinkSigned)
        let fixture = UITestVaultFixture.archive(signed: signed)
        return VaultLinkService(
            download: { _, staging, progress in
                let file = try staging.create()
                try staging.append(fixture.data, to: file)
                progress(fixture.data.count)
                return (file, URL(string: "https://\(UITestVaultFixture.host)/d/demo/acme.vaultarchive")!)
            },
            publishers: { fixture.publishers },
            isOnCellular: isOnCellular,
            audit: { _, _ in })
    }

    /// Whether any of the Field Assist flags is set. They are cumulative: seeding a job implies
    /// the feature is on, because a job cannot exist otherwise.
    static var wantsFieldAssist: Bool {
        isSet(.workizFixture) || isSet(.fieldAssist) || isSet(.seedFieldHistory) || isSet(.seedFieldJob)
            || isSet(.seedFieldPhotos) || isSet(.seedFieldClips) || isSet(.seedFieldSignOff)
            || isSet(.seedFieldSends) || isSet(.seedFieldDay)
    }

    /// The launch value naming the active model's provider (`-OGUITestModelProvider openai`).
    static let modelProviderKey = "OGUITestModelProvider"

    static var isActive: Bool { arguments.contains(activation) }

    static var initialTab: MainTab? {
        #if targetEnvironment(simulator)
        guard isSet(.storePresentation),
              let index = arguments.firstIndex(of: "-OGUITestInitialTab"),
              arguments.indices.contains(index + 1) else { return nil }
        return MainTab(rawValue: arguments[index + 1])
        #else
        return nil
        #endif
    }

    static func isSet(_ flag: Flag) -> Bool { isActive && arguments.contains(flag.rawValue) }

    private static var arguments: [String] {
        var result = ProcessInfo.processInfo.arguments
        #if targetEnvironment(simulator)
        // Device Hub can relaunch a simulator app without preserving its argv. Keep the
        // screenshot state available through simctl's documented child environment too.
        let environment = ProcessInfo.processInfo.environment
        if environment["AVENKIN_STORE_SCREENSHOTS"] == "1" {
            result += [activation, Flag.configured.rawValue, Flag.storePresentation.rawValue]
            if let tab = environment["AVENKIN_SCREENSHOT_TAB"], MainTab(rawValue: tab) != nil {
                result += ["-OGUITestInitialTab", tab]
            }
        }
        #endif
        return result
    }

    // MARK: - Defaults-backed state

    /// Seed the persisted state, before anything can read it.
    ///
    /// Called first thing in `OpenGlassesApp.init()` — ahead of the secrets migration and the
    /// settings-journey migration, both of which read what this writes.
    static func applyLaunchState() {
        guard isActive else { return }

        #if targetEnvironment(simulator)
        GlassesSupportPolicy.overrideForTesting = isSet(.storePresentation) ? .notInThisVersion : nil
        #endif

        // Every run starts from the same defaults, whatever the simulator was left holding.
        if let domain = Bundle.main.bundleIdentifier {
            // Keep removals and the fixture writes on the same per-key preferences path.
            // A whole-domain reset can arrive after new writes and swallow the requested state.
            let keys = UserDefaults.standard.persistentDomain(forName: domain)?.keys.map { $0 } ?? []
            for key in keys { UserDefaults.standard.removeObject(forKey: key) }
            UserDefaults.standard.synchronize()
        }
        // Saved models live in the Keychain, which outlives an app delete on a simulator — so
        // wiping the defaults domain is not on its own enough to produce a first-run app. One
        // keyless model is what a device with nothing configured actually holds.
        //
        // A reinstall is the same wipe with the *other* half left standing: the same absent
        // defaults, and a saved model still carrying a real key. That is the whole state — no
        // flag says "this is a reinstall", the app works it out from these two facts, which is
        // exactly what the test is here to check.
        Config.setSavedModels(isSet(.reinstall)
                              ? [Config.appleIntelligenceDefault, keyedModelThatSurvivedTheDelete]
                              : [Config.appleIntelligenceDefault])

        // `-OGUITestModelProvider <provider>` (a value, read off the launch arguments' defaults
        // domain): a keyless model of that provider, active — so the home grid's Model tile wears
        // that provider's mark for a screenshot or an audit. Keyless, so nothing can be sent with it.
        if let raw = UserDefaults.standard.string(forKey: modelProviderKey),
           let provider = LLMProvider(rawValue: raw) {
            let model = ModelConfig(id: "uitest-\(raw)", name: raw, provider: raw, apiKey: "",
                                    model: provider.defaultModel, baseURL: provider.defaultBaseURL)
            Config.setSavedModels([model, Config.appleIntelligenceDefault])
            Config.setActiveModelId(model.id)
        }

        if isSet(.freshInstall) {
            Config.setHasCompletedOnboarding(false)
        }

        if isSet(.seedMyDay) {
            // The opt-in the setup card writes. The card's *content* is seeded at runtime below;
            // this is only the switch that decides which card is drawn.
            UserDefaults.standard.set(true, forKey: "myDayEnabled")
            UserDefaults.standard.set(true, forKey: "myDayOnHome")
            UserDefaults.standard.set(false, forKey: "myDayCollapsed")
        }

        if isSet(.darkAppearance) {
            UserDefaults.standard.set("dark", forKey: "appAppearance")
        }

        if isSet(.configured) {
            Config.setHasCompletedOnboarding(true)
        }

        // Sessions live in Documents, which outlives the defaults wipe, so **every** UI-test
        // launch starts from no jobs — not only a seeded one. A run with no Field Assist flags
        // that inherited an open job from the launch before it would draw the Job tab, because the
        // tab is shown while a session is active precisely so a licence lapsing mid-job cannot
        // strand one. That is correct behaviour reading stale state, and it made "no Job tab
        // without the entitlement" depend on which test ran first.
        clearFieldSessions()
        clearStagedSends()
        clearGoalsAndActivity()

        if wantsFieldAssist {
            // The entitlement comes from the seam that already exists for development and demos —
            // in-memory, `#if DEBUG` only, producing an evidence case that does not compile into a
            // Release binary. Nothing here weakens the shipped gate: `Config`, `VaultRegistry` and
            // every field tool still ask the same evaluator the same question.
            FieldAssistEntitlement.shared.setInternalDeveloperGrant(true)
            applyFieldAssistSwitch()
        }
        // Finish the fixture transaction before MainView reads its initial onboarding state.
        // A fresh-install launch after a configured run must not observe the previous defaults.
        UserDefaults.standard.synchronize()
    }

    /// Turn Field Assist on, and make sure the write has actually landed.
    ///
    /// Written last and flushed on purpose. A launch where this setting is lost comes up with
    /// no Job tab — which looked like a visibility bug until the failing accessibility tree
    /// showed the four personal tabs. Clear individual preferences above and reassert this
    /// after migrations have finished.
    /// `seedRuntime` asserts it a second time, once `AppState` exists.
    private static let seededVaultId = "refrigeration"

    private static func applyFieldAssistSwitch() {
        Config.setFieldAssistEnabled(true)
        // Nothing is the default until somebody chooses it (Plan NN), so a seeded technician has.
        Config.setFieldAssistDefaultVaultId(seededVaultId)
        // The name the customer-facing sign-off sheet is headed with (Plan FO P2c). A real device
        // has none until an organisation profile sets one, and the sheet then omits the line — but
        // a screenshot of the line is the point of seeding it.
        Config.organizationDisplayName = "Northbridge Mechanical"
        UserDefaults.standard.synchronize()
    }

    /// The one fact a reinstall is made of, stated directly because the store that carries it
    /// does not exist here.
    ///
    /// A simulator build with code signing off has **no Keychain**: every read and write returns
    /// `errSecMissingEntitlement`, which is also why ~13 Keychain-backed unit tests fail in the
    /// same environment. A surviving *Keychain* credential is exactly what separates a reinstall
    /// from a fresh install, so writing one and hoping to read it back seeds nothing at all.
    /// `Config.captureLaunchProvenance()` takes this instead.
    ///
    /// Still only state, on the terms at the top of this file: the detection rule, the page it
    /// produces and both of its exits are the shipping ones, and nothing here compiles into a
    /// Release binary. `nil` on every launch that is not seeding a reinstall, so the real probe
    /// answers for all of them.
    static var seededSurvivingCredentials: Bool? {
        guard isSet(.reinstall) else { return nil }
        return true
    }

    /// The saved model a reinstall finds waiting for it — written for the sake of a device or a
    /// signed build, where it is the whole seed. Not a real credential; nothing in a UI test ever
    /// sends it anywhere. Just a non-empty key, which is what the gate reads.
    private static let keyedModelThatSurvivedTheDelete = ModelConfig(
        id: "uitest-surviving-key",
        name: "Anthropic",
        provider: LLMProvider.anthropic.rawValue,
        apiKey: "sk-ant-uitest-not-a-real-key",
        model: LLMProvider.anthropic.defaultModel,
        baseURL: LLMProvider.anthropic.defaultBaseURL
    )

    // MARK: - Runtime state

    /// Seed the state that has no defaults key, once `AppState` exists.
    @MainActor
    static func seedRuntime(_ appState: AppState) {
        guard isActive else { return }

        if wantsFieldAssist {
            // Asserted again, and deliberately: see `applyFieldAssistSwitch`. The gating cache is
            // main-actor state, so it is re-read here rather than beside the grant that made it
            // stale.
            applyFieldAssistSwitch()
            VaultRegistry.shared.resetCache()
        }

        if isSet(.seedMyDay) {
            appState.myDayService.seedForUITest(seededDay())
            if isSet(.seedPreparedCard) {
                PreparedCardStore.shared.deleteAll()
                // The seeded card keeps its template: a simulator's on-device model must not
                // rewrite the text the UI test checks.
                appState.myDayService.cardBuilder?.draftWriter = nil
                appState.myDayService.seedCardsForUITest(seededCards(), items: seededDay().allItems)
            }
        }

        if isSet(.vaultReceivedBadge) {
            seedReceivedVault()
        }

        if wantsVaultLinkReview {
            // The review is reached the way a reader reaches it: the link is opened, the site is
            // approved, the archive comes down (from the fixture) and the sheet shows what the
            // pipeline made of it.
            let link = appState.vaultLink
            Task { @MainActor in
                link.open("https://\(UITestVaultFixture.host)/d/demo/acme.vaultarchive")
                await link.approveFetch()
            }
        }

        if isSet(.seedConversations) {
            seedConversations(appState)
        }
        if isSet(.seedConversationList) {
            seedConversationList(appState)
        }

        if isSet(.seedFieldHistory) || isSet(.seedFieldJob) || isSet(.seedFieldPhotos)
            || isSet(.seedFieldClips) || isSet(.seedFieldSignOff) || isSet(.seedFieldSends) {
            // Deferred by one runloop turn on purpose. Starting a session builds the vault's model
            // and parts indexes on the main thread, and doing that inside launch pushes a cold
            // first launch of a large Debug build towards the watchdog — which shows up as an app
            // that "launched" and has no UI. The tab itself does not wait on this: its visibility
            // comes from the switch and the entitlement, both already set.
            Task { @MainActor in seedFieldJobs(appState) }
        }

        if isSet(.workizFixture) {
            appState.upcomingJobs.removeAll()
            Task { @MainActor in
                guard WorkizFixtureTransport.state != "empty" else { return }
                WorkizFixtureTransport.seed(appState)
                await appState.workiz.testConnection()
                if WorkizFixtureTransport.state == "connected" { await appState.workiz.refresh(force: true) }
            }
        }
        if isSet(.seedFieldDay) {
            seedFieldDay(appState)
        }

        // Emptied again through the stores themselves, whatever the file wipe at launch found: a
        // run's first launch was seen to come up with the previous run's seeded goal.
        GoalStore.shared.deleteAll()
        ActivityStore.shared.deleteAll()
        if isSet(.seedGoals) {
            seedGoalsAndActivity()
        }

        if isSet(.seedCaptions) {
            seedCaptions(appState)
            // Re-applied on a tick rather than written once. With no glasses to talk to, the app
            // correctly decides the wearer is away and *suspends* captions a few seconds in, which
            // clears the live line and reshapes the overlay — and a screen that changes shape while
            // an audit is walking it produces findings about a layout that has already gone (a
            // caption measured for contrast against the canvas, because the scrim it actually sits
            // on left with the rest of the panel). That is the app behaving correctly and the
            // *seed* being too short-lived, and it stayed invisible while this surface's contrast
            // was deferred.
            //
            // Still only state: every tick writes exactly what the initial seed wrote, and only
            // when the app has cleared it. Nothing branches on this timer, and none of it exists
            // outside a Debug build launched with `-OGUITest`.
            Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak appState] _ in
                guard let appState else { return }
                MainActor.assumeIsolated { seedCaptions(appState) }
            }
        }
    }

    /// A full card: the three rows the home surface draws plus the ones behind "See all", with a
    /// long title in the mix because a row that wraps is what makes the card tall enough to test
    /// the layout that has to hold it.
    private static func seededDay() -> MyDaySnapshot {
        let now = Date()
        func item(_ id: String, _ kind: MyDayKind, _ title: String, _ detail: String,
                  _ urgency: MyDayUrgency, in minutes: Int) -> MyDayItem {
            MyDayItem(id: .init(source: .calendar, rawValue: id), kind: kind, title: title,
                      detail: detail, dueAt: now.addingTimeInterval(TimeInterval(minutes * 60)),
                      urgency: urgency, actions: [.open])
        }

        return MyDaySnapshot(
            generatedAt: now,
            period: .morning,
            headline: "Four things today, first one in 25 minutes.",
            items: [
                item("standup", .event, "Design review with the hardware team",
                     "9:30 AM · Meeting room 2, second floor", .immediate, in: 25),
                item("call", .event, "Call back the supplier about the lens order",
                     "11:00 AM", .important, in: 120),
                item("errand", .reminder, "Pick up the replacement charging case",
                     "Due today", .upcoming, in: 300),
                item("write-up", .reminder, "Send the field notes from yesterday's test",
                     "Due today", .upcoming, in: 400),
            ],
            sourceStates: MyDaySource.allCases.map(MyDaySourceState.available),
            nextRefreshAt: now.addingTimeInterval(900)
        )
    }

    /// A leave-by card with a drafted text to an invented person on a 555-01xx number, and a
    /// second card so the home card's "1 more ready" opens the page.
    private static func seededCards() -> [RuledCard] {
        let now = Date()
        let second = RuledCard(card: PreparedCard(
            id: PreparedCardID(kind: .fitItIn, occurrence: "uitest-errand"),
            headline: "Pick up the replacement charging case", subject: nil,
            signals: [CardSignal(source: .reminders, text: "Due today")], facts: [],
            primary: .dismiss, urgency: .upcoming, dueAt: now.addingTimeInterval(3 * 3600),
            validUntil: now.addingTimeInterval(4 * 3600)))
        return [seededCard(), second]
    }

    private static func seededCard() -> RuledCard {
        let now = Date()
        let start = now.addingTimeInterval(45 * 60)
        let draft = PreparedDraft(
            channel: .messages,
            recipient: DraftRecipient(name: "Ana Example", addresses: ["555-0142"], source: .calendarAttendee),
            text: "On my way — there about 18:40.", language: "en")
        return RuledCard(card: PreparedCard(
            id: PreparedCardID(kind: .leaveBy, occurrence: "uitest-gig"),
            headline: "Leave by 18:15", subject: "Gig at the Example Hall",
            signals: [CardSignal(source: .calendar, text: "19:00")],
            facts: [CardFact(label: "Travel", value: "30 min · Driving")],
            primary: .directions(destination: "1 Example Street", mode: .driving),
            secondary: [.handOff(PreparedDraftRef(channel: .messages)), .later],
            draft: draft, urgency: .important, dueAt: now.addingTimeInterval(15 * 60), validUntil: start))
    }

    /// Two finished conversations, the older one long enough to have to scroll.
    ///
    /// Written through the store's own `startThread`/`appendMessage`, so what lands on disk is
    /// exactly what a real session would have left — and then ended, which is the state a wearer
    /// is actually in when they reach for the switcher: a thread worth resuming and nothing
    /// active.
    ///
    /// Deterministic: the conversations file lives in Documents and outlives the defaults wipe, so
    /// this clears before it seeds rather than piling a fresh pair on every launch.
    @MainActor
    private static func seedConversations(_ appState: AppState) {
        let store = appState.conversationStore
        guard !store.isLocked else { return }
        store.deleteAllThreads()

        store.startThread(mode: AppMode.direct.rawValue)
        for (question, answer) in longExchange {
            store.appendMessage(role: "user", content: question)
            store.appendMessage(role: "assistant", content: answer)
        }
        store.endThread()

        store.startThread(mode: AppMode.direct.rawValue)
        store.appendMessage(role: "user", content: "What time does the hardware store close?")
        store.appendMessage(role: "assistant",
                            content: "It closes at 5:30 today, and it's about eleven minutes away.")
        store.endThread()
    }

    /// Five one-question conversations, all from now. Oldest first, so the last is the top row.
    @MainActor
    private static func seedConversationList(_ appState: AppState) {
        let store = appState.conversationStore
        guard !store.isLocked else { return }
        store.deleteAllThreads()
        for question in ["Passport renewal", "Piano tuning", "Garden hose", "Bicycle tyres", "Kettle descaling"] {
            store.startThread(mode: AppMode.direct.rawValue)
            store.appendMessage(role: "user", content: question)
            store.appendMessage(role: "assistant", content: "Noted.")
            store.endThread()
        }
    }

    /// Long enough that the panel's page has to scroll, with one reply that wraps to several
    /// lines — the two things a fixed-height transcript has to survive.
    private static let longExchange: [(String, String)] = [
        ("What's the flashing on the roof made of?",
         "It's galvanised steel, and the section above the valley has started to lift."),
        ("Is that something I can fix myself?",
         "The lifted section can be re-fastened with roofing screws and butyl tape, which is a "
         + "morning's work if you're comfortable on the roof. The valley itself is worth leaving "
         + "to a roofer: if the underlay below it has torn, re-fastening the flashing over the "
         + "top just hides the leak until the next heavy rain."),
        ("What would a roofer charge for that?",
         "For a single valley, usually a call-out plus an hour or two of labour."),
        ("Remind me what tape you said.",
         "Butyl tape — the black rubbery kind, not the foil-faced flashing tape."),
    ]

    // MARK: - Field Assist jobs

    /// Wipe `Documents/FieldSessions`, so a seeded launch starts from no jobs at all.
    ///
    /// Runs before anything touches `FieldSessionService.shared`, which reads the directory in its
    /// initialiser. Only ever under `-OGUITest`, and only alongside a Field Assist flag.
    /// Install the fixture vault through the real installer and record the receipt a link import
    /// writes, so the Custom Vaults row renders its badge from the same sidecar production reads.
    @MainActor
    private static func seedReceivedVault() {
        VaultImporter.uninstall(id: UITestVaultFixture.vaultId)
        Task { @MainActor in
            _ = try? await VaultLinkInstaller.install(
                .init(files: UITestVaultFixture.files(),
                      receipt: UITestVaultFixture.receipt(signed: false)))
            VaultRegistry.shared.reloadUserManifests()
            VaultRegistry.shared.resetCache()
        }
    }

    /// Goals and the activity trail live in Application Support, which the defaults wipe does not
    /// reach — so every UI-test launch starts with neither, and the empty states are what a launch
    /// without `seedGoals` shows. Run before either shared store is first read.
    private static func clearGoalsAndActivity() {
        try? FileManager.default.removeItem(at: GoalStore.defaultDirectory().appendingPathComponent("goals.json"))
        try? FileManager.default.removeItem(at: ActivityStore.defaultDirectory().appendingPathComponent("activity.json"))
    }

    /// One goal two steps in, and a morning's worth of trail: an action, a scheduled run, a held
    /// action, a refusal from yesterday and a check-in that links to the goal.
    @MainActor
    private static func seedGoalsAndActivity() {
        let now = Date()
        let calendar = Calendar.current
        let day = { (offset: Int) in calendar.date(byAdding: .day, value: offset, to: now) ?? now }
        let goalID = UUID()
        let goal = Goal(
            id: goalID, title: "Clear the garage", why: "Before the move", createdAt: day(-2),
            dueAt: GoalsScreenModel.endOfDay(day(5), calendar: calendar), checkIn: .beforeDue(days: 2),
            steps: [
                GoalStep(id: UUID(), title: "Book the skip", state: .done, doneAt: day(-1)),
                GoalStep(id: UUID(), title: "Sort the shelves", dueAt: GoalsScreenModel.endOfDay(day(1), calendar: calendar),
                         suggestedAction: .search(query: "shelf brackets")),
                GoalStep(id: UUID(), title: "List the bike for sale",
                         suggestedAction: .draft(kind: .listing, prompt: "A short listing for a blue road bike.")),
                GoalStep(id: UUID(), title: "Drop the paint at the depot"),
            ],
            source: .wearer)
        GoalStore.shared.add(goal)

        let trail = ActivityStore.shared
        let minutesAgo = { (minutes: Double) in now.addingTimeInterval(-minutes * 60) }
        trail.append(ActivityEntry(id: UUID(), at: minutesAgo(95), kind: .action,
                                   title: "Added an event to your calendar", detail: "You approved: Dentist, Thursday at 9 AM",
                                   tool: "calendar", authorisation: .asked, origin: .wearer, outcome: .done))
        trail.append(ActivityEntry(id: UUID(), at: minutesAgo(80), kind: .scheduledRun,
                                   title: "Ran Upcoming Events", detail: "Nothing in the next half hour.",
                                   authorisation: .scheduled, origin: .scheduled, outcome: .done))
        trail.append(ActivityFeed.goalCheckIn(goalID: goalID, spoken: false, at: minutesAgo(60)))
        trail.append(ActivityEntry(id: UUID(), at: minutesAgo(30), kind: .held,
                                   title: "Your OK to use the send message tool", tool: "send_message",
                                   authorisation: .heldForYou, origin: .wearer, outcome: .waitingOnYou))
        trail.append(ActivityEntry(id: UUID(), at: day(-1), kind: .refused,
                                   title: "Didn't use the calendar tool: you said no", tool: "calendar",
                                   authorisation: .refused(reason: ActivityFeed.RefusalCode.declined),
                                   origin: .wearer, outcome: .failed))
    }

    private static func clearFieldSessions() {
        guard let documents = FileManager.default.urls(for: .documentDirectory,
                                                       in: .userDomainMask).first else { return }
        try? FileManager.default.removeItem(
            at: documents.appendingPathComponent("FieldSessions", isDirectory: true))
    }

    /// The staged-send queue, cleared for the same reason the sessions above are (Plan FO P3b).
    ///
    /// It lives in Application Support, so the defaults wipe does not reach it — and it is the one
    /// seeded store that is *appended to* rather than written: `seedStagedSends` adds three
    /// entries on every launch that asks for them, and nothing ever takes them away. Without this
    /// the queue carries every earlier launch's reports as well as this one's, which is not a
    /// state any technician's phone can be in and is not the state the seed says it writes.
    private static func clearStagedSends() {
        DeliveryQueueStore.eraseStoredQueue()
    }

    /// The example procedure, started on the open job and answered through its first step.
    @MainActor
    private static func seedProcedure(_ sessions: FieldSessionService) {
        let file = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // Utils
            .deletingLastPathComponent()   // Sources
            .deletingLastPathComponent()   // OpenGlasses
            .deletingLastPathComponent()   // repository
            .appendingPathComponent("examples/vaults/bottling-line-check/procedures/start_of_shift_check.json")
        guard let data = try? Data(contentsOf: file),
              let procedure = try? JSONDecoder().decode(Procedure.self, from: data),
              (try? sessions.startProcedure(procedure)) != nil else { return }
        _ = try? sessions.answerProcedure(value: "yes", method: .typed)
        _ = try? sessions.advanceProcedure(choice: nil)
    }

    /// One finished job, and — with `.seedFieldJob` — one open one on top of it.
    ///
    /// Written through the service's own API, so what lands on disk is exactly what a real visit
    /// would have left: a session record, an audit log, a job number recorded through the intake,
    /// and tasks in the states a technician's decisions put them in.
    @MainActor
    private static func seedFieldJobs(_ appState: AppState) {
        let sessions = FieldSessionService.shared
        let vaultId = seededVaultId
        guard VaultRegistry.shared.isUnlocked(vaultId) else { return }
        guard sessions.activeSession == nil else { return }

        // The finished one, so the past-job list and its page have something in them.
        if (try? sessions.startSession(vaultId: vaultId, assetId: nil, mode: .aiOnly,
                                       jobReference: "1004")) != nil {
            if let task = try? sessions.addOperatorTask(title: "Replaced the condensate trap",
                                                        why: "Blocked; water in the burner box") {
                _ = try? sessions.completeTask(id: task.id, note: "New trap fitted and tested.")
            }
            // A finished job needs its own evidence, and its own *decision* about it: the past-job
            // page shows the selection that went out rather than a fresh proposal, so seeding the
            // pictures without one would show a screen no technician ever saw.
            if isSet(.seedFieldPhotos) {
                attach(sessions, colour: .systemTeal, caption: "Blocked trap, as found",
                       origin: .photoLog, blurred: true)
                attach(sessions, colour: .systemGreen, caption: "New trap fitted",
                       origin: .photoLog, blurred: true)
                var chosen = sessions.evidenceSelection()
                if let first = chosen.entries.first { chosen.setRole(.fault, for: first.itemId) }
                if let last = chosen.entries.last, chosen.entries.count > 1 {
                    chosen.setRole(.fix, for: last.itemId)
                }
                sessions.setEvidenceSelection(chosen.confirmed())
            }
            if isSet(.seedFieldSignOff), let record = sessions.workRecord() {
                sessions.recordSignOff(
                    CustomerSignOff(customerName: "Dana Okafor",
                                    comment: "Happy with the work; please send the invoice to accounts.",
                                    method: .drawn,
                                    summaryLines: record.customerSummaryLines),
                    pngData: signaturePNG())
            }
            if isSet(.seedFieldSends), let record = sessions.workRecord() {
                seedDebrief(sessions, sessionId: record.sessionId)
            }
            _ = try? sessions.endSession(outcome: .resolved)
            if isSet(.seedFieldSends) { seedStagedSends(appState, sessions: sessions) }
        }

        guard isSet(.seedFieldJob) else { return }

        // The open one. Through the guided flow, so the binding, the intake and the thread title
        // are the ones the shipped path produces.
        guard (try? appState.guidedJobFlow.startJob(vaultId: vaultId, assetId: nil, mode: .aiOnly,
                                                    jobReference: "1005")) != nil else { return }
        if let model = sessions.modelIndex.models.first {
            sessions.setEquipment(EquipmentIdentity(model: model, token: model.name, source: .manual))
        }
        if let done = try? sessions.addOperatorTask(title: "Checked the pressure switch tubing",
                                                    why: "Intermittent lockout on ignition") {
            _ = try? sessions.completeTask(id: done.id, note: "Tubing clear; switch held at 0.6 in w.c.")
        }
        _ = try? sessions.addOperatorTask(title: "Clean the flame sensor",
                                          why: "Signal reading low")

        if isSet(.seedProcedure) { seedProcedure(sessions) }

        if isSet(.seedFieldPhotos) {
            // Three pictures with the shape the review has to cope with: one logged on the job
            // (ticked by default), one taken by the assistant (offered, not assumed), and one
            // captured while the face blur was on, so the per-item label is on screen for the
            // audit to measure.
            attach(sessions, colour: .systemTeal, caption: "Pressure switch tubing, reconnected",
                   origin: .photoLog, blurred: false)
            attach(sessions, colour: .systemOrange, caption: "Flame sensor before cleaning",
                   origin: .capture, blurred: false)
            attach(sessions, colour: .systemIndigo, caption: "Nameplate", origin: .photoLog,
                   blurred: true)
        }

        guard isSet(.seedFieldClips) else { return }
        // Two clips, and an office address so the report has a channel with a size limit at all.
        // One fits that limit and one does not, which is the only way the "too large — share it
        // separately" row on a finished job is ever on screen to be audited.
        var delivery = DeliverySettings.load()
        if delivery.emailRecipients.isEmpty { delivery.emailRecipients = ["office@example.com"] }
        delivery.save()
        attachClip(sessions, caption: "Compressor short-cycling", seconds: 12, bytes: 640_000)
        attachClip(sessions, caption: "Fan wobble at full speed", seconds: 28,
                   bytes: 21 * 1024 * 1024)
    }

    /// Plan HB: a day for the job-day card — two jobs ahead later today, one tomorrow. Times are
    /// placed relative to now (clamped inside today), so the card reads the same whatever hour
    /// the run starts at.
    @MainActor
    private static func seedFieldDay(_ appState: AppState) {
        let store = appState.upcomingJobs
        store.removeAll()
        let calendar = Calendar.current
        let now = Date()
        let endOfToday = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        let soon = min(now.addingTimeInterval(90 * 60), endOfToday.addingTimeInterval(-40 * 60))
        let later = min(now.addingTimeInterval(4 * 3600), endOfToday.addingTimeInterval(-20 * 60))
        let tomorrow = calendar.date(bySettingHour: 9, minute: 0, second: 0,
                                     of: endOfToday) ?? endOfToday.addingTimeInterval(9 * 3600)
        store.add(UpcomingJob(jobReference: "1006",
                              site: JobSite(customer: "Smith & Co", address: "14 Smith Street"),
                              scheduledFor: soon, origin: .typed))
        store.add(UpcomingJob(jobReference: "1007",
                              site: JobSite(customer: "Harbour Cold Stores", address: "2 Wharf Road"),
                              scheduledFor: later, origin: .typed))
        store.add(UpcomingJob(jobReference: "1008",
                              site: JobSite(customer: "Acme Bakery", address: "9 Mill Lane"),
                              scheduledFor: tomorrow, origin: .typed))
    }

    /// One saved debrief on the finished job (Plan FO P3b).
    ///
    /// Written through the shipping `recordDebrief`, with the citations a real summary carries and
    /// one item marked "reported, not verified" — which is the label the past job's page has to
    /// render, and the one an audit is actually looking at.
    @MainActor
    private static func seedDebrief(_ sessions: FieldSessionService, sessionId: String) {
        let turns = [
            JobDebrief.Turn(id: "seed-t1", text: "the drier looked wet when I pulled the panel",
                            at: Date()),
            JobDebrief.Turn(id: "seed-t2", text: "base should send somebody back for the drier",
                            at: Date())
        ]
        let summary = DebriefSummary(categories: [
            .findings: [DebriefSummary.Item(text: "Drier looked wet behind the panel",
                                            sourceTurnIds: ["seed-t1"]),
                        DebriefSummary.Item(text: "Checked the sight glass",
                                            sourceTurnIds: ["seed-t1"],
                                            flag: .reportedNotVerified)],
            .forBase: [DebriefSummary.Item(text: "Send somebody back for the drier",
                                           sourceTurnIds: ["seed-t2"])]
        ])
        sessions.recordDebrief(
            JobDebrief.make(summary: summary, turns: turns,
                            provenance: AIProvenance(modelIdentifier: "seeded-model",
                                                     providerClass: .cloud,
                                                     promptVersionDigest: "sha256:seed"),
                            threadId: nil),
            sessionId: sessionId)
    }

    /// Three reports waiting for a thumb, so the Job tab's Send card has something to draw.
    ///
    /// Staged, never sent — which is the whole point of the card, and is what makes this safe to
    /// seed: nothing here can put anything on a wire.
    @MainActor
    private static func seedStagedSends(_ appState: AppState, sessions: FieldSessionService) {
        var delivery = DeliverySettings.load()
        if delivery.emailRecipients.isEmpty { delivery.emailRecipients = ["office@example.com"] }
        delivery.save()
        guard let session = sessions.history.first(where: { $0.endedAt != nil }) else { return }
        let number = session.jobReference.map { "Job \($0)" } ?? JobTabModel.noJobNumber
        for (offset, kind) in [QueuedSend.DocumentKind.report, .addendum, .report].enumerated() {
            appState.jobSends.queue.append(QueuedSend(
                sessionId: session.id, jobNumber: number, documentKind: kind,
                channel: offset == 1 ? .messages : .email,
                recipients: offset == 1 ? ["+64211234567"] : ["office@example.com"],
                recipientSource: .deliverySettings,
                createdAt: Date(timeIntervalSinceNow: -Double(300 - offset * 60)),
                state: .staged))
        }
    }

    /// One seeded evidence photo, drawn rather than captured.
    ///
    /// A flat colour is enough: the review is being audited for its labels, its touch targets and
    /// its contrast, none of which depend on what the photograph is of — and a bundled JPEG would
    /// put test fixtures into the shipping app for no gain.
    @MainActor
    private static func attach(_ sessions: FieldSessionService, colour: UIColor, caption: String,
                               origin: JobMediaItem.Origin, blurred: Bool) {
        let size = CGSize(width: 480, height: 360)
        let image = UIGraphicsImageRenderer(size: size).image { context in
            colour.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
        guard let data = image.jpegData(compressionQuality: 0.8) else { return }
        _ = sessions.attachPhoto(data, caption: caption, origin: origin, filterWasOn: blurred)
    }

    /// A seeded signature: two strokes drawn in-process, so the acceptance block has a real
    /// picture in it without a fixture PNG riding along in the shipping app.
    private static func signaturePNG() -> Data? {
        let size = CGSize(width: 600, height: 200)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).pngData { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor.black.setStroke()
            let path = UIBezierPath()
            path.lineWidth = 6
            path.lineCapStyle = .round
            path.move(to: CGPoint(x: 40, y: 150))
            path.addCurve(to: CGPoint(x: 260, y: 90),
                          controlPoint1: CGPoint(x: 90, y: 30), controlPoint2: CGPoint(x: 180, y: 190))
            path.addCurve(to: CGPoint(x: 540, y: 120),
                          controlPoint1: CGPoint(x: 340, y: 20), controlPoint2: CGPoint(x: 460, y: 180))
            path.stroke()
        }
    }

    /// One seeded clip: a drawn poster frame and a placeholder for the video itself.
    ///
    /// The bytes are not a real MP4 and are not meant to be — nothing in the audit plays one, and
    /// encoding a video at launch would slow a cold start for no gain. What has to be right is the
    /// catalogue entry the grid reads: a clip kind, a length, a size and a poster.
    @MainActor
    private static func attachClip(_ sessions: FieldSessionService, caption: String,
                                   seconds: TimeInterval, bytes: Int) {
        let size = CGSize(width: 480, height: 360)
        let poster = UIGraphicsImageRenderer(size: size).image { context in
            UIColor.systemBrown.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
        _ = sessions.attachClip(Data(repeating: 0, count: bytes),
                                posterJPEG: poster.jpegData(compressionQuality: 0.8),
                                caption: caption, durationSeconds: seconds,
                                filterWasOn: true, cutShort: false)
    }

    /// The lines a real session would have produced. Two of the three carry a diarized speaker, so
    /// the speaker chip is on screen for the audit to measure — without one the chip never renders
    /// and its touch target, which two phases deferred, would be gated by nothing at all.
    ///
    /// Idempotent: a no-op while the seeded state is already on screen.
    @MainActor
    private static func seedCaptions(_ appState: AppState) {
        let captions = appState.ambientCaptions
        guard !captions.isActive
            || captions.currentCaption.isEmpty
            || captions.captionHistory.count != 3 else { return }

        let now = Date()
        captions.captionHistory = [
            .init(text: "That's the one on the left, next to the window.",
                  timestamp: now.addingTimeInterval(-8), seq: 3, speaker: 1),
            .init(text: "We should be there by about half past.",
                  timestamp: now.addingTimeInterval(-16), seq: 2, speaker: 0),
            .init(text: "Did you want the long or the short version?",
                  timestamp: now.addingTimeInterval(-24), seq: 1),
        ]
        captions.currentCaption = "I'll send the details over this afternoon."
        captions.isActive = true
    }
}
#endif
