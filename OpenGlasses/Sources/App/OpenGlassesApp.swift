import SwiftUI
import Combine
#if !AVENKIN_PHONE_ONLY
import MWDATCore
#endif
import AVFoundation
import AppIntents
import UIKit
import CarPlay
import MLXLLM
import MediaPlayer
import UserNotifications
import CallKit

extension Notification.Name {
    static let onboardingCompleted = Notification.Name("onboardingCompleted")
}

/// Which door an inbound link knocked on. Deliberately a kind rather than the URL: an auth
/// callback carries a one-time code in its query and a universal link names the host the wearer
/// came from, both of which are secret/private-identifier class.
/// Internal rather than private so the canary fixtures can drive the real classifier with a
/// callback URL that carries a recognisable token, instead of a copy of its `switch`.
func privacyRoute(for url: URL) -> PrivacyLog.DeepLinkRoute {
    switch url.host {
    case "shortcut-result", "shortcut-cancel", "shortcut-error": return .shortcutCallback
    case "skillpack": return .skillPack
    case "persona": return .persona
    case "connect", "disconnect": return .connect
    case "action": return .capture
    case "listen": return .listen
    case "quickaction": return .quickAction
    case "enrol": return .enrol
    case "install-addon": return .addOn
    case "add-supplier": return .addSupplier
    default: return .other
    }
}

/// Which of the app's own actions a link asked for, when that is one of a fixed few. Never a
/// persona or quick-action id: those are the wearer's own and identify them.
func privacyAction(for url: URL) -> PrivacyToken? {
    switch url.host {
    case "connect", "disconnect":
        return url.host.map { PrivacyToken($0) }
    case "action", "listen":
        let action = url.lastPathComponent
        return ["ask", "photo", "describe", "on", "off", "toggle"].contains(action)
            ? PrivacyToken(action) : nil
    default:
        return nil
    }
}

#if !AVENKIN_PHONE_ONLY
@MainActor
private func processWearablesCallbackURL(_ url: URL, source: String) {
    if RokidSession.shared.consume(url) { return }
    let sourceToken = PrivacyToken(source)
    PrivacyLog.deepLink(route: .wearablesCallback, source: sourceToken, verdict: .received)
    Task { @MainActor in
        AppStateProvider.shared?.recordCallback(url: url, source: source)
    }
    Task { @MainActor in
        // Meta AI can deliver a callback at any time, including before anything else has needed
        // the SDK. Configure on demand — without this, handleUrl traps rather than throwing.
        guard WearablesBootstrap.ensureConfigured() else {
            PrivacyLog.deepLink(route: .wearablesCallback, source: sourceToken,
                                verdict: .sdkUnavailable)
            AppStateProvider.shared?.addDebugEvent("Dropped \(source) callback: SDK unavailable")
            return
        }
        do {
            let result = try await Wearables.shared.handleUrl(url)
            PrivacyLog.deepLink(route: .wearablesCallback, source: sourceToken, verdict: .handled,
                                action: PrivacyToken.caseName(of: result))
            AppStateProvider.shared?.addDebugEvent(
                "handleUrl success from \(source): \(PrivacyToken.caseName(of: result)?.description ?? "ok")")
        } catch {
            // The SDK's description of a failed callback quotes the callback — summary only.
            let summary = SafeErrorSummary(error)
            PrivacyLog.deepLink(route: .wearablesCallback, source: sourceToken, verdict: .failed,
                                error: summary)
            AppStateProvider.shared?.addDebugEvent("handleUrl failed from \(source): \(summary)")
            // A refused registration comes back through this callback. Logging it alone left the
            // wearer looking at an unchanged screen after Meta AI turned them away.
            if let urlError = error as? WearablesHandleURLError,
               let message = RegistrationFlow.callbackFailureMessage(urlError) {
                NoticeCenter.shared.post(message, severity: .error, source: .glasses)
            }
        }
    }
}
#else
private func processWearablesCallbackURL(_ url: URL, source: String) {
    return
}
#endif

final class OpenGlassesAppDelegate: NSObject, UIApplicationDelegate {
    /// Plan LM P1: the shared background wake must be registered before launch finishes.
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        BackgroundRefreshCoordinator.shared.registerWithSystem()
        // Plan LG: Done and Stop for today work when the press is what launched the app, so their
        // handler and a delegate to receive it are in place before launch finishes. The background
        // refill needs no more than they do.
        KeepAskingService.shared.registerActions(on: .shared)
        BackgroundRefreshCoordinator.shared.add(KeepAskingService.shared.backgroundParticipant())
        // Plan JO: so do the watchers. A finding made with nobody there is a notification.
        BackgroundRefreshCoordinator.shared.add(WatchRunner.shared.backgroundParticipant())
        LaunchNotificationDelegate.shared.install()
        #if !AVENKIN_PHONE_ONLY
        // Plan MZ: iOS relaunched the app for the ring's link. The ring's central is made again
        // when `AppState` starts the ring service, and iOS hands the link back to it then.
        if RingRestoration.launchedForRing(centrals: launchOptions?[.bluetoothCentrals] as? [String]) {
            PrivacyLog.device(.ring, .ringRelaunch)
        }
        #endif
        return true
    }

    func application(_ application: UIApplication,
                     configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        if !options.urlContexts.isEmpty {
            for context in options.urlContexts {
                processWearablesCallbackURL(context.url, source: "SceneConnect")
            }
        }
        if let userActivity = options.userActivities.first,
           let url = userActivity.webpageURL {
            processWearablesCallbackURL(url, source: "SceneConnectUserActivity")
        }

        // Route CarPlay scenes to the CarPlay delegate
        if connectingSceneSession.role == UISceneSession.Role(rawValue: "CPTemplateApplicationSceneSessionRoleApplication") {
            let config = UISceneConfiguration(name: "OpenGlassesCarPlayScene", sessionRole: connectingSceneSession.role)
            config.delegateClass = CarPlaySceneDelegate.self
            return config
        }

        let configuration = UISceneConfiguration(name: "OpenGlassesDeviceScene", sessionRole: connectingSceneSession.role)
        configuration.delegateClass = OpenGlassesSceneDelegate.self
        return configuration
    }

    func application(_ application: UIApplication,
                     continue userActivity: NSUserActivity,
                     restorationHandler: @escaping ([UIUserActivityRestoring]?) -> Void) -> Bool {
        if let url = userActivity.webpageURL {
            processWearablesCallbackURL(url, source: "UserActivity")
            return true
        }
        return false
    }

    /// Match the orientations declared in Info.plist. The workspace adapts to the scene's
    /// usable bounds, including normal iPhone landscape and iPad window resizing.
    func application(_ application: UIApplication,
                     supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        return .all
    }

    /// Plan IC P8: Apple's token for this phone, for notifications from paired computers.
    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Task { await ComputerPush.current?.received(token: deviceToken) }
    }

    /// Handle background URLSession events (model downloads completing while app is suspended).
    ///
    /// Two sessions can wake the app here, and they are handled differently because they are owned
    /// differently. The GGUF download session is ours: its delegate knows when it has finished
    /// delivering, so the system's handler is given to it and invoked exactly then. The Hub
    /// library's session ("{bundleId}.hub.hubclient.background") is not ours and exposes no such
    /// signal, so its handler keeps the timed release it has always had.
    func application(_ application: UIApplication,
                     handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        PrivacyLog.transfer(.backgroundDownload, .sessionResumed)
        if LocalModelAcquisition.ownsBackgroundSession(identifier) {
            Task { @MainActor in
                LocalModelAcquisition.shared.adoptBackgroundEventsHandler {
                    completionHandler()
                    PrivacyLog.transfer(.backgroundDownload, .sessionCompleted)
                }
            }
            return
        }
        // The Hub library's background session delegate handles the actual download completion.
        // We just need to store the completion handler so the system knows we processed the event.
        BackgroundSessionCompletionStore.shared.completionHandler = completionHandler
    }
}

/// Stores the background session completion handler so it can be called after downloads finish.
final class BackgroundSessionCompletionStore {
    static let shared = BackgroundSessionCompletionStore()
    var completionHandler: (() -> Void)? {
        didSet {
            // Call it after a short delay — the Hub session delegate processes events first
            if let handler = completionHandler {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                    handler()
                    self.completionHandler = nil
                    PrivacyLog.transfer(.backgroundDownload, .sessionCompleted)
                }
            }
        }
    }
}

final class OpenGlassesSceneDelegate: NSObject, UIWindowSceneDelegate {
    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        for context in URLContexts {
            let url = context.url
            // The app's own links (widget, Control Centre, Action Button) arrive here as well as
            // at the SwiftUI `onOpenURL`, which is what acts on them. They used to be handed to
            // the glasses SDK and logged as its callback, so a photo asked for from a widget read
            // as Meta AI calling back (support report, 2026-10-05). Named here for what they are.
            let route = privacyRoute(for: url)
            if DeepLinkScheme.isApp(url), route != .other {
                PrivacyLog.deepLink(route: route, source: PrivacyToken("SceneDelegate"),
                                    verdict: .received, action: privacyAction(for: url))
                continue
            }
            processWearablesCallbackURL(url, source: "SceneDelegate")
        }
    }

    func scene(_ scene: UIScene, continue userActivity: NSUserActivity) {
        if let url = userActivity.webpageURL {
            processWearablesCallbackURL(url, source: "SceneDelegateUserActivity")
        }
    }
}

/// Static accessor so AppIntents (Action Button) can reach the running AppState.
@MainActor
enum AppStateProvider {
    static weak var shared: AppState?
}

@main
struct OpenGlassesApp: App {
    @UIApplicationDelegateAdaptor(OpenGlassesAppDelegate.self) private var appDelegate
    @StateObject private var appState = AppState()
    /// A van stock spreadsheet being read in (Plan IH P3). Observed here because the review it
    /// raises is the app's sheet, whichever way the file arrived.
    @StateObject private var vanStockImports = VanStockImportService.shared
    /// The end-of-shift stock, staged by voice or from the Van Stock screen (Plan IH P5).
    @StateObject private var vanStockHandover = VanStockHandoverService.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var isHipaaLocked = Config.hipaaMode

    init() {
        #if DEBUG
        // Deterministic launch state for the UI-test target (Plan DF P4). Debug-only, and inert
        // without the launch argument — first, because everything below reads what it seeds.
        UITestSupport.applyLaunchState()
        #endif
        // A Debug install may have persisted an opt-in for the legacy cleartext MCP listener.
        // Production refuses that listener independently at its start boundary; clearing the
        // preference here also prevents the UI from representing it as enabled.
        LocalServiceExposurePolicy.current.clearPersistedOptIns()
        // Start the persistent diagnostic ring before anything else can log, so a launch-time fault
        // is in the buffer a wearer would export. It records the *encoded* events — the same lines
        // the OS log already receives — so this collects nothing new; only exporting it needs
        // consent, and that is a preview the wearer reads in full.
        DiagnosticRing.shared.attach()
        // Plan MB: this run's last-screens record, beside the ring's, so a crash cannot lose where
        // the person was. Reads the earlier runs' records first.
        LastScreensStore.shared.begin(run: DiagnosticRing.shared.runID, build: AppBuildIdentity.currentBuild)
        // Read how this launch found the disk before anything below writes to it. Both migrations
        // that follow write defaults keys this reads, and the question it answers — "did this
        // install's preferences survive, or only its Keychain?" — is only answerable now.
        let launchProvenance = Config.captureLaunchProvenance()
        // Plan PM: a new install is marked here; whether its face blur starts on waits for the App
        // Store country, which `AppState` asks for.
        BystanderBlurRegionDefault.noteLaunch(launchProvenance)
        // Move any plaintext provider secrets out of UserDefaults and into the
        // Keychain. Must run before anything reads a secret (AppState, LLM, TTS…).
        Config.migrateSecretsToKeychainIfNeeded()
        Config.migrateRealtimeModelsIfNeeded()
        Config.postPendingRealtimeModelNotice()
        // Same move for the FHIR blob, which carried a bearer token, a client secret, and the
        // patient/practitioner identifiers in one preferences value. Forward-only: the legacy key
        // is removed only after the protected copies read back identical, and a locked device
        // simply retries next launch while FHIR sends stay blocked.
        FHIRConfigurationStore.shared.migrateIfNeeded()
        // Delete the retired developer-unlock preference so a value left behind by an older build (or
        // restored from a backup) can never read as an entitlement. Idempotent, one key, and it
        // touches no receipt or license code — a real purchase survives it untouched.
        FieldAssistEntitlement.removeLegacyPreferenceKeys()
        // Carry the retired global small-context switch onto the saved cloud models it applied to.
        Config.migrateSmallContextToPerModelIfNeeded()
        // Carry the assistant's default name across the rename to Avenkin (Plan FY F2): a persona or
        // preference still holding the old default takes the new one. Once, behind a flag; a name
        // the wearer chose is never touched.
        Config.migrateAssistantNameToAvenkinIfNeeded()
        // And the default wake phrase (Plan FY P3.2): a stored former default becomes "avenkin",
        // in the setting and on the personas. Once, behind a flag; a phrase the wearer chose stays.
        Config.migrateWakePhraseToAvenkinIfNeeded()
        // The Researcher mode dropped its physicist's name: an installed, untouched copy follows.
        Config.renameResearcherPersonaIfNeeded()
        // Temple taps became remappable (Plan GJ): a wearer who had the single-gesture switch on
        // keeps double tap = start talking; everyone else gets the new defaults. Once, behind a flag.
        TempleGestureSettingsMigration.run()
        // Face recognition was removed (2026-11-13): erase the face templates and preferences it
        // left behind — the scoped key first, then the file. Until it completes once, and again if
        // the database file ever comes back.
        RetiredFaceDataCleanup.run()
        // The web mirror of the lens was retired (2026-11-23): delete its access token and its
        // preferences. Until it completes once.
        RetiredWebMirrorCleanup.run()
        // Claude account sign-in was removed (2026-12-21): delete the tokens it left in the
        // Keychain. Until it completes once.
        RetiredClaudeSignInCleanup.run()
        // Caption speaker names stopped being saved (2026-12-30): remove the ones an earlier
        // version kept. Every launch, since a restored backup can bring them back.
        RetiredSpeakerNamesCleanup.run()
        // And the encounter log face recognition filled: its rows can't be told from ones the
        // wearer logged, so the log is emptied once; the people and their facts stay.
        RetiredFaceDataCleanup.eraseEncounterLog()
        // Read the App Store storefront once for this launch (Plan HS P1 item 1), so the regional
        // defaults that depend on it answer synchronously from here on. Until it lands the
        // storefront is unknown, and unknown is never read as a particular market.
        MainActor.assumeIsolated {
            MarketAvailability.shared.startReading()
        }
        // Give every already-downloaded MLX model an installation record (Plan DZ P0). Forward-only
        // and idempotent: after the first success this is a single integer read. It **moves and
        // deletes nothing** — the record points at the hub directory the weights already live in,
        // so no model is ever redownloaded — and the version stamp is written only once every
        // record has been read back, so an interrupted or unwritable run retries next launch.
        LocalModelRepository().migrateIfNeeded()
        // Carry the on-device model *selection* forward from the legacy provider string to a stable
        // id (Plan DZ P2). Forward-only, read-back-verified, and it writes nothing into the legacy
        // field — that value is already what it is migrating from, so an interrupted run leaves the
        // previous behaviour exactly intact.
        LocalModelSelection.store().migrateIfNeeded()
        // Put the enrolled organisation profile's ceiling in force (Plan CT PR 2) before anything
        // reads a setting it may lock. The stored document is re-verified here, never trusted
        // from storage.
        MainActor.assumeIsolated {
            OrgProfileManager.shared.loadAtLaunch()
        }
        // The settings hub no longer folds categories away (Plan HA), so the journey state it kept
        // — which rows were unfolded, which suggestions were spent — has no reader. Retire it.
        UserDefaults.standard.removeObject(forKey: "settingsJourneyState")
        // Mint the deep-link trust token before any URL can be delivered, so a first-party link
        // is never rejected because the app hadn't got round to creating one.
        DeepLinkTrust.ensureToken()
        // Configure eagerly once the user is past onboarding, so auto-reconnect and the launch
        // state check behave exactly as before. Everything else goes through
        // WearablesBootstrap.ensureConfigured() on demand, so a user who never reaches here can
        // still connect without trapping — see WearablesBootstrap for the desync this fixes.
        // Plan OC: not while another glasses family is chosen; Meta's SDK has no part in it.
        if Config.isPastOnboarding, GlassesSupportPolicy.metaLinkRuns {
            configureWearables()
        }
        NetworkMonitorService.register()
        // Re-validate any stored Field Assist license (catches expiry between launches).
        LicenseService.shared.loadStored()
        // Restore verified purchases at launch, before a settings screen first needs the gate.
        _ = StoreKitService.shared
        // Plan NN §6: record once whether this phone was using the old Refrigeration fallback,
        // before anything is shown. After the enrolment and the licence above, which it reads.
        MainActor.assumeIsolated {
            JobVaults.shared.recordKeptFallback(purchasesRead: StoreKitService.shared.hasCheckedEntitlements)
            JobVaults.shared.recordReferenceVaults()
        }
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                #if DEBUG
                // Plan LW: the draft review screen on a fixture vault in place of the app's own
                // screens, for the UI test that keeps a row. In place rather than over them: drawn
                // over the app it sat beneath the launch's consent sheet, which took the keyboard
                // and, on some launches, the screen.
                if UITestSupport.isSet(.vaultAuthoring) {
                    UITestVaultAuthoring()
                        .environmentObject(appState)
                } else if UITestSupport.isSet(.assistantImport) {
                    UITestAssistantImport()
                        .environmentObject(appState)
                } else if UITestSupport.isSet(.vaultSetup) {
                    UITestVaultSetup()
                        .environmentObject(appState)
                } else if UITestSupport.isSet(.procedureRules) {
                    UITestProcedureRules()
                        .environmentObject(appState)
                } else if UITestSupport.isSet(.reportScreen) {
                    UITestReportScreen()
                } else if UITestSupport.isSet(.tourFile) {
                    UITestTourFile()
                        .environmentObject(appState)
                } else {
                    RootView()
                        .environmentObject(appState)
                }
                #else
                RootView()
                    .environmentObject(appState)
                #endif

                // Sideload install confirmations (Plan BX P3) — invisible until a link arrives.
                SkillPackSideloadPromptOverlay(sideload: appState.skillPackSideload)

                // Add-on sheets (Plan GF P2) — invisible until a link, a file or an edit raises one.
                AddOnInstallOverlay(service: appState.addOnInstall)

                // Live hints (Plan MO P1): the capture notice at every start and the first-run sheet,
                // invisible until a session is started.
                LiveHintsNoticeOverlay(service: appState.liveHints,
                                       hostsFirstRun: !appState.liveHintsSheetPresented)
                // Plan MO P2: the demo's notice ("nothing is listening"), from the same overlay.
                LiveHintsNoticeOverlay(service: appState.liveHintsDemo, hostsFirstRun: false)

                // An organisation profile offered by link (Plan CT PR 2) — invisible until one arrives.
                OrgEnrolmentOverlay(service: appState.orgEnrolment)
                    .environmentObject(appState)

                // An office's code scanned in the app (Contracts/commissioning.md) — invisible until
                // one is scanned. Nothing is applied before the organisation's own review.
                OfficeCommissioningOverlay(service: appState.officeCommissioning, field: appState.officeField)

                // A vault link scanned outside the app (Plan FS PR2). Nothing is fetched or
                // installed from the link itself — this raises the review flow and no more.
                Color.clear
                    .sheet(isPresented: Binding(
                        get: { appState.vaultLink.stage != .idle },
                        set: { if !$0 { appState.vaultLink.dismiss() } })) {
                        VaultLinkSheet(service: appState.vaultLink)
                            .environmentObject(appState)
                    }

                // A supplier's in-store card opened by its link (Plan NS P5). Nothing is kept from the
                // link itself: this raises the card's review, and only its Add keeps the supplier.
                SupplierCardIntakeHost(intake: SupplierCardIntake.shared)

                #if DEBUG
                // Plan LV: a published vault's managed row, drawn over the app, for the UI test that
                // photographs it.
                if UITestSupport.isSet(.publishedVaultRows) {
                    UITestPublishedVaultRows()
                        .zIndex(10)
                }
                #endif

                // A job file opened from Mail, Files or Messages (Plan FO P3c), or sent by the office
                // over its connection. Nothing is added from the file itself — this raises the
                // review, and its one button is the write. The host observes the service: this
                // scene body observes only `appState`.
                JobFileReviewHost(service: appState.jobFiles) {
                    appState.openJobs(.list)
                }

                // A tour somebody sent (Plan OG P1), opened from Messages, Mail, WhatsApp, Files or
                // AirDrop, or picked in Personas. Nothing is kept before its review's button.
                TourFileReviewHost(service: appState.tourFiles, appState: appState)

                // A boarding pass or a booking email, opened from Wallet, Mail, Files or the share
                // sheet (Plan OK P1). Reading it changes nothing; its review's button is the write.
                BookingFileHost(service: appState.bookingFiles, appState: appState)
                TripReminderHost(reminders: appState.bookingReminders, appState: appState)
                TripMemoryHost(appState: appState)

                // A spreadsheet of van stock, opened from Mail or Files or picked on the Van Stock
                // screen (Plan IH P3). Reading it changes nothing — this raises the review, and its
                // one button is the write.
                Color.clear
                    .sheet(isPresented: Binding(
                        get: { vanStockImports.stage != .idle },
                        set: { if !$0 { vanStockImports.dismiss() } })) {
                        VanStockImportReviewSheet(service: vanStockImports) {
                            appState.openJobs(.list)
                        }
                    }

                // A job handover opened from Messages, Mail or Files (Plan KM P2): the expert's
                // read-only view of it, on whatever tab the app is.
                Color.clear
                    .modifier(AssistingSheetHost(service: AssistingService.shared))

                // An expert's card opened or scanned (Plan KM P2): the organisation's review, whose
                // one button is the write.
                Color.clear
                    .modifier(ExpertCardImportHost(inbox: ExpertCardInbox.shared))

                // The end-of-shift stock (Plan IH P5): staged, shown, and sent only from this sheet.
                Color.clear
                    .sheet(isPresented: Binding(
                        get: { vanStockHandover.staged != nil },
                        set: { if !$0 { vanStockHandover.discard() } })) {
                        VanStockHandoverSheet(service: vanStockHandover)
                    }

                // Several facts matched a spoken forget or correction (Plan GG): the Memory screen,
                // filtered to the phrase the wearer used, so they choose.
                Color.clear
                    .sheet(item: Binding(get: { appState.memoryHandOffQuery },
                                         set: { appState.memoryHandOffQuery = $0 })) { handOff in
                        NavigationStack {
                            MemoryView(model: appState.memoryFacts.makeScreenModel(query: handOff.query))
                                // A fact's conversation opens from here (Plan LQ §7).
                                .environmentObject(appState)
                                .toolbar {
                                    ToolbarItem(placement: .confirmationAction) {
                                        Button("Done") { appState.memoryHandOffQuery = nil }
                                    }
                                }
                        }
                    }

                // Apple Translation session host (BY P3) — invisible; the framework only hands
                // out sessions through a view, so the on-device tier's session lives here.
                TranslationEngineHost(engine: appState.translationEngine)

                // HIPAA biometric lock overlay
                if isHipaaLocked {
                    BiometricLockView(isLocked: $isHipaaLocked)
                        .transition(.opacity)
                        .zIndex(999)
                }
            }
            .overlay {
                if !isHipaaLocked { CloudProcessingConsentOverlay() }
            }
            // Also once at launch, in case the first activation came before this view; idempotent.
            .task {
                appState.enforceWorkizRoute()
                if scenePhase != .background { appState.officeField.appBecameActive(); await appState.workiz.refresh(); if appState.workizConnection.isRunning { await appState.syncEngine.flush() } }
                if scenePhase != .background { await appState.stockSystem.appBecameActive() }
                // Plan NS: the suppliers in force, and a read of any copy over an hour old. The phone's
                // last location (read, never asked for) orders a supplier card's branches in its review.
                SupplierStockService.shared.location = { [weak locationService = appState.locationService] in
                    locationService?.lastKnownFix()
                }
                SupplierStockService.shared.start()
                if scenePhase != .background { await SupplierStockService.shared.appBecameActive() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .orgPolicyDidChange)) { _ in appState.enforceWorkizRoute() }
            .onAppear {
                AppStateProvider.shared = appState
                #if DEBUG
                UITestSupport.seedRuntime(appState)
                #endif
                // Crash recovery: remove clinical export sessions a previous run abandoned.
                appState.medicalExportService.leases.scavenge()
                // Same, for the agent archive, safety report, field session record, expert's reply
                // and reports.
                StagedExportCoordinator.scavengeAll()
                // And anything Export Diagnostics left in an earlier build (Plan NO).
                RetiredDiagnosticExports.removeAll()
                // Plan BQ: refresh Siri's phrase predictions for the parameterized
                // shortcuts (persona + action catalog) against current runtime data.
                OpenGlassesShortcuts.updateAppShortcutParameters()
                ListeningChangedObserver.shared.start { newValue in
                    Task { @MainActor in
                        if appState.listeningEnabled != newValue {
                            appState.setListeningEnabled(newValue)
                        }
                        appState.syncAssistantSleep()
                    }
                }
                // The "Ask Avenkin" control: a press while the app runs arrives as a Darwin
                // notification; a press that launched the app is waiting in the App Group.
                PendingAskObserver.shared.start {
                    Task { @MainActor in appState.takePendingAskRequest(trigger: "notification") }
                }
                appState.takePendingAskRequest(trigger: "launch")
                // Plan MO P2: the Live Activity's live-hints buttons hand their presses over the same way.
                LiveHintsCommandObserver.shared.start {
                    Task { @MainActor in appState.takePendingLiveHintsCommand(trigger: "notification") }
                }
            }
                .onReceive(NotificationCenter.default.publisher(
                    for: UIApplication.protectedDataWillBecomeUnavailableNotification
                )) { _ in
                    appState.conversationStore.protectedDataWillBecomeUnavailable()
                    appState.privacyFilter.noteProtectedDataAvailable(false)   // W04.1
                    // Plan HJ P1: a camera ladder that runs out while locked parks instead of
                    // giving up where nobody can see it.
                    appState.cameraService.notePresence(protectedDataAvailable: false)
                }
                .onReceive(NotificationCenter.default.publisher(
                    for: UIApplication.protectedDataDidBecomeAvailableNotification
                )) { _ in
                    appState.conversationStore.protectedDataDidBecomeAvailable()
                    // The list of recordings, if a locked launch could not read it.
                    appState.recordedSessionStore.protectedDataDidBecomeAvailable()
                    // A watch recording that arrived in Medical Compliance mode with the phone locked.
                    appState.sessionRecorder.watchRecordings.refresh()
                    appState.privacyFilter.noteProtectedDataAvailable(true)   // W04.1
                    appState.cameraService.notePresence(protectedDataAvailable: true)   // Plan HJ P1
                    // The app event log's earlier runs, if a locked launch could not read them.
                    DiagnosticRing.shared.protectedDataDidBecomeAvailable()
                    LastScreensStore.shared.protectedDataDidBecomeAvailable()
                    // The saved models, if a launch before the first unlock could not read them.
                    appState.llmService.refreshActiveModel()
                    // Retry a migration that deferred while locked, then sweep abandoned exports.
                    FHIRConfigurationStore.shared.migrateIfNeeded()
                    appState.medicalExportService.leases.scavenge()
                    // Plan GI: Health just became readable — refresh the locked-phone summary.
                    Task { await appState.refreshHealthSummaryCache() }
                }
                // A supplier's in-store code opened from the iPhone Camera (Plan NS P5): the code's
                // address on the licence host is a universal link, which reaches the app as a
                // browsing activity. Only `/s/<card>` raises anything, and only the card's review.
                .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
                    guard let url = activity.webpageURL, let cardId = SupplierCardAddress.cardId(fromUniversalLink: url) else { return }
                    PrivacyLog.deepLink(route: .addSupplier, source: PrivacyToken("UniversalLink"), verdict: .received)
                    Task { @MainActor in SupplierCardIntake.shared.start(cardId) }
                }
                .onOpenURL { url in
                    if RokidSession.shared.consume(url) { return }
                    // A supplier's in-store code as a universal link delivered here rather than as
                    // an activity (Plan NS P5): the same review as the app's own link.
                    if let cardId = SupplierCardAddress.cardId(fromUniversalLink: url) {
                        PrivacyLog.deepLink(route: .addSupplier, source: PrivacyToken("UniversalLink"), verdict: .received)
                        Task { @MainActor in SupplierCardIntake.shared.start(cardId) }
                        return
                    }
                    // A job file (Plan FO P3c). Files only — there is deliberately no
                    // `openglasses://job` link, because a link in an email that proposes a job is
                    // the shape of a phishing message.
                    if JobFileService.isJobFile(url) {
                        Task { @MainActor in appState.jobFiles.open(url) }
                        return
                    }
                    // A tour somebody sent (Plan OG P1). Files only, like a job file.
                    if TourFileService.isTourFile(url) {
                        Task { @MainActor in appState.tourFiles.open(url) }
                        return
                    }
                    // A boarding pass or a booking email for a tour (Plan OK P1). Read into a
                    // review; the wearer chooses the tour and what to keep.
                    if BookingIntake.isBookingFile(url) {
                        Task { @MainActor in appState.bookingFiles.open(url) }
                        return
                    }
                    // An audio file shared to the app: added to Recordings (Plan PH P1).
                    if RecordingImporter.isAudioFile(url) {
                        Task { @MainActor in await appState.openAudioFile(url) }
                        return
                    }
                    // An `.ogcase` (Plan KM P1–P3). A job handover sent to this phone's owner as
                    // an expert opens in Assisting mode — read-only, kept apart, needing no Field
                    // Assist. An expert's time reply or coaching steps go to the job that sent the
                    // handover, and only if this phone sent it. Anything else is refused by name.
                    if ExpertHandoverFile.isHandoverFile(url) {
                        Task { @MainActor in
                            switch ExpertHandoverFile.receive(url) {
                            case .handover(let opened):
                                let report = AssistingService.shared.open(opened)
                                if !report.shown {
                                    NoticeCenter.shared.post(report.message, severity: .advisory, source: .app)
                                }
                            case .timeReply(let reply):
                                NoticeCenter.shared.post(ExpertReplyIntake.shared.receive(reply), severity: .advisory, source: .app)
                            case .coachingReply(let reply):
                                // Plan KM P3: loaded on the open job only if it answers this
                                // phone's own handover, from the expert it went to.
                                NoticeCenter.shared.post(ExpertReplyIntake.shared.receive(reply), severity: .advisory, source: .app)
                            case .refused(let message):
                                NoticeCenter.shared.post(message, severity: .advisory, source: .app)
                            }
                        }
                        return
                    }
                    // An expert's card (Plan KM P2), for the organisation's review before it goes
                    // on the experts list. Nothing is added from the file alone. An invite asking
                    // this phone's owner for their card (Plan KW §4) shares the extension and goes
                    // to Assisting instead, which needs no Field Assist.
                    if ExpertCardCodec.isCardFile(url) {
                        Task { @MainActor in
                            if let refusal = ExpertCardInbox.shared.open(url, onInvite: { AssistingService.shared.openInvite($0) }) {
                                NoticeCenter.shared.post(refusal, severity: .advisory, source: .app)
                            }
                        }
                        return
                    }
                    // A spreadsheet of van stock (Plan IH P3): read into a review, never applied
                    // from the file alone.
                    if VanStockSheet.isWorkbook(url) {
                        Task { @MainActor in vanStockImports.open(url) }
                        return
                    }
                    // An Avenkin Office setup file. Only a carrier: both documents in it are
                    // verified and the owner reviews them before anything is applied.
                    if OfficeSetupPackage.isSetupFile(url) {
                        Task { @MainActor in appState.orgEnrolment.openOfficePackageFile(at: url) }
                        return
                    }
                    // An add-on file (Plan GF P2): `.addon`, or JSON whose format tag says it is
                    // one. The sheet decides, and nothing installs before it.
                    if AddOnIngest.isAddOnFile(url) {
                        Task { @MainActor in appState.addOnInstall.openFile(url) }
                        return
                    }
                    if url.isFileURL, url.pathExtension.lowercased() == "json",
                       let data = AddOnIngest.readFile(url), AddOnIngest.looksLikeAddOn(data) {
                        OpenedFileCopy.discard(url)
                        Task { @MainActor in appState.addOnInstall.receive(data, origin: .installed(via: .file)) }
                        return
                    }
                    // A tour sent by an earlier version, whose file is plain JSON (Plan OG P1).
                    // Looked at before the team-learning intake, which refuses any other JSON.
                    if TourFileService.isProjectJSON(url) {
                        Task { @MainActor in appState.tourFiles.open(url) }
                        return
                    }
                    // A team-learning bundle (Plan FP P3), read once like a job file. Any
                    // JSON file reaches here; the intake refuses whatever is not a bundle, by name,
                    // and applies nothing from one that is until it is accepted.
                    if LearningBundleIntake.isCandidateFile(url) {
                        Task { @MainActor in appState.openTeamLearningFile(url) }
                        return
                    }

                    // Handle shortcut x-callback-url results
                    if DeepLinkScheme.isApp(url),
                       ["shortcut-result", "shortcut-cancel", "shortcut-error"].contains(url.host) {
                        ShortcutCallbackManager.shared.handleCallback(url: url)
                        return
                    }

                    // A custom URL scheme is an open door: any app on the device can call it, with
                    // no prompt and no caller identity. Links that act — capture a frame from the
                    // glasses, open the mic, run a quick action — are honoured only when they carry
                    // the app-group token the first-party widgets stamp on. See [[DeepLinkTrust]].
                    if DeepLinkScheme.isApp(url),
                       DeepLinkTrust.requiresTrustedCaller(host: url.host, action: url.lastPathComponent),
                       !DeepLinkTrust.isTrusted(url) {
                        PrivacyLog.deepLink(route: privacyRoute(for: url),
                                            source: PrivacyToken("SwiftUI"), verdict: .untrusted,
                                            action: PrivacyToken(url.lastPathComponent))
                        return
                    }

                    // Skill-pack sideload (Plan BX P3). Deliberately outside the DeepLinkTrust
                    // token gate: a QR-scanned link can't carry the app-group token, and this
                    // handler never starts transport — it first raises a download confirmation;
                    // a second confirmation follows archive inspection. Sources are HTTPS-or-LAN-only (see
                    // SkillPackSideload.isPermittedSource).
                    if DeepLinkScheme.isApp(url), url.host == "skillpack" {
                        switch SkillPackSideload.parse(url) {
                        case .success(let request):
                            Task { @MainActor in
                                await appState.skillPackSideload.handle(request)
                            }
                        case .failure(let error):
                            PrivacyLog.deepLink(route: .skillPack, source: PrivacyToken("SwiftUI"),
                                                verdict: .malformed, error: .refused(error))
                        }
                        return
                    }

                    // An add-on offered by a link or a scanned code (Plan GF P2). Outside the
                    // DeepLinkTrust token gate for the skill-pack route's reason, with the same
                    // control: the link never acts. It asks before fetching, names the host, and
                    // only the sheet's button installs.
                    if DeepLinkScheme.isApp(url), url.host == AddOnIngest.linkHost {
                        switch AddOnIngest.parse(url) {
                        case .success(let request):
                            PrivacyLog.deepLink(route: .addOn, source: PrivacyToken("SwiftUI"), verdict: .received)
                            Task { @MainActor in appState.addOnInstall.open(request) }
                        case .failure(let error):
                            PrivacyLog.deepLink(route: .addOn, source: PrivacyToken("SwiftUI"),
                                                verdict: .malformed, error: .refused(error))
                        }
                        return
                    }

                    // A vault offered by a publisher's QR code or link (Plan FS PR2). Outside the
                    // DeepLinkTrust token gate for the same reason the skill-pack route is: a
                    // scanned code cannot carry the app-group token. Nothing is fetched from the
                    // link — the handler raises a review, the reader approves the site, and a
                    // second confirmation follows the archive's contents.
                    if DeepLinkScheme.isApp(url), url.host == "vault" {
                        Task { @MainActor in appState.vaultLink.open(url) }
                        return
                    }

                    // An organisation profile offered by a code or link (Plan CT PR 2). Outside the
                    // DeepLinkTrust gate for the reason the vault and skill-pack routes are, with the
                    // same control: the link never acts. It raises a review of the host, and a second
                    // of the verified profile, and only the second one's button changes anything.
                    if DeepLinkScheme.isApp(url), url.host == "enrol" {
                        PrivacyLog.deepLink(route: .enrol, source: PrivacyToken("SwiftUI"), verdict: .received)
                        Task { @MainActor in appState.orgEnrolment.open(url) }
                        return
                    }

                    // A supplier's in-store card (Plan NS P5), from its page's "Open in Avenkin". Outside
                    // the DeepLinkTrust gate for the reason the vault and enrol routes are, with the
                    // same control: the link never acts. It fetches the card by its id and raises a
                    // review; only the review's Add keeps anything.
                    if DeepLinkScheme.isApp(url), url.host == SupplierCardContract.deepLinkHost {
                        Task { @MainActor in
                            let opened = SupplierCardIntake.shared.open(link: url)
                            PrivacyLog.deepLink(route: .addSupplier, source: PrivacyToken("SwiftUI"),
                                                verdict: opened ? .received : .malformed)
                        }
                        return
                    }

                    // Handle persona quick-launch from widget/watch
                    if DeepLinkScheme.isApp(url), url.host == "persona" {
                        let personaId = url.lastPathComponent
                        Task { @MainActor in
                            if let persona = Config.enabledPersonas.first(where: { $0.id == personaId }) {
                                // Activate this persona's model + prompt
                                appState.applyPersonaRouting(persona)
                                // Start listening immediately — skip wake word
                                appState.wakeWordService.stopListening()
                                try? await Task.sleep(nanoseconds: 100_000_000)
                                await appState.handleWakeWordDetected()
                            }
                        }
                        return
                    }

                    // Handle connect/disconnect deep links (from widget, DI, watch)
                    if DeepLinkScheme.isApp(url), url.host == "connect" {
                        Task { @MainActor in
                            await appState.connectAndListen()
                        }
                        return
                    }

                    if DeepLinkScheme.isApp(url), url.host == "disconnect" {
                        Task { @MainActor in
                            appState.disconnectGlasses()
                        }
                        return
                    }

                    // Handle widget quick action deep links
                    if DeepLinkScheme.isApp(url), url.host == "action" {
                        let action = url.lastPathComponent
                        Task { @MainActor in
                            switch action {
                            case "ask":
                                // Reconnect if needed, then listen
                                await appState.connectAndListen()
                            case "photo":
                                await appState.captureAndAnalyzePhoto()
                            case "describe":
                                await appState.capturePhotoAndSend(prompt: "Describe what you see in detail.")
                            default:
                                break
                            }
                        }
                        return
                    }

                    // Handle listen toggle from widget / Control Center / Action Button
                    if DeepLinkScheme.isApp(url), url.host == "listen" {
                        let action = url.lastPathComponent
                        Task { @MainActor in
                            switch action {
                            case "on":
                                appState.wakeAssistant(PrivacyToken("listeningOn"))
                                appState.setListeningEnabled(true)
                            case "off":
                                appState.setListeningEnabled(false)
                            case "toggle":
                                appState.setListeningEnabled(!appState.listeningEnabled)
                            default:
                                break
                            }
                        }
                        return
                    }

                    // Handle quick action buttons from widget
                    if DeepLinkScheme.isApp(url), url.host == "quickaction" {
                        let actionId = url.lastPathComponent
                        Task { @MainActor in
                            guard let action = Config.quickActions.first(where: { $0.id == actionId }) else { return }
                            await appState.executeQuickAction(action)
                        }
                        return
                    }
                    processWearablesCallbackURL(url, source: "SwiftUI")
                }
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active { Task { await appState.workiz.refresh(); if appState.workizConnection.isRunning { await appState.syncEngine.flush() } } }
            // Plan MM P2: the business's stock system, at most every 10 minutes; no background fetch.
            if newPhase == .active { Task { await appState.stockSystem.appBecameActive() } }
            // Plan NS: a supplier's copy over an hour old is read once on foreground, never in the background.
            if newPhase == .active { Task { await SupplierStockService.shared.appBecameActive() } }
            // Plan OY: an MCP server's tool list that outlived its stated freshness is read again here, never on a timer.
            if newPhase == .active { Task { await appState.mcpClient.refreshStaleToolLists() } }
            // Plan W: feed foreground state into the presence throttle (background ⇒ away ⇒ paused).
            appState.notePresenceForeground(newPhase == .active)
            // W04.1: the blur pass is unavailable while backgrounded and through the lock-screen
            // transition, so the outbound relay drops those frames instead of publishing them raw.
            appState.privacyFilter.noteScenePhase(.init(newPhase))
            // Plan HJ P1: the camera's stream-end table reads where the app is, and coming back to
            // the front resumes a reconnect that parked while the phone was in a pocket.
            appState.cameraService.notePresence(scenePhase: .init(newPhase))
            switch newPhase {
            case .background:
                // Plan LM P1: ask iOS for the next shared background wake, if a participant wants one.
                BackgroundRefreshCoordinator.shared.scheduleNext()
                // A kept caption session in progress is checkpointed before iOS may end the app.
                appState.ambientCaptions.checkpointSession()
                // Plan KM P2: the expert's clock writes its last sign of life, so a kill while
                // backgrounded loses only what came after.
                AssistingService.shared.appWillResignActive()
                // Plan JM P1: a transcript under review has nothing left to be read on.
                appState.pendingTranscriptAppDidEnterBackground()
                // Plan KR P5: a turn in flight finishes inside a background task.
                appState.turnBackgroundTime.appLeftForeground()
                appState.skillPackSideload.handleBackground()
                appState.orgEnrolment.handleBackground()
                appState.officeCommissioning.handleBackground()
                appState.officeField.appEnteredBackground()
                // Plan CT 3b: an administrator session never outlives the app leaving the screen.
                AdminGate.shared.handleBackground()
                // A stream whose picture stops off-screen says so where a pocketed phone can.
                appState.postLiveStreamAwayNoticeIfNeeded()
                // Don't end Live Activity here — it should persist on the Lock Screen.
                // Ending it on background causes crashes (ActivityKit lifecycle conflict).
                if appState.isConnected {
                    PrivacyLog.app(.backgrounded, detail: PrivacyToken("glassesConnected"))
                    appState.optimizeForBackground()
                } else {
                    PrivacyLog.app(.backgrounded, detail: PrivacyToken("noGlasses"))
                    appState.wakeWordService.stopListening()
                    appState.releaseFramePin(trigger: .cameraTeardown)   // Plan CE
                    Task { await appState.cameraService.stopStreaming() }
                }
                appState.conversationStore.lock()
                // Plan CV P3 owes the wearer an explanation for this one: on-device MLX cannot run
                // backgrounded, so narration genuinely stops rather than merely going quiet.
                SceneNarrationService.shared.noteInterruption(.backgrounded, active: true)
                // Re-lock for HIPAA — requires biometric to re-enter
                if Config.hipaaMode { isHipaaLocked = true }
            case .active:
                PrivacyLog.app(.becameActive)
                // Plan KM P2: a running expert's clock keeps its minute checkpoint going.
                AssistingService.shared.appDidBecomeActive()
                _ = OrgProfileManager.shared.evaluateLease()
                FieldSessionService.shared.reconcileAccess()
                appState.restoreFromBackground()
                AppState.clearLiveStreamAwayNotice()
                // A paired phone reconnects to its office whenever the app is open.
                appState.officeField.appBecameActive()
                // A recorded job waiting to have faces blurred is prepared now: the blur runs only
                // while the app is in front.
                appState.prepareWaitingRecordings()
                // Plan MX P6: meeting notes the on-device model could not write while the app was
                // away (or that a kill interrupted) are written now, once no turn is running.
                Task { await MeetingNotesService.shared.writeOwed(trigger: "active") }
                // A press of the "Ask Avenkin" control that brought the app forward.
                appState.takePendingAskRequest(trigger: "active")
                appState.takePendingLiveHintsCommand(trigger: "active")
                // Plan KR P5: a reply that finished unheard while the app was away is mentioned.
                appState.sayReplyWaitingIfAny()
                // Plan MB: a crash note that arrived while another offer was up.
                appState.offerCrashReportIfDue()
                // Plan FF P1/PR3: opening the app counts whether it was launched or merely
                // brought back — but it runs the same gate, so a session the wearer stopped stays
                // stopped and a repeated activation does not stack a second start on the first.
                appState.activateBlindAssistantOnForeground()
                // W03.3: two date comparisons when nothing is due, so this is free on every
                // activation and the sweep still happens on a phone that is never relaunched.
                appState.retention?.runIfDue()
                SceneNarrationService.shared.noteInterruption(.backgrounded, active: false)
                // Plan CT PR 2b: renew the organisation profile's lease (at most once a day) and
                // re-evaluate it — the clock moved while the app was away.
                // Plan NG: then the team learnings owed to the portal go, and its decisions come back.
                Task {
                    await OrgProfileManager.shared.renewIfDue()
                    await appState.refreshTeamLearningPortal()
                }
                // Plan CT PR 4: and a phone that has left the firm retries delivering what it owes.
                Task { await OrgDepartureService.shared.settle() }
                // Teleprompter (PR B): pull in any scripts shared via the iOS share sheet
                // while we were away.
                let imported = appState.teleprompterStore.importPendingShares()
                if imported > 0 {
                    appState.glassesDisplay.flash(imported == 1
                        ? String(localized: "Imported 1 teleprompter script")
                        : String(localized: "Imported \(imported) teleprompter scripts"))
                }
                // Refresh the Siri Shortcuts catalog — the user may have added shortcuts
                // while away — so the agent's run_shortcut menu stays current (Plan Z).
                Task { await ShortcutsCatalog.shared.refresh() }
                // Plan BQ P2: re-donate user-exposed content to Spotlight (diff-only).
                SpotlightIndexService.shared.requestRefresh()
                // Plan GI: keep the locked-phone health summary current while Health is readable.
                Task { await appState.refreshHealthSummaryCache() }
                if appState.conversationStore.isLocked {
                    Task { await appState.conversationStore.unlock() }
                } else {
                    // A turn whose save failed while the phone was locked is written now.
                    appState.conversationStore.flushPendingSave()
                    // Plan LQ: the notes of conversations left while the app was away.
                    appState.runConversationDigestBacklog()
                }
                // Sync listening state from UserDefaults (may have been toggled via widget intent)
                let storedEnabled = Config.listeningEnabled
                if appState.listeningEnabled != storedEnabled {
                    appState.setListeningEnabled(storedEnabled)
                }
                appState.syncAssistantSleep()
                if appState.listeningEnabled {
                    appState.liveActivityManager.start(glassesName: appState.glassesService.deviceName ?? "Avenkin")
                    appState.updateLiveActivity()
                }
                // Plan OC: Meta's registration is read only for Meta's glasses.
                if Config.isPastOnboarding, GlassesSupportPolicy.metaLinkRuns {
                    Task { @MainActor in
                        // Give onOpenURL time to process any pending Meta Auth callbacks
                        try? await Task.sleep(nanoseconds: 1_500_000_000)

                        guard WearablesBootstrap.ensureConfigured() else { return }
                        let state = WearablesBootstrap.registrationSnapshot
                        if state.rawValue < 3 {
                            PrivacyLog.device(.glasses, .registrationDropped, state: PrivacyToken(String(state.rawValue)))
                        }
                    }
                }
                // In the live modes too, while no conversation has the microphone (Plan OU).
                if !appState.liveHoldsMicrophone {
                    Task {
                        // Phone-first: only a registration visibly in flight holds this back
                        // (route churn destabilises it). No glasses is not a reason to skip.
                        let regState = appState.registrationStateRaw
                        guard !WakeLaunchPolicy.defersForegroundRestart(stateRaw: regState) else {
                            appState.addDebugEvent("Skipping wake word restart on foreground: registration state=\(regState)")
                            return
                        }

                        // The master toggle belongs here too: without it the app brought the
                        // listener up on foreground and heard a wake word while listening was
                        // switched off (issue 427 follow-up).
                        if WakeAutoRestartPolicy.shouldRestart(
                            listeningEnabled: appState.listeningEnabled,
                            silentMode: Config.silentMode,
                            voiceInputAvailable: appState.voiceInputAvailable(),
                            micMuted: appState.micMuted,
                            alreadyListening: appState.wakeWordService.isListening || appState.isListening) {
                            // Re-configure audio session in case Bluetooth route changed
                            await appState.wakeWordService.reconfigureAudioSessionIfNeeded()
                            // Small delay for route to stabilize after foregrounding
                            try? await Task.sleep(nanoseconds: 500_000_000)
                            // Plan KD P1: a refusal here is reported (it used to be dropped), and
                            // a start that works clears one refused in the background.
                            await appState.restartWakeWordOnForeground()
                        }
                    }
                }
            case .inactive:
                break
            @unknown default:
                break
            }
        }
    }

    #if !AVENKIN_PHONE_ONLY
    private func configureWearables() {
        PrivacyLog.app(.loggingActive)
        // Single owner of configure(); safe to call more than once.
        guard WearablesBootstrap.ensureConfigured() else {
            PrivacyLog.app(.sdkUnavailable)
            return
        }
        PrivacyLog.app(.sdkConfigured)
        let state = WearablesBootstrap.registrationSnapshot
        PrivacyLog.device(.glasses, .registrationState,
                          state: PrivacyToken(String(state.rawValue)))

        // The SDK's own credentials used to be dumped here in full: the bundle id, the universal
        // link scheme, the Meta app id, the team id, and a presence flag for the client token.
        // A client token is a secret; the app id, team id and callback scheme name the developer
        // account and the app's own inbound door. None of them belongs in a device log, and none
        // of them was ever the diagnostic — the *verdict* below is.
        //
        // A placeholder or unsubstituted credential doesn't fail loudly: it stalls registration
        // below the state that gates the camera permission prompt, which reads as "the Connect
        // button does nothing". `MWDATConfigCheck.Status` names that condition without quoting
        // any value; its human message stays on the diagnostics surfaces that show it.
        let mwdat = Bundle.main.object(forInfoDictionaryKey: "MWDAT") as? [String: Any]
        let status = MWDATConfigCheck.validate(mwdat)
        if !status.isUsable {
            PrivacyLog.device(.sdk, .configProblem, state: PrivacyToken.caseName(of: status))
        }
    }
    #else
    private func configureWearables() {
        return
    }
    #endif
}

/// Global application state
@MainActor
class AppState: ObservableObject, AppStateProtocol {
    /// Whether the app may use the glasses now: their link is up (`glassesPhase == .connected`)
    /// and the wearer has not disconnected the app from them (`glassesStoodDown`). Folded by
    /// `GlassesUse`; written only by `applyGlassesUse()`. Registration and the SDK's device list
    /// mean glasses are *added*, never that they are connected.
    @Published private(set) var isConnected: Bool = false {
        didSet {
            speechService.glassesConnected = isConnected
            // Tell the gateway-side agent the glasses attached/detached (device.event push,
            // Plan BH follow-up). Consent-gated like the remote observe class; the client
            // itself no-ops unless the socket is authenticated.
            if oldValue != isConnected, Config.agentModeEnabled, Config.remoteInvokeObserveEnabled {
                openClawEventClient.sendDeviceEvent(type: "glasses", payload: [
                    "connected": isConnected,
                    "battery": glassesService.batteryLevel ?? -1,
                ])
            }
            // Clean up hardware-facing interfaces when glasses disconnect.
            // The agent and in-flight LLM requests keep running — results
            // can appear in notifications or be read when the app is opened.
            if !isConnected && oldValue {
                releaseGlassesHardware()
                PrivacyLog.device(.glasses, .disconnected)
                // Whether the wearer hears about it (Plan HX P0). After the release, never before:
                // the release is what stops the assistant's voice, and the cue must not land on it.
                cueGlassesOutOfUse()
            } else if isConnected && !oldValue {
                // Smart connect: glasses just came on (e.g. mid text-only session). Hand
                // audio + wake word off to them — the mirror of the teardown above. iOS
                // routes audio output to the Bluetooth device automatically, but the
                // wake-word listener has to be (re)started on the glasses mic explicitly.
                cueGlassesInUse()
                PrivacyLog.device(.glasses, .connected)
                // The link that just came up is the fix for the one error class the app can watch
                // resolve itself — "Connect glasses first", the SDK's own registered-but-no-device
                // text. Any other error (a failed photo, a chat request) is untouched: the flag is
                // only ever true for this class (see `errorMessage`'s own `didSet`).
                if errorMessageIsGlassesConnection { errorMessage = nil }
                // Glasses that have connected are glasses this person uses (Plan FY P2): from now
                // on a missing pair is news on the session card, not the phone's normal state.
                Config.glassesAdded = true
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    // Let the Bluetooth audio link settle before grabbing the mic.
                    try? await Task.sleep(nanoseconds: 2_500_000_000)
                    guard self.isConnected else { return }  // bail if it dropped again
                    // Only into an idle app. A turn in progress — typically the "Resume & Talk"
                    // tap that brought the glasses back — owns the audio: reconfiguring the
                    // session under its dictation cut it off (device-traced: noSpeechDetected).
                    // That turn's own end re-arms the wake word.
                    guard GlassesAudioHandoffPolicy.mayHandOff(
                        inConversation: self.inConversation, isListening: self.isListening,
                        isProcessing: self.isProcessing,
                        isSpeaking: self.speechService.isSpeaking) else {
                        self.addDebugEvent("Glasses audio hand-off skipped: a turn is in progress")
                        return
                    }
                    // Nor under a live conversation, whose audio it is. Its end re-arms the listener.
                    guard !self.liveHoldsMicrophone else { return }
                    await self.wakeWordService.reconfigureAudioSessionIfNeeded()
                    // Through the same gate every automatic restart uses: the master toggle,
                    // push-to-talk, a stand-down, the mute.
                    if WakeAutoRestartPolicy.shouldRestart(
                        listeningEnabled: self.listeningEnabled, silentMode: Config.silentMode,
                        voiceInputAvailable: self.voiceInputAvailable(), micMuted: self.micMuted,
                        alreadyListening: self.isListening || self.wakeWordService.isListening) {
                        try? await self.wakeWordService.startListening()
                    }
                }
                // Deliver queued agent notifications now the glasses can speak them — after a
                // delay, so the audio session has settled after the Bluetooth reconnect.
                if Config.agentModeEnabled {
                    Task { @MainActor [weak self] in
                        try? await Task.sleep(nanoseconds: 3_000_000_000)
                        guard let self, self.isConnected else { return }
                        self.agentNotificationQueue.onGlassesReconnected()
                    }
                }
                // Plan BZ: flash the digest once on reconnect when something urgent is pending
                // (presence- and power-gated inside; after the queue's window so spoken delivery
                // and the glance don't collide).
                Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 5_000_000_000)
                    guard let self, self.isConnected else { return }
                    await self.notificationDigest.autoSurfaceOnConnect()
                }
            }
        }
    }
    /// The glasses' link as the SDK reports it: never added, added but away, connecting,
    /// connected. Mirrors `glassesService.phase`. Unaffected by the wearer's Disconnect — that is
    /// `glassesStoodDown`.
    @Published private(set) var glassesPhase: GlassesConnectionPhase = .noGlassesAdded
    /// The wearer disconnected the app from glasses whose link is still up (Disconnect, auto-sleep).
    /// Cleared by an explicit connect and whenever the link leaves `.connected`.
    @Published private(set) var glassesStoodDown = false
    /// Link connected but stood down — "Connected · paused" rather than "Not connected".
    var glassesPaused: Bool { glassesUse.isPaused }
    private var glassesUse = GlassesUse()
    /// Whether glasses are part of this person's setup — added now (registered or listed by the
    /// SDK) or at any time before (`Config.glassesAdded`). Not whether they are reachable.
    /// Always false on a copy that offers no glasses (Plan JE): the pill, the widget's phase and
    /// the session card's headline all read this, so the store copy shows no glasses anywhere.
    var glassesAdded: Bool {
        GlassesSupportPolicy.isSupported && (glassesPhase.glassesAdded || Config.glassesAdded)
    }
    /// Why the glasses are or are not connected, for the views that say so (Plan HX P3). Mirrors
    /// `glassesService.reachability`. A reading only: nothing here decides `isConnected`.
    @Published private(set) var glassesReachability = GlassesReachability()

    /// A new link phase from `glassesService`.
    private func applyGlassesPhase(_ phase: GlassesConnectionPhase) {
        guard phase != glassesUse.link else { return }
        addDebugEvent("Glasses: \(phase)")
        // Registered or listed glasses are glasses this person uses (Plan FY P2), connected or not.
        if phase.glassesAdded { Config.glassesAdded = true }
        glassesUse.linkChanged(phase)
        applyGlassesUse()
    }

    /// Stop using glasses whose link stays up — the wearer's Disconnect, or the app's own
    /// (`GlassesSleepPolicy`). No-op unless connected.
    private func standDownGlasses(_ reason: GlassesUse.StandDownReason) {
        glassesUse.standDown(reason)
        applyGlassesUse()
    }

    /// An explicit connect: lift a stand-down. Glasses whose link is up are in use again at once.
    func resumeGlasses() {
        guard glassesUse.stoodDown else { return }
        glassesUse.resume()
        applyGlassesUse()
    }

    /// The one writer of `glassesPhase`, `glassesStoodDown` and `isConnected`. Each is assigned
    /// only on change, so the `isConnected` transitions (teardown, smart connect) run once each.
    private func applyGlassesUse() {
        if glassesPhase != glassesUse.link { glassesPhase = glassesUse.link }
        if glassesStoodDown != glassesUse.stoodDown { glassesStoodDown = glassesUse.stoodDown }
        let glassesWereInUse = isConnected
        if isConnected != glassesUse.inUse { isConnected = glassesUse.inUse }
        // Plan LU §8: the glasses going (link down, Disconnect, taken off) end a private
        // conversation, said to nobody.
        if glassesWereInUse, !glassesUse.inUse { notePrivateEvent(.glassesDisconnected) }
        appliedGlassesUse = glassesUse
        widgetGlassesWriter.setNeedsWrite()
    }

    // MARK: - Home Screen widget glasses line

    /// Tells the Home Screen widget about the glasses: link, stand-down, name, live battery and
    /// charging. It writes only when the reading changes and folds a burst into one reload.
    private lazy var widgetGlassesWriter = WidgetGlassesStatusWriter(
        store: AppGroupWidgetGlassesStore(),
        reloader: WidgetCenterReloader()
    ) { [unowned self] date in
        WidgetGlassesSnapshot.reading(link: self.glassesUse.link,
                                      stoodDown: self.glassesUse.stoodDown,
                                      glassesAdded: self.glassesAdded,
                                      deviceName: self.glassesService.deviceName,
                                      battery: self.glassesService.batteryLevel,
                                      charging: self.glassesService.isCharging,
                                      at: date)
    }
    private var widgetGlassesRestampTask: Task<Void, Never>?

    /// Feed the widget writer from the service's live readings, and re-confirm a live snapshot
    /// while the app runs so the widget does not age it out from under a running app.
    private func wireWidgetGlassesStatus() {
        // The phase arrives through `applyGlassesUse()`. These fire in willSet; the writer reads
        // the service back at the end of its window, by when the new value is in place.
        let tokens: [Any] = [
            glassesService.$batteryLevel.removeDuplicates().sink { [weak self] _ in
                self?.widgetGlassesWriter.setNeedsWrite()
            },
            glassesService.$isCharging.removeDuplicates().sink { [weak self] _ in
                self?.widgetGlassesWriter.setNeedsWrite()
            },
            glassesService.$deviceName.removeDuplicates().sink { [weak self] _ in
                self?.widgetGlassesWriter.setNeedsWrite()
            },
        ]
        cancellables.append(contentsOf: tokens)
        widgetGlassesRestampTask?.cancel()
        widgetGlassesRestampTask = Task { @MainActor [weak self] in
            // A live snapshot is re-stamped by `restampAfter + restampCheckInterval` at the
            // latest — inside `staleAfter` whatever the phase of this loop.
            let interval = UInt64(WidgetGlassesPresentation.restampCheckInterval * 1_000_000_000)
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: interval)
                guard let self else { return }
                self.widgetGlassesWriter.setNeedsWrite()
            }
        }
    }

    // MARK: - Glasses link cue (Plan HX P0)

    /// `glassesUse` as the three mirrors above were last written from it. Read inside
    /// `isConnected`'s `didSet`, where it is still the value from before the change — which is
    /// what says whether the glasses went because their link dropped or because someone asked.
    private var appliedGlassesUse = GlassesUse()
    /// What became of the cue for the last time the glasses went out of use.
    private var glassesLinkCues = GlassesLinkCuePolicy.Ledger()
    private var glassesLinkCueTask: Task<Void, Never>?

    /// The app has just stopped using the glasses, and the hardware release has run. Decide
    /// whether the wearer is told (`GlassesLinkCuePolicy`: only a link that dropped unasked, with
    /// the glasses not known to be off the face) and, if so, tell them: the link-lost earcon, then
    /// "Glasses disconnected" for VoiceOver.
    ///
    /// Not through `audibleLifecycle`. That coordinator speaks for a live session under the Blind
    /// Assistant preset: it refuses every signal for anyone else, and its queue belongs to one
    /// session (the next session to start empties it). This cue is for every wearer, with or
    /// without a session, so it is delivered here by the coordinator's own rules: never on top of
    /// speech, and never held back for ever.
    private func cueGlassesOutOfUse() {
        glassesLinkCueTask?.cancel()
        glassesLinkCueTask = nil
        let cause = GlassesLinkCuePolicy.cause(from: appliedGlassesUse, to: glassesUse)
        let cue = glassesLinkCues.noteLoss(from: appliedGlassesUse, to: glassesUse,
                                           wasWorn: glassesService.snapshot.lastLiveWorn)
        addDebugEvent("Glasses out of use (\(cause.map { "\($0)" } ?? "no cause")): cue \(cue)")
        guard cue == .lost else { return }
        glassesLinkCueTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(GlassesLinkCuePolicy.settleSeconds * 1_000_000_000))
            var waited: TimeInterval = 0
            while !Task.isCancelled {
                guard let self else { return }
                switch GlassesLinkCuePolicy.delivery(
                    stillOwed: self.glassesLinkCues.lostCue == .owed,
                    route: self.speechRoute, waited: waited) {
                case .drop:
                    return
                case .wait:
                    try? await Task.sleep(nanoseconds: UInt64(GlassesLinkCuePolicy.pollSeconds * 1_000_000_000))
                    waited += GlassesLinkCuePolicy.pollSeconds
                case .play:
                    self.glassesLinkCues.noteLostCuePlayed()
                    self.speechService.playLinkLostTone()
                    // The line follows the earcon rather than starting under it.
                    try? await Task.sleep(nanoseconds: UInt64(GlassesLinkCuePolicy.lostLineDelaySeconds * 1_000_000_000))
                    guard !Task.isCancelled, let line = GlassesLinkCuePolicy.voiceOverLine(for: .lost) else { return }
                    SessionAnnouncer.say(line)
                    return
                }
            }
        }
    }

    /// The glasses are in use again: the connect tone, as for every connection, and "Glasses
    /// connected" for VoiceOver when the wearer had been told they were gone.
    private func cueGlassesInUse() {
        // A lost cue still waiting is no longer true.
        glassesLinkCueTask?.cancel()
        glassesLinkCueTask = nil
        let cue = glassesLinkCues.noteRestore()
        speechService.playConnectTone()
        guard let line = GlassesLinkCuePolicy.voiceOverLine(for: cue) else { return }
        glassesLinkCueTask = Task { @MainActor [weak self] in
            // After the rising pair, not under it.
            try? await Task.sleep(nanoseconds: UInt64(TurnAudioRelease.toneSettleSeconds * 1_000_000_000))
            guard !Task.isCancelled, self?.isConnected == true else { return }
            SessionAnnouncer.say(line)
        }
    }

    /// Who has the ear right now: the assistant's voice (TTS, or a live model's own audio), or an
    /// announcement this app handed VoiceOver that has not finished.
    private var speechRoute: AudibleLifecyclePolicy.SpeechRoute {
        AudibleLifecyclePolicy.SpeechRoute(
            assistantSpeaking: speechService.isSpeaking
                || geminiLiveSession.isModelSpeaking
                || openAIRealtimeSession.isModelSpeaking,
            voiceOverAnnouncing: SessionAnnouncer.isAnnouncingToVoiceOver)
    }

    // MARK: - Glasses update requirement (Plan HX P1)

    /// Which update sentences have been said since launch (`CompatibilityNoticePolicy`). Shared
    /// with the camera's own compatibility notice, so one sentence is never said by both.
    private var compatibilityNotices = CompatibilityNoticePolicy.Ledger()
    private var compatibilityNoticeTask: Task<Void, Never>?

    /// The connected glasses' compatibility reading changed; nil is the link going.
    ///
    /// A requirement is on screen for as long as it is the connected glasses' reading, and is
    /// taken back when they stop asking or go. One the wearer has not heard about is also said,
    /// once: after the connection's own sounds, never on top of speech (the same route reading the
    /// link cue above uses), and only if the glasses are still connected and still asking by then.
    /// The reading does not stop the camera by itself; a session the glasses refuse does
    /// (`SDKRefusalLatch`).
    private func glassesCompatibilityChanged(_ compatibility: GlassesCompatibility?) {
        if let compatibility {
            PrivacyLog.device(.glasses, .compatibilityRead, state: PrivacyToken.caseName(of: compatibility))
        }
        switch CompatibilityNoticePolicy.standing(for: compatibility) {
        case .stands(let message):
            NoticeCenter.shared.post(message, severity: .warning, source: .glassesUpdate)
        case .withdrawn:
            NoticeCenter.shared.clear(source: .glassesUpdate)
        }
        guard case .announce(let message) = compatibilityNotices.note(compatibility) else { return }
        let reading = compatibility.flatMap { PrivacyToken.caseName(of: $0)?.description }
        addDebugEvent("Glasses update notice (\(reading ?? "none"))")
        compatibilityNoticeTask?.cancel()
        compatibilityNoticeTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(CompatibilityNoticePolicy.settleSeconds * 1_000_000_000))
            while !Task.isCancelled {
                guard let self else { return }
                switch CompatibilityNoticePolicy.delivery(
                    stillOwed: self.compatibilityNotices.isOwed(message), route: self.speechRoute) {
                case .drop:
                    return
                case .wait:
                    try? await Task.sleep(nanoseconds: UInt64(GlassesLinkCuePolicy.pollSeconds * 1_000_000_000))
                case .play:
                    self.compatibilityNotices.noteSaid(message)
                    let outcome = await self.speechService.speakReporting(message, source: .statusNotice)
                    if !CompatibilityNoticePolicy.wasHeard(outcome) {
                        self.compatibilityNotices.noteNotHeard(message)
                    }
                    return
                }
            }
        }
    }

    /// A connect the wearer asked for from the glasses controls (the session card's glasses pill,
    /// onboarding) — the only place a failure to connect glasses is reported, because it is the
    /// only place connecting them was the request. Lifts a stand-down; registers only when the link
    /// is not already up (registering a registered app is a round trip to Meta AI for nothing).
    ///
    /// Once registration has landed and Meta AI lists no device, the same request asks for the
    /// Meta camera permission, which is what a device is listed behind (Plan HX P3). Asking
    /// leaves for Meta AI, so it happens here, inside something the wearer pressed, and nowhere
    /// at launch.
    ///
    /// - Parameter awaitLink: wait (up to 15 s — DAT registration can take a while the first time
    ///   or after re-pairing) for the link to come up, and report it if it does not. Onboarding
    ///   passes `false`: it is after the registration, and reports that itself.
    func connectGlasses(awaitLink: Bool = true) async {
        #if !AVENKIN_PHONE_ONLY
        // Plan OC: with HeyCyan glasses chosen, Connect means them — one connect to the remembered
        // pair, and nothing of Meta's (no registration, no permission, no wait on Meta's link).
        // Voice-only glasses pair in iOS. Rokid authorisation goes through Hi Rokid.
        switch GlassesFamily.chosen {
        case .meta:
            break
        case .voiceOnly:
            errorMessage = String(localized: "These glasses connect in the iPhone's Settings › Bluetooth, not from this app.")
            return
        case .rokid:
            if RokidSession.included {
                RokidSession.shared.connect(camera: true)
            } else {
                errorMessage = GlassesFamilyDescriptor.notAvailableYetLine
            }
            return
        case .even:
            if !EvenSession.shared.connectRemembered() {
                errorMessage = String(localized: "Pair your glasses first, in Settings › Devices & Privacy › Glasses.")
            }
            return
        case .eyevue:
            if !EyevueGlassesSession.shared.connectRemembered() {
                errorMessage = String(localized: "Pair your glasses first, in Settings › Devices & Privacy › Glasses.")
            }
            return
        case .heyCyan:
            if !HeyCyanGlassesSession.shared.connectRemembered() {
                errorMessage = String(localized: "Pair your glasses first, in Settings › Devices & Privacy › Glasses.")
            }
            return
        }
        #endif
        resumeGlasses()
        guard !isConnected else { return }
        dropGlassesConnectionError()
        isConnectingGlasses = true
        defer { isConnectingGlasses = false }
        await glassesService.connect()
        await glassesService.requestCameraAccessForConnect()
        guard awaitLink else { return }
        // The wait is for a link, and without the permission no device can be listed to have
        // one: that is reported at once instead of after fifteen seconds of nothing.
        for _ in 0..<60 where !isConnected && !glassesService.reachability.waitsOnCameraAccess {
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        guard !isConnected else { return }
        // The service's own reading, not `Wearables.shared`: with the SDK unconfigured the latter
        // traps, and that is one of the failures this message exists to report.
        let reachability = glassesService.reachability
        #if AVENKIN_PHONE_ONLY
        errorMessage = GlassesSupportPolicy.unavailableReason()
        errorMessageIsGlassesConnection = true
        addDebugEvent("connectGlasses gave up: \(reachability.diagnosis)")
        #else
        let configStatus = MWDATConfigCheck.validate(
            Bundle.main.object(forInfoDictionaryKey: "MWDAT") as? [String: Any])
        errorMessage = RegistrationFlow.connectFailureMessage(reachability: reachability,
                                                              configStatus: configStatus)
        errorMessageIsGlassesConnection = true
        connectFailureReading = reachability
        addDebugEvent("connectGlasses gave up: \(reachability.diagnosis), "
                      + "config=\(PrivacyToken.caseName(of: configStatus)?.description ?? "unknown")")
        #endif
    }

    /// "Allow camera access in Meta AI", pressed: check the Meta camera permission and ask for it
    /// once. The row's own footer says how that ended, so the last connect's message goes first.
    func requestGlassesCameraAccess() async {
        dropGlassesConnectionError()
        await glassesService.requestCameraAccess()
    }

    /// A new try starts without the last one's message. Any other error is left alone.
    private func dropGlassesConnectionError() {
        if errorMessageIsGlassesConnection { errorMessage = nil }
    }

    /// The wearer's glasses connect (`connectGlasses()`) is under way — the session card shows its
    /// progress ("Approve in Meta AI…", "Waiting for device…") instead of the session.
    @Published private(set) var isConnectingGlasses = false

    /// Stop everything that needs the glasses' audio or camera: live sessions, the camera stream,
    /// speech. Run when the link drops, and when the Bluetooth audio route is lost while the link
    /// is still up (the reply must not carry on out of the phone's speaker).
    ///
    /// The idle wake-word listener is **not** stopped here. It used to be, and on a locked phone
    /// that was the whole fault: with nothing recording, iOS suspended the app and let its audio
    /// session go, and when the glasses came back the session could not be re-activated from the
    /// background — the wake word was dead until the app was opened (a tester's reports,
    /// 2026-10-18). The listener carries on with the phone's own mic instead
    /// (`GlassesLinkListenerPolicy`), which keeps the session live and the app awake.
    private func releaseGlassesHardware() {
        wakeWordService.continueWithoutGlasses()
        isListening = false
        inConversation = false
        glassesIdle = false

        // Stop realtime streaming sessions (they need the BT audio link)
        liveByVoice.releasingGlasses = true
        // One still handing the microphone over is not active yet.
        if geminiLiveSession.isActive || geminiLiveSession.isStarting { geminiLiveSession.stopSession() }
        if openAIRealtimeSession.isActive || openAIRealtimeSession.isStarting { openAIRealtimeSession.stopSession() }
        liveByVoice.releasingGlasses = false
        releaseFramePin(trigger: .sessionStop)   // Plan CE

        // Stop camera streaming and TTS (no speakers to output to)
        Task { await cameraService.stopStreaming() }
        speechService.stopSpeaking()
    }
    /// Glasses are connected but idle (likely in case — sustained audio silence detected).
    @Published var glassesIdle: Bool = false
    @Published var registrationStateRaw: Int = 0
    @Published var lastCallbackSource: String = "—"
    @Published var lastCallbackURL: String = "—"
    @Published var lastCallbackAt: Date?
    @Published var debugEvents: [String] = []
    @Published var isListening: Bool = false
    /// Now-playing info captured the moment a conversation starts (nil when nothing was playing).
    var nowPlayingAtStart: NowPlayingSnapshot? = nil
    @Published var micMuted: Bool = false {
        didSet {
            // Plan HY P1: the capsule's mute is a touch on the live controls too.
            noteLiveSessionActivity()
            if micMuted {
                wakeWordService.stopListening()
                isListening = false
                PrivacyLog.app(.micMuted)
            } else if voiceInputAvailable() {
                Task {
                    await startWakeWordIfListeningEnabled(PrivacyToken("unmute"))
                    PrivacyLog.app(.micUnmuted)
                }
            }
        }
    }
    @Published var currentTranscription: String = ""
    /// The words that opened the turn in flight. Unlike `currentTranscription`, a spoken "yes" to a
    /// confirmation card does not replace it, so a tool later in the same turn still reads what the
    /// technician asked for (`TechnicianWords`).
    private(set) var turnUtterance: String = "" {
        didSet { turnSerial &+= 1 }
    }
    /// Which spoken or typed turn is in flight: one more for every turn that opens with the
    /// technician's words, the same words said twice included. A rule chain takes at most one
    /// answer per turn, and never in the turn its question was put (Plan KD P2,
    /// `TechnicianWords.currentTurn()`).
    private(set) var turnSerial = 0
    /// The words that opened the turn before this one, paired with `lastResponse` (the reply to
    /// them): a rule chain asked for in one turn ("help me size this cable") and settled in the answer
    /// to the assistant's question ("copper, three in the pipe") starts on that answer
    /// (`TechnicianWords.previousUtterance()`). Set only when a fresh turn opens, and cleared with
    /// the history.
    private(set) var previousTurnUtterance: String = ""
    @Published var lastResponse: String = ""
    /// Plan LU: the private conversation — a conversation Avenkin keeps nothing of. Its state and
    /// in-memory transcript, observed by the phone and the watch. Started and ended only through
    /// `beginPrivate(entry:)` / `endPrivate(reason:)` (`AppState+PrivateConversation.swift`).
    let privateConversation = PrivateConversationController()
    /// Plan LU §8: the open private conversation's quiet-gap timer.
    var privateIdleTimer: Task<Void, Never>?
    /// Plan LU P1b: `privateConversation`'s changes, relayed as this object's, so every view that
    /// reads `appState` redraws as a private conversation starts, takes a turn and ends — the badge,
    /// the transcript, the menus — without each having to observe the controller itself.
    private var privateConversationRelay: AnyCancellable?
    /// Plan LA: the last quiet turn's reply, for "what was that?" in the 30 seconds after it.
    var quietReplay = QuietReplayWindow()
    /// In-flight assistant reply for the Chat tab, streamed token-by-token where the provider
    /// supports it (on-device models today). The Chat thread renders this as a live bubble, then
    /// swaps it for the persisted message on completion. Nil when no reply is streaming.
    @Published var streamingTurn: StreamingTurn?
    /// Resets to `false` on every assignment — including from outside this type (the camera button,
    /// recording, a chat failure) — so only the three glasses-connection call sites that re-affirm
    /// it right after can leave it `true`. A glasses link coming up clears `errorMessage`
    /// automatically only while this is set — never an unrelated failure.
    @Published private(set) var errorMessageIsGlassesConnection = false
    /// The same rule for the wake-word listener's own failure (Plan KD P1): set only right after
    /// `armWakeWord` reports it, so a listener that starts clears that message and nothing else.
    @Published private(set) var errorMessageIsListenerFailure = false
    @Published var errorMessage: String? {
        didSet {
            errorMessageIsGlassesConnection = false
            errorMessageIsListenerFailure = false
            connectFailureReading = nil
        }
    }
    /// The reading `connectGlasses()` worded its failure from, while that failure is
    /// `errorMessage`. Set only right after it, like the two flags above, so a reading that moves on
    /// clears that message and nothing else.
    private var connectFailureReading: GlassesReachability?
    /// The last wake-word start failed and no listener has started since. The session card reads
    /// it through `WakeListenerFailurePolicy.isDown`, so it never says "Ready" over a dead mic.
    @Published private(set) var wakeListenerFailed = false
    @Published var currentMode: AppMode = Config.appMode
    @Published var activePersona: Persona? {
        // Mirrored into `Config` as well as memory: the static prompt assembly resolves the
        // assistant's spoken name from the selected persona (Plan FE P6) and cannot reach the
        // view layer to ask which one is active.
        didSet {
            userMemory.activePersonaId = activePersona?.id
            userMemory.isTripActive = activePersona?.tour.map { TourLock.isUsable($0) } ?? false
            Config.setActivePersonaId(activePersona?.id)
            // Another mode while a result's reply has one on loan is the wearer switching.
            agentNotificationQueue.noticeMode.modeChanged(to: activePersona?.id)
            // A tour or a stop in another language: captions already running change over (Plan OH).
            if tourSpokenLanguage(oldValue) != tourSpokenLanguage(activePersona), ambientCaptions.isActive {
                ambientCaptions.tourLanguageChanged()
            }
        }
    }
    @Published var carPlayConnected: Bool = false
    @Published var listeningEnabled: Bool = Config.listeningEnabled
    /// Setup is on screen. `MainView` draws setup from this, and nothing opens the microphone on its
    /// own while it is true: the page that explains the microphone comes before iOS's question and
    /// before any listening.
    ///
    /// Not `Config.isPastOnboarding`: that turns true as soon as a key is saved, halfway through.
    @Published var setupShowing: Bool = Config.needsOnboarding
    /// Told to go to sleep and not yet woken (Plan ON). Written by `AppState+AssistantSleep`.
    @Published var assistantAsleep: Bool = AppState.savedAssistantAsleep()
    /// The next hand-back to the wake word plays no end-of-conversation tone: the yawn was it.
    var skipNextDisconnectTone = false

    let glassesService = GlassesConnectionService()
    let wakeWordService = WakeWordService()
    let transcriptionService = TranscriptionService()
    let llmService = LLMService()
    let localLLMService = LocalLLMService()
    let mcpClient = MCPClient()
    let liveTranslation = LiveTranslationService()
    /// The mode to put back when an interpreter session ends, when it took over from another.
    var interpreterReturnMode: AppMode?
    /// Going back to it: nothing the interpreter did touched the camera, so neither does the way out.
    var isLeavingInterpreter = false
    let speechService = TextToSpeechService()
    let cameraService = CameraService()
    /// Plan GV: the phone camera a camera tool waits on when no glasses are connected. The root
    /// view presents `toolPhotoRequest` from any tab.
    let phonePhotos = PhonePhotoCoordinator()
    @Published private(set) var toolPhotoRequest: PhonePhotoRequest?
    /// Whether the thinking sound was playing when the phone camera opened, to resume it after.
    private var thinkingSoundPausedForPhonePhoto = false
    let videoRecorder = VideoRecordingService()
    let audioRecorder = AudioRecordingService()
    let recordedSessionStore = RecordedSessionStore()
    let recordingTranscriber = RecordingTranscriber()
    /// Plan CZ: the mic source streams and recordings talk to. Rides the wake-word tap while the
    /// listener runs and its own engine when it doesn't, so capture audio no longer depends on
    /// always-on listening being enabled. Lazy because it needs `wakeWordService` above.
    lazy var captureAudioRouter = CaptureAudioRouter(
        wakeTap: wakeWordService,
        standalone: StandaloneMicTapService()
    )
    /// Lazy: depends on the services above. Made at launch, where `audioRecorder` is wired.
    lazy var sessionRecorder = SessionRecorderController(
        audioRecorder: audioRecorder,
        wakeWordService: wakeWordService,
        store: recordedSessionStore,
        transcriber: recordingTranscriber
    )
    let meetingAssistant = MeetingAssistantService()
    /// Plan MO P1: the phone's list of a live-hints session's last hints, in memory only.
    let liveHintsList = LiveHintsPhoneList()
    /// Plan MO P1: live hints. Lazy because its carriers need the services below. The root view's
    /// notice overlay observes it from launch; a session starts only from `startLiveHints`.
    lazy var liveHints: LiveHintsService = {
        let service = LiveHintsService(carriers: .init(
            captions: AmbientCaptionHintSource(service: ambientCaptions),
            // Plan MO P2: the active project's documents, or those picked on the session sheet.
            // P2b: during a job, the job's manuals through Field Assist's own search, unless the
            // sheet chose the wearer's documents; read at every search.
            documents: JobAwareHintSearch(
                personal: DocumentStoreHintSearch(store: documentStore, scope: { [weak self] in
                    HintDocumentScope.resolve(chosen: self?.liveHints.settings.documentIds,
                                              activeProject: ProjectContextService.shared.activeProjectId?())
                }),
                job: FieldSessionService.shared,
                preference: { [weak self] in self?.liveHints.settings.documentSource ?? .jobManualsWhenOpen },
                chosen: { [weak self] in self?.liveHints.settings.documentIds },
                activeProject: { ProjectContextService.shared.activeProjectId?() },
                resolvedProvider: { [weak self] in self?.llmService.statelessModelProvider() },
                medicalLocalOnly: {
                    MedicalLLMRoutingPolicy.isEnforced(hipaaMode: Config.hipaaMode, localOnly: Config.hipaaLocalOnly)
                }),
            model: LLMServiceHintModel(llm: llmService, isOnline: { [weak self] in
                self?.reachability.isOnline ?? true
            }),
            // Plan MO §5a: over a procedure's step card a hint flashes, and the step card comes back.
            lens: GlassesHintLens(display: glassesDisplay, answerCard: hudAnswerCard,
                                  taskCardShowing: { [weak self] in
                                      guard let router = self?.hudRouter else { return false }
                                      return router.isPresentingTask && !router.isPresentingMenu
                                  }),
            ear: TTSHintEar(tts: speechService),
            voiceActivity: MicLevelHintVoiceActivity(wakeWordService: wakeWordService),
            phoneList: liveHintsList,
            clock: SystemHintClock(),
            // No app-wide daily allowance exists yet; the session obeys one through this seam.
            allowance: UnlimitedHintAllowance()))
        service.onRunningChanged = { [weak self] running in
            guard let self else { return }
            self.liveHintsRunning = running
            // The idle session moves to the phone's mic in the hints shape, and back (Plan MO §7).
            self.wakeWordService.liveHintsSessionChanged()
            // Plan MO P2: the taps, the Live Activity and its buttons follow the session.
            self.liveHintsSessionChanged()
        }
        // Plan MO P2: the talk note's captions name a voice as the captions do; the note is the
        // app's to write, at stop.
        let registry = ambientCaptions.speakerRegistry
        service.speakerLabel = { registry.displayLabel(for: $0) }
        service.onEnded = { [weak self] ending in self?.writeLiveHintsTalkNote(ending) }
        return service
    }()
    /// Plan MO P2: the demo session's phone list, apart from a real session's.
    let liveHintsDemoList = LiveHintsPhoneList()
    /// Plan MO P2 (§11): the demo session — the same session code over a canned conversation and a
    /// sample document. Lazy, and never the microphone.
    lazy var liveHintsDemo: LiveHintsService = makeLiveHintsDemo()
    /// Mirrors `liveHintsDemo.isRunning`, without creating the demo.
    var liveHintsDemoRunning = false
    /// Plan MO P2: the live-hints sheet (setup, then the session screen) is up. Opened by the Home
    /// card; while it is up it hosts the first-run sheet itself, so the root overlay does not.
    @Published var liveHintsSheetPresented = false
    /// Mirrors `liveHints.isRunning` for the idle listener's plan, without creating the service.
    private(set) var liveHintsRunning = false
    /// Plan JI §7a (P6b): talk-through on a running procedure. Lazy; a session starts only from
    /// `startTalkThrough` (the step screen's switch, or "talk me through it"), and never alongside
    /// a live-hints session.
    lazy var talkThrough: TalkThroughService = makeTalkThrough()
    /// Mirrors `talkThrough.isRunning` for the idle listener's plan and the taps, without creating
    /// the service. Written only by the session's `onRunningChanged`.
    var talkThroughRunning = false
    /// The Captions button and its spoken phrases, and the microphone and screen captions need while
    /// they run. Lazy because it needs the services below.
    lazy var captionsController: CaptionsController = makeCaptionsController()

    /// Start a live-hints session (Plan MO). The entry point P2's Home card, session sheet and voice
    /// command call. The first start ever raises the first-run sheet and starts from it.
    @discardableResult
    func startLiveHints(_ settings: LiveHintsService.Settings = .init()) -> LiveHintsService.StartOutcome {
        // Plan JI §7a: never alongside talk-through, which stops first with one line.
        yieldTalkThroughToLiveHints()
        return liveHints.start(settings)
    }

    /// Stop the live-hints session, if one is running.
    func stopLiveHints() {
        guard liveHintsRunning else { return }
        liveHints.stop()
    }
    let broadcastService = BroadcastService()
    /// Broadcast chat read-aloud (Plan CI) — lives and dies with the broadcast session.
    let chatReadback = BroadcastChatReadbackService()
    let locationService = LocationService()
    /// One EventKit owner shared by tools, proactive alerts, and My Day.
    let eventKitStore: EventKitDayStore
    /// One short-lived MapKit estimator shared by My Day and proactive leave-by delivery.
    let travelTimeSource: MapKitTravelTimeDaySource
    let proactiveAlerts: ProactiveAlertService
    let ambientCaptions = AmbientCaptionService()
    let glassesDisplay = GlassesDisplayService()
    /// Hermes agent bridge (Plan CL P5): optional LAN "brain" behind Agent Mode.
    let hermesBridge = HermesBridgeService()
    /// Hermes Agent's own API server (Plan JP): the same brain, reached over HTTP instead of the
    /// bridge script's socket. Which one a turn uses is `Config.hermesConnectionKind`.
    let hermesAgent = HermesAgentAPIClient()
    /// Dwell capture (Plan CG): gaze-hold on an object captures it. Passive until frames
    /// flow; `Config.dwellCaptureEnabled` gates the per-frame work.
    let dwellCapture = DwellCaptureService()
    /// Frame pinning (Plan CE): the pinned frame the model sees instead of the live feed.
    let framePin = FramePin()
    private var framePinGate = FramePinGate()

    /// Presence-aware throttle (Plan W): fuses cheap on-device signals into an engagement mode that
    /// scales the continuous loops' cadence and lowers the agent autonomy ceiling when disengaged.
    let presenceMonitor = PresenceMonitor()
    /// Notification digest (Plan BZ): first-party event streams composed into one glance.
    let notificationDigest = NotificationDigestService()
    /// My Day owns its own opt-in schedule; it does not depend on Agent Mode or an LLM.
    lazy var myDayDelivery = MyDayScheduledDeliveryService(myDayService: myDayService)
    /// Checks the price watches twice a day (Plan IZ P2), in the shared background wake too.
    lazy var priceChecks: PriceCheckService = makePriceCheckService()
    /// My Day's Waiting on you section (Plan LE P1), over the Evening Check-in.
    lazy var waitingOnYou: WaitingOnYouScreenModel = makeWaitingOnYouModel()
    /// Turn-by-turn walking navigation (Plan CA).
    let walkingRoute = WalkingRouteService()
    /// Structured spatial answers — map cards — that tools publish for the watch and, later, the
    /// phone's conversation map (Plan GM).
    let glanceSurfaces = GlanceSurfaceBus()
    /// Parking memory (Plan GH): the one active spot, automatic capture when a drive ends, and the
    /// sign-photo path through the privacy chokepoint.
    let parkingStore = ParkingStore.shared
    lazy var parkingCapture = ParkingCaptureService(store: parkingStore)
    let parkingPhotoFlow = ParkingPhotoFlow()
    /// Acting tool calls the supervisor held while the user was disengaged (Plan W), surfaced on
    /// re-engagement.
    let heldRecommendations = HeldRecommendationStore()
    /// CoreMotion activity signal (Plan W v2) — feeds presence so a moving-but-quiet user reads as
    /// present, not idle. Inert on Simulator / without permission.
    let motionProvider = MotionActivityProvider()
    /// Last explicit user interaction (wake word / transcription) — the presence `lastInteraction`
    /// signal. `isForegroundActive` is the `foreground` signal (MLX is foreground-only, so
    /// background ⇒ `away` ⇒ paused). `presenceTimer` drives periodic re-evaluation.
    private var lastInteractionAt = Date()
    private var isForegroundActive = true
    private var presenceTimer: Timer?
    /// Drives periodic power-posture re-evaluation (Plan BV P2); also nudged on battery/thermal/
    /// power-state notifications.
    private var powerTimer: Timer?
    let memoryRewind = MemoryRewindService()
    /// Redraws the status card when memory rewind starts or stops, so its mark never lags it.
    private var memoryRewindObserver: AnyCancellable?
    let privacyFilter = PrivacyFilterService()

    /// Plan CP: one blur pass shared by every consumer that sends frames off the device. Outbound
    /// consumers subscribe to `outboundFrames.publisher`, never to `cameraService.framePublisher`
    /// directly — that is what keeps "which consumers are filtered" a single decision.
    lazy var outboundFrames = OutboundFrameRelay(filter: privacyFilter)
    /// Plan OM: the phone camera beside the glasses in a saved recording, when the wearer added it.
    lazy var twoCameraRecording = TwoCameraRecordingFeed(phone: broadcastService.phoneVideoSource,
                                                         isBlurOn: { [privacyFilter] in privacyFilter.isEnabled })
    let webRTCStreaming = WebRTCStreamingService()
    let liveActivityManager = LiveActivityManager()
    let agentDocs = AgentDocumentStore()
    let agentScheduler = AgentScheduler()
    let agentNotificationQueue = AgentNotificationQueue()
    /// The wearer's agent addresses (Plan OB P2). See `AppState+AgentRelay.swift`.
    lazy var agentRelayWiring = AgentRelayWiring(appState: self)
    /// Plan IC: the last answer from an agent on the wearer's computer, for a question that follows it.
    let computerAnswer = ComputerAnswerNote()
    let playbookStore = PlaybookStore()
    /// Interactive HUD (Display Phase 3 / Plan X): drives a Now/Next task card on the
    /// glasses from the active Playbook, navigable with the Neural Band.
    lazy var hudRouter = HUDRouter(display: glassesDisplay)
    lazy var playbookHUDSource = PlaybookHUDTaskSource(store: playbookStore)
    lazy var procedureHUDSource = ProcedureHUDTaskSource()
    /// Band-navigable launcher on the lens (Display Phase 4 / Plan Y).
    lazy var hudLauncher = HUDLauncher(router: hudRouter)
    /// The answer card on the lens (Plan KP P1): a turn's answer a page at a time, with its
    /// actions under it.
    lazy var hudAnswerCard = HUDAnswerCard(display: glassesDisplay)
    /// Plan LC §5: each live-mode model turn onto the answer card, at the turn's end.
    lazy var liveAnswerFeed = LiveAnswerCardFeed(card: hudAnswerCard)
    /// The approval card on the lens (Plan LC §3): the shared consent surface's ask, held until it
    /// is answered or times out to Deny.
    lazy var hudApprovalCard = HUDApprovalCard(display: glassesDisplay, coordinator: toolConfirmationCoordinator)
    /// The timer card on the lens (Plan LC §6): a timer or alarm that finished, with Stop · +5 min.
    lazy var hudTimerCard = HUDTimerCard(display: glassesDisplay)
    /// Plan LC §6: the Music app's transport, for the lens's Now Playing card.
    lazy var lensMediaPlayer = MediaPlayerLibrary()
    /// Listening → Thinking on the lens for a turn the wearer started (Plan LC §4), until the
    /// answer card replaces it.
    lazy var hudTurnState = HUDTurnState(display: glassesDisplay)
    /// Plan OJ P2: which of the wearer's stickers the lens shows.
    private lazy var characterOnLens = CharacterOnLens()
    /// The band check (Plan KP §5): Practise the band, on the lens and the phone page.
    lazy var bandPractice = BandPracticeSession(display: glassesDisplay)
    /// Plan MU §0: the lens fit check (Display & HUD and the Developer panel).
    lazy var lensFitCheck = LensFitCheckSession(display: glassesDisplay)
    #if !AVENKIN_PHONE_ONLY
    /// Plan MZ: the smart ring. Made on first use; started at launch only with a paired ring
    /// (`AppState+Ring.swift`), so Bluetooth is untouched until one is paired.
    lazy var ringService: RingService = RingService.live()
    #endif
    /// The manual page on the lens (Plan KV): the view, zoomed by band or voice, and the
    /// **Show here** cue for a page the app put up by itself.
    lazy var lensPage = LensPageSession(display: glassesDisplay, router: hudRouter)
    /// Audio-paced HUD teleprompter (Teleprompter Phase 2): streams recognized speech into
    /// the `ScriptAligner` to keep your place, owns the display while active.
    let teleprompterStore = TeleprompterScriptStore()
    lazy var teleprompterService = TeleprompterService(store: teleprompterStore)
    let hipaaService = HIPAAComplianceService()

    /// W03.3 — the retention sweep. Built after the stores it purges exist (see `init`), and run
    /// at launch and on foreground behind a cheap due check.
    private(set) var retention: RetentionScheduler?

    /// W03.5 — the record of completed erasures, replayed at launch so one that was carried out is
    /// honoured again if a store it touched comes back.
    let erasureLedger = ErasureLedger()
    let medicalExportService = MedicalExportService()

    /// Offline field queue + store-and-forward sync (Plan T): work done without signal is saved
    /// locally and flushed on reconnect.
    let offlineQueue = OfflineQueue()
    let reachability = Reachability()
    /// Plan GE: moves the conversation onto the phone when the signal goes, and back once a stable
    /// connection returns. Fed by `reachability` and every cloud attempt (wired below).
    lazy var connectivityHandoff: ConnectivityHandoffController = makeConnectivityHandoff()
    /// On-device translation (BY P3) — sessions are served by `TranslationEngineHost` in the
    /// app root; the engine itself is UI-free.
    let translationEngine = AppleTranslationEngine()
    /// The queue's delivery target. `EndpointSyncSink` posts job records and stock checks to the
    /// organisation's endpoint when one is configured (Plan EM P2) and hands everything else — and
    /// everything, when no endpoint is set — to the local sink that was there before.
    lazy var syncEngine = SyncEngine(queue: offlineQueue, sink: clinicStockSink)
    /// The clinic's shared stock count in its own Microsoft 365 workbook (Plan NK P1).
    lazy var clinicWorkbook: ClinicWorkbookService = {
        let service = ClinicWorkbookService()
        service.sink = clinicStockSink
        service.flush = { [weak self] in await self?.syncEngine.flush() }
        // Decision 3: the end of the daily check is one of the moments the rows go.
        ImmunisationCheckService.shared.onDone = { [weak service] in
            Task { @MainActor in await service?.send(.dailyCheck) }
        }
        return service
    }()
    /// A clinical list's rows on their way to the clinic's workbook (Plan NK P1), in front of
    /// every other sink.
    lazy var clinicStockSink = ClinicStockSyncSink(
        queue: offlineQueue, fallback: stockSystemSink,
        seams: ClinicStockSyncSink.Seams(
            connection: { [weak self] in self?.clinicWorkbook.queueConnection() ?? .removed },
            retry: { [weak self] date in self?.scheduleStockSystemRetry(at: date) },
            delivered: { [weak self] batch in self?.clinicWorkbook.delivered(batch) },
            abandoned: { [weak self] workbook, keys in self?.clinicWorkbook.abandoned(keys, workbook: workbook) }))
    let workizConnection = WorkizConnection.forApp()
    lazy var workiz: WorkizController = {
        let controller = WorkizController(connection: workizConnection, jobs: upcomingJobs, started: {
            let service = FieldSessionService.shared
            return Set((service.history + [service.activeSession].compactMap { $0 }).compactMap { $0.jobFile?.external }.filter { $0.system == "workiz" }.map(\.jobID))
        })
        return controller
    }()
    lazy var workizSink = WorkizSyncSink(queue: offlineQueue, connection: workizConnection,
        client: workiz.client, fallback: makeSyncSink(), retry: { [weak self] date in self?.scheduleWorkizRetry(at: date) })
    /// A person removing the Workiz key: what is queued is sent first, or ended (Plan JR).
    lazy var workizRemoval = WorkizRemoval(
        connection: workizConnection, sink: workizSink,
        seams: WorkizRemoval.Seams(
            removeKey: { [weak self] in self?.workiz.remove() },
            isOnline: { [weak self] in self?.reachability.isOnline ?? false },
            isFlushing: { [weak self] in self?.syncEngine.isFlushing ?? true },
            flush: { [weak self] in _ = await self?.syncEngine.flush() }))
    private var workizRetryTask: Task<Void, Never>?
    private var workizRetryDate: Date?
    private func scheduleWorkizRetry(at date: Date) {
        guard UIApplication.shared.applicationState == .active,
              workizRetryDate.map({ date < $0 }) ?? true else { return }
        workizRetryTask?.cancel(); workizRetryDate = date
        workizRetryTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(max(1, date.timeIntervalSinceNow))) }
            catch { return }
            guard let self else { return }
            self.workizRetryDate = nil
            guard UIApplication.shared.applicationState == .active, self.workizConnection.isRunning else { return }
            if self.syncEngine.isFlushing {
                self.scheduleWorkizRetry(at: Date().addingTimeInterval(1)); return
            }
            await self.syncEngine.flush()
        }
    }
    /// The connected stock system (Plan MM P2): its connection, last good snapshot and pulls.
    lazy var stockSystem: StockSystemService = {
        let service = StockSystemService.forApp(isOnline: { [weak self] in self?.reachability.isOnline ?? true })
        // Plan MM P4: a removed connection, or the office route, ends what is queued for it.
        service.onConnectionEnded = { [weak self] ending, connectorID in
            self?.stockSystemSink.endAll(ending, connectorID: connectorID)
        }
        return service
    }()
    /// Parts sent to the stock system (Plan MM P4): the queue's sink for confirmed batches, ahead
    /// of Workiz's and the office's, and the confirmation that feeds it.
    lazy var stockSystemSink = StockSystemSyncSink(
        queue: offlineQueue, fallback: workizSink,
        seams: StockSystemSyncSink.Seams(
            connection: { [weak self] connectorID in
                self?.stockSystemConnection(for: connectorID) ?? .removed
            },
            connectionState: { [weak self] connectorID in
                self?.stockSystemConnectionState(for: connectorID) ?? .removed
            },
            officeRoute: { [weak self] in self?.stockSystem.connection.officeRoute ?? false },
            retry: { [weak self] date in self?.scheduleStockSystemRetry(at: date) },
            linesChanged: { [weak self] lines in self?.stockSystem.staged.setDelivery(lines) },
            sent: { [weak self] _ in
                guard let self else { return }
                // The figures change once the system has the parts: read them again (one pull at a time).
                Task { await self.stockSystem.pull(force: true) }
            }))
    lazy var stockParts = StockSystemPartsUsed(
        service: stockSystem, sink: stockSystemSink,
        seams: StockSystemPartsUsed.Seams(
            reference: { FieldSessionService.shared.externalJobReference(sessionId: $0) },
            recordOnJob: { id, uses in FieldSessionService.shared.recordStockSystemUses(uses, sessionId: id) },
            flush: { [weak self] in await self?.syncEngine.flush() }))
    private var stockSystemRetryTask: Task<Void, Never>?
    private var stockSystemRetryDate: Date?

    /// Whether a queued batch has a connection to go over, without making the connector for it.
    private func stockSystemConnectionState(for connectorID: String) -> StockSystemSyncSink.ConnectionState {
        let service = stockSystem
        guard service.connection.selectedConnectorID == connectorID, let record = service.connection.record,
              let registration = service.registration else { return .removed }
        guard service.isRunning else { return .paused(StockSystemSyncSink.pausedLine) }
        return .running(generation: record.generation, route: registration.route)
    }

    /// The connection a queued batch is delivered over: the connector for the chosen system, or
    /// why there is none.
    private func stockSystemConnection(for connectorID: String) -> StockSystemSyncSink.Connection {
        let service = stockSystem
        switch stockSystemConnectionState(for: connectorID) {
        case .removed: return .removed
        case .paused(let reason): return .paused(reason)
        case .running: break
        }
        guard let record = service.connection.record, let registration = service.registration else { return .removed }
        guard let connector = StockSystemService.httpConnector(transport: URLSessionStockSystemTransport())(
            record, registration, service.effectiveReason) else { return .paused(StockSystemSyncSink.waitingLine) }
        return .connected(connector: connector, generation: record.generation, route: registration.route)
    }

    private func scheduleStockSystemRetry(at date: Date) {
        guard UIApplication.shared.applicationState == .active,
              stockSystemRetryDate.map({ date < $0 }) ?? true else { return }
        stockSystemRetryTask?.cancel(); stockSystemRetryDate = date
        stockSystemRetryTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(max(1, date.timeIntervalSinceNow))) }
            catch { return }
            guard let self else { return }
            self.stockSystemRetryDate = nil
            guard UIApplication.shared.applicationState == .active else { return }
            if self.syncEngine.isFlushing {
                self.scheduleStockSystemRetry(at: Date().addingTimeInterval(1)); return
            }
            await self.syncEngine.flush()
        }
    }
    /// The office route ceiling stops every direct connector: Workiz's and the stock system's.
    func enforceWorkizRoute() {
        workiz.enforceRoute()
        stockSystem.enforceRoute()
        if workizConnection.officeRoute {
            workizRetryTask?.cancel(); workizRetryTask = nil; workizRetryDate = nil
            workizSink.endForOffice()
        }
    }
    /// A report that removing Workiz ended, sent again to Workiz and nowhere else.
    func sendWorkizReportAgain(sessionID: String) {
        guard workizSink.sendAgain(sessionID: sessionID) else { return }
        Task { await syncEngine.flush() }
    }
    /// A finished job from Workiz that this phone could send to Workiz now.
    func workizReportEligible(sessionID: String) -> Bool {
        guard workizConnection.isRunning,
              let record = FieldSessionService.shared.workRecord(sessionId: sessionID) else { return false }
        return WorkizWriteBack.report(record) != nil
    }
    /// The send sheet's Workiz choice: the report goes through the same sink queue as every other
    /// Workiz write (its dedupe, retry and removal rules). Nothing but the deterministic report text.
    @discardableResult
    func sendReportToWorkiz(sessionID: String) -> Bool {
        guard workizConnection.isRunning,
              let record = FieldSessionService.shared.workRecord(sessionId: sessionID) else { return false }
        workizSink.enqueue(record)
        Task { await syncEngine.flush() }
        return true
    }
    func queueWorkizReport(_ request: DeliveryRequest) {
        guard case .workRecord(let record, _) = request.payload else { return }
        workizSink.enqueue(record)
        Task { await syncEngine.flush() }
    }
    /// Resolve the same visit the tool would send, including its conversation and time window.
    private func workizApprovalRecord() -> WorkRecord? {
        (nativeToolRegistry.tool(named: "deliver_report") as? DeliverReportTool)?.finishedReportForApproval()
    }

    func approvalCard(tool: String, args: [String: Any]) -> ApprovalCard? {
        guard tool == "deliver_report", WorkizWriteBack.requested(by: args), workizConnection.isRunning,
              let record = workizApprovalRecord(),
              let report = workizSink.queuedReport(sessionID: record.sessionId)
                ?? WorkizWriteBack.report(record, fieldName: workizConnection.fieldName,
                                          clientNote: workizConnection.clientNotes) else { return nil }
        return ApprovalCardBuilder.workizReport(
            report, jobNumber: record.jobReference ?? record.jobFile?.external?.jobNumber,
            customer: record.site?.customer, address: record.site?.address)
    }

    /// Open the send sheet for the same visit the technician approved viewing.
    func chooseAnotherWay(for tool: String) -> String {
        guard tool == "deliver_report", let record = workizApprovalRecord() else { return "Open the job from the Jobs tab to choose where its report goes." }
        let said = prepareClosedJobReport(record.sessionId)
        return "The technician chose to pick where the report goes. " + said
    }
    /// A person tapped "Tap to retry" on a job's Workiz line.
    func retryWorkizReport(sessionID: String) {
        guard workizSink.retry(sessionID: sessionID) else { return }
        Task { await syncEngine.flush() }
    }

    /// A phone that joined an office by its code sends job records and stock checks there, over
    /// the managed folders, and waits for the office's receipt. Any other phone, and any build
    /// without the office transport, sends as it did before.
    private func makeSyncSink() -> SyncSink {
        let endpoint = EndpointSyncSink(fallback: UndeliveredHandoverSink(fallback: LocalSyncSink()))
        // A team-learning bundle the endpoint accepted has left the phone: its candidates are
        // `sent` (Plan FP P3). Only this sink's own deliveries count — never the local fallback's.
        endpoint.onDelivered = { op in LearningBundleOutbox.shared.delivered(op) }
        // Plan NG: a candidate for the portal goes over the seat channel; everything else on.
        guard let reports = officeReports, let evidence = officeReportEvidence else { return LearningPortalSink(fallback: endpoint) }
        return LearningPortalSink(fallback: OfficeReportSink(seams: .init(
            fallback: endpoint,
            officeIsDestination: { AppState.officeIsReportDestination },
            reports: reports,
            evidence: { try await evidence.evidence(for: $0) },
            capturedManualAllowed: {CapturedManualOutbox.shared.allows($0)})))
    }

    static var officeIsReportDestination: Bool {
        let record = OrgProfileManager.shared.record
        return OfficeReportSink.officeIsDestination(source: record?.source, revoked: record?.revoked == true,
                                                    transportAvailable: OfficeTransportIdentity.isAvailable)
    }

    /// Records on their way to the office, and what the office has said about each. Nil in a
    /// build without the office transport.
    lazy var officeReports: OfficeReportService? = {
        guard let transport = OfficeManagedFolderMobilecoreTransport.makeIfAvailable() else { return nil }
        var seams = OfficeReportService.Seams.app(transport:transport)
        seams.recordAllowed = {CapturedManualOutbox.shared.allows($0)}
        return OfficeReportService(seams:seams)
    }()

    /// The documents that go with a job's record, kept as the exact bytes named until the office
    /// has them.
    lazy var officeReportEvidence: OfficeReportEvidenceStore? = {
        guard OfficeTransportIdentity.isAvailable,
              let directory = OfficeReportEvidenceStore.defaultDirectory() else { return nil }
        let documents = OfficeReportDocuments.Seams.app()
        return OfficeReportEvidenceStore(directory: directory) { op in
            if op.kind == .capturedManual {return try await CapturedManualOutbox.shared.documents(for:op)}
            return try OfficeReportDocuments.render(sessionID: op.sessionId, seams: documents)
        }
    }()

    /// The manuals the office assigns, taken to the vault installer. Nil in a build without the
    /// office transport.
    lazy var officeManuals: OfficeManualService? = {
        guard let transport = OfficeManagedFolderMobilecoreTransport.makeIfAvailable() else { return nil }
        var seams = OfficeManualService.Seams.app(transport: transport)
        // Large content moves on the office's own network. A relayed route, or a network the
        // system calls expensive or constrained, leaves the folder paused.
        seams.bulkAllowed = { [weak self] in
            guard let self, case .connected(let route) = self.officeField.state else { return false }
            return OfficeManualService.bulkAllowed(route: route, expensive: self.reachability.isExpensive)
        }
        // The same folder carries the attachments of jobs this phone holds; the manual service
        // is the one that tells the folder what to take.
        seams.freeBytes = {
            OfficeManualService.defaultLedgerFile().flatMap { OfficeJobAttachmentStore.volumeFreeBytes($0) }
        }
        seams.attachmentsWanted = { [weak self] in self?.officeJobAttachments?.wanted ?? [] }
        seams.attachmentsStatus = { [weak self] status, allowed in
            await self?.officeJobAttachments?.took(status: status, allowed: allowed)
        }
        return OfficeManualService(seams: seams)
    }()

    /// What the office says about jobs this phone has: kept, receipted and shown on the job.
    /// Nil in a build without the office transport.
    lazy var officeJobUpdates: OfficeJobUpdateService? = {
        guard let transport = OfficeManagedFolderMobilecoreTransport.makeIfAvailable() else { return nil }
        var seams = OfficeJobUpdateService.Seams.app(transport: transport)
        seams.jobState = { [weak self] jobID in
            OfficeJobUpdateService.jobState(
                jobID,
                ahead: (self?.upcomingJobs.jobs ?? []).compactMap { $0.provenance?.identity?.jobID },
                started: FieldSessionService.shared.history.compactMap { session in
                    session.jobFile?.identity.map { ($0.jobID, session.endedAt != nil) }
                })
        }
        // The technician is told there is an update: the job's number and the kind, never the
        // office's text. The job's row on the Jobs list carries the same mark.
        seams.arrived = { [weak self] update in
            let ahead = self?.upcomingJobs.jobs.first { $0.provenance?.identity?.jobID == update.jobID }?.jobReference
            let open = FieldSessionService.shared.activeSession.flatMap {
                $0.jobFile?.identity?.jobID == update.jobID ? $0.jobReference : nil
            }
            let reference = (open ?? ahead).flatMap { $0.isEmpty ? nil : $0 }
            JobUpdateNotifications.post(jobID: update.jobID,
                                        jobLabel: reference.map { JobDaySession.label(reference: $0) },
                                        updateKind: update.updateKind)
        }
        seams.opened = { JobUpdateNotifications.clear(jobID: $0) }
        seams.cleared = { JobUpdateNotifications.clearAll() }
        return OfficeJobUpdateService(seams: seams)
    }()

    /// The runs the office sends for this technician's days: kept, receipted and shown as
    /// Today's run on the Jobs list. Nil in a build without the office transport.
    lazy var officeDayRuns: OfficeDayRunService? = {
        guard let transport = OfficeManagedFolderMobilecoreTransport.makeIfAvailable() else { return nil }
        return OfficeDayRunService(seams: .app(transport: transport))
    }()

    /// The attachments that follow a job from the office. Nil in a build without the office
    /// transport.
    lazy var officeJobAttachments: OfficeJobAttachmentStore? = {
        guard let transport = OfficeManagedFolderMobilecoreTransport.makeIfAvailable(),
              let directory = OfficeJobAttachmentStore.defaultDirectory() else { return nil }
        var seams = OfficeJobAttachmentStore.Seams(transport: transport, directory: directory)
        seams.freeBytes = { OfficeJobAttachmentStore.volumeFreeBytes(directory) }
        // Jobs ahead, and jobs started and not finished. An attachment goes with its job.
        seams.named = { [weak self] in
            OfficeJobAttachmentStore.named(
                (self?.upcomingJobs.jobs ?? []).map { ($0.needs, $0.provenance) }
                + FieldSessionService.shared.history.filter { $0.endedAt == nil }.map { ($0.jobNeeds, $0.jobFile) })
        }
        return OfficeJobAttachmentStore(seams: seams)
    }()

    /// Recorded jobs on their way to the office, kept until the office's verified receipt (Plan
    /// HE). Nil in a build without the office transport.
    lazy var officeJobRecordings: JobRecordingSyncService? = {
        guard let transport = OfficeManagedFolderMobilecoreTransport.makeIfAvailable(),
              let root = JobRecordingBundleStore.defaultSessionsRoot() else { return nil }
        return JobRecordingSyncService(seams: .app(
            transport: transport, store: JobRecordingBundleStore(sessionsRoot: root),
            conditions: { [weak self] in self?.recordingSyncConditions() ?? AppState.noRecordingSync }))
    }()

    /// "Record this job": starts and stops a recording of the open job and seals it for the
    /// office. Nil in a build without the office transport — no office, no recording.
    lazy var jobRecordings: JobRecordingCoordinator? = {
        guard OfficeTransportIdentity.isAvailable,
              let root = JobRecordingBundleStore.defaultSessionsRoot() else { return nil }
        var seams = JobRecordingCoordinator.Seams.app(
            cameraService: cameraService, audio: captureAudioRouter, hipaa: hipaaService,
            bundles: JobRecordingBundleStore(sessionsRoot: root),
            // Where the organisation requires faces blurred, each recorded part goes through the
            // app's one face blur before the bundle is sealed.
            blur: .app(filter: privacyFilter))
        // A sealed recording is offered to the office on the next pass, and shown at once.
        seams.sealed = { [weak self] in
            Task { @MainActor in try? await self?.officeJobRecordings?.sweep() }
        }
        // A recording deleted in the moment it was sealed: out of the office's folder as well.
        seams.withdrawSealed = { [weak self] sessionID in
            self?.officeJobRecordings?.withdrawForRemoval(sessionIDs: [sessionID])
        }
        return JobRecordingCoordinator(seams: seams)
    }()

    /// Recorded jobs the office has not confirmed, for the Jobs list and the job-day card (Plan
    /// HE §4). Empty in a build without the office transport — both services are nil there — and
    /// on a phone that has recorded nothing.
    func owedRecordings() -> [JobDayRecording] {
        JobRecordingOwed.gather(coordinator: jobRecordings, sync: officeJobRecordings) { sessionID in
            let sessions = FieldSessionService.shared
            let session = sessions.activeSession?.id == sessionID
                ? sessions.activeSession : sessions.history.first { $0.id == sessionID }
            return JobDaySession.label(reference: session?.jobReference)
        }
    }

    /// Fires when what is owed on a recording may have changed: one stopped, was prepared, sealed
    /// or deleted, or moved on with the office. Not the recorder's once-a-second size and time.
    var owedRecordingChanges: AnyPublisher<Void, Never> {
        var changes: [AnyPublisher<Void, Never>] = []
        if let recordings = jobRecordings {
            changes += [recordings.$status.map { _ in () }.eraseToAnyPublisher(),
                        recordings.$preparing.map { _ in () }.eraseToAnyPublisher(),
                        recordings.$deferredForBlur.map { _ in () }.eraseToAnyPublisher(),
                        recordings.$lastNote.map { _ in () }.eraseToAnyPublisher()]
        }
        if let sync = officeJobRecordings {
            changes.append(sync.$rows.map { _ in () }.eraseToAnyPublisher())
        }
        return Publishers.MergeMany(changes).eraseToAnyPublisher()
    }

    /// A recording the phone could not seal when it stopped is sealed once the pairing verifies
    /// again. Looked for every half minute while the office connection runs, and off the poll's
    /// own path: sealing transcribes the recording, and the office's other traffic — check-in,
    /// jobs, reports — must not wait for it.
    private func sealPendingRecordingsNowAndThen() {
        guard let recordings = jobRecordings,
              Date().timeIntervalSince(lastRecordingSealPass) >= 30 else { return }
        lastRecordingSealPass = Date()
        Task { @MainActor in await recordings.sealPending() }
    }
    private var lastRecordingSealPass = Date.distantPast

    /// The app has come to the front. A recording that was waiting to have faces blurred — the
    /// blur runs only in the foreground — is prepared now rather than at the next poll.
    func prepareWaitingRecordings() {
        guard let recordings = jobRecordings else { return }
        lastRecordingSealPass = Date()
        Task { @MainActor in await recordings.sealPending() }
    }

    /// Whether a recorded job may be sent to the office now: the network, power, the phone's
    /// standing with its organisation and office, medical mode, and what else is waiting.
    private func recordingSyncConditions() -> SyncEligibility.Conditions {
        let manager = OrgProfileManager.shared
        let pairing = JobRecordingSyncService.pairing(officeField.state)
        return SyncEligibility.Conditions(
            // A link the system calls expensive — mobile data or a personal hotspot — is treated
            // as mobile data. Nothing here lets a recording use it: there is no setting for the
            // technician to allow it yet, so it waits for Wi-Fi whatever the organisation says.
            network: !reachability.isOnline ? .none : (reachability.isExpensive ? .cellular : .wifi),
            cellularAllowedByUser: false,
            cellularForbiddenByOrganization: Config.organizationForbidsRecordingSyncOnCellular,
            isCharging: powerPolicy.phoneCharging(),
            batteryLevel: powerPolicy.phoneBatteryFraction(),
            powerDefersBulkTransfer: powerPolicy.posture.defersBulkTransfer,
            profileIsCurrent: JobRecordingSyncService.profileIsCurrent(manager),
            leaseIsCurrent: manager.evaluateLease()?.isInForce == true,
            bindingIsCurrent: pairing.bindingIsCurrent,
            medicalModeOn: Config.hipaaMode || MedicalEgressGuard.blocks(.jobRecordingOfficeSync),
            // The organisation's rule. Whether a bundle meets it is read from that bundle's own
            // signed manifest, where it is sent (`JobRecordingSyncService`).
            blurRequiredAndNotDone: Config.organizationRequiresBlurBeforeOfficeSync,
            // In reach by any route. A recording waits for Wi-Fi (`network` above), not for the
            // office's own network: from the technician's home it goes across the internet.
            officeIsReachable: pairing.officeIsReachable,
            // Through a relay the recording's manifest, timeline and transcript go and its video
            // waits for a connection straight to the office.
            officeIsThroughRelay: pairing.officeIsThroughRelay,
            // Job reports and receipts go first, except one that can't go at all: it would hold
            // every recording for as long as it is held itself.
            smallerItemsWaiting: syncEngine.hasWorkAheadOfRecordings)
    }

    /// The conditions when the app itself has gone: nothing may be sent.
    private static let noRecordingSync = SyncEligibility.Conditions(
        network: .none, isCharging: false, profileIsCurrent: false, leaseIsCurrent: false,
        bindingIsCurrent: false, officeIsReachable: false)

    /// Reads the office's receipts on the connection's poll and offers waiting records again.
    lazy var officeReportPump: OfficeReportPump? = {
        guard let reports = officeReports else { return nil }
        return OfficeReportPump(seams: .init(
            sweep: { (try? await reports.sweep()) ?? false },
            recordsWaiting: { [weak self] in (self?.offlineQueue.pendingCount ?? 0) > 0 },
            flush: { [weak self] in _ = await self?.syncEngine.flush() },
            settled: { reports.settledOperationIDs },
            forget: { [weak self] in self?.officeReportEvidence?.remove(operationIDs: $0) }))
    }()

    /// Alternative hands-free triggers (Additional Capabilities #5) — shake/acoustic/volume, all
    /// opt-in, each routing to the same entry point as the wake word.
    let alternativeTriggers = AlternativeTriggerService()
    let mediaTrigger = MediaTriggerService()
    /// What each temple tap does, resolved against the conversation state (Plan GJ).
    let templeTaps = TempleGestureDispatcher()
    /// A Bluetooth controller's buttons (Plan OF), wired in `AppState+ControllerInput.swift`.
    let controllerInput = ControllerInputService()
    /// The next utterance goes to the wearer's agent rather than the model (a temple tap assigned
    /// to "ask my agent"). One-shot; cleared when the conversation ends.
    var pendingAgentTurn = false
    /// Plan OD: the next question goes to the model with a still from the glasses camera ("talk
    /// about what I see"). Taken by the turn whose question is sent; cleared when the conversation
    /// ends, as `pendingAgentTurn` is.
    var talkAboutView = TalkAboutViewFlag()

    /// Pending item to show in the share sheet
    @Published var pendingShareItem: ShareItem?

    /// Spotlight/Siri content result awaiting presentation (Plan BQ P2 OpenIntent).
    @Published var pendingSiriContent: SiriContentLink?

    // OpenClaw + Realtime sessions
    /// Ends live sessions whose route medical local-only has just closed. Holds weak references
    /// only — it listens, it does not own.
    let egressCoordinator = MedicalEgressCoordinator()
    let openClawBridge = OpenClawBridge()

    /// The one place a conversation is retired, whichever way the wearer asked — the classifier's
    /// Tier-0 phrase route, the model calling `new_topic`, or the conversation UI's new-chat
    /// action. It owns the generation that makes the old context's late output stale.
    let conversationReset = ConversationResetCoordinator()

    private lazy var geminiLiveResetAdapter =
        RealtimeSessionResetAdapter(backend: .geminiLive, session: geminiLiveSession)
    private lazy var openAIRealtimeResetAdapter =
        RealtimeSessionResetAdapter(backend: .openAIRealtime, session: openAIRealtimeSession)
    private lazy var gatewayResetAdapter = GatewaySessionResetAdapter(gateway: openClawBridge)
    private lazy var bridgeResetAdapter = BridgeSessionResetAdapter(bridge: hermesBridge)
    private lazy var hermesAPIResetAdapter = ResponseChainResetAdapter(chain: hermesAgent)

    /// The live new-topic backstop on a finished wearer turn. The model's own `new_topic` call for
    /// the same words is absorbed by the coordinator (`requestLiveBackstopReset(turnGeneration:)`).
    private func applyLiveNewTopicBackstop(_ turn: LiveWearerTurn, interpreting: Bool) {
        guard LiveNewTopicBackstop.applies(turn, jobActive: FieldSessionService.shared.activeSession != nil,
                                           interpreting: interpreting) else { return }
        let generation = turn.resetGeneration ?? conversationReset.currentGeneration
        Task { @MainActor [weak self] in
            guard let self else { return }
            let report = await self.conversationReset.requestLiveBackstopReset(turnGeneration: generation)
            PrivacyLog.app(.liveNewTopicBackstop,
                           state: PrivacyToken(report == nil ? "absorbed" : "requested"))
        }
    }

    /// The backends that own this conversation's context *right now*, in reset order. Only live
    /// owners are listed: a gateway or bridge that is not currently part of the conversation has
    /// no context to retire, and listing it would let something the wearer isn't using veto their
    /// reset. `.phoneHistory` is the coordinator's own commit step and is not listed here.
    private func conversationResetPlan() -> [ConversationBackendID] {
        var plan: [ConversationBackendID] = []
        if geminiLiveSession.isActive { plan.append(.geminiLive) }
        if openAIRealtimeSession.isActive { plan.append(.openAIRealtime) }
        if Config.isOpenClawAgentActive { plan.append(.openClaw) }
        if hermesBridge.isEnabled, hermesBridge.status != .disconnected {
            plan.append(.hermes)
        } else if hermesAgent.isEnabled {
            // Plan JP: no socket to be "up" — the API server's conversation is the chain id this
            // phone holds, so whenever the kind is on it is part of the conversation.
            plan.append(.hermes)
        }
        return plan
    }

    private func conversationResetAdapter(for backend: ConversationBackendID)
        -> (any ConversationContextResetting)? {
        switch backend {
        case .phoneHistory: return nil
        case .geminiLive: return geminiLiveResetAdapter
        case .openAIRealtime: return openAIRealtimeResetAdapter
        case .openClaw: return gatewayResetAdapter
        case .hermes:
            return Config.hermesConnectionKind == .apiServer ? hermesAPIResetAdapter : bridgeResetAdapter
        }
    }

    /// Wire the guided job flow to speech, the model's context and the thread store (Plan FO P1),
    /// then let it pick up whatever a cold launch restored.
    ///
    /// The launch call repairs a defect on its way past: `ConversationStore.restoreActiveSession()`
    /// puts back the active thread's *id* and nothing else, so before this the first sentence after
    /// a relaunch carried on a conversation the model had never been shown. Resuming is two steps,
    /// here as everywhere else.
    /// The spoken send, and the queue it accumulates in (Plan FO P3b).
    ///
    /// Everything device-facing is a closure here for the same reason the guided flow's are: the
    /// partition between "goes now" and "waits for a thumb" is the whole design, and it is only
    /// worth anything if a test can prove that Mail never sends.
    /// Plan CT PR 4 — the departure's production seams: what the firm's content and records are on
    /// this phone, and the only route that delivers them unattended (its endpoint, through the
    /// offline queue's sync engine). An empty queue is not taken as delivery: `outstanding` counts
    /// work records the endpoint has not accepted, and delivery is only asked of it at all when an
    /// endpoint is configured, because without one the local sink marks records done.
    private func configureOrgDeparture() {
        OrgDepartureService.shared.seams = .init(
            now: { Date() },
            load: { OrgDepartureService.loadStored() },
            save: { OrgDepartureService.saveStored($0) },
            sessionIds: { since in
                FieldSessionService.shared.managedRecordIDs(since: since)
            },
            activeJobId: { FieldSessionService.shared.activeSession?.id },
            closeJobs: { [weak self] ids, reason in
                guard let self else { return }
                let sessions = FieldSessionService.shared
                let threads = ids.compactMap { sessions.departureThreadID(sessionId: $0) }
                for id in ids {
                    try sessions.closeManagedRecordForDeparture(id: id,
                        reason: "Organisational access was \(reason.rawValue). Automatically closed for handover; outstanding checks remain unverified.")
                }
                sessions.lockManagedRecords(ids: Set(ids))
                self.jobSends.queue.remove(sessionIDs: Set(ids))
                for thread in threads { self.conversationStore.deleteThread(thread) }
            },
            eraseContent: { [weak self] packId in
                guard let self else { return }
                self.clearWithdrawnJobContext()
                if let packId {
                    for manifest in VaultImporter.installedManifests()
                    where VaultImporter.installedPack(for: manifest.id)?.id == packId {
                        await VaultImporter.uninstall(id: manifest.id, documentStore: self.documentStore)
                    }
                    VaultRegistry.shared.reloadUserManifests()
                }
                self.upcomingJobs.removeAll()
                // The sites this phone remembered for the organisation's clients (Plan MD §4).
                ClientSiteLinkStore.shared.removeAll()
                // …and so does what the office said about the open job's units and site (Plan HU).
                FieldSessionService.shared.eraseOfficeSuppliedContext()
                // Team-learning candidates were filed for this organisation's supervisor (Plan FP).
                LearningCandidateStore.shared.removeAll()
                // …and so were the experience recordings, and their audio (Plan IM P1).
                ExperienceRecordingStore.shared.removeAll()
                // …and so were the approved entries and the corpus they answer from (Plan FP P2).
                LearningEntryStore.shared.removeAll()
                // …and so was the company's crew experience, delivered with its vaults (Plan NF).
                CompanyExperienceStore.shared.removeAll()
                LearningCorpus.clearAll(store: self.documentStore)
                // Attachments belong to the organisation's jobs, and go with them; so does what
                // the office said about them.
                self.officeJobAttachments?.removeAll()
                self.officeJobUpdates?.removeAll()
                self.officeDayRuns?.removeAll()
                StagedExportCoordinator.fieldSession.revokeAll()
                StagedExportCoordinator.report.revokeAll()
                // The turn records name the organisation's manuals and jobs.
                TurnTraceStore.shared.removeAll()
                // …and so do a developer retrieval run's results and staged vault folders.
                RetrievalPhoneRun.removeAll()
                // Consent to record was given for this organisation's office. Another asks again.
                Config.jobRecordingConsent = nil
            },
            // Plan LR: the company's own vaults go with the rest of the firm's content.
            eraseCompanyVaults: { [weak self] vaultIds in
                guard let self, !vaultIds.isEmpty else { return }
                for id in vaultIds where VaultImporter.installedManifest(id: id) != nil {
                    await VaultImporter.uninstall(id: id, documentStore: self.documentStore)
                }
                // Plan NF: each vault's crew experience goes with it.
                for id in vaultIds { CompanyExperienceStore.shared.remove(vaultId: id) }
                VaultRegistry.shared.reloadUserManifests()
                VaultRegistry.shared.resetCache()
            },
            // An office is somewhere records are delivered to, as an endpoint is.
            hasEndpoint: { Config.deliverySettings.hasEndpoint || AppState.officeIsReportDestination },
            flushEndpoint: { [weak self] in _ = await self?.syncEngine.flush() },
            outstanding: { [weak self] ids in
                guard let self else { return 0 }
                let ops = self.offlineQueue.all(limit: 500)
                // To an office, a record is owed until the office has everything its report
                // named: record accepted is delivered, and is not yet a reason to erase.
                // A recording the office has not acknowledged is owed too.
                return ids.reduce(0) { $0 + QueuedRecordRows.outstandingCount(in: ops, sessionId: $1) }
                    + CapturedManualOutbox.shared.unqueuedCount(sessionIDs:Set(ids))
                    + (self.officeReports?.notFullyAccepted(recordIDs: Set(ids).union(
                        CapturedManualOutbox.shared.captureIDs(sessionIDs:Set(ids)))) ?? 0)
                    + (self.officeJobRecordings?.unacknowledged(sessionIDs: Set(ids)) ?? 0)
            },
            eraseRecords: { [weak self] ids in
                guard let self else { return }
                let captureIDs = CapturedManualOutbox.shared.captureIDs(sessionIDs:Set(ids))
                // A job's recording goes with the job: out of the office's folder first, while
                // the phone still knows which bundles they are.
                self.officeJobRecordings?.withdrawForRemoval(sessionIDs: Set(ids))
                FieldSessionService.shared.deleteSessions(ids: Set(ids))
                self.jobSends.queue.removeAll()
                for op in self.offlineQueue.all(limit: 500) where ids.contains(op.sessionId) {
                    self.offlineQueue.delete(id: op.id)
                }
                // What this phone kept for the office about those records goes with them.
                for captureID in captureIDs {CapturedManualOutbox.shared.forget(captureID)}
                self.officeReports?.forget(recordIDs: Set(ids).union(captureIDs))
                self.officeReportEvidence?.removeAll()
                DeliverySettings.clearStored()
            })
        OrgDepartureService.shared.loadAtLaunch()
    }

    private func configureJobSends() {
        let manuals = CapturedManualOutbox.shared
        manuals.queue = offlineQueue;manuals.evidence = officeReportEvidence;manuals.reports = officeReports
        ManualCaptureService.shared.completed = { m in Task {try? await manuals.enqueue(m)} }
        CapturedManualCatalog.shared.onForget = {manuals.forget($0)}
        jobSends.connect(.init(
            speak: { [weak self] line in await self?.speechService.speak(line, source: .job, urgency: .low) },
            settings: { Config.deliverySettings },
            organisationRecipients: { Config.organizationReportRecipients },
            previousChannel: { sessionId in
                FieldSessionService.shared.lastDeliveryChannel(sessionId: sessionId)
            },
            buildRequest: { sessionId, channel, recipients, kind in
                let sessions = FieldSessionService.shared
                guard let session = sessions.history.first(where: { $0.id == sessionId })
                        ?? sessions.activeSession else { return nil }
                let name = VaultRegistry.shared.manifest(id: session.vaultId)?.name ?? session.vaultId
                let record = WorkRecord(session: session, vaultName: name,
                                        usage: sessions.jobUsage(sessionId: session.id))
                switch kind {
                case .addendum:
                    guard let attachment = sessions.addendumAttachment(sessionId: sessionId) else {
                        return nil
                    }
                    return DeliveryRequest.make(record: record, channel: channel,
                                                recipients: recipients,
                                                attachments: [attachment])
                case .report:
                    let delivery = sessions.reportDelivery(
                        for: channel,
                        canSendAttachments: channel == .messages
                            ? ReportComposerAvailability.messagesCanAttach : true,
                        sessionId: sessionId,
                        recipients: recipients)
                    return DeliveryRequest.make(record: record, channel: channel,
                                                recipients: recipients,
                                                attachments: delivery.attachments,
                                                clipPlan: delivery.clipPlan,
                                                clipItems: delivery.clipItems,
                                                transcript: delivery.transcript)
                }
            },
            deliverImmediately: { [weak self] request in
                guard let self else { return .handedOff }
                // The existing store-and-forward route, unchanged: the record goes into the
                // durable queue and the endpoint sink delivers it. "Sent" is what the queue says.
                if let op = request.payload.queuedOp() { self.offlineQueue.enqueue(op) }
                self.queueWorkizReport(request)
                await self.syncEngine.flush()
                let stillQueued = QueuedRecordRows.outstandingCount(
                    in: self.offlineQueue.all(limit: 200), sessionId: request.sessionId) > 0
                return stillQueued ? .handedOff : .sent
            },
            presentComposer: { [weak self] request in self?.presentDelivery(request) },
            notify: { count in JobSendNotifications.post(stagedCount: count) },
            log: { kind, sessionId, payload in
                FieldSessionService.shared.logDebrief(kind, sessionId: sessionId, payload: payload)
            },
            buildHandover: { draft in ExpertHandoverService.shared.request(for: draft) },
            presentHandover: { [weak self] request in
                // The handover sheet is closing as this is called; a composer presented over a
                // dismissing sheet is dropped, so it waits for the sheet to go.
                Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 700_000_000)
                    self?.presentDelivery(request)
                }
            }))
        // A handover to an expert (Plan KM P1): blurred by the app's own filter, the conversation
        // read from the job's thread when the store is open, and staged on the same service.
        let handovers = ExpertHandoverService.shared
        handovers.filter = privacyFilter
        handovers.conversation = { [weak self] session in
            let thread = self.flatMap { state in
                state.conversationStore.isLocked ? nil
                    : session.conversationThreadId.flatMap { id in state.conversationStore.threads.first { $0.id == id } }
            }
            return JobTranscriptExport.job(
                session: session, vaultName: session.vaultId, thread: thread,
                events: SessionLogger.readEvents(at: FieldSessionService.shared.sessionDirectory(sessionId: session.id)),
                sharesThread: JobTranscriptExport.sharesThread(session, among: FieldSessionService.shared.history)).lines
        }
        EscalationCoordinator.shared.sends = jobSends
        // A tap on that notification lands on the Jobs list, where the send card is (Plan HC). The
        // router answers only `didReceive`, so every other notification behaves exactly as it did.
        jobSendNotificationRouter = JobSendNotificationRouter { [weak self] tab in
            if tab == .job { self?.openJobs(.list) } else { self?.requestedTab = tab }
        }
        jobSendNotificationRouter?.openPreparedCard = { [weak self] id in self?.openPreparedCard(id) }
        jobSendNotificationRouter?.openStagedCard = { [weak self] id in self?.openStagedCard(id) }
        // Plan LE §5: a tap on the check-in's notification opens My Day and runs it if still owed.
        jobSendNotificationRouter?.openCheckIn = { [weak self] dayKey in self?.openCheckInFromNotification(dayKey: dayKey) }
        // Plan PS P0: a tap on the morning briefing's opens My Day and says it.
        jobSendNotificationRouter?.openMorningBriefing = { [weak self] dayKey in
            self?.openMorningBriefingFromNotification(dayKey: dayKey)
        }
        // Plan NH: a tap on the allowance's notification opens the subscription sheet.
        jobSendNotificationRouter?.openSubscription = { [weak self] in self?.subscriptionSheetPresented = true }
        // Plan MY §6: a tap on the weekly count reminder opens the stock screen's count sheet.
        jobSendNotificationRouter?.openJobList = { [weak self] request in self?.openJobs(request) }
        // Plan OK P2: a tap on a trip reminder opens its tour.
        jobSendNotificationRouter?.openTour = { [weak self] id in self?.bookingReminders.openTour(id: id) }
        UNUserNotificationCenter.current().delegate = jobSendNotificationRouter
        if let router = jobSendNotificationRouter {
            // On the next turn: a tap that launched the app opens its screen once there is an app to open.
            Task { @MainActor in LaunchNotificationDelegate.shared.handOver(to: router) }
        }
        // Plan LM P2: the app's notification buttons, registered once, beside the one delegate that
        // routes their presses.
        NotificationActionCatalog.register()
        // Plan LM P4: the Developer panel's test notification records its presses here.
        NotificationButtonTest.registerHandler()
        registerAgentApprovalHandler()
    }

    private func configureGuidedJobFlow() {
        FieldSessionService.shared.onAccessClosed = { [weak self] ended in
            guard let self else { return }
            let manager = OrgProfileManager.shared
            let retainedIDs = FieldSessionService.shared.lockedManagedRecordIDs
                .union(OrgDepartureService.loadStored()?.sessionIds ?? [])
            let withdrawing = OrgDepartureService.ownsManagedRecord(id: ended.id,
                startedAt: ended.startedAt,
                enrolledAt: manager.contentLocked ? manager.record?.enrolledAt : nil,
                retainedIDs: retainedIDs)
            if withdrawing { self.removeLockedOrganisationConversations() }
            self.guidedJobFlow.didCloseForAccessLoss(ended, withdrawingConversation: withdrawing)
            self.clearWithdrawnJobContext()
            if Config.deliverySettings.hasEndpoint || AppState.officeIsReportDestination {
                Task { _ = await self.syncEngine.flush() }
            }
        }
        let entitlementToken = StoreKitService.shared.$hasCheckedEntitlements
            .receive(on: RunLoop.main)
            .sink { checked in
                if checked {
                    FieldSessionService.shared.reconcileAccess()
                    // A phone with only an expired code is Solo if its owner bought Field Assist.
                    JobVaults.shared.recordKeptFallback(purchasesRead: true)
                }
            }
        cancellables.append(entitlementToken)
        let organisationLockToken = OrgProfileManager.shared.$contentLocked
            .receive(on: RunLoop.main)
            .sink { [weak self] locked in
                guard let self else { return }
                if locked {
                    self.removeLockedOrganisationConversations()
                    self.clearWithdrawnJobContext()
                } else {
                    FieldSessionService.shared.restoreRecordsAfterRenewal()
                }
            }
        cancellables.append(organisationLockToken)
        if OrgProfileManager.shared.contentLocked { removeLockedOrganisationConversations() }
        guidedJobFlow.connect(.init(
            speak: { [weak self] line in await self?.speechService.speak(line, source: .job, urgency: .low) },
            loadHistory: { [weak self] history in self?.llmService.loadConversationHistory(history) },
            clearHistory: { [weak self] in self?.llmService.clearHistory() },
            threadMode: { [weak self] in self?.currentMode.rawValue ?? AppMode.direct.rawValue },
            personaId: { [weak self] in self?.activePersona?.id },
            // Plan LU §3: a private turn binds, starts and ends no thread.
            persistenceEnabled: { [weak self] in
                self?.persistsConversation ?? Config.conversationPersistenceEnabled
            },
            privateEvent: { [weak self] event in self?.notePrivateEvent(event) },
            // The debrief's summary is the one thing in the guided flow a model produces, and it
            // goes through the same structured-completion path Study Mode and the memory loop use.
            summarise: { [weak self] system, text, schema in
                guard let self else { return nil }
                return await self.llmService.completeStructured(systemPrompt: system,
                                                                userText: text, jsonSchema: schema)
            },
            provenance: { AIProvenance.forActiveModel(promptSources: DebriefContract.promptSources) },
            // Plan MM P4 — the parts question at a voice close: the app asks, the person answers.
            partsQuestion: { [weak self] id in self?.stockParts.question(for: .job(id)) },
            answerParts: { [weak self] id, confirmation in
                guard let self else { return "" }
                guard let confirmation else {
                    return "Kept on the job, not sent to \(self.stockParts.system). They can be sent from the job later."
                }
                let number = FieldSessionService.shared.activeSession?.jobReference
                return self.stockParts.confirm(.job(id), by: confirmation, jobNumber: number).sentence
            },
            settlePartsAtClose: { [weak self] id in self?.stockParts.settleAtClose(sessionID: id) },
            prepareReport: { [weak self] id in self?.prepareClosedJobReport(id) ?? "" }))
        // Plan FO P3b — Direct mode's system prompt carries the debrief block while one runs.
        LLMService.debriefContext = { [weak self] in self?.guidedJobFlow.debriefBlock() }
        // Plan FY F3 — the device the identity line names. `isConnected` is the glasses link this
        // state already tracks. No turn is marked as coming from the watch (its "ask" starts the
        // phone's own listening), so there is no watch-only signal to pass yet.
        LLMService.deviceInUse = { [weak self] in
            AssistantIdentity.Device(glassesConnected: self?.isConnected ?? false, watchOnly: false)
        }
        // Plan KK P3 — the conversation timeline goes into cloud requests from the active thread.
        llmService.timelineThreadSource = { [weak self] in self?.timelineRequestThread() }
        guidedJobFlow.restoreOnLaunch()
        // Plan MM P4: built at launch, so a part noted by voice reaches its job's record at once.
        _ = stockParts
        configureJobSends()
        guidedJobFlow.connectUpcoming(upcomingJobs)
        // The organisation's key and its rule are CT stand-ins read at the moment a file is
        // opened, so a profile applied mid-session governs the next file.
        jobFiles.connect(.init(
            store: { [weak self] in self?.upcomingJobs },
            policy: { JobFileImportPolicy.current() },
            organisationKey: { Config.organizationJobSigningKey },
            organisationName: { Config.organizationDisplayName },
            fieldAssistActive: { Config.fieldAssistActive },
            startedJobFiles: { FieldSessionService.shared.history.compactMap(\.jobFile) },
            speak: { [weak self] line in
                Task { await self?.speechService.speak(line, source: .job) }
            }))
        tourFiles.connect(.live(store: documentStore, conversations: conversationStore, calendar: eventKitStore) { [weak self] plan, id in
            self?.setTour(plan, forPersonaId: id)
        })
        // The blur the phone-sourced evidence goes through. Wired here rather than constructed
        // with the service, because `privacyFilter` is built alongside it and a filter that is
        // merely absent would fail every attachment closed.
        jobPhotoEvidence.connect(.init(
            sessions: { FieldSessionService.shared },
            filter: { [weak self] in self?.privacyFilter },
            filterEnabled: { Config.privacyFilterEnabled }))
        // Clips need no filter of their own: they are recorded off the relay, where the blur has
        // already run once for every camera-rate consumer. What they need is an honest answer to
        // "is the camera producing pictures right now", so a refusal is spoken rather than a black
        // clip recorded (Plan FO P2b).
        jobClips.connect(.init(
            sessions: { FieldSessionService.shared },
            readiness: { [weak self] in self?.cameraService.readinessNow },
            filterEnabled: { Config.privacyFilterEnabled },
            // Plan GB P4: a clip brings the stream up itself, like the preview and the record
            // button do, and waits within FD's cold-start window for pictures.
            ensureStream: { [weak self] in
                guard let self else { return .claimFailed }
                do {
                    try await self.cameraService.claimStream(for: .jobClip)
                } catch {
                    return .claimFailed
                }
                return await ClipStreamWarmup.waitForFreshEvidence(
                    readiness: { [weak self] in self?.cameraService.readinessNow })
            },
            releaseStream: { [weak self] in
                await self?.cameraService.releaseStream(for: .jobClip)
            }))
        jobClips.onFinished = { [weak self] finished in
            guard let self, let finished else { return }
            self.addDebugEvent("Job clip saved (\(Int(finished.duration.rounded()))s).")
            Task { await self.speechService.speak(finished.spoken, source: .job) }
        }
    }

    private func clearWithdrawnJobContext() {
        spokenTurnGate.invalidate()
        bargeInReplacementTask?.cancel()
        bargeInReplacementTask = nil
        wakeWordService.cancelInterruption()
        heldUtterance = nil
        currentLLMTask?.cancel()
        currentLLMTask = nil
        speechService.stopSpeaking()
        llmService.clearHistory()
        previousTurnUtterance = ""
        liveActivator.stop(currentMode, source: .appUI)
        manualFigureRequest = nil
        vaultFileRequest = nil
        deliveryComposerRequest = nil
        closedJobReportReview = nil
        approvedClosedJobReport = nil
        streamingTurn = nil
        pendingTranscript = nil
        transcriptionService.stopRecording()
        isProcessing = false
        isListening = false
        inConversation = false
        lastResponse = ""
        ShowSourceCenter.shared.clearForAccessLoss()
        // Plan KV: a page from a withdrawn vault leaves the lens too, and nothing drawn from it is kept.
        lensPage.forget()
    }

    private func removeLockedOrganisationConversations() {
        let sessions = FieldSessionService.shared
        var ids = sessions.lockedManagedRecordIDs
        if let record = OrgProfileManager.shared.record {
            ids.formUnion(sessions.managedRecordIDs(since: record.enrolledAt))
        }
        for id in ids {
            if let thread = sessions.departureThreadID(sessionId: id) { conversationStore.deleteThread(thread) }
        }
        jobSends.queue.remove(sessionIDs: ids)
    }

    /// Give both live backends the same guided-job seam (Plan FO P3a).
    ///
    /// Everything device-facing is a closure, so the bridge itself is exercised headlessly and
    /// what is proved here is only the wiring. The two sets differ in exactly one place — which
    /// session's identity and injection path they read — which is the point: a job's state cannot
    /// depend on which provider happened to answer.
    private func configureLiveJobBridges() {
        let sessions = { FieldSessionService.shared }
        geminiLiveSession.jobBridge.connect(.init(
            activeSession: { sessions().activeSession },
            generation: { [weak self] in self?.geminiLiveSession.sessionIdentity ?? 0 },
            canInject: { [weak self] in (self?.geminiLiveSession.canInject ?? false) && (self?.geminiLiveSession.supportsContextUpdates ?? false) },
            isBusy: { [weak self] in self?.geminiLiveSession.isBusyForInjection ?? true },
            injectText: { [weak self] text in
                self?.geminiLiveSession.injectText(text, completeTurn: false)
            },
            updateContext: { [weak self] text, key in
                self?.geminiLiveSession.updateAppContext(text, key: key)
            },
            consumeUtterance: { [weak self] text in
                await self?.guidedJobFlow.handleUtterance(text) ?? false
            },
            speakPendingQuestion: { [weak self] in
                await self?.guidedJobFlow.speakPendingQuestionIfDue()
            },
            recordTurn: { text, sourceID in
                sessions().recordConversationTurn(text, sourceID: sourceID)
            },
            debriefBlock: { [weak self] in self?.guidedJobFlow.debriefBlock() }))
        openAIRealtimeSession.jobBridge.connect(.init(
            activeSession: { sessions().activeSession },
            generation: { [weak self] in self?.openAIRealtimeSession.sessionIdentity ?? 0 },
            canInject: { [weak self] in (self?.openAIRealtimeSession.canInject ?? false) && (self?.openAIRealtimeSession.supportsContextUpdates ?? false) },
            isBusy: { [weak self] in self?.openAIRealtimeSession.isBusyForInjection ?? true },
            injectText: { [weak self] text in
                self?.openAIRealtimeSession.injectText(text, completeTurn: false)
            },
            updateContext: { [weak self] text, key in
                self?.openAIRealtimeSession.updateAppContext(text, key: key)
            },
            consumeUtterance: { [weak self] text in
                await self?.guidedJobFlow.handleUtterance(text) ?? false
            },
            speakPendingQuestion: { [weak self] in
                await self?.guidedJobFlow.speakPendingQuestionIfDue()
            },
            recordTurn: { text, sourceID in
                sessions().recordConversationTurn(text, sourceID: sourceID)
            },
            debriefBlock: { [weak self] in self?.guidedJobFlow.debriefBlock() }))
    }

    /// Wire the coordinator to the services that own context. Done once, in `init`, so all three
    /// entry points share one state machine and one generation.
    private func configureConversationReset() {
        conversationReset.configure(.init(
            plan: { [weak self] in self?.conversationResetPlan() ?? [] },
            adapter: { [weak self] backend in self?.conversationResetAdapter(for: backend) },
            awaitTurnBoundary: { [weak self] in
                guard let self else { return }
                // A tool result still owed to the model goes out before anything is retired.
                await ConversationTurnBoundary.wait { self.llmService.isTurnInFlight }
                // Plan LU §8: a reset ends a private conversation first, so what it retires and
                // starts afresh is the stored conversation. Said by the reset's own line.
                self.notePrivateEvent(.conversationReset, announce: false)
            },
            clearLocalHistory: { [weak self] in
                self?.llmService.requestHistoryClear()
                // Plan MG §3: the lens forgets the conversation that ended.
                self?.hudAnswerCard.conversationEnded()
            },
            startSavedThread: { [weak self] in
                guard let self, self.persistsConversation else { return }
                self.conversationStore.startThread(mode: self.currentMode.rawValue,
                                                   personaId: self.activePersona?.id)
            },
            stopSpeech: { [weak self] in self?.speechService.stopSpeaking() },
            announce: { [weak self] report in
                guard let self else { return }
                let line = ConversationResetCopy.confirmation(for: report)
                self.lastResponse = line
                // On the failure path the old thread records why nothing changed. On the success
                // path the new thread is left empty — the wearer asked for a blank slate.
                if self.persistsConversation, !report.didRetireLocalContext {
                    self.conversationStore.appendMessage(role: "assistant", content: line)
                }
                await self.speechService.speak(line, source: .acknowledgement)
            },
            record: { report in
                for outcome in report.outcomes {
                    PrivacyLog.app(.conversationCleared,
                                   detail: PrivacyToken(outcome.backend.rawValue),
                                   state: PrivacyToken(outcome.logToken),
                                   count: Int(report.generation),
                                   success: outcome.crossedBoundary)
                }
            }))
    }
    let openClawEventClient = OpenClawEventClient()
    /// The event client's connection and pairing state, for the gateway settings (Plan AR).
    @Published private(set) var gatewayPairing = GatewayPairingSnapshot()
    /// Remote invoke (Plan BH): gateway-initiated device commands, deny-by-default.
    lazy var remoteInvoke: RemoteInvokeService = makeRemoteInvokeService()
    let geminiLiveSession = GeminiLiveSessionManager()
    let openAIRealtimeSession = OpenAIRealtimeSessionManager()

    /// Plan HY P1 — the wearer typed, or touched a live control: activity the live session's own
    /// events cannot see. A no-op on a manager with no session running.
    func noteLiveSessionActivity() {
        geminiLiveSession.noteWearerActivity()
        openAIRealtimeSession.noteWearerActivity()
    }

    /// Plan HY P0 — the handover block the last mode switch left on a manager, and which manager.
    /// Kept so the *next* switch can tell its own unconsumed seed from the offline handoff's (which
    /// writes the same slot just before asking for the live mode back) and drop only the former.
    /// In memory only.
    var modeSwitchSeed: (mode: AppMode, block: String)?

    /// The live session that can put content in front of its model right now, or nil outside live
    /// modes (Plan CB). Resolved per call — never cache the session managers' conformances, they
    /// are per-session state behind long-lived objects.
    var activeLiveInjector: LiveSessionInjecting? {
        switch currentMode {
        case .geminiLive: return geminiLiveSession.canInject ? geminiLiveSession : nil
        case .openaiRealtime, .openaiCompatibleRealtime: return openAIRealtimeSession.canInject ? openAIRealtimeSession : nil
        default: return nil
        }
    }
    // Native tool system
    let nativeToolRegistry: NativeToolRegistry
    let nativeToolRouter: NativeToolRouter
    var myDayService: MyDayService { nativeToolRegistry.myDayService }

    /// Every My Day source a refresh reads has had its permission answered, so a refresh nobody
    /// asked for — a scheduled briefing, the watch's Today (Plan KS) — cannot put a sheet up.
    var myDaySourceAccessReady: Bool {
        let included = MyDaySourceSelection.current
        return (!included.calendar || eventKitStore.calendarAuthorizationIsResolved)
            && (!included.reminders || eventKitStore.remindersAuthorizationIsResolved)
    }
    /// Installed skill packs (Plan BX). Actions merge into the registry below; re-merge after any
    /// install/remove/enable change via `refreshSkillPackTools()`.
    let skillPackStore: SkillPackStore
    /// QR/LAN sideload path (Plan BX P3) — fetch + preview + human-confirmed install.
    let skillPackSideload: SkillPackSideloadService
    /// Installed recipe add-ons (Plan GF). Skills merge into the registry via `refreshAddOnTools()`.
    let addOnStore: AddOnStore
    /// The add-on link, file and edit sheets (Plan GF P2) — nothing installs without the sheet.
    let addOnInstall: AddOnInstallService
    /// Runs add-on skills for the model; wired once the app's stores exist.
    private(set) var addOnRunService: AddOnRunService?
    /// Add-ons the assistant built and tested, waiting for the wearer's approval on the sheet.
    let addOnDrafts = AddOnDraftStore()
    /// "Build yourself a skill for that" (`build_addon`); wired with the add-ons.
    private(set) var addOnAuthoring: AddOnAuthoringService?

    /// Receiving a vault from a publisher's link or QR code (Plan FS PR2). This instance serves
    /// the `openglasses://vault?src=…` route — the one a code scanned with the phone's own Camera
    /// app opens. Custom Vaults holds its own, so a sheet opened there and a link arriving from
    /// outside never share a half-finished review.
    let vaultLink: VaultLinkService = {
        let metered: () -> Bool = { AppStateProvider.shared?.reachability.isExpensive ?? false }
        #if DEBUG
        // A UI-test launch may hand it a fixture archive instead of a network response; nothing
        // else about the pipeline changes, and none of that seam is in a Release build.
        if let seeded = UITestSupport.vaultLinkService(isOnCellular: metered) { return seeded }
        #endif
        return VaultLinkService(isOnCellular: metered)
    }()

    /// An organisation profile arriving by link (Plan CT PR 2). The profile itself, once applied,
    /// lives in `OrgProfileManager.shared` and `PolicyEnvelope`.
    lazy var orgEnrolment = OrgEnrolmentService(
        manager: OrgProfileManager.shared,
        modelDidChange: { [weak self] in self?.llmService.refreshActiveModel() })

    /// The profile a company's MDM delivers in Managed App Configuration (Plan ND P3).
    lazy var managedConfigEnrolment: ManagedConfigEnrolment = {
        var seams = ManagedConfigEnrolment.Seams()
        seams.modelDidChange = { [weak self] in self?.llmService.refreshActiveModel() }
        return ManagedConfigEnrolment(manager: OrgProfileManager.shared, seams: seams)
    }()

    /// Joining an Avenkin office by scanning its code (Contracts/commissioning.md). What it applies
    /// lives in `OrgProfileManager.shared` and the office approval stores, as for a setup file.
    lazy var officeCommissioning: OfficeCommissioningService = {
        var seams = OfficeCommissioningService.Seams()
        seams.modelDidChange = { [weak self] in self?.llmService.refreshActiveModel() }
        #if AVENKIN_OFFICE_TRANSPORT
        // The field connection owns the engine once the phone is paired, and keeps it running.
        seams.connectOffice = { [weak self] _ in
            guard let self else { return }
            try await self.officeField.restart()
        }
        #endif
        return OfficeCommissioningService(manager: OrgProfileManager.shared, seams: seams)
    }()

    /// A paired phone's connection to its office while the app is open. Without the office
    /// transport in the build it never runs and shows nothing.
    lazy var officeField: OfficeFieldConnection = {
        var seams = OfficeFieldConnection.Seams()
        seams.takeIn = { [weak self] in
            // Check-in first: a phone the office has removed takes in nothing else.
            if let checkIn = self?.officeCheckIn, (try? await checkIn.sweep()) == .removed { return }
            try? await self?.officeJobs?.sweep()
            try? await self?.officeJobUpdates?.sweep()
            try? await self?.officeDayRuns?.sweep()
            try? await self?.officeManuals?.sweep()
            await self?.officeReportPump?.tick()
            // Reports and receipts first; a recording is large and never urgent.
            self?.sealPendingRecordingsNowAndThen()
            try? await self?.officeJobRecordings?.sweep()
        }
        return OfficeFieldConnection(seams: seams)
    }()

    /// Check-in, renewal and removal over the managed connection: what keeps a phone that joined
    /// an office by its code joined, and ends it when the office says so. Nil in a build without
    /// the office transport.
    lazy var officeCheckIn: OfficeCheckInService? = {
        guard let transport = OfficeManagedFolderMobilecoreTransport.makeIfAvailable() else { return nil }
        var seams = OfficeCheckInService.Seams.app(transport: transport)
        seams.bindingChanged = { [weak self] in self?.officeField.approvalChanged() }
        return OfficeCheckInService(seams: seams)
    }()

    /// Jobs the office has sent over the managed connection, taken to the job review. Nil in a
    /// build without the office transport.
    lazy var officeJobs: OfficeManagedJobIntake? = {
        guard let transport = OfficeManagedFolderMobilecoreTransport.makeIfAvailable() else { return nil }
        let intake = OfficeManagedJobIntake(seams: .app(transport: transport, jobFiles: jobFiles))
        cancellables.append(jobFiles.$stage.sink { [weak intake] in intake?.reviewStageChanged($0) })
        return intake
    }()

    /// A code read by the in-app scanner: an office's code joins that office; anything else is an
    /// organisation enrolment code, as before.
    func openScannedOrganisationCode(_ code: String) {
        if OfficeCommissioning.isCommissioningCode(code) {
            officeCommissioning.start(qrText: code)
        } else {
            orgEnrolment.openScanned(code)
        }
    }

    /// Human-in-the-loop confirmation for high-impact / irreversible tool calls (prompt-injection backstop).
    let toolConfirmationCoordinator = ToolConfirmationCoordinator()

    /// Plan CU P1 — the turn-latency ring buffer, surfaced for the Developer panel to observe.
    /// `TurnRecorder` owns it and writes it from the turn path; nothing on this state does.
    let turnLedger = TurnLedger.shared

    // Tier 1 services
    let conversationStore = ConversationStore()

    /// Plan KK P2: the conversation timeline's summary pass, run after each accepted reply
    /// (`startTimelinePass`). Its calls go through `completeTimelineSummary`, which never touches
    /// the live conversation history.
    lazy var timelineSummaryPass = TimelineSummaryPass(
        store: conversationStore,
        summarise: { [weak self] request in
            guard let self else { throw TimelineSummaryError.unavailable }
            return try await self.llmService.completeTimelineSummary(request)
        })

    /// Plan LQ: the note of each finished conversation, written after it is left
    /// (`conversationStore.onThreadLeft`) and, for the ones missed, when the app comes to the
    /// foreground. Its calls go through the stateless structured-completion path, so they never
    /// touch the live conversation history.
    lazy var conversationDigestPass = ConversationDigestPass(
        store: conversationStore,
        summarise: { [weak self] request in
            guard let self else { throw ConversationDigestError.unavailable }
            let answer: [String: Any]?
            do {
                answer = try await self.llmService.completeStructuredThrowingBackgrounded(
                    systemPrompt: request.system, userText: request.user,
                    jsonSchema: ConversationDigestInput.jsonSchema,
                    toolName: ConversationDigestInput.toolName, maxTokens: request.maxTokens)
            } catch LocalLLMError.backgrounded {
                // The app went to the background under an on-device model: a deferral, not a
                // failure, so the thread is not backed off.
                throw ConversationDigestError.backgrounded
            }
            guard let object = answer else { throw ConversationDigestError.unavailable }
            return ConversationDigestCompletion(draft: ConversationDigestDraft(object: object),
                                                finishedNormally: true)
        },
        isUntrustedTool: { [weak self] name in
            PromptInjectionPolicy.isUntrustedOutput(
                toolName: name, isKnownNativeTool: self?.nativeToolRegistry.isKnownNativeTool(named: name) == true)
        })

    /// The guided job flow (Plan FO P1): one conversation per job, the job-number question the app
    /// asks itself, and the held re-scope when a different machine turns up.
    ///
    /// Also the **only** thing allowed to start, switch or end a saved thread while a job is
    /// running — the conversation page header, CarPlay, the watch and the disconnect path all go
    /// through it, because a binding that only covered the end of a voice turn was a binding a
    /// CarPlay tap could break.
    let guidedJobFlow: GuidedJobFlow
    /// Reports and addenda asked for by voice, and the ones waiting for a thumb (Plan FO P3b).
    let jobSends: JobSendService
    /// Jobs ahead of the technician — typed, spoken, or opened from a job file (Plan FO P3c).
    let upcomingJobs = UpcomingJobStore()
    /// A job file handed to the app, while it is being reviewed (Plan FO P3c). Nothing reaches
    /// `upcomingJobs` without the technician's tap on its sheet.
    let jobFiles = JobFileService()
    /// A tour somebody sent, while it is being reviewed (Plan OG P1). Nothing is kept without the
    /// button on its sheet.
    let tourFiles = TourFileService()
    /// A boarding pass or booking email handed to the app, while its tour is chosen and it is
    /// reviewed (Plan OK P1). Nothing is kept without the button on its sheet.
    let bookingFiles = BookingFileService()
    /// "Record experience" on the phone and in the car (Plan IM P1). Its seams are in
    /// `AppState+ExperienceRecorder.swift`.
    lazy var experienceRecorder: ExperienceRecorder = makeExperienceRecorder()
    /// The lens cue last raised for an outstanding job question (Plan FO P3a). Held so the same
    /// question is not flashed again every time anything else about the session moves.
    private var lastJobQuestionCue: JobQuestionHUDCue.Cue?

    /// Where a picture the *phone* took — or one picked out of its library — becomes job evidence
    /// (Plan FO P2a). It is its own service because it is its own privacy chokepoint: those pixels
    /// never pass `CameraService`, so nothing else would have filtered them.
    let jobPhotoEvidence = JobPhotoEvidenceService()

    /// Clips recorded as job evidence (Plan FO P2b). Owned here because the frames come off
    /// `outboundFrames` — the one publisher an outbound consumer may read — and handing that out
    /// is `AppState`'s job rather than a tool's or a view's.
    let jobClips = JobClipRecorder()

    /// Instant Replay: the rolling buffer of what the glasses camera already showed, fed off
    /// `outboundFrames` only, and only while the camera already streams for something else
    /// (`OutboundFrameConsumer.instantReplayBuffer`). Wired in `connectInstantReplay()`.
    let instantReplay = ReplayBufferService()
    /// The buffer's observers: the stream, the power posture, and its own state for the Live
    /// Activity.
    var instantReplayObservers: [AnyCancellable] = []

    /// A tab one surface has asked the root tab bar to show, cleared by `MainView` once it has.
    ///
    /// The selection is `MainView`'s own scene state and stays that way — this is a request, not a
    /// second copy of it, so nothing else can be left holding a stale idea of which tab is up.
    @Published var requestedTab: MainTab?

    /// A settings category another surface asked to open — the Modes tab's Field Assist row, so far
    /// (Plan HB). `MainView` switches to Settings; `SettingsView` pushes the category (through the
    /// same lock wrapper as its hub row, and never past the Lock Settings cover) and clears it.
    @Published var requestedSettingsCategory: SettingsCategoryID?

    /// The job-day card's facts (Plan HB). Held here rather than by the card, because the card yields
    /// its place to every turn and the full-screen day view it opens must not go with it.
    lazy var jobDayFeed: JobDayFeed = {
        let feed = JobDayFeed(sessions: FieldSessionService.shared, flow: guidedJobFlow,
                              upcoming: upcomingJobs, sends: jobSends, myDay: myDayService,
                              // A recording not yet with the office is still to do (Plan HE).
                              recordings: { [weak self] in self?.owedRecordings() ?? [] },
                              recordingChanges: owedRecordingChanges)
        // The job day moved: the My Day cards re-join against it (Plan KT P1).
        feed.onCardFactsChanged = { [weak self] in self?.myDayService.rejoinCards() }
        return feed
    }()

    /// Open one settings category, from wherever the wearer is.
    func openSettings(_ category: SettingsCategoryID) {
        requestedSettingsCategory = category
        requestedTab = .settings
    }

    /// The Voice tab should open the live preview when it next appears. Consumed and cleared by
    /// `VoiceTab`, which owns the full-screen cover.
    @Published var livePreviewRequested = false

    /// Show the live preview, from wherever the wearer is.
    func openLivePreview() {
        livePreviewRequested = true
        requestedTab = .voice
    }

    /// A saved conversation the Chat tab should open when it next appears. Consumed and cleared by
    /// `ChatListView`, which is the only thing that knows how to push onto its own stack.
    ///
    /// **Never a way to change which thread is active.** Whatever sets this has already gone
    /// through `GuidedJobFlow` — the id *and* the history — and all that is left is putting the
    /// screen in front of the wearer.
    @Published var chatThreadToOpen: String?

    /// Show a conversation in the Chat tab. The two halves are set together so the tab cannot
    /// arrive before the thread it was asked for.
    func openChatThread(_ threadId: String) {
        chatThreadToOpen = threadId
        requestedTab = .chat
    }

    /// A place in the Jobs tab it should show when it next appears (Plan HC) — the list, the open
    /// job, the start page, or one job. Consumed and cleared by the tab, which decides against what
    /// is on the phone at that moment where it lands (`JobListRouting`).
    @Published var jobListRequest: JobListRequest?

    /// The stock screen should open its weekly count sheet when it next shows (Plan MY §6): set by
    /// the Jobs tab when the reminder's request lands, consumed and cleared by the screen, which
    /// decides against the list in front of it (`StockCountOpening`). Held here rather than in the
    /// screen, so a tap that launched the app is still waiting when the screen first appears.
    @Published var stockCountRequested = false

    /// Show the Jobs tab at `request`. Every surface that sends the wearer to a job comes through
    /// here, so a job's page is always pushed over the list and Back always returns to it.
    func openJobs(_ request: JobListRequest) {
        jobListRequest = request
        requestedTab = .job
    }

    /// DK: owns the disposable, lock-scoped in-memory conversation recall projection.
    let conversationRecallCoordinator = ConversationRecallCoordinator()
    let userMemory = SemanticMemoryStore()

    /// Readable memory (Plan GG): the Memory screen and the `my_memory` tool read and change facts
    /// through this, so a forget made either way reaches every store the same way.
    lazy var memoryFacts: MemoryFactServices = {
        var erasure = SubjectErasureCoordinator.Stores()
        erasure.stagedExports = StagedExportCoordinator.allFamilies
        erasure.brain = BrainStore.shared
        erasure.semanticMemory = userMemory
        erasure.objectMemory = ObjectMemoryStore.shared
        erasure.agentDocuments = agentDocs
        erasure.conversations = conversationStore
        erasure.offlineQueue = offlineQueue
        erasure.capturedManuals = CapturedManualStore.shared
        erasure.capturedManualDeliveryErasure = {CapturedManualOutbox.shared.forget($0)}
        erasure.learningCandidates = LearningCandidateStore.shared
        erasure.experienceRecordings = ExperienceRecordingStore.shared
        erasure.learningEntries = LearningEntryStore.shared
        erasure.companyExperience = CompanyExperienceStore.shared
        // Plan IW P1: goals and the activity trail can name a person; forgetting them reaches both.
        erasure.goals = GoalStore.shared
        erasure.keepAsking = KeepAskingStore.shared
        erasure.watchers = WatcherStore.shared
        erasure.activity = ActivityStore.shared
        erasure.agentActivity = agentRelay.activity
        erasure.standingApprovals = StandingApprovalStore.shared
        // Plan KT P1: a card's kept draft can name the person it is to.
        erasure.preparedCards = PreparedCardStore.shared
        erasure.writingStyle = WritingStyleStore.shared
        erasure.tableChecks = TableCheckStore()
        // Plan KM P2: handovers sent to this phone's owner as an expert can name a person.
        erasure.assistingHandovers = AssistingHandoverStore.shared
        // Plan KP P5: a kept caption session is other people's speech.
        erasure.captionSessions = CaptionSessionStore.shared
        // Plan MX P6: owed meeting notes hold a meeting's transcript until the model writes them.
        erasure.owedMeetingNotes = MeetingNotesOwedStore.shared
        // Instant Replay: the rolling buffer has bystanders in it, and is cleared whole.
        erasure.instantReplay = instantReplay
        let services = MemoryFactServices(
            stores: MemoryFactStores(semantic: userMemory, brain: BrainStore.shared,
                                     agentDocuments: agentDocs, objects: .shared,
                                     savedPlaces: .shared, conversations: conversationStore),
            coordinator: SubjectErasureCoordinator(stores: erasure, ledger: erasureLedger),
            protectedDataAvailable: { UIApplication.shared.isProtectedDataAvailable })
        // Plan NZ P3: a tour or a project made from an old conversation goes into the app's own
        // documents and personas, and only the wearer's configured model may be asked.
        services.projectMaker = .live(documentStore: documentStore, llm: llmService,
                                      setTour: { [weak self] plan, id in self?.setTour(plan, forPersonaId: id) })
        return services
    }()

    /// Set when a spoken forget or correction matched several facts: the phrase the wearer used,
    /// so the Memory screen opens filtered to the candidates. Cleared when the sheet closes.
    @Published var memoryHandOffQuery: MemoryHandOff?
    /// Plan OK P3: a trip that is over and has facts to keep or forget, asked about once.
    @Published var tripMemoryQuestion: TripMemoryQuestion?

    /// The wearer-memory block for a prompt, and the record of what it contained (Plan FC P3).
    ///
    /// One helper for every send site because the two decisions in front of the store — is memory
    /// on at all, and may this turn's words be used to retrieve — used to be repeated inline at a
    /// dozen of them, and the four ways the answer can be "no block" all arrived at the backend as
    /// the same `nil`. `MemoryContextRecorder` keeps the reason on the turn and in the diagnostics
    /// export; retrieval itself is untouched.
    func memoryContextForPrompt(query: String? = nil) -> String? {
        let rendered = userMemory.renderedContext(
            query: Config.userMemoryRetrievalEnabled ? query : nil,
            enabled: Config.userMemoryEnabled)
        MemoryContextRecorder.record(rendered.snapshot)
        return rendered.text
    }
    let documentStore = DocumentStore()
    let intentClassifier = IntentClassifier()
    let conversationClassifier = ConversationClassifier()

    private var cancellables: [Any] = []
    /// Narrates session transitions to VoiceOver (Plan DF P2). Held so it outlives
    /// `configureAccessibilityAnnouncements`, since the repeat guard is its state.
    private var sessionAnnouncer: SessionAnnouncer?
    /// The "no pictures" line waiting for the assistant to stop speaking.
    private var noPicturesTask: Task<Void, Never>?
    /// The line about pictures that stopped with the app away, waiting for a quiet moment (Plan OT).
    private var lockedLineTask: Task<Void, Never>?
    /// Plan FF P0/PR2 — the audible session lifecycle for the Blind Assistant preset. Held for the
    /// life of the app: its queue, its generation counter and its bounded waits are the state that
    /// stops a stale "disconnected" playing after a recovery.
    private(set) var audibleLifecycle: AudibleLifecycleCoordinator?
    /// Plan FF P1/PR3 — the one owner of "start the live assistant". Every entry point (launch,
    /// foreground, Action Button, Siri, the app's own control) goes through it, which is what makes
    /// coalescing, stop-cancels-pending-start and the stop latch properties of the app rather than
    /// of whichever caller remembered them. Built lazily because it holds `self` unowned.
    ///
    /// Its `speak` sink is the app's own voice rather than a VoiceOver announcement: a wearer who
    /// asked for the assistant to start on launch has to hear why it did not with VoiceOver off as
    /// well as on, which is the same rule the audible lifecycle follows.
    /// Whether the launch-time activation decision has been made yet.
    ///
    /// The foreground path deliberately does *not* wait for glasses registration — whatever state
    /// it is in on a return to the app is the answer. On a cold launch that is the wrong reading:
    /// registration has not settled yet, and a foreground activation racing the launch one would
    /// announce an audio-only start that is not true a second later. So foreground activation only
    /// begins once the launch decision has been made.
    private(set) var launchActivationDecided = false

    let liveByVoice = LiveByVoiceState()

    lazy var liveActivator: LiveSessionActivator = LiveSessionActivator(
        owner: self,
        speak: { [weak self] line in
            guard let self else { return }
            Task { @MainActor in await self.speechService.speak(line, source: .lifecycle, urgency: .high) }
        })
    private var autoSleepTask: Task<Void, Never>?
    private var currentLLMTask: Task<Void, Never>?
    private var spokenTurnGate = SpokenTurnGate()
    private var bargeInReplacementTask: Task<Void, Never>?
    /// The turn whose reply is not in the model's history yet, and its question.
    private var replyInWriting: (id: UUID, question: String)?
    /// How much of that reply was heard, when it was stopped before it was all written.
    private var replyCutWhileWritten: ReplyHeard?
    /// Gives up a reply left waiting after "hold on".
    private var replyHoldLimit: Task<Void, Never>?
    /// The bounded re-arm waiting on a recoverable end-of-turn skip (see `scheduleWakeRearm`).
    /// At most one: a later turn's schedule replaces it.
    private var wakeRearmRetry: Task<Void, Never>?
    /// BK P2c — set once the model-switch notice has been spoken this turn, so a multi-hop cascade
    /// narrates only the FIRST fallback hop (not once per hop). Reset at the start of every turn.
    private var didNarrateModelSwitchThisTurn = false
    /// Plan KL P0 — the credential gaps already said this process, so a sign-in that stays missing
    /// is said once rather than before every answer. Process lifetime only.
    private var credentialNoticeLatch = CredentialNoticeLatch()
    /// The model-switch notice, played alongside the request instead of in front of it. Every turn
    /// path that speaks a reply or a failure line waits on it first, so neither cuts it off; when it
    /// ends with the turn still working, the thinking sound `speak` stopped comes back.
    private lazy var turnAnnouncement = TurnAnnouncement(
        speak: { [weak self] text, source in
            await self?.speechService.speak(text, source: source, urgency: .low, mirrorToHUD: true)
        },
        onFinished: { [weak self] in
            guard let self, self.isProcessing else { return }
            self.speechService.startThinkingSound(resuming: true)
        })
    /// Plan KR P5: a Direct turn in flight when the app leaves the foreground finishes inside a
    /// background task, and a reply it could not speak while away is mentioned on return.
    let turnBackgroundTime = TurnBackgroundTime()
    /// Whether `sendTextMessage` would take a turn now. It returns silently otherwise, so anything
    /// that records a turn as having happened must ask this first (Plan KH P1).
    var acceptsTypedTurn: Bool { !isProcessing && !spokenTurnGate.isReserved }

    @Published private(set) var isProcessing: Bool = false {
        didSet {
            // CO Item 3: stamped here rather than at the ten-odd assignment sites, so a new one
            // cannot forget to and leave the hold window measuring from nothing.
            guard isProcessing != oldValue else { return }
            turnStartedAt = isProcessing ? Date() : nil
            // Plan LC §4: a Thinking card no answer replaced (a failed or cancelled turn, one a
            // command answered) clears when processing stops.
            if !isProcessing { hudTurnState.processingEnded() }
        }
    }

    /// When the in-flight turn was dispatched (nil when idle) — the clock the hold window runs on.
    private var turnStartedAt: Date?

    /// CO Item 3: at most one utterance is held while a turn runs. Not a queue — replaying a
    /// backlog of stale phrases at someone is worse than dropping them, and the newest intent is
    /// the one worth keeping, so a second deferral simply overwrites the first.
    private var heldUtterance: (text: String, heldAt: Date)?

    private func turnElapsedSeconds() -> TimeInterval? {
        (turnStartedAt ?? spokenTurnGate.reservedAt).map { Date().timeIntervalSince($0) }
    }

    /// Replay whatever was held while the finished turn ran, if it hasn't gone stale.
    private func replayHeldUtteranceIfFresh() {
        guard let held = heldUtterance else { return }
        heldUtterance = nil
        // Plan GB P4: an utterance held behind a speech-engine failure is replayed, not dropped.
        guard TurnAdmissionPolicy.shouldReplayHeldUtterance(
            heldAt: held.heldAt, speechEngineFailedAt: speechService.lastEngineFailureAt) else {
            PrivacyLog.app(.utteranceStaleDropped, characters: held.text.count)
            return
        }
        // Plan CU P1: the replay is a brand-new turn, but the wearer has been waiting since the
        // park — hand the recorder the park time so the turn carries `heldSeconds` rather than
        // reporting a perceived latency that starts after the wait it was measuring.
        TurnRecorder.noteHeldUtterance(parkedAt: held.heldAt)
        Task { @MainActor in await self.runSpokenTurn(held.text) }
    }

    var inConversation: Bool = false {
        didSet {
            guard inConversation != oldValue else { return }
            assistantAskedLast = false
            if inConversation {
                recentConversation.began()
                agentNotificationQueue.noticeMode.conversationBegan()
            } else {
                recentConversation.ended(at: Date())
                // Every way a conversation ends comes through here, so this is where a mode on
                // loan for a result's reply goes back (`NoticeMode`).
                agentNotificationQueue.noticeMode.conversationEnded()
            }
        }
    }

    /// The turn just finished ended on a question, so the next words are its answer (Plan LG). Only
    /// for the conversation it was asked in.
    private(set) var assistantAskedLast = false

    /// When the wearer last took part in a conversation (Plan GE). Not `lastInteractionAt`, which
    /// starts at launch and moves on a wake word heard by mistake.
    private(set) var recentConversation = RecentConversation()

    /// What was just said unasked, until a turn takes it (`addSpokenResultsToConversation()`).
    var spokenResults = SpokenResults()

    /// Fixed words, counts, the app's own case names and `SafeErrorSummary` only: never a name, a
    /// part, a title, what was said or answered, an address, or an error's own words. The log is
    /// saved to a file, shown in the Developer panel and goes in a day's or a job's support report.
    /// `DebugEventGuardTests` lists every message built from a value, with why it's safe.
    func addDebugEvent(_ message: String) {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        let line = "[\(formatter.string(from: Date()))] \(message)"
        debugEvents.append(line)
        if debugEvents.count > 80 {
            debugEvents.removeFirst(debugEvents.count - 80)
        }
        Self.persistDebugEvent(line)
    }

    /// For the intents, which can run before there is an `AppState`. The same rule as
    /// `addDebugEvent`.
    nonisolated static func persistDebugEvent(_ line: String) {
        DebugEventLog.shared.append(line)
    }

    func recordCallback(url: URL, source: String) {
        lastCallbackSource = source
        lastCallbackURL = url.absoluteString
        lastCallbackAt = Date()
        addDebugEvent("Callback received via \(source)")
    }

    /// Internal rather than private since Plan FF P1/PR3: the Blind Assistant launch gate needs
    /// the same settle wait the wake-word auto-start does, and two copies of a 20 s timeout is how
    /// they drift apart.
    #if !AVENKIN_PHONE_ONLY
    func waitForRegistration(minState: Int, timeoutSeconds: Double) async -> Int {
        guard WearablesBootstrap.ensureConfigured() else { return 0 }
        let waitStart = ContinuousClock.now
        while true {
            let state = WearablesBootstrap.registrationSnapshot.rawValue
            if state >= minState { return state }
            if ContinuousClock.now - waitStart > .seconds(timeoutSeconds) { return state }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
    }
    #else
    func waitForRegistration(minState: Int, timeoutSeconds: Double) async -> Int {
        return 0
    }
    #endif

    init() {
        let sharedEventKitStore = EventKitDayStore()
        let sharedTravelTimeSource = MapKitTravelTimeDaySource(locationService: locationService)
        eventKitStore = sharedEventKitStore
        travelTimeSource = sharedTravelTimeSource
        proactiveAlerts = ProactiveAlertService(
            eventStore: sharedEventKitStore,
            travelSource: sharedTravelTimeSource
        )

        // Initialize native tool system
        // Active project namespace for document scoping (Plan AN). Bind a local ref to
        // `userMemory` (already initialized + kept current by activePersona.didSet) so the
        // closure resolves the live project id without capturing the half-built AppState.
        let memoryForNamespace = userMemory
        // Built before the tool registry, because `field_session` start/end go through it: whether
        // a job starts is an app decision, not the model's (Plan FO P1). Its device-facing seams
        // are connected later, in `configureGuidedJobFlow()`.
        guidedJobFlow = GuidedJobFlow(sessions: FieldSessionService.shared, store: conversationStore)
        jobSends = JobSendService()
        nativeToolRegistry = NativeToolRegistry(
            locationService: locationService,
            conversationStore: conversationStore,
            cameraService: cameraService,
            memoryRewindService: memoryRewind,
            ambientCaptionService: ambientCaptions,
            openClawBridge: openClawBridge,
            videoRecorder: videoRecorder,
            audioRecorder: audioRecorder,
            medicalExportService: medicalExportService,
            semanticMemory: userMemory,
            documentStore: documentStore,
            activeNamespace: { memoryForNamespace.activePersonaId ?? "global" },
            eventKitStore: sharedEventKitStore,
            travelTimeSource: sharedTravelTimeSource,
            guidedJobFlow: guidedJobFlow
        )
        nativeToolRouter = NativeToolRouter(registry: nativeToolRegistry, openClawBridge: openClawBridge)

        // A ready-made Shortcut becomes a tool, or stops being one, as soon as its screen says so.
        let registryForEntries = nativeToolRegistry
        ShortcutEntryLibrary.shared.onChange = { [weak registryForEntries] in
            guard let registryForEntries else { return }
            ShortcutEntryLibrary.shared.registerTools(in: registryForEntries)
        }

        // Skill packs (Plan BX): the store validates against the RAW native tool names — captured
        // before any pack merge, so a previously installed pack can't launder a name past the
        // validator for the next install.
        let registryForPacks = nativeToolRegistry
        let routerForPacks = nativeToolRouter
        skillPackStore = SkillPackStore(nativeToolNames: {
            Set(registryForPacks.allTools.compactMap { $0 is SkillPackToolWrapper ? nil : $0.name })
        })
        nativeToolRegistry.registerSkillPackTools(from: skillPackStore, authority: nativeToolRouter)
        // Add-ons (Plan GF): validated against the native names only — never a pack's or another
        // add-on's — and judged against the enrolled organisation's key and policy, read live.
        let storeForAddOns = AddOnStore(trustKeys: { AddOnLiveContext.trustKeys() },
                                        nativeToolNames: { AppState.addOnNativeToolNames(registryForPacks) })
        addOnStore = storeForAddOns
        addOnInstall = AddOnInstallService(
            store: storeForAddOns,
            context: { AddOnLiveContext.admission(nativeToolNames: AppState.addOnNativeToolNames(registryForPacks)) })
        let storeForSideload = skillPackStore
        skillPackSideload = SkillPackSideloadService(
            store: storeForSideload,
            onInstalled: { [weak registryForPacks, weak routerForPacks] in
                guard let registryForPacks else { return }
                registryForPacks.registerSkillPackTools(from: storeForSideload,
                                                       authority: routerForPacks)
            })

        // Wire "still working" updates for long-running tool executions (Plan CB). Direct mode
        // speaks a deterministic phrase; during a live session this stays SILENT — the same router
        // serves live tool calls, where ToolCallRouter's two-phase ack already covers the wait in
        // the model's own voice, and this TTS was talking over it in a different one.
        // Plan CG: dwell capture speaks its confirmation through the shared TTS, and its
        // frame tap rides the existing camera publisher.
        dwellCapture.announce = { [weak self] text in await self?.speechService.speak(text, source: .acknowledgement) }
        wireAddOns()
        dwellCapture.start(cameraService: cameraService, privacyFilter: privacyFilter)

        nativeToolRouter.onLongRunningUpdate = { [weak self] elapsed in
            guard let self else { return }
            Task { @MainActor in
                guard self.activeLiveInjector == nil else { return }
                // Plan GV: waiting on the user's phone photo is not the tool being slow.
                guard self.phonePhotos.pending == nil else { return }
                // Nor is waiting on their answer, which this would talk over.
                guard self.toolConfirmationCoordinator.pending == nil else { return }
                await self.speechService.speak(AsyncDeliveryPhrasing.directModeStillWorking(elapsedSeconds: elapsed), source: .progress)
            }
        }

        // Wire the high-impact action confirmation gate (prompt-injection backstop) and have it
        // speak the prompt aloud so the user hears what they're approving while wearing the glasses.
        nativeToolRouter.confirmationCoordinator = toolConfirmationCoordinator
        toolConfirmationCoordinator.standingApprovals = StandingApprovalStore.shared
        nativeToolRouter.sceneTouchesSecurity = { HomeKitTool.sceneTouchesSecurity(named: $0) }
        nativeToolRouter.homeDeviceName = { HomeAssistantEntityCache.shared.deviceName(for: $0) }
        nativeToolRouter.approvalCardProvider = { [weak self] tool, args in self?.approvalCard(tool: tool, args: args) }
        nativeToolRouter.onChooseAnotherWay = { [weak self] tool in self?.chooseAnotherWay(for: tool) ?? "" }
        // Plan GV: with the glasses away a camera tool may wait on a phone photo; its budget grows.
        nativeToolRouter.glassesCameraConnected = { [weak self] in self?.cameraService.hasPhotoLink ?? false }
        // Plan LT §2: the private-span rule reads the Direct-mode turn's ledger.
        nativeToolRouter.turnLedger = { [weak self] in self?.llmService.turnToolLedger }
        // Deterministic safety supervisor context (Plan S): snapshot clock + current location +
        // persisted rules per tool call so geofence/quiet-hours rules reflect the real situation.
        nativeToolRouter.safetyContextProvider = { [weak self] in
            // Plan W: the presence mode lowers the autonomy ceiling — when the user is idle/away, an
            // acting tool is held rather than run autonomously (see SafetySupervisor.autonomyCeiling).
            let autonomy = ThrottlePolicy.decide(mode: self?.presenceMonitor.mode ?? .active).autonomy
            return SafetyContext.live(now: Date(),
                                      location: self?.locationService.currentLocation?.coordinate,
                                      autonomy: autonomy)
        }
        // Plan W: record actions the supervisor holds under a lowered autonomy ceiling, to surface
        // when the user re-engages.
        nativeToolRouter.onActionHeld = { [weak self] summary in
            self?.heldRecommendations.record(summary: summary, at: Date())
        }
        // An operation that resolves after the turn has moved on updates the record and the log,
        // and stops there: the conversation already said what was known at the time, and a second
        // announcement arriving minutes later would be worse than the uncertainty it replaces.
        nativeToolRouter.onOperationStatusChange = { record in
            guard record.resolvedLate else { return }
            PrivacyLog.app(.operationSettledLate,
                           state: PrivacyToken(record.state.rawValue),
                           tool: PrivacyToken(record.toolName))
        }
        // Plan IW P1: the activity trail. The router records what it ran, confirmed, refused or
        // held; a Field Assist job's actions link to the job's thread rather than copying its
        // work record.
        let activityRecorder = ActivityRecorder(store: .shared)
        nativeToolRouter.activityRecorder = activityRecorder
        nativeToolRouter.activityJobThread = {
            guard let session = FieldSessionService.shared.activeSession, session.isActive,
                  !session.conversationThreadDetached else { return nil }
            return session.conversationThreadId
        }
        agentScheduler.activityRecorder = activityRecorder
        agentNotificationQueue.activityRecorder = activityRecorder
        // Anything a previous process left in flight is unknown until a tool that can check says
        // otherwise. Off the launch path; nothing waits on it.
        Task { @MainActor [weak self] in
            await self?.nativeToolRouter.reconcileRecoveredOperations()
        }
        toolConfirmationCoordinator.onSpeakPrompt = { [weak self] prompt in
            guard let self else { return }
            // Shared consent surface (BN P1): spoken prompt + in-lens HUD card together. Plan LC §3:
            // the lens half is `hudApprovalCard`, which watches the coordinator's `pending` — a held
            // Approve / Deny card, or the old ten-second line when the lens can't hold one. This runs
            // before `pending` is set; the speech below starts after it, so it can tell whether the
            // card went up, and is not mirrored over it (a mirrored line would cover the card and
            // make its buttons stale for five seconds).
            Task { @MainActor in
                await self.speechService.speak(prompt, source: .confirmation,
                                               mirrorToHUD: !self.glassesDisplay.showsApprovalCard)
            }
        }
        hudApprovalCard.start()

        // Plan LC §6: a timer or AlarmKit alarm that finishes while the app runs raises the timer
        // card on the lens (Stop · +5 min · Close), or a short line where the lens is busy.
        hudTimerCard.stop = { TimerCompletionWatch.shared.stop($0) }
        hudTimerCard.extend = { TimerCompletionWatch.shared.extend($0) }
        TimerCompletionWatch.shared.onFinished = { [weak self] timer in self?.hudTimerCard.show(timer) }
        TimerCompletionWatch.shared.startWatchingAlarms()

        // Readable memory by voice (Plan GG P3). Registered here rather than in the registry's
        // init because it needs the stores AppState owns. It reads no wider than the model could
        // already recall, and a forget asks the wearer first through the shared confirmation.
        var myMemory = MyMemoryTool()
        let memoryFactsForTool = memoryFacts
        let memoryForScope = userMemory
        let factsInScope: @MainActor () -> [MemoryFact] = {
            MyMemoryToolScope.visible(memoryFactsForTool.repository.load().facts,
                                      activePersona: memoryForScope.activePersonaId,
                                      agentModeEnabled: Config.agentModeEnabled)
        }
        myMemory.facts = factsInScope
        myMemory.forgetter = memoryFacts.forgetter
        myMemory.corrector = memoryFacts.corrector
        myMemory.confirm = { [weak self] summary in
            guard let self else { return .declined }
            return await self.toolConfirmationCoordinator.requestConfirmation(toolName: "my_memory",
                                                                             summary: summary)
        }
        myMemory.handOff = { [weak self] query in
            self?.memoryHandOffQuery = MemoryHandOff(query: query)
            MemoryHandOffNotifier.post()
        }
        nativeToolRegistry.register(myMemory)

        // A contextual note is deleted only after the wearer is asked, in the note's own words.
        if var noteTool = nativeToolRegistry.tool(named: "contextual_note") as? ContextualNoteTool {
            noteTool.confirm = { [weak self] summary in
                guard let self else { return .declined }
                return await self.toolConfirmationCoordinator.requestConfirmation(toolName: "contextual_note",
                                                                                 summary: summary)
            }
            nativeToolRegistry.register(noteTool)
        }

        // A calendar event with other people on it is changed only after the wearer is asked.
        if let calendarTool = nativeToolRegistry.tool(named: "calendar") as? CalendarTool {
            calendarTool.confirm = { [weak self] question in
                guard let self else { return .declined }
                let always = StandingApprovalPolicy.calendar(question.kind)
                if self.nativeToolRouter.standingYesCoversQuestion(always) { return .approved }
                return await self.toolConfirmationCoordinator.requestConfirmation(
                    toolName: "calendar", summary: question.text, alwaysOptions: [always],
                    answerWithin: question.answerWithin)
            }
        }

        // A shift pattern is saved, and removed, only after the wearer has heard it and said yes.
        if var shiftsTool = nativeToolRegistry.tool(named: "shifts") as? ShiftsTool {
            shiftsTool.confirm = { [weak self] question in
                guard let self else { return .declined }
                return await self.toolConfirmationCoordinator.requestConfirmation(
                    toolName: "shifts", summary: question.text, spokenPrompt: question.spoken,
                    reversibility: question.losesShifts ? .irreversible : .reversible,
                    answerWithin: question.answerWithin)
            }
            nativeToolRegistry.register(shiftsTool)
        }

        // "Where are my keys?" looks through the same facts, for a place told as "remember that…".
        if var objectMemory = nativeToolRegistry.tool(named: "object_memory") as? ObjectMemoryTool {
            objectMemory.facts = factsInScope
            nativeToolRegistry.register(objectMemory)
        }

        // Wire agent document store into the doc editing tool
        if var docTool = nativeToolRegistry.tool(named: "edit_agent_docs") as? AgentDocumentTool {
            docTool.agentDocs = agentDocs
            nativeToolRegistry.register(docTool)
        }
        if var pbTool = nativeToolRegistry.tool(named: "playbook") as? PlaybookTool {
            pbTool.playbookStore = playbookStore
            nativeToolRegistry.register(pbTool)
        }
        if var qaTool = nativeToolRegistry.tool(named: "quick_action") as? QuickActionTool {
            qaTool.appState = self
            nativeToolRegistry.register(qaTool)
        }

        addDebugEvent("AppState initialized")

        // (Gemma-4 is now supplied by mlx-swift-lm's own LLMModelFactory registration; the
        // former custom port + override here shadowed the library's tested model for every
        // "gemma4" text load and was only reached — never — because the model mistakenly
        // loaded through the vision factory. See LocalLLMService.visionModelIds.)

        // Share the audio engine so transcription works in background
        transcriptionService.sharedAudioEngineProvider = wakeWordService

        // Plan JM P0: dictation hears the words the job, the van, the vaults and the trade name.
        // Read live every turn, so a job change applies from the next one.
        transcriptionService.vocabularyProvider = { [weak self] in
            self?.dictationVocabulary() ?? []
        }

        // Plan JM P2: a cloud recogniser the wearer chose runs only while the phone is online; offline
        // the turn takes the `.auto` chain.
        transcriptionService.onlineProvider = { [reachability] in reachability.isOnline }

        // Plan JM P3: the last question is kept for the recogniser comparison only with the
        // developer switch on and the app on screen; leaving the screen forgets it (below).
        transcriptionService.comparisonRetentionAllowedProvider = {
            Config.recognizerComparisonEnabled && UIApplication.shared.applicationState != .background
        }

        // Plan CU P2 PR2: the acoustic end-of-turn detector, only while the developer switch is on.
        // Read per utterance, so a flip installs or removes it at the next utterance boundary. The
        // model loads off the main thread when the detector is first made; until it has, the
        // timer keeps the turn.
        transcriptionService.acousticEndOfTurnEnabledProvider = { Config.acousticEndOfTurnEnabled }
        transcriptionService.acousticDetectorFactory = { SileroSpeechActivityDetector() }

        // TTS borrows the wake-word service so it can pause/resume other audio via the
        // same reference-counted hold that the active-listening flow uses.
        speechService.wakeWordService = wakeWordService

        // Mirror spoken AI responses + ambient captions to the in-lens HUD (no-op on
        // glasses without a display, and gated behind Config.glassesDisplayEnabled).
        speechService.glassesDisplay = glassesDisplay
        glassesDisplay.isPhotoOwed = { [weak self] in self?.cameraService.isPhotoOwed ?? false }
        glassesDisplay.onDebugEvent = { [weak self] message in
            Task { @MainActor in self?.addDebugEvent(message) }
        }
        wireAnswerCard()
        wireLensPage()
        wireAllowance()

        // Let the TTS engine selector know whether we're online, so a configured cloud voice
        // isn't preferred while offline (it'd fail the network call and fall back anyway).
        speechService.reachability = reachability

        // The cloud voice ran out of credit or refused the key: say so on screen, once. The
        // wearer otherwise only hears a different voice (the spoken half is the service's own).
        speechService.onCloudVoiceRejected = { [weak self] notice in
            self?.errorMessage = notice.banner
        }

        // Wire Tier 1 services
        ambientCaptions.wakeWordService = wakeWordService
        // Plan MO §6: captions never hear the assistant's own voice on the phone speaker, whatever
        // "Include Assistant Voice" says. The same decision the recorder's gate uses, from the
        // capture router's one speaking subscription, with the setting treated as off.
        ambientCaptions.assistantVoiceGate = captureAudioRouter.captionGate
        ambientCaptions.glassesDisplay = glassesDisplay
        // BY P3: on-device translation tier — the Apple Translation engine is hosted in the app
        // root (`TranslationEngineHost`); reachability drives the offline → on-device tier rule.
        ambientCaptions.translationEngine = translationEngine
        ambientCaptions.reachability = reachability
        ambientCaptions.tourLanguage = { [weak self] in self.flatMap { $0.tourSpokenLanguage($0.activePersona) } }
        ambientCaptions.completeWithModel = { [weak llmService] modelId, text, system in
            guard let llmService else { throw CancellationError() }
            return try await TurnRecorder.offTurn {
                try await llmService.completeStateless(text, system: system, modelId: modelId)
            }
        }
        Task { await SpokenLanguageStore.shared.refreshIfUsed(tours: Config.savedPersonas.compactMap(\.tour)) }
        // Plan CV: a live transcript takes the ear from continuous scene narration. Captions never
        // speak, so this is not two voices — it is narration's own synthesized voice being
        // transcribed into the wearer's caption history (no voice processing on this capture path)
        // and then flowing into summaries, Spotlight and Brain, plus the plain fact that nobody
        // reads one sentence while hearing another. Narration keeps watching; only the ear yields.
        ambientCaptions.onTranscribingChanged = { [weak self] active in
            SceneNarrationService.shared.noteInterruption(.ambientCaptions, active: active)
            self?.captionsController.transcribingChanged(active)
        }
        // Plan KP P5: a stopped session is kept only if the wearer turned Keep caption sessions
        // on, and never in Medical Compliance mode; the store decides. Nothing else reads it.
        ambientCaptions.onSessionEnded = { session in
            CaptionSessionStore.shared.keep(session)
        }
        // The session in progress, checkpointed under the same switch and the same refusal, so a
        // crash keeps what was said; the store recovers it at the next launch. Nothing else reads it.
        ambientCaptions.onSessionCheckpoint = { session in
            CaptionSessionStore.shared.checkpoint(session)
        }
        // Toggling HIPAA mid-session must tear down any live cloud diarization at once (Plan BM
        // P0): reconfigure ambient captions onto the on-device path the moment the flag flips.
        hipaaService.onModeChanged = { [weak ambientCaptions, weak self] in
            ambientCaptions?.reconfigureForModeChange()
            // A guard stops the next request; it cannot close a socket that is already streaming.
            // Every live session on a route the mode has just closed ends here.
            self?.egressCoordinator.modeDidChange()
            // Plan KH: a live stream ends in all of Medical Compliance, not only in Local Only,
            // and RTMP has no route for the coordinator above to close.
            self?.enforceBroadcastRules()
            // The same for a live expert stream, in all of the mode.
            self?.enforceExpertStreamRules()
            if Config.hipaaMode {
                // Plan MX P6: owed meeting notes are never held in Medical Compliance mode.
                MeetingNotesOwedStore.shared.prune()
                // Entering compliance mode revokes every outstanding clinical export: a file
                // created under the looser regime must not survive into the stricter one.
                self?.medicalExportService.leases.revokeAll()
            }
        }
        // Everything that can hold a socket open on a route the medical mode governs. Registration
        // is weak, so this list is a statement about which sessions exist, not about lifetime.
        for participant: any MedicalEgressTeardown in [
            geminiLiveSession, openAIRealtimeSession, openClawBridge, openClawEventClient,
            hermesBridge, hermesAgent, webRTCStreaming, MCPGlassesServer.shared
        ] {
            egressCoordinator.register(participant)
        }
        for listener: any MedicalSpeechListener in [
            wakeWordService, transcriptionService, liveTranslation, teleprompterService, ambientCaptions
        ] {
            egressCoordinator.register(listener: listener)
        }
        // Same teardown when translation settings change under a live session (BY P2) — the
        // backend branch is picked at session start, so a settings flip must restart it.
        NotificationCenter.default.addObserver(forName: .captionBackendChanged, object: nil,
                                               queue: .main) { [weak ambientCaptions] _ in
            Task { @MainActor in ambientCaptions?.reconfigureForModeChange() }
        }
        // Teleprompter (Phase 2): shared audio engine for live recognition + the in-lens HUD.
        teleprompterService.wakeWordService = wakeWordService
        teleprompterService.glassesDisplay = glassesDisplay
        // Phase 4: glasses camera for OCR script capture (OCR uses the default OCRService seam).
        teleprompterService.camera = cameraService
        memoryRewind.wakeWordService = wakeWordService
        // The status card reads `memoryRewind.isActive` through the app state, so a start or a
        // stop redraws it: the room is never buffered without the card saying so.
        memoryRewindObserver = memoryRewind.$isActive.removeDuplicates().dropFirst().sink { [weak self] _ in
            Task { @MainActor in self?.objectWillChange.send() }
        }
        videoRecorder.audioProvider = captureAudioRouter
        twoCameraRecording.follow(recording: videoRecorder.$isRecording)
        videoRecorder.ambientCaptionService = ambientCaptions
        // Stream-death auto-stop: announce it — the user can't tell from inside a pocket that
        // the glasses died and the recording was ended and saved.
        videoRecorder.onAutoStopped = { [weak self] message in
            guard let self else { return }
            Task { @MainActor in
                await self.speechService.speak(message, source: .statusNotice)
            }
        }
        videoRecorder.hipaaService = hipaaService
        // The enable-time sweep reads the recording locations from the services that write them.
        hipaaService.recordingArtefactLocations = { [weak self] in
            guard let self else { return HIPAAComplianceService.defaultRecordingArtefactLocations }
            return ComplianceFileProtection.Locations(
                recordingsDirectories: [self.videoRecorder.recordingsDirectory,
                                        AudioRecordingService.recordingsDirectory,
                                        self.recordedSessionStore.recordingsDirectoryURL,
                                        self.recordedSessionStore.watchInbox.directory],
                transcriptsDirectory: HIPAAComplianceService.defaultTranscriptsDirectory,
                recordedSessionsFile: self.recordedSessionStore.storageURL)
        }
        videoRecorder.meetingAssistant = meetingAssistant
        videoRecorder.llmClosure = { [weak self] prompt in
            guard let self else { throw LLMError.missingAPIKey("AppState deallocated") }
            // Off-turn (Plan CU P1): the meeting assistant runs on the recording's clock, alongside
            // whatever the wearer is saying to the app — see `TurnRecorder.offTurn`.
            return try await TurnRecorder.offTurn { try await self.llmService.sendMessage(prompt) }
        }
        audioRecorder.wakeWordService = wakeWordService
        // Plan HQ: the audio-only recorder honours "Include Assistant Voice" through the capture
        // router's gate — the same decision, from the same speaking subscription, as a video or a
        // stream.
        audioRecorder.assistantVoiceGate = captureAudioRouter
        audioRecorder.ambientCaptionService = ambientCaptions
        audioRecorder.meetingAssistant = meetingAssistant
        audioRecorder.llmClosure = { [weak self] prompt in
            guard let self else { throw LLMError.missingAPIKey("AppState deallocated") }
            // Off-turn for the same reason as `videoRecorder.llmClosure` above.
            return try await TurnRecorder.offTurn { try await self.llmService.sendMessage(prompt) }
        }
        // Made now, not when a screen first needs it: it lists every recording that stops, and one
        // can be started and stopped by voice before any screen is shown.
        _ = sessionRecorder
        recordedSessionStore.addUnlistedRecordings()
        sessionRecorder.watchRecordings.onUnplayable = {
            NoticeCenter.shared.post(String(localized: "A recording from your watch had no sound that could be played, so it wasn't added."),
                                     severity: .advisory, source: .app)
        }
        sessionRecorder.watchRecordings.refresh()
        medicalExportService.hipaaService = hipaaService

        // W03.3: retention now runs whatever the mode, because a clinic that turned compliance
        // mode off did not thereby ask for its transcripts to be kept forever. Each class's policy
        // decides whether anything is swept; most of them are off, and say why.
        var retentionSources = RetentionScheduler.Sources()
        retentionSources.conversations = conversationStore
        retentionSources.semanticMemory = userMemory
        retentionSources.sweepExportLeases = {
            StagedExportCoordinator.scavengeAll() + RetiredDiagnosticExports.removeAll()
        }
        retentionSources.erasureLedger = erasureLedger
        // Plan KM P2: each handover sent to this phone's owner as an expert, on its own period.
        retentionSources.assistingHandovers = AssistingHandoverStore.shared
        // Plan IM decision 2: experience-recording audio goes 30 days after it was recorded, on the
        // scheduler's cadence as well as at launch and when the recorder opens.
        retentionSources.experienceRecordings = ExperienceRecordingStore.shared
        // Contextual notes the wearer deleted, once they can no longer be brought back.
        retentionSources.contextualNotes = ContextualNoteStore.shared
        let scheduler = RetentionScheduler(
            targets: RetentionScheduler.targets(sources: retentionSources),
            audit: hipaaService)
        retention = scheduler
        scheduler.runIfDue()
        // Plan KP P5: kept caption sessions go seven days after they began, counted at launch too.
        CaptionSessionStore.shared.pruneExpired()
        // Plan MX P6: owed meeting notes under the same rule; opening the store turns a write the
        // last run did not finish into notes owed for the next foreground.
        MeetingNotesOwedStore.shared.prune()

        // W03.5: replay completed erasures. Free when nothing has ever been erased, which is the
        // ordinary case — the guard is an empty-array check on a file that is usually absent.
        if !erasureLedger.entries.isEmpty {
            let ledger = erasureLedger
            var replaySources = ErasureReplay.Sources()
            var erasureStores = SubjectErasureCoordinator.Stores()
            erasureStores.conversations = conversationStore
            erasureStores.semanticMemory = userMemory
            erasureStores.documents = documentStore
            erasureStores.agentDocuments = agentDocs
            erasureStores.recordedSessions = recordedSessionStore
            erasureStores.offlineQueue = offlineQueue
            erasureStores.stagedExports = StagedExportCoordinator.allFamilies
            erasureStores.capturedManuals = CapturedManualStore.shared
            erasureStores.capturedManualDeliveryErasure = {CapturedManualOutbox.shared.forget($0)}
            erasureStores.learningCandidates = LearningCandidateStore.shared
            erasureStores.experienceRecordings = ExperienceRecordingStore.shared
            erasureStores.learningEntries = LearningEntryStore.shared
            erasureStores.companyExperience = CompanyExperienceStore.shared
            erasureStores.goals = GoalStore.shared
            erasureStores.keepAsking = KeepAskingStore.shared
            erasureStores.watchers = WatcherStore.shared
            erasureStores.activity = ActivityStore.shared
            erasureStores.agentActivity = agentRelay.activity
            erasureStores.standingApprovals = StandingApprovalStore.shared
            erasureStores.preparedCards = PreparedCardStore.shared
            erasureStores.writingStyle = WritingStyleStore.shared
            erasureStores.tableChecks = TableCheckStore()
            erasureStores.assistingHandovers = AssistingHandoverStore.shared
            erasureStores.captionSessions = CaptionSessionStore.shared
            erasureStores.owedMeetingNotes = MeetingNotesOwedStore.shared
            erasureStores.instantReplay = instantReplay
            replaySources.subjects = SubjectErasureCoordinator(stores: erasureStores)
            replaySources.keyring = .shared
            replaySources.classFiles = { erasable in
                let docs = FileManager.default.urls(for: .documentDirectory,
                                                    in: .userDomainMask).first!
                switch erasable {
                case .conversationContent: return [docs.appendingPathComponent("conversations.json")]
                // Retired with face recognition; kept so an older ledger entry still replays.
                case .faces: return [docs.appendingPathComponent(RetiredFaceDataCleanup.databaseFileName)]
                }
            }
            Task { @MainActor in await ErasureReplay.replay(ledger: ledger, sources: replaySources) }
        }
        // Plan NJ §7: an organisation's pin on the mode, in force from the stored profile.
        hipaaService.applyOrganisationPin()
        if Config.hipaaMode {
            hipaaService.log(action: "APP_LAUNCHED", detail: "HIPAA mode active, retention: \(Config.hipaaRetentionDays) days")
        }

        // Wire OpenClaw bridge to both Direct Mode, Gemini Live, and memory store
        llmService.openClawBridge = openClawBridge
        geminiLiveSession.openClawBridge = openClawBridge
        userMemory.openClawBridge = openClawBridge
        userMemory.isTrip = { id in Config.savedPersonas.contains { $0.id == id && $0.tour != nil } }

        // Wire native tool router to LLM service and Gemini Live
        llmService.nativeToolRouter = nativeToolRouter
        nativeToolRouter.mcpClient = mcpClient
        // Live native-tool-name source so the MCP tool-poisoning scanner can flag collisions
        // (Plan R). Read lazily so late-registered tools are included.
        mcpClient.nativeToolNames = { [weak nativeToolRegistry] in
            Set(nativeToolRegistry?.allTools.map(\.name) ?? [])
        }
        // Launch-time re-discovery (BM P6): discovered MCP tools live only in memory, so without
        // this they vanish on every relaunch until the user re-taps "Discover Tools". Re-running
        // discovery also re-runs the Plan R tool-poisoning scan on current definitions.
        Task { [weak mcpClient] in
            await mcpClient?.rediscoverAtLaunch()
        }
        // Plan-then-execute HUD trace (Plan S): show the plan header + per-step progress on the lens
        // while a multi-step agent task runs. The final summary is spoken via the normal TTS path.
        llmService.onAgentNarrate = { [weak self] line in
            self?.glassesDisplay.showNotification(title: String(localized: "Agent"), body: line, icon: .info, duration: 4)
        }
        // Plan LP §2: a plan of two or more steps says what it is about to do, once, before the
        // first step runs. Direct mode only, like the plan loop itself.
        llmService.onAgentSpeak = { [weak self] line in
            guard let self else { return }
            Task { @MainActor in
                guard self.activeLiveInjector == nil else { return }
                await self.speechService.speak(line, source: .progress)
            }
        }
        llmService.onAgentStep = { [weak self] index, total, step in
            let body = step.rationale.isEmpty ? step.tool : step.rationale
            self?.glassesDisplay.showNotification(title: String(localized: "Step \(index) of \(total)"), body: body, icon: .navigation, duration: 4)
        }

        // Structured capture flows (Plan U): persist finished records to the offline queue (Plan T)
        // and stamp each captured value with the current GPS for provenance.
        CaptureFlowService.shared.offlineQueue = offlineQueue
        CaptureFlowService.shared.askForLocation = { [weak self] in
            Task { await self?.locationService.askIfNeeded() }
        }
        CaptureFlowService.shared.location = { [weak self] in
            self?.locationService.recentFix().map { (lat: $0.coordinate.latitude, lon: $0.coordinate.longitude) }
        }

        // Offline field queue (Plan T): feed captured photos into the durable queue, surface the
        // offline/reconnect state hands-free, and flush on the rising edge of connectivity.
        FieldSessionService.shared.offlineQueue = offlineQueue
        // A closed Workiz job queues its report on its own; no share is needed (the sink guards it).
        FieldSessionService.shared.onRecordEnded = { [weak self] record in
            guard let self else { return }
            self.workizSink.enqueue(record)
            Task { await self.syncEngine.flush() }
        }
        FieldSessionService.shared.sendReportToPlatform = { [weak self] record in
            guard let self, self.workizReportEligible(sessionID: record.sessionId) else { return nil }
            self.sendReportToWorkiz(sessionID: record.sessionId)
            return self.workizSink.statusLine(sessionID: record.sessionId)
        }
        _ = connectivityHandoff   // built before the first path edge, so it starts from the real state
        // Plan GE: every announcement the network causes belongs to the handoff, the sync line
        // included. It speaks only when someone is likely to hear it (`HandoffAudience`). The flush
        // chained below runs either way.
        reachability.onChange = { [weak self] online in
            self?.connectivityHandoff.connectionEdge(online: online)
        }
        llmService.onCloudAttempt = { [weak self] error in
            self?.connectivityHandoff.noteCloudAttempt(error: error)
        }
        syncEngine.bind(to: reachability)        // chains the affordance above, then flushes on reconnect
        // A paired phone's office connection starts again when the network comes back.
        let afterReachability = reachability.onChange
        reachability.onChange = { [weak self] online in
            afterReachability?(online)
            if online { self?.officeField.networkBecameAvailable() }
        }
        syncEngine.onConflict = { [weak self] _, reason in
            Task { @MainActor in await self?.speechService.speak(String(localized: "Heads up — \(reason)."), source: .statusNotice) }
        }
        // Launch-time flush (Plan BM P1): a relaunch that comes up already-online produces no
        // reachability edge, so bind() alone would never sync work captured before the last quit.
        // OfflineQueue.init already re-armed any inFlight strands. Reclaim space either way.
        Task { @MainActor [weak self] in
            guard let self else { return }
            if self.reachability.isOnline, self.offlineQueue.pendingCount > 0 {
                await self.syncEngine.flush()      // drains (in pages) and maintains
            } else {
                self.syncEngine.runMaintenance()
            }
            // Plan NK, Decision 3: the first launch of a day sends what the last day left, through
            // the queue (it waits there while offline).
            await self.clinicWorkbook.sendOnLaunchIfDue()
        }

        // Register live translation tool with its service reference
        var translationTool = LiveTranslationTool()
        translationTool.translationService = liveTranslation
        translationTool.startConversation = { [weak self] language in
            self?.startInterpreter(otherLanguage: language) ?? "The interpreter isn't available."
        }
        nativeToolRegistry.register(translationTool)

        nativeToolRegistry.register(LiveConversationTool(start: { [weak self] mode in
            self?.startLiveByTool(modeID: mode) ?? "Live conversations aren't available."
        }))

        // Teleprompter tool (Phase 2): registered after the lazy service is available. The
        // document store enables prompting from a saved knowledge-base doc (Document-RAG source),
        // scoped to the active project + global so it can't read another project's doc (Plan BM P8).
        var teleprompterTool = TeleprompterTool(service: teleprompterService, documentStore: documentStore)
        teleprompterTool.activeNamespace = { memoryForNamespace.activePersonaId ?? "global" }
        nativeToolRegistry.register(teleprompterTool)

        // Moving through the active tour by voice (Plan NV P2).
        var tourTool = TourTool()
        tourTool.activeTour = { [weak self] in
            guard let persona = self?.activePersona, let plan = persona.tour else { return nil }
            return (persona.id, persona.displayName, plan)
        }
        tourTool.save = { [weak self] plan, id in self?.setTour(plan, forPersonaId: id) }
        tourTool.allTours = { Config.enabledPersonas.compactMap { p in p.tour.map { (p.id, p.name, $0) } } }
        tourTool.start = { [weak self] id in self?.startTour(personaId: id) }
        nativeToolRegistry.register(tourTool)

        // Wire translation output to TTS
        liveTranslation.onTranslation = { [weak self] translation in
            Task { @MainActor in
                await self?.speechService.speak(translation, source: .translation)
            }
        }
        // "Connecting to Avenkin AI" and the translation disclosures (Plan HP P2 item 10), and the
        // live translator itself (item 13).
        wireAIDisclosures()
        llmService.localLLMService = localLLMService
        PersonalManualLibrary.shared.conversations = conversationStore
        geminiLiveSession.nativeToolRouter = nativeToolRouter
        // Plan FO P3a — the OpenAI Realtime backend reaches the native tools for the first time.
        // Its declared surface is the Field Assist job tools only; see
        // `ToolDeclarations.openAIRealtimeTools`.
        openAIRealtimeSession.nativeToolRouter = nativeToolRouter
        configureLiveJobBridges()
        configureSupportTrace()

        // Medical export share sheet — triggered by agent tool. The lease is released when the
        // provider finishes, whichever way it finishes; backgrounding and the launch scavenge are
        // the backstops for a share that never reports at all.
        NotificationCenter.default.addObserver(forName: .medicalExportShareRequest, object: nil, queue: .main) { [weak self] note in
            guard let lease = note.userInfo?["lease"] as? MedicalExportLease else { return }
            Task { @MainActor in
                guard let self else { return }
                self.medicalExportService.leases.beginShare(lease)
                self.pendingShareItem = ShareItem(
                    items: [MedicalExportActivityItem(lease: lease)],
                    onComplete: { [weak self] completed in
                        Task { @MainActor in
                            self?.medicalExportService.leases.finishShare(
                                lease, outcome: completed ? .completed : .cancelled
                            )
                        }
                    }
                )
            }
        }

        // The organisation policy changed under a running app (Plan CT PR 2): anything that cached a
        // setting at launch re-reads it, and anything the new policy switched off stops.
        NotificationCenter.default.addObserver(forName: .orgPolicyDidChange, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.applyOrgPolicyChange() }
        }
        // Plan LU §8: quitting ends a private conversation. Its words were only ever in memory;
        // this is for the one content-free line it leaves. Delivered on the main queue, and run at
        // once — a task scheduled now would not get to run.
        NotificationCenter.default.addObserver(forName: UIApplication.willTerminateNotification, object: nil,
                                               queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.endPrivateForAppQuit() }
        }
        privateConversationRelay = privateConversation.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
        // Plan CT PR 2b: a lease that lapses during a job locks when that job closes, so the lease
        // is re-evaluated as jobs start and end; and it renews once at launch.
        OrgProfileManager.shared.observeJobs()
        // Plan LR: staging a pass left behind is swept, and a change held for a job runs when it closes.
        CompanyVaultService.shared.startAtLaunch()
        Task { [weak self] in
            await OrgProfileManager.shared.renewIfDue()
            await self?.refreshTeamLearningPortal()
        }
        // Plan ND P3: a company's MDM may deliver the profile; read now, on foreground and on change.
        managedConfigEnrolment.start(ManagedConfigIngress.shared)
        // Plan CT PR 4: a phone that has left the firm keeps trying to deliver what it owes.
        configureOrgDeparture()
        Task { await OrgDepartureService.shared.settle() }

        // Clinical exports must not outlive the app being onscreen: anything not held by a live
        // share controller goes when the app backgrounds.
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.medicalExportService.leases.handleBackground() }
            // The other families, reports included, are the same bargain. A file that's still
            // being shared or saved is kept until that ends.
            Task { @MainActor in StagedExportCoordinator.handleBackgroundAll() }
            // Plan JM P3: the question kept for the recogniser comparison is the same bargain.
            Task { @MainActor in self?.transcriptionService.forgetKeptUtterance() }
        }

        // Hands-free "new topic" — the `new_topic` tool posts this when the model calls it
        // mid-turn. It only *records* the request: retiring the phone's history here, as this
        // observer used to, left every remote backend still holding the conversation.
        configureConversationReset()
        configureGuidedJobFlow()
        configureScanAssist()
        NotificationCenter.default.addObserver(forName: .ogNewTopicRequested, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                await self?.conversationReset.requestReset(source: .modelToolCall)
            }
        }

        // Wire camera frames for realtime sessions:
        // Direct push: CameraService streams frames to whichever session is active.
        // Frame pinning (Plan CE) gates ONLY this model-facing path: while a pin is held, live
        // frames are suppressed and the pinned frame is re-injected on a heartbeat (sharp-inject,
        // bypassing the throttler, so the model's copy is exactly the on-screen frame). Every
        // other framePublisher consumer keeps receiving live frames.
        cameraService.onVideoFrame = { [weak self] image in
            guard let self else { return }
            let pinned = Config.framePinEnabled && self.framePin.isPinned
            switch self.framePinGate.evaluate(isPinned: pinned, now: Date().timeIntervalSinceReferenceDate) {
            case .suppress:
                return
            case .resendPinned:
                self.injectPinnedFrame()
                return
            case .deliverLive:
                // CO Item 0: bystander blur, applied where the frame leaves for a third-party
                // model. Throttled to ~1 fps by this point, so the Vision pass is affordable here
                // in a way it would not be on the recording path.
                guard let outbound = self.liveSessionFrame(image) else { return }
                if self.currentMode == .geminiLive {
                    self.geminiLiveSession.submitVideoFrame(outbound)
                } else if self.currentMode.usesOpenAIRealtimeTransport {
                    self.openAIRealtimeSession.submitVideoFrame(outbound)
                }
            }
        }

        // Polling fallback for both session managers — a held pin substitutes for the live frame
        // A held pin is already filtered at pin time (CO Item 0), so only the live fallback needs
        // a pass here — re-blurring an already-blurred pin every poll would burn a Vision pass to
        // no effect.
        // FD P0: a poll answers "what is the model looking at right now", so the live branch is
        // gated on fresh visual evidence rather than on a picture existing. A held or aged frame
        // pushed into a live session is indistinguishable, to the model and to the wearer, from a
        // current one — and the session keeps asking, so one stale answer becomes every answer.
        // A *pin* is exempt and deliberately so: a held pin IS the referent the wearer chose.
        geminiLiveSession.onRequestVideoFrame = { [weak self] in
            guard let self else { return nil }
            if Config.framePinEnabled, let pinned = self.framePin.pinnedFrame { return pinned }
            guard self.cameraService.readinessNow.hasFreshVisualEvidence,
                  let live = self.cameraService.latestFrame else { return nil }
            return self.liveSessionFrame(live)
        }
        openAIRealtimeSession.onRequestVideoFrame = { [weak self] in
            guard let self else { return nil }
            if Config.framePinEnabled, let pinned = self.framePin.pinnedFrame { return pinned }
            guard self.cameraService.readinessNow.hasFreshVisualEvidence,
                  let live = self.cameraService.latestFrame else { return nil }
            return self.liveSessionFrame(live)
        }

        // Location context for both
        geminiLiveSession.locationContext = { [weak self] in
            return self?.locationService.locationContext
        }
        openAIRealtimeSession.locationContext = { [weak self] in
            return self?.locationService.locationContext
        }

        // Camera start request — shared between both session managers.
        //
        // Plan EW: a claim, not a bare `startStreaming()`. A live session is a long-lived owner of
        // the camera, and the two things it has to get right on the way out are the two things a
        // claim already answers — stop the stream if this session started it, and leave it alone
        // if the wearer had it open first. It also makes the failed-start path honest: the session
        // gives the claim straight back instead of leaving the glasses streaming to nobody.
        let cameraStartHandler: () async -> Bool = { [weak self] in
            guard let self else { return false }
            let alreadyRunning = self.cameraService.isStreaming
            do {
                try await self.cameraService.claimStream(for: .liveSession)
                // A stop that overtook the cold start leaves nothing claimed and nothing running.
                guard self.cameraService.holdsStreamClaim(.liveSession) else {
                    PrivacyLog.camera(.glasses, .sessionAttemptFailed,
                                      detail: PrivacyToken("supersededByStop"))
                    return false
                }
                PrivacyLog.camera(.glasses, .started,
                                  detail: PrivacyToken(alreadyRunning ? "alreadyStreaming" : "sessionRequest"))
                return true
            } catch {
                PrivacyLog.camera(.glasses, .sessionAttemptFailed, error: SafeErrorSummary(error))
                return false
            }
        }
        let cameraStopHandler: () async -> Void = { [weak self] in
            await self?.cameraService.releaseStream(for: .liveSession)
        }
        geminiLiveSession.onRequestStartCamera = cameraStartHandler
        openAIRealtimeSession.onRequestStartCamera = cameraStartHandler
        geminiLiveSession.cameraFailureNotice = { [weak self] in
            self?.cameraService.streamingFailureNotice
        }
        openAIRealtimeSession.cameraFailureNotice = { [weak self] in
            self?.cameraService.streamingFailureNotice
        }
        geminiLiveSession.onRequestStopCamera = cameraStopHandler
        openAIRealtimeSession.onRequestStopCamera = cameraStopHandler
        connectGPTLive()
        // Plan FF P1/PR5 over FD P1: the reconnect path reads the camera's own snapshot before it
        // decides whether a start is even permissible. A paused stream is waited out, never started
        // into — `LiveRecoveryCameraPolicy` is where that is expressed.
        // It is also how a session notices mid-conversation that the pictures stopped.
        geminiLiveSession.cameraReadiness = { [weak self] in
            self?.cameraService.readinessNow ?? .cleared(session: 0)
        }
        openAIRealtimeSession.cameraReadiness = { [weak self] in
            self?.cameraService.readinessNow ?? .cleared(session: 0)
        }

        configureLockedSessions()

        // Wire Watch app connectivity
        WatchConnectivityManager.shared.appState = self
        WatchConnectivityManager.shared.activate()

        // Agent personality: start scheduler if enabled
        agentScheduler.appState = self
        agentNotificationQueue.appState = self
        // No mode is in use at launch (`activePersona` starts nil and nothing reads it back), so
        // its stored mirror must not still name the mode in use when the app last died: one put
        // in use for a result's reply, a Siri ask, or a conversation.
        Config.setActivePersonaId(nil)
        if Config.agentModeEnabled {
            agentScheduler.start()
        }
        // Plan LM P1: goal check-ins are the first participant in the shared background wake. They
        // check Agent Mode themselves, so registering them with it off asks iOS for nothing.
        BackgroundRefreshCoordinator.shared.add(agentScheduler.goalCheckInBackgroundParticipant())
        // Plan LM P3: prompt tasks on a cloud model are the second, after the check-ins (which make
        // no model call and so go first in a short wake).
        BackgroundRefreshCoordinator.shared.add(agentScheduler.promptTaskBackgroundParticipant())
        BackgroundRefreshCoordinator.shared.add(agentRelayBackgroundParticipant())
        // Plan LM P5: the price watches after them, one web search each.
        BackgroundRefreshCoordinator.shared.add(priceChecks.backgroundParticipant())

        setupServiceCallbacks()

        HomeDataAsk.noteLaunch(setupShowing: setupShowing)

        // Defer the SDK's Bluetooth prompt until the user is past onboarding.
        // startPermissionRequiringServices() itself observes + auto-connects — calling those
        // two here as well DOUBLED every glasses listener (device-traced: every registration/
        // devices/permission log line appeared twice from launch).
        // `isPastOnboarding`, not `hasCompletedOnboarding`: the latter leaves a user who saved a
        // key without finishing onboarding with the glasses stack permanently off.
        if Config.isPastOnboarding {
            startPermissionRequiringServices()
        }

        // Start proactive calendar alerts — speaks through TTS when events are imminent,
        // and mirrors a richer notification card to the in-lens HUD.
        proactiveAlerts.onAlert = { [weak self] message, urgency in
            guard let self else { return }
            self.glassesDisplay.showNotification(title: String(localized: "Reminder"), body: message, icon: .calendar)
            // Its notification is posted either way (`ProactiveAlertService.deliverAlert`).
            guard AgentSpeechRoute.maySpeakNow else { return }
            Task {
                await self.speechService.speak(message, source: .alert, urgency: urgency, mirrorToHUD: false)
            }
        }
        proactiveAlerts.onDigestItem = { [weak self] id, message, eventDate, urgency in
            self?.notificationDigest.ingest(
                id: id,
                source: .proactive,
                title: message,
                priority: urgency == .high ? .high : .medium,
                threadKey: id,
                eventDate: eventDate
            )
        }
        proactiveAlerts.onMeetingAgenda = { [weak self] offer in
            guard let self, self.playbookStore.offerMeetingAgenda(offer) else { return }
            let line = String(localized: "This meeting has an agenda with \(offer.items.count) items. Say \"start the agenda\" to follow it.")
            guard AgentSpeechRoute.maySpeakNow else {
                AgentMessageNotification.postToCenter(
                    AgentMessageNotification.request(from: String(localized: "Reminder"), message: line, sound: false))
                return
            }
            Task { await self.speechService.speak(line, source: .alert) }
        }
        proactiveAlerts.onCheck = { [weak self] now in
            self?.playbookStore.expireMeetingAgenda(now: now)
        }
        wireTripReminders()
        proactiveAlerts.start()

        // Configure Live Coach (Plan C) with this AppState's services so the live_coach tool can run.
        LiveCoachService.shared.configure(camera: cameraService, llm: llmService, tts: speechService)

        // Wire the presence-aware throttle (Plan W) into the loops + signal sources.
        configurePresence()

        // Wire the battery/thermal power posture (Plan BV) to the device signals.
        configurePower()
        myDayDelivery.start()
        priceChecks.start()

        // Tell VoiceOver what the session is doing (Plan DF P2).
        configureAccessibilityAnnouncements()

        // Remote Agent Harness (Plan N): build the harness registry (OpenClaw + Custom URL) and
        // narrate via TTS. Gated at the tool layer by Config.agentModeEnabled.
        AgentSessionService.shared.configure(registry: makeAgentRegistry(), speak: { [weak self] line in
            Task { @MainActor in await self?.speechService.speak(line, source: .progress) }
        })
        // Plan IC: a Claude Code session open on a computer the wearer paired.
        AgentSessionService.shared.computers = PairedComputerAgents(
            store: { [weak self] in self?.agentRelayWiring.computers },
            client: HTTPComputerClient(), allowed: { AgentRelayWiring.computersAllowed },
            isInUse: { [weak self] in self?.agentRelayWiring.isInUse == true })
        // Plan FE P4: the final result summary goes through the *reporting* speaker, so the
        // session learns whether playback completed, was talked over, or never happened — the
        // thing a fire-and-forget `Task { speak(line) }` could never tell it. Progress narration
        // above stays fire-and-forget: nobody acts on how a progress line landed.
        AgentSessionService.shared.speakResult = { [weak self] line in
            guard let self else { return .failed(reason: "the app was torn down") }
            // Shown as an agent's message is: in the computer's name, and never sent to a model.
            if let answer = self.computerAnswer.take(from: AgentSessionService.shared) {
                self.showAgentWords(answer.words, from: answer.computer)
            }
            return await self.speechService.speakReporting(line, source: .reply)
        }
        // The crash window: a record of what was read out survives a relaunch, so a result whose
        // playback we never saw finish is hedged rather than claimed or forgotten.
        AgentSessionService.shared.deliveryStore = AgentDeliveryRecordStore.shared
        // BN P1: a `code_agent confirm` tool call only raises the user-distinct consent prompt —
        // it can never approve itself (the prompt-injection → self-approved-push hole).
        AgentSessionService.shared.requestUserConsent = { [weak self] request in
            guard let self else { return .declined }
            return await self.toolConfirmationCoordinator.requestConfirmation(
                toolName: "code_agent", summary: request.summary, source: request.source,
                spokenPrompt: request.spokenOverride, detail: request.detail, hasMoreOnPhone: request.hasMoreOnPhone)
        }
        // Plan FE P1: the free-text half of the same boundary — the card shows the answer, the
        // wearer can edit it, and only what they confirm is forwarded to the agent.
        AgentSessionService.shared.requestUserText = { [weak self] request, draft in
            guard let self else { return .declined }
            return await self.toolConfirmationCoordinator.requestTextAnswer(
                toolName: "code_agent", summary: request.summary, source: request.source,
                prefill: draft)
        }

        // Plan CN: the pin/camera facts the attachment policy needs, and the frame itself.
        AgentSessionService.shared.attachmentContext = { [weak self] in
            guard let self else { return (pinHeld: false, pinAge: nil, cameraStreaming: false) }
            let pinned = Config.framePinEnabled && self.framePin.isPinned
            // The policy is deciding whether a live frame is worth attaching, so the fact it
            // needs is whether one can be had — not whether a stream object exists.
            return (pinHeld: pinned,
                    pinAge: self.framePin.pinnedAt.map { Date().timeIntervalSince($0) },
                    cameraStreaming: self.cameraService.readinessNow.hasFreshVisualEvidence)
        }
        AgentSessionService.shared.resolveAttachment = { [weak self] decision in
            guard let self, case .attach(let source) = decision else { return nil }
            // A pin is already privacy-filtered at pin time (CO Item 0); a live frame is filtered
            // here, under `.agentAttachment`, before any of it leaves the device.
            let frame: UIImage?
            switch source {
            case .pinned: frame = self.framePin.pinnedFrame
            case .live:
                // FD P0: an attachment is evidence handed to an agent, so the live branch needs a
                // current view. Without this, a task dispatched minutes after the camera stopped
                // would still carry the last frame it ever saw, captioned as what the wearer is
                // looking at.
                frame = self.cameraService.readinessNow.hasFreshVisualEvidence
                    ? self.cameraService.latestFrame.map {
                        self.privacyFilter.filtered($0, for: .agentAttachment)
                    }
                    : nil
            }
            guard let frame,
                  let raw = frame.jpegData(compressionQuality: 0.9) else { return nil }
            // Same bounded encoding every other outbound image uses — no second size policy.
            let prepared = LLMImagePreparer.prepared(raw)
            guard !LLMImagePreparer.isDegenerate(prepared) else {
                // A blank tells the agent the camera saw nothing, which is worse than sending
                // no image at all.
                PrivacyLog.camera(.glasses, .frameRejected, detail: PrivacyToken("degenerate"))
                return nil
            }
            return AgentTaskAttachment(jpeg: prepared, source: source, pixelSize: frame.size)
        }

        // Configure Navigation Assist (Plan J) similarly.
        NavigationAssistService.shared.configure(camera: cameraService, llm: llmService, tts: speechService)
        NavigationAssistService.shared.glassesDisplay = glassesDisplay
        NavigationAssistService.shared.claimCamera = { [weak self] in
            guard let self else { return false }
            do {
                try await self.cameraService.claimStream(for: .walkingGuidance)
                return true
            } catch { return false }
        }
        NavigationAssistService.shared.releaseCamera = { [weak self] in
            await self?.cameraService.releaseStream(for: .walkingGuidance)
        }

        // First-Aid / Emergency Assist (Additional Capabilities) — spoken protocol coach + CPR metronome.
        FirstAidAssistService.shared.configure(tts: speechService, glassesDisplay: glassesDisplay, location: locationService)

        // Configure Structured Vision (vision_assess / read-the-instrument) similarly.
        StructuredVisionService.shared.configure(camera: cameraService, llm: llmService, tts: speechService)
        StructuredVisionService.shared.glassesDisplay = glassesDisplay
        // Speak the AI-interaction disclosure the first time an assessment lands in a session.
        StructuredVisionService.shared.announceDisclosure = { [weak speechService] disclosure in
            Task { await speechService?.speak(disclosure, source: .disclosure, mirrorToHUD: false) }
        }

        // Configure Safety Assessment (HECA) — runs through the structured-vision provider layer.
        SafetyAssessmentService.shared.configure(camera: cameraService, llm: llmService)

        // Visual State Memory (Plan AV) — the keyframe describe needs a vision LLM.
        VisualStateService.shared.llm = llmService

        // Health-Safety Advisor (Plan AB) — grounded long-tail reasoning for "is this safe for me?".
        HealthSafetyAdvisor.shared.llm = llmService

        // Apply any saved LLM pricing overrides into the live table (Plan AU editor).
        Config.applyModelPricingOverrides()

        // Projects (Plan AN) — grounds the prompt in the active project's documents.
        ProjectContextService.shared.configure(
            documentStore: documentStore,
            activeProjectId: { [weak self] in self?.activePersona?.id },
            activeProjectName: { [weak self] in self?.activePersona?.displayName },
            activeTour: { [weak self] in self?.activePersona?.tour.flatMap { TourLock.isUsable($0) ? $0 : nil } }
        )

        // Configure Study Mode — generates decks from documents via the text→JSON LLM call;
        // camera enables the hands-free scan → OCR source.
        // Field Assist vaults retrieve their imported manuals (reference tier) from the shared store.
        FieldSessionService.shared.documentStore = documentStore
        FieldSessionService.shared.learningEntries = LearningEntryStore.shared
        FieldSessionService.shared.companyExperience = CompanyExperienceStore.shared
        // Team learnings publish into the same store (Plan FP P2/P3): approvals on a reviewer
        // device, and decisions accepted from a bundle on any phone.
        LearningReviewService.shared.documentStore = documentStore
        LearningBundleIntake.shared.documentStore = documentStore
        // Filing, amending or withdrawing a finding queues the phone's candidates for the
        // organisation's endpoint, when it has one and it is allowed (FP §2: sending is part of
        // capture). Without an endpoint nothing is queued: the composer and share sheet are the
        // route, and `sent` is set only when a bundle really leaves.
        // Plan NG: in a company that reviews learnings in the portal, the candidate itself is queued
        // for the portal instead, and never also bundled for an endpoint.
        LearningCandidateService.shared.onChange = { [weak self] candidate in self?.queueTeamLearningCandidates(candidate) }
        // Finish any manual removal a previous run was interrupted part-way through. Ordering is
        // not what makes this safe — a pending removal's manual is already excluded from retrieval
        // and from being opened, whether or not this has run yet — but leaving one unfinished would
        // leave a manual unreachable forever.
        Task { await VaultManualRemoval.recoverPendingRemovals(documentStore: documentStore) }
        // Manuals indexed before passages knew their place on the page get it from the vault's own
        // file, so "show me the page" can mark the passage without a re-import (Plan IN P0).
        // Queued behind removal recovery by the per-vault lock it takes.
        // Vault manuals are indexed and searched with Field Assist's own model (Plan IV P4), set
        // before anything is imported; the re-index onto it runs after the location migration.
        documentStore.fieldAssistEmbedder = Embedder.fieldAssist()
        // A manual in another script is embedded with its own script's model (Plan JY P1): adding
        // one asks for that model and waits briefly for it, the models of the phone's languages
        // are fetched ahead while My Manuals or Field Assist is in use, and a model that lands
        // re-indexes the vaults onto it.
        documentStore.scriptModelRequest = { script in await ScriptModelAssets.shared.requestAndWait(script) }
        ScriptModelAssets.shared.onArrival = { [weak documentStore] _ in
            guard let documentStore else { return }
            VaultEmbeddingUpgrade.start(store: documentStore)
        }
        ScriptModelAssets.shared.prepareForManualsIfInUse()
        // A re-index stops for a live turn and carries on after it.
        VaultEmbeddingUpgrade.shared.seams.isTurnLive = { [weak self] in self?.isTurnLiveForIndexing ?? false }
        Task { [documentStore] in
            // The search-trained model (Plan KQ P2) loads before the first re-index pass, so a
            // vault already on it isn't started towards the fallback during the ~3.5 s load.
            if Config.fieldAssistManualSearchModel == .searchTrained, await SearchModelRuntime.load() {
                documentStore.fieldAssistEmbedder = Embedder.fieldAssist()
            }
            await VaultEmbeddingUpgrade.shared.requestMissingModel()
            await PassageLocationMigration.run(store: documentStore)
            VaultEmbeddingUpgrade.start(store: documentStore)
            // The developer's retrieval run (Plan NY P2), once the manual-search model and the
            // re-index are under way: nothing at all unless its launch argument switched it on.
            RetrievalPhoneRun.startIfEnabled(documentStore: documentStore, llm: self.llmService)
        }
        // Plan KQ P2b: a profile that pins (or stops pinning) the manual-search model moves the
        // vaults as the Settings picker would; a pass with nothing to do changes nothing.
        NotificationCenter.default.addObserver(forName: .orgPolicyDidChange, object: nil, queue: .main) { [weak documentStore] _ in
            guard let documentStore else { return }
            Task { @MainActor in
                if Config.fieldAssistManualSearchModel == .searchTrained { await SearchModelRuntime.load() }
                VaultEmbeddingUpgrade.start(store: documentStore)
            }
        }
        StudyService.shared.configure(llm: llmService, documentStore: documentStore, tts: speechService, camera: cameraService)

        // Reading companion (Plan BT) — camera frames for page turns, Study Mode for the
        // end-of-session deck, DocumentStore for P4 reference copies, HUD for the recap card.
        ReadingCompanionService.shared.configure(camera: cameraService, study: StudyService.shared,
                                                 documents: documentStore)
        ReadingCompanionService.shared.glassesDisplay = glassesDisplay
        // The consumers that hold the stream without claiming it — the same set `LivePreviewView`
        // checks before closing a stream on disappear. `CameraService` needs the same answer for
        // the claim path, so both read one closure body.
        let unclaimedStreamConsumers: () -> Bool = { [weak self] in
            guard let self else { return false }
            return self.videoRecorder.isRecording || self.broadcastService.isBroadcasting
                || self.webRTCStreaming.isStreaming || self.geminiLiveSession.isActive
                || self.openAIRealtimeSession.isActive
        }
        cameraService.otherStreamConsumersActive = unclaimedStreamConsumers
        // The reading companion still stops the stream itself rather than through a claim, so it
        // has to be told about claims explicitly — otherwise "I'm done reading" would stop a camera
        // that continuous narration is walking the wearer down a corridor with.
        ReadingCompanionService.shared.otherStreamConsumersActive = { [weak self] in
            guard let self else { return false }
            return unclaimedStreamConsumers() || self.cameraService.hasStreamClaims
        }

        // Skill Self-Evolution (Plan AW) — give the loop its LLM analyzer. The capture hook
        // (NativeToolRouter) feeds tool-error samples; this completes the loop so proposals reach the
        // review inbox. Agent-Mode-gated throughout; inert until the user turns Agent Mode on.
        let llm = llmService
        SkillEvolutionService.shared.analyzer = LLMSkillEvolutionAnalyzer(complete: { system, user in
            try await llm.completeStateless(user, system: system)
        })

        // DK — remove the former durable plaintext index, then build a disposable recall projection
        // only while the authoritative conversation store is unlocked.
        conversationStore.recallCoordinator = conversationRecallCoordinator
        // Plan PH P2: what the recordings say is found the same way, and only while it is unlocked.
        conversationRecallCoordinator.recordings = { [weak self] in self?.recordedSessionStore.sessions ?? [] }
        recordedSessionStore.onChange = { [weak self] in self?.conversationRecallCoordinator.apply($0) }
        RecallService.shared.recordingTitle = { [weak self] in self?.recordedSessionStore.title(of: $0) }
        conversationRecallCoordinator.start(
            threads: conversationStore.threads,
            isLocked: conversationStore.isLocked,
            legacyDirectory: conversationStore.storageDirectory
        )
        // Plan MX P4: the meeting summary's notes are written by the model, through the same
        // stateless completion the meeting assistant's rounds use (so HIPAA mode, Medical Local Only
        // and the active model apply exactly as there), off the turn's own accounting. It never
        // runs inside a turn: the turn that asked waits on nothing, the notes are written once it
        // is over, and P6's owed notes when the app is in front again. (The call works in a
        // history of its own, so a turn beside it is safe; the timing keeps the reply quick.)
        let notesLLM = llmService
        MeetingNotesService.shared.configure(.init(
            complete: { system, user in
                try await TurnRecorder.offTurn { try await notesLLM.completeStateless(user, system: system) }
            },
            route: { [weak self] in
                let model = notesLLM.statelessModel()
                return MeetingNotesRoutePolicy.Inputs(
                    provider: model?.llmProvider,
                    contextTokens: model.flatMap(MeetingNotesService.contextTokens(for:)),
                    isOnline: self?.reachability.isOnline ?? true,
                    appActive: UIApplication.shared.applicationState == .active)
            },
            turnInFlight: { notesLLM.isTurnInFlight || notesLLM.isProcessing },
            completeNote: { record, notes in MeetingSummaryTool.completeSavedNote(record, with: notes) }))

        RecallService.shared.configure(coordinator: conversationRecallCoordinator) { [weak self] question, hits in
            let recordingTitle = RecallService.shared.recordingTitle
            guard let self else { return RecallService.fallbackSummary(hits, recordingTitle: recordingTitle) }
            let prompt = RecallService.summarizationPrompt(question: question, hits: hits, recordingTitle: recordingTitle)
            return (try? await self.llmService.completeStateless(prompt.user, system: prompt.system))
                ?? RecallService.fallbackSummary(hits, recordingTitle: recordingTitle)
        }

        // Memory & Recall Phase 3 — the self-improving loop: nudge (or, in Agent Mode, silently
        // save) durable facts + repeated multi-step requests. Presence-aware; off by default.
        MemoryLoopService.shared.configure(presence: presenceMonitor) { [weak self] message in
            Task { @MainActor in
                await AgentSpeechRoute.say(orPost: AgentMessageNotification.request(
                    id: "memory", from: String(localized: "Memory"), message: message)) {
                    await self?.speechService.speak(message, source: .alert)
                }
            }
        }
        // A silently saved fact belongs to the conversation it was said in: that is what lets the
        // brain tell "heard twice in two conversations" from "restated in one breath".
        MemoryLoopService.shared.conversationStore = conversationStore
        // ...and, when the wearer has switched enrichment on, the loop's one way to ask a model
        // what the patterns missed. A closure, so the loop holds no model and can reach nothing
        // on its own.
        MemoryLoopService.shared.completeStructured = { [weak self] system, text, schema in
            guard let self else { return nil }
            return await self.llmService.completeStructured(
                systemPrompt: system, userText: text, jsonSchema: schema)
        }

        // ...and when a conversation is left behind, the brain revises itself: what two sessions
        // corroborated becomes permanent, a newer answer retires the one it replaced, and a claim
        // heard once a fortnight ago and never again is dropped. One seam, so no caller has to
        // remember to run it.
        conversationStore.onThreadLeft = { [weak self] sessionID in
            BrainStore.shared.distill(sessionID: sessionID)
            // Plan LQ: the left conversation's note, after the turn that left it is answered.
            self?.noteConversationLeft(sessionID)
        }
        // Plan LQ: a reply records who answered it, so a note goes only where the words went.
        conversationStore.answerProvider = { Config.activeModel?.llmProvider.rawValue }
        // Only conversations left from now on are ever picked up by the backlog (decision 7).
        _ = ConversationDigestBacklogLedger().since()

        // Memory & Recall Phase 4 — on-device usage insights from conversation history.
        InsightsService.shared.configure(conversationStore: conversationStore)

        // Field Assist Phase 5 (Plan K2): expert stream bridge for escalations. Transport
        // (MJPEG / WebRTC) is selected in Settings; MJPEG is the working default.
        EscalationCoordinator.shared.bridge = ExpertStreamBridge(
            streamer: webRTCStreaming, framePublisher: outboundFrames.publisher)

        // Plan M3: hand the audio session to a live expert call (pause TTS + wake word), and
        // refuse to start one while a realtime voice session (Gemini Live / OpenAI Realtime)
        // already owns the mic — only one audio owner at a time.
        ExpertCallAudioCoordinator.shared.control = AppExpertCallAudioControl(
            wakeWord: wakeWordService, tts: speechService)
        ExpertCallAudioCoordinator.shared.isRealtimeSessionActive = { [weak self] in
            (self?.geminiLiveSession.isActive ?? false) || (self?.openAIRealtimeSession.isActive ?? false)
        }

        // MCP Glasses server (Plan E, dev-only) — configure and start if both gates are on.
        MCPGlassesServer.shared.configure(camera: cameraService, tts: speechService,
                                          glassesDisplay: glassesDisplay)
        MCPGlassesServer.shared.startIfEnabled()

        // Pre-fetch Home Assistant entity cache for fuzzy matching
        Task { await HomeAssistantEntityCache.shared.refreshIfNeeded() }

        // Wire geofence alerts — speak via TTS when entering/leaving a region, and
        // mirror a location notification card to the in-lens HUD.
        if let geofenceTool = nativeToolRegistry.tool(named: "geofence") as? GeofenceTool {
            geofenceTool.onAlert = { [weak self] message, urgency in
                guard let self else { return }
                self.glassesDisplay.showNotification(title: String(localized: "Location"), body: message, icon: .location)
                // Plan BZ: geofence transitions feed the digest (near-dup dedup absorbs bounces).
                self.notificationDigest.ingest(source: .geofence, title: message,
                                               priority: urgency == .high ? .high : .medium)
                // Its notification is posted either way (`GeofenceTool.handleRegionEvent`).
                guard AgentSpeechRoute.maySpeakNow else { return }
                Task {
                    await self.speechService.speak(message, source: .alert, urgency: urgency, mirrorToHUD: false)
                }
            }
            // BK P1: wire the region-event forwarders (via LocationService's single delegate) and
            // re-arm saved geofences. Without this the alert path was dead code.
            geofenceTool.activate()
        }

        // OpenClaw WebSocket — triage notifications through the agent before speaking
        openClawEventClient.onNotification = { [weak self] message in
            guard let self else { return }
            Task { @MainActor in
                await self.triageOpenClawNotification(message)
            }
        }
        // Plan AR: the gateway settings show the live connection and any pairing the wearer
        // started. The snapshot is read on the client's own thread, in step with the status.
        openClawEventClient.onPairingStatusChange = { [weak self] status in
            guard let self else { return }
            let snapshot = self.openClawEventClient.pairingSnapshot(status: status)
            Task { @MainActor in self.gatewayPairing = snapshot }
        }
        // Remote invoke (Plan BH): gateway-initiated device commands. Parser/policy/reply are
        // pure and tested; the policy denies everything while Agent Mode is off, before the
        // executor is ever consulted. Every exchange is audited (gateway settings).
        openClawEventClient.onRemoteRequest = { [weak self] frame, respond in
            guard let self else { return }
            Task { @MainActor in
                if let reply = await self.remoteInvoke.handleFrame(frame) {
                    respond(reply)
                }
            }
        }
        // Sync gateway memories when OpenClaw connects
        openClawBridge.onGatewayConnected = { [weak self] in
            guard let self else { return }
            Task { @MainActor in
                await self.userMemory.syncFromGateway()
            }
        }

        // Plan EH P1: a delegated task the wearer stopped waiting on has answered. It is the
        // answer to their own question, so it is announced as one — not handed to the triage
        // pass built for unsolicited content, which would judge it on newsworthiness.
        openClawBridge.onLateResult = { [weak self] text in
            guard let self else { return }
            self.agentNotificationQueue.enqueue(message: "From OpenClaw: \(text)", source: "openclaw")
        }

        // Streaming TTS — speak partial gateway results as they arrive
        openClawBridge.onStreamChunk = { [weak self] chunk in
            guard let self else { return }
            Task { @MainActor in
                // Append to visible response and queue for speech
                self.lastResponse += chunk
                await self.speechService.speakStreaming(chunk, source: .reply)
            }
        }

        // BK P0: only start the inbound event loop (→ LLM triage → outbound delegate) when the
        // gateway is an active agentic capability. `connect()` re-checks this itself, too.
        if Config.isOpenClawAgentActive {
            openClawEventClient.connect()
            Task { await openClawBridge.checkConnection() }
        }

        // Hermes agent bridge (Plan CL P5): eyes on request, events into the field log.
        //
        // Plan JP: the bridge's photo leaves the phone for another machine, so it goes through the
        // privacy chokepoint like every other remote-agent still (`agentAttachment`). It used to
        // send `capturePhoto()` bytes as they came off the glasses. A picture that cannot be
        // prepared is an error, which the bridge is told as `photo_error` — never the raw pixels.
        hermesBridge.photoProvider = { [weak self] in
            guard let self, self.isConnected else {
                throw NSError(domain: "HermesBridge", code: 3,
                              userInfo: [NSLocalizedDescriptionKey: GlassesSupportPolicy.isSupported
                                ? "Glasses camera unavailable" : "Camera unavailable"])
            }
            let still = await self.cameraService.filteredStill(for: .agentAttachment, source: .photoOnly)
            guard let jpeg = still.jpegData(compressionQuality: 0.85) else {
                throw NSError(domain: "HermesBridge", code: 4,
                              userInfo: [NSLocalizedDescriptionKey: GlassesSupportPolicy.isSupported
                                ? "Glasses picture unavailable" : "Camera picture unavailable"])
            }
            return jpeg
        }
        hermesBridge.onDebugEvent = { [weak self] event in
            self?.addDebugEvent(event)
        }
        hermesAgent.onDebugEvent = { [weak self] event in
            self?.addDebugEvent(event)
        }
        // Plan JP: an install that already had a bridge host keeps the bridge; write the default
        // down before anything reads it, so a host typed later cannot flip the kind.
        Config.settleHermesConnectionKind()
        // Only the bridge-script kind holds a socket (`isEnabled` checks the kind).
        if hermesBridge.isEnabled {
            hermesBridge.connect()
        }

        // Privacy filter — apply saved preference
        privacyFilter.isEnabled = Config.privacyFilterEnabled
        settleBystanderBlurDefault()
        // Plan CP: attached once, for the app's lifetime. While the filter is off this is a plain
        // passthrough (no queue hop, no copy), so there is no cost to leaving it wired in — and
        // wiring it here rather than per-stream means a consumer cannot accidentally subscribe to
        // the raw publisher and bypass the blur.
        outboundFrames.attach(to: cameraService.framePublisher)
        // W04.1: the same filter, for the still readers. Wired once here for the same reason the
        // relay is — a reader must not be able to obtain a still the blur never saw.
        cameraService.privacyFilter = privacyFilter
        // Instant Replay: whatever a crash left in the buffer is not a buffer of any stream
        // running now; then the buffer is wired onto the relay, to run only alongside a stream.
        ReplayBufferService.removeLeftovers()
        connectInstantReplay()
    }

    /// Switch between app modes: Direct, Gemini Live, or OpenAI Realtime.
    /// Tears down the current mode's audio and starts the new one.
    ///
    /// Fire-and-forget form, kept because most callers are SwiftUI actions with nothing to wait
    /// for. Anything that needs the switch to be *finished* — the live-session activator, which
    /// used to guess at it with a fixed sleep — awaits `performModeSwitch(to:)` instead.
    func switchMode(to mode: AppMode) {
        Task { await performModeSwitch(to: mode) }
    }

    /// The switch, awaited to completion: teardown, the audio settle, the new mode's substrate,
    /// and the Plan CF redial when there was a call to redial.
    func performModeSwitch(to mode: AppMode) async {
        guard mode != currentMode else { return }
        liveByVoice.modeSwitches += 1
        // The end of the switch is where the listener comes back, whichever mode it is.
        defer {
            liveByVoice.modeSwitches -= 1
            if !liveHoldsMicrophone { restoreListenerAfterLive() }
        }
        let oldMode = currentMode
        currentMode = mode
        Config.setAppMode(mode)

        // Plan CF: was a live call in progress? Captured BEFORE teardown — the policy turns
        // this into an auto-redial so switching brains mid-call doesn't go silently dead.
        let wasSessionActive = (oldMode == .geminiLive && geminiLiveSession.isActive)
            || (oldMode.usesOpenAIRealtimeTransport && openAIRealtimeSession.isActive)
        let actions = ModeSwitchPolicy.actions(from: oldMode, to: mode,
                                               wasSessionActive: wasSessionActive,
                                               autoRedial: Config.modeSwitchAutoRedialEnabled)
        // Plan CE interplay (open question resolved "yes" in CF): a redial carries a held pin
        // into the new session — the referent is the user's intent, not the session's lifetime.
        // Only a non-redialing switch releases it.
        if !actions.contains(.startSession(mode)) {
            releaseFramePin(trigger: .modeSwitch)
        }

        // Plan HY P0: the words travel too. Read BEFORE the teardown below — `stopSession()`
        // resets the recorder — and drop any seed an earlier switch left unconsumed first, so a
        // stale block cannot ride into an unrelated session.
        clearUnconsumedModeSwitchSeed()
        let oldTurns = realtimeManager(for: oldMode)?.handoverTurns ?? []
        let directTurns = oldMode == .direct && mode.isRealtime ? directHandoverTurns() : []
        var seed = ModeSwitchHandover.seed(from: oldMode, to: mode, actions: actions,
                                           oldRecorderTurns: oldTurns, directTurns: directTurns,
                                           now: Date())

        for action in actions {
            switch action {
            case .teardown(let target):
                switch target {
                case .direct:
                    wakeWordService.stopListening()
                    speechService.stopSpeaking()
                    inConversation = false
                    isListening = false
                case .geminiLive:
                    geminiLiveSession.stopSession()
                    if !isLeavingInterpreter { await cameraService.tearDown() }
                case .openaiRealtime, .openaiCompatibleRealtime:
                    openAIRealtimeSession.stopSession()
                    await cameraService.tearDown()
                }

            case .settleDelay:
                // Brief delay for audio session to release
                try? await Task.sleep(
                    nanoseconds: UInt64(ModeSwitchPolicy.settleDelay * 1_000_000_000))

            case .startSubstrate(let target):
                switch target {
                case .direct:
                    // A line about the conversation that just ended comes first, and then the
                    // listener (`restoreListenerAfterLive`).
                    if !liveLineIsBeingSaid {
                        await startWakeWordIfListeningEnabled(PrivacyToken("modeSwitch"))
                    }
                case .geminiLive, .openaiRealtime, .openaiCompatibleRealtime:
                    // Nothing to start here for audio: a live session keeps running when the
                    // app is backgrounded on the `audio` background mode alone. The session
                    // manager's `RealtimeAudioEngine` holds a `.playAndRecord` session through
                    // `AudioSessionCoordinator`/`AudioSessionActivator` for as long as the
                    // session is up, which is what keeps capture and playback alive off-screen.
                    // Nor for the camera: the session claims it when one starts and gives it back
                    // when it ends (`LiveSessionCameraPolicy`). Starting it here, with no owner,
                    // left the capture LED on for as long as the mode stayed selected.
                    break
                }

            case .startSession(let target):
                // The redial. Errors surface exactly as a manual failed connect would —
                // the managers publish `connectionState`/`errorMessage` themselves, and the
                // automatic path must not swallow them.
                if let block = seed {
                    applyModeSwitchSeed(block, to: target)
                    seed = nil
                }
                switch target {
                case .geminiLive: await geminiLiveSession.startSession()
                case .openaiRealtime, .openaiCompatibleRealtime: await openAIRealtimeSession.startSession()
                case .direct: break   // policy never emits this
                }
                let ready = (target == .geminiLive && geminiLiveSession.isActive)
                    || (target.usesOpenAIRealtimeTransport && openAIRealtimeSession.isActive)
                if ready {
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    // Plan CE: re-push a held pin so the new brain sees the same referent.
                    if Config.framePinEnabled, framePin.isPinned {
                        injectPinnedFrame()
                        framePinGate.notePinnedPushed(now: Date().timeIntervalSinceReferenceDate)
                    }
                    PrivacyLog.app(.modeSwitchRedialed, detail: PrivacyToken(target.rawValue))
                } else {
                    PrivacyLog.app(.modeSwitchRedialFailed,
                                   detail: PrivacyToken(target.rawValue))
                }
            }
        }

        // Direct → live has no redial (the policy never starts a session from Direct): the seed
        // waits on the target manager for whatever start comes next.
        if let block = seed {
            applyModeSwitchSeed(block, to: mode)
        }
    }

    // MARK: - Mode-switch handover (Plan HY P0)

    /// The realtime manager that serves a mode, or nil for Direct.
    private func realtimeManager(for mode: AppMode) -> RealtimeSessionManager? {
        switch mode {
        case .geminiLive: return geminiLiveSession
        case .openaiRealtime, .openaiCompatibleRealtime: return openAIRealtimeSession
        case .direct: return nil
        }
    }

    /// The Direct thread, as the handover reads it: the active conversation's turns. Empty when
    /// conversation history is off, since then there is no thread on the phone to carry.
    private func directHandoverTurns() -> [ModeSwitchHandover.DirectTurn] {
        guard let id = conversationStore.activeThreadId,
              let thread = conversationStore.threads.first(where: { $0.id == id }) else { return [] }
        return ModeSwitchHandover.directTurns(from: thread.messages)
    }

    private func applyModeSwitchSeed(_ block: String, to mode: AppMode) {
        guard let manager = realtimeManager(for: mode) else { return }
        // A block already waiting there is the offline handoff's, set for this very switch — the
        // phone's own answers are the better record of what was just said, so it is left alone.
        guard manager.pendingResumeContext == nil else { return }
        manager.pendingResumeContext = block
        modeSwitchSeed = (mode, block)
        PrivacyLog.app(.modeSwitchSeeded, detail: PrivacyToken(mode.rawValue), characters: block.count)
    }

    /// Drop the block an earlier switch left unconsumed. Only that block: the offline handoff's is
    /// meant for the switch it precedes (`ModeSwitchHandover.clearsPendingSeed`).
    private func clearUnconsumedModeSwitchSeed() {
        defer { modeSwitchSeed = nil }
        guard let previous = modeSwitchSeed, let manager = realtimeManager(for: previous.mode),
              ModeSwitchHandover.clearsPendingSeed(pending: manager.pendingResumeContext,
                                                   seededBySwitch: previous.block) else { return }
        manager.pendingResumeContext = nil
    }

    /// Start services that require system permissions (Bluetooth, Location, Mic, HomeKit).
    /// Called after onboarding completes, or at init if onboarding is already done.
    func startPermissionRequiringServices() {
        // Plan JE: tell the widget whether this copy offers glasses before anything else it draws.
        if WidgetGlassesSupport.write(GlassesSupportPolicy.isSupported, to: SharedAppState.defaults) {
            WidgetCenterReloader().reloadHomeWidget()
        }
        // The route-change observer is SDK-free and wanted on every copy; the SDK observers and
        // the automatic connect are not started on a copy that offers no glasses.
        observeGlassesConnection()
        // Plan OC: Meta's observers and launch check only for Meta's glasses. Another family's
        // link is its own (HeyCyan glasses connect only when the wearer presses Connect).
        if GlassesSupportPolicy.metaLinkRuns {
            // Start glasses observers (requires Wearables.configure() first)
            glassesService.startObserving()
            autoConnectGlasses()
            #if DAT_MOCK_DISPLAY
            // Plan KV P4: the simulated Display, switched on at launch only when asked by argument.
            SimulatedDisplayLab.shared.launchHook(appState: self)
            #endif
        }

        // Mode-specific auto-start (mic permission). Plan FF P1/PR3: when the wearer has asked
        // for the Blind Assistant to start on launch, that decision is made *first* — its gate
        // contains the same registration wait the wake-word auto-start does, and letting both run
        // would start a listener only to tear it down again a moment later. A skip falls straight
        // through to the ordinary substrate.
        if Config.startBlindAssistantOnLaunch {
            Task { [weak self] in
                guard let self else { return }
                let outcome = await self.activateBlindAssistant(source: .launch)
                self.launchActivationDecided = true
                switch outcome {
                case .started, .alreadyActive:
                    break
                case .failed, .skipped, .cancelled:
                    self.startModeSubstrateOnLaunch()
                }
            }
        } else {
            launchActivationDecided = true
            startModeSubstrateOnLaunch()
        }
        // Never what asks, either of them: that waits for the first request that needs it.
        locationService.startTrackingIfAnswered()
        HomeKitTool.prepareSharedIfAsked()
    }

    /// What the current mode needs running when no live session is being started for it: the
    /// wake-word listener, which in a live mode starts the conversation (Plan OU). Nothing else —
    /// the session claims the glasses camera itself (`LiveSessionCameraPolicy`), so launching
    /// into a live mode no longer turns the capture LED on with nobody talking to it.
    private func startModeSubstrateOnLaunch() {
        autoStartListening()
    }

    // MARK: - Dictation in a noisy room (Plan JM P0)

    /// The contextual strings for the next dictation turn, from what the app holds right now.
    ///
    /// The Field Assist sources are read only while Field Assist is on, so a wearer who never uses
    /// it is not handed refrigerant names. Nothing about the customer or the site goes in —
    /// `DictationVocabulary.Input` has no field for it.
    func dictationVocabulary() -> [String] {
        var input = DictationVocabulary.Input(wakePhrases: Config.allActiveWakePhrases)
        if Config.fieldAssistEnabled {
            let field = FieldSessionService.shared
            let session = field.activeSession
            input.activeEquipment = field.activeEquipment ?? session?.equipment
            input.jobEquipment = session?.officeEquipment ?? []
            if !Config.organizationForbidsVanStock {
                input.vanStock = VanStockStore.shared.log.items
            }
            // The open job's vault, else the one new jobs start on, else none (Plan NN).
            if let vault = field.activeVault?.manifest
                ?? JobVaults.shared.settledVaultId.flatMap({ VaultRegistry.shared.manifest(id: $0) }) {
                input.vaults = [vault]
            }
            input.trades = FieldTradeSetting.current.trades
        }
        return DictationVocabulary.build(input)
    }

    /// Says, once per process, that the phone's mic hears better in a loud room.
    private var micRouteHint = MicRouteHintPolicy()

    /// The dictation turn now open was reopened after a reply (a follow-up), not opened by the
    /// wearer. A follow-up that hears nothing is the ordinary end of a conversation, not noise.
    private var dictationIsFollowUp = false

    /// A dictation turn ended on silence. On the glasses mic in Direct mode, the first turn the
    /// wearer opened that recognised nothing puts the hint on screen — shown, never spoken.
    private func noteDictationHeardNothing() {
        let outcome: MicRouteHintPolicy.TurnOutcome = dictationIsFollowUp ? .followUpUnanswered : .noSpeech
        dictationIsFollowUp = false
        // Plan JM P1: a turn the wearer opened that heard nothing counts toward "Type instead";
        // a follow-up nobody answered is the end of a conversation and counts for nothing.
        if outcome == .noSpeech { noteTypeInstead(.noSpeech) }
        guard micRouteHint.shouldHint(route: Config.micRoute, outcome: outcome, mode: currentMode) else { return }
        PrivacyLog.speech(.dictation, .micRouteHinted)
        NoticeCenter.shared.post(MicRouteHintPolicy.message, severity: .advisory, source: .app)
    }

    // MARK: Type instead and check before sending (Plan JM P1)

    /// The Voice tab offers a "Type instead" chip: speech has failed twice running, or the
    /// assistant said it did not understand. Driven only by `typeInstead`.
    @Published var showTypeInstead = false
    private var typeInstead = TypeInsteadPolicy()

    func noteTypeInstead(_ event: TypeInsteadPolicy.Event) {
        let showing = typeInstead.note(event, mode: currentMode)
        if showTypeInstead != showing { showTypeInstead = showing }
    }

    /// A finished transcript waiting in the chat bar for its countdown ("Check what I said before
    /// sending"). Nil whenever the option is off — a wearer who never turns it on sees no change.
    @Published private(set) var pendingTranscript: PendingTranscript?
    private var pendingTranscriptTask: Task<Void, Never>?

    /// Where this spoken turn is being watched from. CarPlay is known; a Watch-started turn does
    /// not come through dictation's completion, so everything else is the phone.
    private var sendReviewSurface: SendReviewPolicy.Surface {
        carPlayConnected ? .carPlay : .phone
    }

    /// Put a finished transcript in the chat bar instead of starting the turn, when the option is on
    /// and somebody can read it. Returns whether it did; the mic is not reopened meanwhile.
    private func beginSendReviewIfWanted(_ text: String) -> Bool {
        guard Config.checkBeforeSendingEnabled else { return false }
        // Nothing to check: an empty transcript, a turn that would be held behind the one in
        // flight, or a spoken yes/no answering a confirmation prompt.
        guard !TypeInsteadPolicy.isShorterThanAWord(text), !isProcessing,
              toolConfirmationCoordinator.pending == nil else { return false }
        guard SendReviewPolicy.shouldReview(
            enabled: true, mode: currentMode, foreground: isForegroundActive,
            screenOn: UIApplication.shared.applicationState == .active,
            surface: sendReviewSurface) else { return false }
        pendingTranscriptTask?.cancel()
        let pending = PendingTranscript(text: text, seconds: Config.checkBeforeSendingSeconds)
        pendingTranscript = pending
        isListening = false
        pendingTranscriptTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(pending.countdown.seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await self?.completeSendReviewCountdown(id: pending.id)
        }
        return true
    }

    /// The ring completed untouched: the transcript goes exactly as the spoken turn it is.
    private func completeSendReviewCountdown(id: UUID) async {
        guard let pending = pendingTranscript, pending.id == id, !pending.isHeld else { return }
        // This runs on the countdown's own task: let go of it rather than cancel it, or the turn
        // below would start already cancelled.
        pendingTranscriptTask = nil
        await sendPendingTranscriptAsSpoken()
    }

    private func sendPendingTranscriptAsSpoken() async {
        guard let pending = pendingTranscript else { return }
        pendingTranscriptTask?.cancel()
        pendingTranscriptTask = nil
        pendingTranscript = nil
        await runSpokenTurn(pending.text)
    }

    /// The wearer touched the text: the countdown stops and the send is theirs.
    func holdPendingTranscript() {
        guard var pending = pendingTranscript, !pending.isHeld else { return }
        pendingTranscriptTask?.cancel()
        pendingTranscriptTask = nil
        pending.isHeld = true
        pendingTranscript = pending
    }

    /// The wearer tapped send on a transcript under review. Unchanged, it is the spoken turn it
    /// was; changed, it is a typed turn, and a job's record marks the line as edited.
    func sendReviewedTranscript(_ text: String, imageData: Data? = nil) async {
        guard let pending = pendingTranscript else {
            await sendTextMessage(text, imageData: imageData)
            return
        }
        pendingTranscriptTask?.cancel()
        pendingTranscriptTask = nil
        pendingTranscript = nil
        let sent = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let heard = pending.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if sent == heard && imageData == nil {
            await runSpokenTurn(pending.text)
            return
        }
        if sent != heard { FieldSessionService.shared.expectEditedTranscript(sent) }
        await sendTextMessage(sent, imageData: imageData)
        // A typed turn does not reopen the mic, so the conversation the wake word opened ends here.
        if !pending.listenerHandedBack { await returnToWakeWord() }
    }

    /// Cancel: the transcript is dropped and the wake word listens again.
    func cancelPendingTranscript() async {
        guard let pending = pendingTranscript else { return }
        pendingTranscriptTask?.cancel()
        pendingTranscriptTask = nil
        pendingTranscript = nil
        if !pending.listenerHandedBack { await returnToWakeWord() }
    }

    /// The app left the screen mid-review: still counting, it sends now as spoken — there is
    /// nothing to read it on; held, the draft stays for the wearer and the listener is handed back.
    func pendingTranscriptAppDidEnterBackground() {
        guard let pending = pendingTranscript else { return }
        switch SendReviewPolicy.resolutionOnBackground(edited: pending.isHeld) {
        case .sendAsSpoken:
            Task { await sendPendingTranscriptAsSpoken() }
        case .keepDraft:
            guard !pending.listenerHandedBack else { return }
            pendingTranscript?.listenerHandedBack = true
            Task { await returnToWakeWord() }
        }
    }

    /// The vault's model, borrowed while a Field Assist session runs.
    private var fieldSessionModelBorrow: BorrowedModels.Token?

    /// Apply a vault's linked model for the lifetime of a Field Assist session, then hand it
    /// back. `session == nil` means the session ended.
    ///
    /// Borrowed, never stored. A job started by voice starts mid-turn, under that turn's own
    /// borrow: the vault's model outlasts it, and the wearer's choice is back when the job ends.
    /// A model the wearer picks during the job ends the borrow and stays.
    private func applyFieldSessionModel(for session: FieldSession?) {
        // The last session's model goes back first, whether the job ended or another replaced it.
        let hadBorrowed = fieldSessionModelBorrow != nil
        Config.returnModel(fieldSessionModelBorrow)
        fieldSessionModelBorrow = nil
        guard let session else {
            guard hadBorrowed else { return }
            llmService.refreshActiveModel()
            PrivacyLog.app(.fieldSessionEnded, model: PrivacyToken(modelName: Config.activeModelId))
            return
        }
        // Against the choice, not the model in use: a turn in flight may have borrowed this same
        // model for one attempt, and the job outlasts the turn.
        guard let modelId = Config.fieldAssistVaultModelId(for: session.vaultId),
              Config.savedModels.contains(where: { $0.id == modelId }),
              modelId != Config.chosenModelId else {
            if hadBorrowed { llmService.refreshActiveModel() }
            return
        }
        fieldSessionModelBorrow = Config.borrowModel(modelId)
        llmService.refreshActiveModel()
        PrivacyLog.app(.fieldSessionStarted, model: PrivacyToken(modelName: modelId))
    }

    /// A spoken transcript becomes a turn — straight from dictation, or after the review's
    /// countdown (Plan JM P1), so a reviewed transcript is answered exactly as a voice turn is.
    private func runSpokenTurn(_ text: String) async {
        // A yes/no for an in-flight tool confirmation must bypass turn admission.
        if toolConfirmationCoordinator.pending != nil, toolConfirmationCoordinator.resolveByVoice(text) {
            currentTranscription = text
            PrivacyLog.app(.consentAnsweredByVoice)
            return
        }
        if spokenTurnGate.consumeRepeatedInterruption(text) {
            PrivacyLog.app(.utteranceRejected, detail: PrivacyToken("duplicateBargeIn"), characters: text.count)
            return
        }
        // The wearer's answer owns the floor from here — a scene description cutting into a
        // reply is worse than no description at all. Perception keeps running; only the ear
        // is taken, so grounding continues accumulating through the turn.
        SceneNarrationService.shared.noteInterruption(.userTurn, active: true)
        defer { SceneNarrationService.shared.noteInterruption(.userTurn, active: false) }
        // CO Item 3: a turn already in flight used to mean the utterance was dropped behind
        // a debug print — no tone, no HUD, nothing the wearer could perceive. Now it is
        // either held for the turn that is finishing or refused audibly.
        switch TurnAdmissionPolicy.decide(isProcessing: isProcessing || spokenTurnGate.isReserved,
                                          turnElapsed: turnElapsedSeconds(),
                                          utterance: text) {
        case .accept:
            await handleTranscription(text)

        case .deferToQueue:
            heldUtterance = (text: text, heldAt: Date())
            speechService.playTone(frequency: 660, duration: 0.06)
            glassesDisplay.flash(String(localized: "⏳ Got it — one sec"))
            PrivacyLog.app(.utteranceHeld, characters: text.count)

        case .rejectWithCue(let reason):
            guard reason != .emptyUtterance else { return }
            speechService.playTone(frequency: 330, duration: 0.12)
            glassesDisplay.flash(String(localized: "⚠️ Didn't catch that — say it again"))
            PrivacyLog.app(.utteranceRejected, detail: PrivacyToken.caseName(of: reason),
                           characters: text.count)
        }
    }

    private func setupServiceCallbacks() {
        // The glasses' connection has one owner: `glassesService.phase`, folded from the SDK's own
        // link state. `isConnected` and `glassesPhase` mirror it and are written nowhere else —
        // registration and the device list used to set the flag too, and a pair in its case read
        // as connected for days. `$phase` fires in willSet, so the value is taken from the sink,
        // not read back from the service.
        let glassesPhaseToken = glassesService.$phase
            .removeDuplicates()
            .sink { [weak self] phase in
                self?.applyGlassesPhase(phase)
            }
        cancellables.append(glassesPhaseToken)
        wireWidgetGlassesStatus()
        // Why the glasses are not connected (Plan HX P3). The service reads the Meta camera
        // permission through the camera, whose backend is where the SDK's permission calls are,
        // and a camera start that learns something about it on its way says so here.
        glassesService.permissionSource = cameraService
        cameraService.onGlassesCameraPermission = { [weak self] status in
            self?.glassesService.noteCameraPermission(status)
        }
        let glassesReachabilityToken = glassesService.$reachability
            .removeDuplicates()
            .sink { [weak self] reachability in
                guard let self else { return }
                self.glassesReachability = reachability
                // Why a connect gave up is shown only while it is still why.
                if let wordedFrom = self.connectFailureReading,
                   reachability.outdatesConnectFailure(wordedFrom: wordedFrom) {
                    self.errorMessage = nil
                }
            }
        cancellables.append(glassesReachabilityToken)
        // The camera asks the same question before trusting the glasses with a capture: a
        // registered pair with no link would otherwise be tried, and fail, instead of falling back.
        // Stood down counts as away too: the wearer disconnected, so a capture uses the phone.
        cameraService.isGlassesLinkUp = { [weak self] in self?.isConnected ?? false }
        // And binds to the pair that is connected: with two pairs listed, the first may be away.
        cameraService.connectedGlassesDeviceId = { [weak self] in
            self?.glassesService.snapshot.connectedDeviceId
        }
        // The shared session the camera and the lens borrow binds to the same pair.
        DeviceSessionCoordinator.shared.readConnectedDevice = { [weak self] in
            self?.glassesService.snapshot.connectedDeviceId
        }
        wirePhonePhotos()
        // Worn or not drives the automatic stand-down (`GlassesSleepPolicy`). `$isWorn` fires in willSet, so the
        // value is handed over rather than read back; the hop lets the service finish publishing.
        let wornToken = glassesService.$isWorn
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] worn in
                DispatchQueue.main.async { self?.glassesWornChanged(worn) }
            }
        cancellables.append(wornToken)
        // Plan KP §8: whose the in-lens Display is reads the link (`linkState == .connected`) and
        // worn state beside the display session. Both fire in willSet, so the values are handed over.
        let displayLinkToken = glassesService.$isConnected
            .combineLatest(glassesService.$isWorn)
            .sink { [weak self] connected, worn in
                DispatchQueue.main.async {
                    self?.glassesDisplay.updateGlassesLink(connected: connected, worn: worn)
                }
            }
        cancellables.append(displayLinkToken)
        // Plan LC §1: Display glasses connecting with the HUD off are offered the display, once.
        let displayOfferToken = glassesService.$isConnected
            .removeDuplicates()
            .sink { [weak self] connected in
                DispatchQueue.main.async { self?.glassesLinkChangedForDisplayOffer(connected) }
            }
        cancellables.append(displayOfferToken)
        // The glasses say whether they and this build can work together (Plan HX P1). `nil` is
        // the link not being up, so a requirement is only ever acted on while connected.
        let compatibilityToken = glassesService.$compatibility
            .removeDuplicates()
            .sink { [weak self] compatibility in
                self?.glassesCompatibilityChanged(compatibility)
            }
        cancellables.append(compatibilityToken)
        // Hot glasses move the power posture when they say so, not at the next thirty-second
        // sample. `$thermal` fires in willSet and the posture reads the service back, hence the hop.
        let thermalToken = glassesService.$thermal
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] thermal in
                if let thermal {
                    PrivacyLog.device(.glasses, .thermalRead, state: PrivacyToken.caseName(of: thermal))
                }
                DispatchQueue.main.async { self?.powerPolicy.update() }
            }
        cancellables.append(thermalToken)
        // Plan JV: Meta's experimental glasses features, in a flagged TestFlight build only. The one
        // call site; everything it starts lives in Sources/Glasses/Experimental/.
        #if DAT_EXPERIMENTAL
        DATExperimentalFeatures.start(appState: self)
        #endif

        // BS P2 / Plan CZ: broadcast and recording mic audio both come from the capture router,
        // which picks its own source. Turning listening off mid-stream hands the capture over to a
        // standalone engine instead of silently going video-only.
        broadcastService.audioProvider = captureAudioRouter

        // Persistence and capture-audio diagnostics. A field report of a recording that vanished
        // used to contain nothing but the launch trace, because none of these paths said anything
        // the in-app log could carry — only NSLog, which a wearer cannot send.
        captureAudioRouter.onDebugEvent = { [weak self] message in
            self?.addDebugEvent(message)
        }
        videoRecorder.onDebugEvent = { [weak self] message in
            self?.addDebugEvent(message)
        }
        broadcastService.onDebugEvent = { [weak self] message in
            self?.addDebugEvent(message)
        }
        GlassesPhotoAlbum.onDebugEvent = { [weak self] message in
            Task { @MainActor in self?.addDebugEvent(message) }
        }

        let captureListeningToken = wakeWordService.$isListening
            .removeDuplicates()
            .sink { [weak self] listening in
                self?.captureAudioRouter.setWakeListening(listening)
            }
        cancellables.append(captureListeningToken)
        // Plan CZ: the mic hears replies played out of the phone speaker, and without this they
        // are muxed straight back into the stream. Silenced (not dropped) while speaking.
        let captureSpeakingToken = speechService.$isSpeaking
            .removeDuplicates()
            .sink { [weak self] speaking in
                guard let self else { return }
                let wasSilenced = self.captureAudioRouter.isCaptureSilenced
                self.captureAudioRouter.setAssistantSpeaking(speaking)
                // Plan HE: a recorded job's timeline says when the assistant spoke and when the
                // capture could not hear, because its words are not reliably in the sound.
                guard let recordings = self.jobRecordings, recordings.status.isActive else { return }
                recordings.note(speaking ? .assistantSpeakingBegan : .assistantSpeakingEnded)
                let silenced = self.captureAudioRouter.isCaptureSilenced
                if silenced != wasSilenced { recordings.note(silenced ? .captureSilenced : .capturePassed) }
            }
        cancellables.append(captureSpeakingToken)
        // …and when the microphone went live for a turn, and which tools were called.
        let turnStartedToken = $isListening
            .removeDuplicates()
            .sink { [weak self] listening in
                guard listening, let recordings = self?.jobRecordings, recordings.status.isActive else { return }
                recordings.note(.turnStarted)
            }
        cancellables.append(turnStartedToken)
        nativeToolRouter.onToolDispatched = { [weak self] name in
            Task { @MainActor in
                guard let recordings = self?.jobRecordings, recordings.status.isActive else { return }
                recordings.note(.toolCall, ref: name)
            }
        }

        // CY: the broadcast health readout counts frames that never reached the wire, which
        // includes the ones the privacy relay dropped to keep up. The relay is the only thing
        // that knows about those, so it hands the count over rather than the service reaching in.
        // Plan KH: however a stream ends (a stop, a rule, a failed connection), the glasses camera
        // it brought up for itself goes with it.
        cancellables.append(broadcastService.$isBroadcasting.removeDuplicates().dropFirst().filter { !$0 }
            .sink { [weak self] _ in
                Task { @MainActor in await self?.cameraService.releaseStream(for: .broadcast) }
            })
        broadcastService.droppedFrameSource = { [weak self] in
            self?.outboundFrames.droppedFrameCount ?? 0
        }

        // Wire camera debug events to the on-screen debug log
        cameraService.onDebugEvent = { [weak self] message in
            Task { @MainActor in
                self?.addDebugEvent(message)
            }
        }

        // BR P2: announce a DAT update requirement once per notice — voice-first, the
        // phone may be pocketed; without this an outdated Meta AI app reads as a mystery
        // connection failure. HX P1: once per process, on the record the link-time notice
        // keeps, because a build the glasses refuse reaches both paths with the same sentence.
        let compatToken = cameraService.$compatibilityNotice
            .compactMap { $0 }
            .removeDuplicates()
            .sink { [weak self] notice in
                guard let self else { return }
                self.addDebugEvent("Camera: update notice")
                guard self.compatibilityNotices.claim(notice) else { return }
                Task { await self.speechService.speak(notice, source: .statusNotice) }
            }
        cancellables.append(compatToken)

        // Field Assist: a vault's linked model is applied only for the session's
        // duration — switch to it when a session starts, restore the prior model when it
        // ends. Observing activeSession covers both UI- and voice-started sessions.
        let fieldSessionToken = FieldSessionService.shared.$activeSession
            .removeDuplicates { $0?.id == $1?.id }
            .sink { [weak self] session in
                self?.applyFieldSessionModel(for: session)
            }
        cancellables.append(fieldSessionToken)

        // Field Assist: when a turn's evidence points at a wiring diagram, put the page on the
        // phone while the model is still answering — speech cannot read a drawing back, and the
        // model seeing it does not help the technician see it (Plan EK P2).
        let figureToken = FieldSessionService.shared.$stagedFigure
            .compactMap { $0 }
            // A page staged for the model only is not put on the phone (Plan GB P1).
            .filter(\.presentOnPhone)
            .sink { [weak self] staged in
                self?.presentManualFigure(staged)
            }
        cancellables.append(figureToken)

        // "Show me the page": the cited pages `show_source` resolved, each with its passage marked
        // (Plan IN P2). Published only while the app is in front; a request made with the phone
        // locked waits for it and a notification says where it is.
        let sourcePagesToken = ShowSourceCenter.shared.$presented
            .compactMap { $0 }
            .sink { [weak self] request in
                self?.presentSourcePages(request.pages, opening: request.opening)
            }
        cancellables.append(sourcePagesToken)

        // Plan KV §4: the same pages on the lens, at once — with the phone locked too, which is the
        // case the lens view is most for. The phone sheet still waits for the app to be in front.
        let lensPagesToken = ShowSourceCenter.shared.$lensRequest
            .compactMap { $0 }
            .sink { [weak self] request in
                self?.presentOnLens(request.pages, opening: request.opening)
            }
        cancellables.append(lensPagesToken)

        // Field Assist: the lens says which machine the answers are for, and says so again when
        // the identity is corrected or forgotten — one transient line on the same path the figure
        // cue uses, and nothing persistent (Plan EL P2). The nil a session end publishes is not a
        // change worth flashing, so it is filtered on the session still being there.
        let equipmentToken = FieldSessionService.shared.$activeEquipment
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] identity in
                guard let self, FieldSessionService.shared.activeSession != nil else { return }
                EquipmentHUDCue.show(identity,
                                     vaultName: FieldSessionService.shared.activeVault?.manifest.name,
                                     on: self.glassesDisplay)
            }
        cancellables.append(equipmentToken)

        // Field Assist: a report the technician asked for is staged on the session and presented
        // from here — the tool never presents anything itself, so it behaves the same headless
        // (Plan EM P2). The composer is the operator's thumb on Send.
        let deliveryToken = FieldSessionService.shared.$stagedDelivery
            .compactMap { $0 }
            .sink { [weak self] request in
                self?.presentDelivery(request)
            }
        cancellables.append(deliveryToken)

        // Field Assist: the lens says what task is in hand, on the same transient path the figure
        // and equipment cues use — one line when a task starts and one when it closes, nothing
        // persistent (Plan EM P2).
        let taskCueToken = FieldSessionService.shared.$taskCue
            .compactMap { $0 }
            .removeDuplicates()
            .sink { [weak self] cue in
                guard let self else { return }
                TaskHUDCue.show(cue, on: self.glassesDisplay)
            }
        cancellables.append(taskCueToken)

        // Plan FO P3a — one trigger for every surface that has to follow the job.
        //
        // Every mutation the plan names — a tool call that changes the session, an equipment
        // change, an intake change — writes `FieldSessionService.activeSession`, so this one
        // publisher is the trigger set rather than three hooks that can each be forgotten. What it
        // drives: the bounded job block on both live backends, the lens cue for whichever question
        // is outstanding, and the watch's read-only job state.
        //
        // `$activeSession` publishes before the property is set, and the bridges, the watch and
        // CarPlay all read `FieldSessionService.shared.activeSession` rather than the value handed
        // to this sink — so `trigger` delivers it on the next main-queue turn, where they read the
        // new session instead of the one before it. The lens cue uses `session` either way.
        let jobStateToken = JobSurfaceRefresh.trigger(FieldSessionService.shared.$activeSession)
            .sink { [weak self] session in
                guard let self else { return }
                self.geminiLiveSession.jobBridge.refresh()
                self.openAIRealtimeSession.jobBridge.refresh()
                if let cue = JobQuestionHUDCue.cue(for: session), cue != self.lastJobQuestionCue {
                    JobQuestionHUDCue.show(cue, on: self.glassesDisplay)
                }
                self.lastJobQuestionCue = JobQuestionHUDCue.cue(for: session)
                WatchConnectivityManager.shared.sendStatusUpdate()
                CarPlaySceneDelegate.current?.refreshJobsTab()
            }
        cancellables.append(jobStateToken)

        // Plan FO P3b — the debrief block follows the same path on both live backends: re-injected
        // when a debrief starts or moves to another job, and closed out once when it settles. Keyed
        // on the rendered block, so a turn landing in the debrief sends nothing. `$debrief`
        // publishes before the property is set, so the refresh is delivered on the next main-queue
        // turn, where the bridge's seam reads the new value rather than the old one.
        let debriefToken = guidedJobFlow.$debrief
            .map { [weak self] debrief in self?.guidedJobFlow.debriefBlock(for: debrief) }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.geminiLiveSession.jobBridge.refreshDebrief()
                self.openAIRealtimeSession.jobBridge.refreshDebrief()
            }
        cancellables.append(debriefToken)

        // The car's Jobs list carries jobs ahead too (Plan FO P3c): a job file accepted on the
        // phone, or one said out loud, has to be on the car screen before the drive starts.
        let upcomingJobsToken = upcomingJobs.$jobs
            .map { jobs in jobs.map { "\($0.id)|\($0.title)|\($0.destination ?? "")" } }
            .removeDuplicates()
            .sink { _ in CarPlaySceneDelegate.current?.refreshJobsTab() }
        cancellables.append(upcomingJobsToken)

        // The car's Jobs list carries "Record experience" (Plan IM P1), whose row reads Stop while
        // a recording runs. The store's first touch also deletes audio past its 30 days.
        let experienceToken = experienceRecorder.$phase
            .map(\.isBusy)
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { _ in CarPlaySceneDelegate.current?.refreshJobsTab() }
        cancellables.append(experienceToken)
        ExperienceRecordingStore.shared.sweepExpiredAudio()

        // Auto-present the interactive HUD task card (Display Phase 3 / Plan X) when a
        // Playbook session starts; the router self-dismisses when the workflow ends.
        let playbookHUDToken = playbookStore.$activeSession
            .map { $0 != nil }
            .removeDuplicates()
            .sink { [weak self] active in
                guard let self, active else { return }
                self.hudRouter.startTask(self.playbookHUDSource)
            }
        cancellables.append(playbookHUDToken)

        // Auto-present the interactive HUD task card when a Field Assist procedure starts.
        let procedureHUDToken = FieldSessionService.shared.$activeProcedureId
            .map { $0 != nil }
            .removeDuplicates()
            .sink { [weak self] active in
                guard let self, active else { return }
                self.hudRouter.startTask(self.procedureHUDSource)
            }
        cancellables.append(procedureHUDToken)

        // Wire the HUD launcher's leaf actions (Display Phase 4 / Plan Y).
        // Notification digest (Plan BZ): surface + rewrite + source wiring.
        notificationDigest.hudRouter = hudRouter
        notificationDigest.presence = presenceMonitor
        notificationDigest.speak = { [weak self] text in
            Task { await self?.speechService.speak(text, source: .alert) }
        }
        // One-shot structured call — never the conversation path, so rewrites can't pollute
        // chat history. Offline/reserve skip the rewrite entirely (fallback lines only).
        notificationDigest.rewrite = { [weak self] prompt, schema in
            await self?.llmService.completeStructured(
                systemPrompt: "You compress notifications into terse heads-up display lines.",
                userText: prompt, jsonSchema: schema, toolName: "digest_lines", maxTokens: 300)
        }
        notificationDigest.acknowledgeAgentItems = { [weak self] ids in
            self?.agentNotificationQueue.markDelivered(ids: ids)
        }
        notificationDigest.isOffline = { [weak self] in !(self?.reachability.isOnline ?? true) }
        myDayService.setDigestSource(NotificationDigestDaySource(service: notificationDigest))
        // Plan KT P1: the cards — their facts, their state, the Google calendar hint and the one
        // notification a card may post.
        myDayService.cardBuilder = PreparedCardFeedBuilder(store: .shared, contextSource: preparedCardContext)
        // Plan KT P2: a card's draft rewritten in the wearer's voice when it is first shown, on
        // this iPhone first and in the cloud only with its own consent; the template otherwise.
        let draftEngine = LivePreparedCardDraftEngine(localModel: { [weak self] in self?.llmService.localLLMService })
        myDayService.cardBuilder?.draftWriter = DraftWriter(call: DraftModelCall(engine: draftEngine))
        myDayService.cardBuilder?.styleStore = WritingStyleStore.shared
        myDayService.cardBuilder?.onDraftsChanged = { [weak self] in self?.myDayService.rejoinCards() }
        myDayService.calendarSources = { [weak self] in self?.eventKitStore.calendarSources() ?? [] }
        myDayService.onFeedChanged = { [weak self] feed, now in
            guard let self else { return }
            self.preparedCardNotifier.notify(feed: feed, now: now)
            // Plan KT P3: the lens follows the feed — the stack redraws if what it shows changed,
            // a card that became immediate may be pushed, a staged card that left takes its
            // notification, and a staged card tapped before the feed loaded opens now.
            self.hudRouter.cardsChanged()
            self.preparedCardGlances.evaluate()
            self.preparedCardStager.feedChanged(feed)
            self.openPendingStagedCard()
            // Plan KT P4: the wrist's cards follow the feed (a push only if the value changed).
            WatchConnectivityManager.shared.todayPublisher?.valueMayHaveChanged()
        }
        configurePreparedCardLens()
        // A card's urgency moves with the clock: re-join once a minute while the app runs, so a
        // leave-by that reaches ten minutes notifies then. Rules over the last gathering only —
        // no source is read again.
        cancellables.append(Timer.publish(every: 60, tolerance: 10, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in self?.myDayService.rejoinCards() })
        // Plan IW P2: My Day's goals row, and each goal check-in filed in the digest — one item
        // per goal, so a later check-in replaces the earlier one.
        myDayService.setGoalsSource(GoalStoreDaySource())
        agentScheduler.fileGoalCheckIn = { [weak self] output in
            self?.notificationDigest.ingest(
                id: output.digestID, source: .goal, title: output.digestTitle, body: output.digestBody,
                priority: .medium, threadKey: output.digestID)
        }
        // Every change to the goals — by voice, on the Goals screen, from My Day, or a subject
        // erasure — brings the check-in tasks in line at once: a finished goal's task goes, a new
        // cadence gets one. The scheduler reconciles again before each run in case a write raced.
        // A store that cannot be read (before the first unlock) reads as no goals, and reconciling
        // against that would drop every check-in with its run history — so it is skipped. On the
        // next turn of the run loop, because `$goals` fires before the store has settled.
        cancellables.append(GoalStore.shared.$goals
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { _ in
                let store = GoalStore.shared
                guard !store.isUnreadable else { return }
                AgentScheduler.reconcileGoalCheckIns(goals: store.goals)
            })
        agentNotificationQueue.onQueued = { [weak self] notification in
            self?.notificationDigest.ingest(
                source: .agent, title: notification.message, priority: notification.priority,
                threadKey: notification.id,
                awaitingReply: notification.priority == .high && notification.listOnly != true,
                isOutsideText: notification.listOnly == true)
        }

        myDayDelivery.presence = { [weak self] in self?.presenceMonitor.mode ?? .away }
        myDayDelivery.power = { PowerPolicyService.shared.posture }
        myDayDelivery.isOnline = { [weak self] in self?.reachability.isOnline ?? false }
        myDayDelivery.isBusy = { [weak self] in
            guard let self else { return true }
            return self.isProcessing || self.isListening || self.speechService.isSpeaking
        }
        myDayService.protectedDataAvailable = {
            UIApplication.shared.isProtectedDataAvailable
        }
        myDayDelivery.protectedDataAvailable = {
            UIApplication.shared.isProtectedDataAvailable
        }
        myDayDelivery.sourceAccessReady = { [weak self] in
            self?.myDaySourceAccessReady ?? false
        }
        // Plan LE P1: the Evening Check-in's readers, content and motion reading.
        wireEveningCheckIn()
        // Plan PS P0: the morning briefing's notifications.
        wireMorningBriefing()
        wireKeepAsking()
        wireWatching()
        myDayDelivery.onDelivery = { [weak self] slot, text, shouldSpeak, identifier in
            guard let self else { return }
            self.lastResponse = text

            // The check-in's notification belongs to `checkInNotifications` (Plan LE P2) and the
            // morning's to `morningNotifications` (Plan PS P0), so the same day never has two.
            switch slot {
            case .morning:
                break
            case .evening:
                let content = UNMutableNotificationContent()
                content.title = String(localized: "My Day")
                content.body = Self.myDayDeliveryNotificationBody(slot)
                content.sound = shouldSpeak ? nil : .default
                let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
                UNUserNotificationCenter.current().add(request)
            case .checkIn:
                self.showCheckInOnLens(spoke: shouldSpeak)
            }

            if shouldSpeak {
                Task { await self.speechService.speak(text, source: .alert, mirrorToHUD: false) }
            }
        }
        // Plan KT §6.2: **Ready**, first on Today and in the Menu while the day has cards.
        hudLauncher.cardsReady = { [weak self] in self?.hudRouter.hasCards ?? false }
        hudLauncher.openCards = { [weak self] in self?.hudRouter.openCards() }
        hudLauncher.digestHasContent = { [weak self] in self?.notificationDigest.hasContent ?? false }
        hudLauncher.openDigest = { [weak self] in
            Task { await self?.notificationDigest.presentGlance() }
        }
        // Plan LC §4: the launcher opens at the Today glance, built from what the app already holds
        // — My Day's last gathering through the Watch's Today value (Plan KS, with its Medical
        // Compliance rules), the glasses' battery while connected, the route and the digest. It
        // fetches nothing: a day My Day has not gathered shows the time and the rest that is known.
        hudLauncher.today = { [weak self] in
            guard let self else { return nil }
            let now = Date()
            let calendar = Calendar.autoupdatingCurrent
            let today = self.myDayService.gathered.map { gathered in
                WatchTodayBuilder.payload(from: gathered, .init(
                    now: now, calendar: calendar, medical: MedicalEgressGuard.currentMode(),
                    temperatureUnit: WeatherUnits.forLocale(.autoupdatingCurrent).temperature == .fahrenheit
                        ? .fahrenheit : .celsius,
                    attribution: WatchTodayAttribution(
                        serviceName: WeatherAttributionStore.shared.info.serviceName,
                        legalPageURL: WeatherAttributionStore.shared.info.legalPageURL.absoluteString)))
            }
            let route: String?
            switch self.walkingRoute.state {
            case .guiding(let destination):
                route = self.walkingRoute.currentHUDLine
                    ?? String(localized: "To \(destination)", comment: "Glasses: Today glance, the walking route's destination.")
            case .idle, .resolving, .arrived:
                route = nil
            }
            return HUDTodayGlance.make(now: now, calendar: calendar, locale: .autoupdatingCurrent,
                                       batteryPercent: self.glassesService.batteryLevel, today: today,
                                       route: route, digestTop: self.notificationDigest.topLine(now: now))
        }

        // Walking navigation (Plan CA): location + HUD + urgency-scaled TTS, launcher recents.
        walkingRoute.locationService = locationService
        walkingRoute.glassesDisplay = glassesDisplay
        walkingRoute.speak = { [weak self] text, urgency in
            Task { await self?.speechService.speak(text, source: .navigation, urgency: urgency, mirrorToHUD: false) }
        }
        // Direction sounds (Plan PB) stay out of the way of anything said or heard.
        walkingRoute.directionSounds.canPlay = { [weak self] in
            guard let self else { return false }
            return !self.speechService.isSpeaking && !self.isListening && !self.isProcessing
                && !self.geminiLiveSession.isActive && !self.openAIRealtimeSession.isActive
        }
        walkingRoute.directionSounds.play = { [weak self] in self?.speechService.playDirectionSound($0) }
        hudLauncher.recentDestinations = { Config.recentDestinations }

        // Parking memory (Plan GH): sign photos pass the blur before OCR reads or the store keeps
        // them; automatic capture listens to CarPlay, location and motion, and replays motion
        // history when the app comes back so a drive that ended while suspended is still found.
        parkingPhotoFlow.connect(.init(
            camera: { [weak self] in self?.cameraService },
            filter: { [weak self] in self?.privacyFilter }))
        parkingCapture.speak = { [weak self] text in
            Task { await self?.speechService.speak(text, source: .navigation, mirrorToHUD: false) }
        }
        parkingCapture.motionHistory = { [weak self] start, end in
            await self?.motionProvider.samples(from: start, to: end) ?? []
        }
        parkingCapture.attach(carPlay: $carPlayConnected, locations: locationService.$currentLocation)

        // Car reminders (Plan PC): spoken like a place alert, and the car's screen is one of the two
        // things that report the car.
        CarReminderService.shared.show = { [weak self] message in
            self?.glassesDisplay.showNotification(title: String(localized: "Car Reminder"), body: message)
        }
        CarReminderService.shared.speak = { [weak self] message in
            Task { await self?.speechService.speak(message, source: .alert, urgency: .medium, mirrorToHUD: false) }
        }
        cancellables.append($carPlayConnected
            .removeDuplicates()
            .dropFirst()   // the initial `false` is not getting out
            .sink { CarReminderService.shared.carPlay(connected: $0) })
        motionProvider.onSample = { [weak self] sample in self?.parkingCapture.motion(sample) }
        NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                Task { await self.parkingCapture.replayMotionHistory() }
            }
        }
        hudLauncher.startNavigation = { [weak self] destination in
            Task {
                do { _ = try await self?.walkingRoute.start(destination: destination) }
                catch { PrivacyLog.location(.routeStartFailed, error: SafeErrorSummary(error)) }
            }
        }

        // Plan KP §5: Practise the band from the launcher, offered while a display can show it and
        // no task card is up (the check never takes the HUD from one). Each press plays the temple
        // taps' accepted or refused tone.
        bandPractice.router = hudRouter
        bandPractice.playCue = { [weak self] cue in
            self?.playTempleEarcon(cue == .right ? .accepted : .refused)
        }
        hudLauncher.bandPracticeAvailable = { [weak self] in
            guard let self else { return false }
            return self.glassesDisplay.deviceSupportsDisplay() && !self.hudRouter.isPresentingTask
        }
        hudLauncher.startBandPractice = { [weak self] in self?.bandPractice.start() }

        hudLauncher.runQuickAction = { [weak self] action in
            Task { @MainActor in await self?.executeQuickAction(action) }
        }

        // Plan LC §6: Now Playing (the Music app's player) and the Home Assistant favourites, under
        // the launcher's Menu. A favourite the confirmation floor holds (a lock, a garage door) asks
        // first through the shared consent surface — the approval card on the lens.
        hudLauncher.nowPlaying = { [weak self] in
            guard let self else { return nil }
            return HUDNowPlaying(reading: await self.lensMediaPlayer.nowPlaying())
        }
        hudLauncher.mediaTransport = { [weak self] action in
            guard let player = self?.lensMediaPlayer, player.isAnswering else { return }
            switch action {
            case .previous: player.skipToPrevious()
            case .toggle:
                // From the bounded reader, never `playbackState` on the main thread (it waits on the
                // music service with no limit). A player that does not answer is left alone.
                Task { @MainActor in
                    switch await player.nowPlaying() {
                    case .notAnswering: break
                    case .track(let summary) where summary.state == .playing: player.pause()
                    case .track, .nothing: player.play()
                    }
                }
            case .next: player.skipToNext()
            case .close: break
            }
        }
        hudLauncher.homeFavourites = {
            Config.homeAssistantURL.isEmpty ? [] : HUDHomeFavouritesBuilder.favourites(Config.quickActions)
        }
        hudLauncher.runHomeFavourite = { [weak self] action in
            guard let self else { return .failed }
            return await HomeFavouriteRunner.run(action, confirm: { summary in
                await self.toolConfirmationCoordinator.requestConfirmation(toolName: "home_assistant", summary: summary)
            }, perform: { call, data in
                await HomeAssistantTool().runFavourite(domain: call.domain, service: call.service,
                                                       entityId: call.entityId, data: data)
            })
        }
        hudLauncher.flashLine = { [weak self] line in self?.glassesDisplay.flash(line, duration: 3) }
        hudLauncher.switchPersona = { [weak self] persona in
            guard let self else { return }
            self.activePersona = persona
            Config.adoptPersonaModel(persona.modelId)
            Config.setActivePresetId(persona.presetId)
        }
        hudLauncher.activePersonaId = { [weak self] in self?.activePersona?.id }

        // Workflows branch: list the saved playbooks; selecting one starts it and hands off
        // to the Plan X Now/Next card (startTask supersedes the open menu).
        hudLauncher.availablePlaybooks = { [weak self] in self?.playbookStore.reusablePlaybooks ?? [] }
        hudLauncher.startPlaybook = { [weak self] id in
            guard let self else { return }
            _ = self.playbookStore.startPlaybook(id)
            self.hudRouter.startTask(self.playbookHUDSource)
        }

        // SOPs branch: gated on the Field Assist entitlement; procedures are vault-scoped so
        // they list during an active session. Selecting one ensures a session, starts the
        // procedure, and hands off to the Plan X card.
        hudLauncher.fieldAssistActive = { Config.fieldAssistActive }
        // Plan MN §4: a procedure running with no model is heard on the phone where it can be.
        installProcedureVoiceGate()
        hudLauncher.availableProcedures = { FieldSessionService.shared.availableProcedureDefinitions() }
        hudLauncher.startProcedure = { [weak self] id in
            guard let self else { return }
            do {
                try JobVaults.shared.startProcedureFromLens(id, sessions: .shared, showVault: { name in
                    self.glassesDisplay.flash(name)
                })
                self.hudRouter.startTask(self.procedureHUDSource)
            } catch {
                self.glassesDisplay.flash("⚠️ \(error.localizedDescription)")
            }
        }

        // A wake word must not be heard while the master toggle is off. The service restarts
        // itself on route changes and after interruptions, so it needs the toggle too — the
        // AppState-side callers already check it (issue 427 follow-up).
        // Nor while setup is on screen.
        wakeWordService.shouldAutoRestart = { [weak self] in
            Config.listeningEnabled && !(self?.setupShowing ?? false)
        }
        // Nor after the wearer's Disconnect: a Bluetooth route flip can bring the service's own
        // restart round while the glasses' link never dropped, so it asks about the stand-down too.
        wakeWordService.glassesStoodDown = { [weak self] in self?.glassesStoodDown ?? false }
        // Plan GU: where the idle listener waits (`WakeListenPolicy`) reads the live switches, and
        // a turn's mic (`TurnMicHandoff`) reads the glasses' stand-down and worn state.
        wakeWordService.wakeListenInputs = { [weak self] in
            WakeListenPolicy.Inputs(
                listeningEnabled: Config.listeningEnabled,
                silentMode: Config.silentMode,
                micMuted: self?.micMuted ?? false,
                voiceInputAvailable: self?.voiceInputAvailable() ?? true,
                wakeListenMic: Config.wakeListenMic,
                micRoute: Config.conversationMicRoute,
                posture: PowerPolicyService.shared.posture,
                speechGateEnabled: Config.wakeSpeechGateEnabled,
                liveHintsActive: self?.liveHintsRunning ?? false,
                // Plan MO P2: the mic the session sheet chose; the phone unless the wearer took
                // the glasses' mic with its caveat.
                liveHintsMic: (self?.liveHintsRunning ?? false) ? (self?.liveHints.settings.mic.route ?? .phone) : .phone,
                // Plan JI §7a: talk-through hears the wearer on the mic their setup gives.
                talkThroughActive: self?.talkThroughRunning ?? false,
                talkThroughMic: (self?.talkThroughRunning ?? false) ? (self?.talkThroughMicRoute ?? .phone) : .phone)
        }
        wakeWordService.glassesTurnState = { [weak self] in
            (stoodDown: self?.glassesStoodDown ?? false, worn: self?.glassesService.isWorn)
        }
        // A backgrounded turn keeps the live hands-free idle session rather than re-tune it, which
        // iOS refuses from the background (`TurnMicHandoff.sessionSwitch`). Only `.active` counts
        // as the foreground: an inactive app is on its way to the lock screen.
        wakeWordService.appInForeground = { UIApplication.shared.applicationState == .active }

        wakeWordService.onWakeWordDetected = { [weak self] matchedPhrase in
            Task { @MainActor in
                guard let self = self else { return }
                self.noteUserInteraction()   // Plan W: a wake word is an explicit engagement
                // Plan ON: while asleep the listener reports a phrase only with "wake up" after it.
                self.wakeAssistant(PrivacyToken("voice"))
                guard !self.inConversation && !self.isProcessing else {
                    PrivacyLog.app(.alreadyProcessing, detail: PrivacyToken("wakeWord"))
                    return
                }
                // Assistive Mode (A3) owns the camera + LLM loop while active — suppress the
                // normal wake-word turn so the two pipelines don't contend.
                guard !AssistiveModeService.shared.isActive else {
                    PrivacyLog.app(.alreadyProcessing, detail: PrivacyToken("assistiveMode"))
                    return
                }
                // Plan OU: with a live mode selected, the phrase starts a live conversation.
                if self.currentMode.isRealtime {
                    await self.startLiveByWakePhrase()
                    return
                }
                // Route to the persona that owns this wake phrase
                if let persona = Config.persona(forPhrase: matchedPhrase) {
                    self.applyPersonaRouting(persona)
                }
                await self.handleWakeWordDetected()
            }
        }

        // Alternative hands-free triggers (Additional Capabilities #5): a shake/cough/volume press
        // routes to the same entry as the wake word, suppressed under the same conditions.
        alternativeTriggers.isSuppressed = { [weak self] in
            guard let self else { return true }
            // Plan ON: a phone shaken in a bag must not wake it.
            return self.inConversation || self.isProcessing || AssistiveModeService.shared.isActive
                || self.assistantAsleep
        }
        alternativeTriggers.onTrigger = { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.assistantAsleep else { return }
                self.noteUserInteraction()
                await self.handleWakeWordDetected(manual: true)
            }
        }
        if Config.anyAlternativeTriggerEnabled { alternativeTriggers.start() }

        // Temple taps (Plans CH + GJ): while we hold Now Playing, the glasses' temple taps arrive
        // as AVRCP commands, decode to one / two / three taps, and are resolved against what the
        // app is doing right now. The claim policy keeps the user's audio and other-party calls
        // first; during our own conversations only the handlers stay (session control).
        templeTaps.performer = self
        #if !AVENKIN_PHONE_ONLY
        // Plan MZ P4: the ring's clench reaches the same performer as a temple tap.
        setUpRing()
        #endif
        // Plan OF: and so does a controller's button, in every build.
        setUpControllerInput()
        startAgentRelay()
        mediaTrigger.realtimeSessionActive = { [weak self] in
            (self?.geminiLiveSession.isActive ?? false) || (self?.openAIRealtimeSession.isActive ?? false)
        }
        mediaTrigger.conversationActive = { [weak self] in
            guard let self else { return false }
            return self.inConversation || self.isProcessing
        }
        // Taps only come from glasses on a face, and holding Now Playing puts a widget on the
        // lock screen, so the claim waits for connected glasses not known to be off.
        mediaTrigger.glassesPresent = { [weak self] in
            guard let self else { return false }
            // Plan MO P2: during a live-hints session a headset's media button counts too.
            return (self.isConnected && self.glassesService.isWorn != false)
                || (self.hintSessionOwner != nil && self.liveHintsHeadsetConnected)
        }
        // Plan MO P2: while a live-hints session runs it holds the taps, the setting on or off.
        // Plan JI §7a: so does talk-through; the owner says whose they are.
        mediaTrigger.heldBySession = { [weak self] in self?.hintSessionOwner != nil }
        mediaTrigger.onGesture = { [weak self] gesture, command in
            Task { @MainActor in
                guard let self else { return }
                self.noteUserInteraction()
                // Plan MO P2: a session's taps repeat and skip hints, never the wake word or the
                // wearer's assignments; Settings' test screen still hears every tap.
                // Plan JI §7a: while talk-through runs the taps answer its proposals instead.
                if !self.templeTaps.testMode, self.handleTalkThroughTap(gesture) || self.handleLiveHintsTap(gesture) {
                    self.mediaTrigger.recheckClaim(after: .tapAction)
                    return
                }
                await self.templeTaps.handle(gesture, command: command)
                // The action may have reshaped the shared session (the wake word reconfigures for
                // a photo) and with it stopped the silent player that keeps the taps coming.
                self.mediaTrigger.recheckClaim(after: .tapAction)
            }
        }
        // Conversation state is not an audio-session notification, so the claim mode is
        // re-evaluated when it changes. Hopped to the next main-queue turn: `@Published` fires in
        // willSet, before the new value (and its sibling flags) are stored.
        let reevaluateTempleClaim: (Bool) -> Void = { [weak self] _ in
            DispatchQueue.main.async { self?.mediaTrigger.evaluate() }
        }
        cancellables.append($isListening.sink(receiveValue: reevaluateTempleClaim))
        cancellables.append($isProcessing.sink(receiveValue: reevaluateTempleClaim))
        cancellables.append(wakeWordService.$isListening.sink(receiveValue: reevaluateTempleClaim))
        // Plan KD P1: whichever path started it, a running listener ends a recorded failure.
        cancellables.append(wakeWordService.$isListening.sink { [weak self] running in
            guard running else { return }
            DispatchQueue.main.async { self?.noteWakeListenerRunning() }
        })
        cancellables.append(geminiLiveSession.$isActive.sink(receiveValue: reevaluateTempleClaim))
        cancellables.append(openAIRealtimeSession.$isActive.sink(receiveValue: reevaluateTempleClaim))
        let reevaluateTempleGlasses: (Any) -> Void = { [weak self] _ in
            DispatchQueue.main.async { self?.mediaTrigger.evaluate(cause: .glassesChanged) }
        }
        cancellables.append($isConnected.removeDuplicates().sink(receiveValue: reevaluateTempleGlasses))
        cancellables.append(glassesService.$isWorn.removeDuplicates().sink(receiveValue: reevaluateTempleGlasses))
        if Config.mediaTriggerEnabled { mediaTrigger.start() }

        wakeWordService.assistantAsleep = { [weak self] in self?.assistantAsleep ?? false }
        configureLiveHandover()

        wakeWordService.onStopCommand = { [weak self] in
            Task { @MainActor in
                self?.stopSpeakingAndResume()
            }
        }

        // What the mic is hearing from us, so a transcript arriving during playback can be told
        // from the assistant's own voice coming back through it. There is no echo cancellation on
        // this path — without this the reply cut itself off one to two seconds in, every time.
        // The route is read now, not cached: the phone's loudspeaker is the case where the reply
        // is loudest in the microphone (build 420 cut every answer off on it), and the phone's mic
        // under Bluetooth speakers has no echo cancellation either (build 581).
        wakeWordService.assistantSpeechContext = { [weak self] in
            guard let self, self.speechService.isSpeaking, !self.speechService.isHeld else { return .silent }
            let route = AVAudioSession.sharedInstance().currentRoute
            // Believed only with the switch on and iOS saying so at this moment.
            let echoCancelled = Config.talkOverLoudspeakerEnabled
                && AudioSessionCoordinator.shared.echoCancelledInputOutcome == .on
            return .speaking(text: self.speechService.lastSpokenText,
                             openSpeaker: MicRoutePolicy.hasNoEchoPath(
                                inputs: route.inputs.map(\.portType),
                                outputs: route.outputs.map(\.portType),
                                echoCancelledInput: echoCancelled))
        }

        wakeWordService.replyMoment = { [weak self] in self?.replyMoment }
        wakeWordService.onReplyInterjection = { [weak self] in self?.answerReplyInterjection($0) }

        // Voice-activity barge-in: user starts speaking during TTS → stop and process new query
        wakeWordService.onBargeIn = { [weak self] bargeInText in
            Task { @MainActor in
                self?.handleBargeIn(bargeInText)
            }
        }

        // The Bluetooth audio route went away. That is not the link — the SDK's link state says
        // whether the glasses are connected, and it will say so if they have gone — but nothing
        // that needs the glasses' audio can carry on without the route, so it is released here.
        // Only while the link is up: with no glasses connected the route was someone else's
        // headphones, and a phone-only session must not be torn down with them.
        wakeWordService.onBluetoothDisconnected = { [weak self] in
            Task { @MainActor in
                guard let self, self.isConnected else { return }
                self.releaseGlassesHardware()
                PrivacyLog.device(.glasses, .disconnected, state: PrivacyToken("bluetoothLost"))
            }
        }

        // Glasses in case: sustained silence → stop mic, start auto-sleep timer
        wakeWordService.onSilenceDetected = { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.glassesIdle = true
                self.wakeWordService.stopListening()
                self.isListening = false
                PrivacyLog.device(.glasses, .idle)

                // Start auto-sleep countdown
                self.startAutoSleepTimer()
            }
        }

        // Glasses back out of case: audio resumes → clear idle, cancel auto-sleep
        wakeWordService.onAudioResumed = { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.cancelAutoSleepTimer()
                self.glassesIdle = false
                PrivacyLog.device(.glasses, .active)
            }
        }

        // Bluetooth reconnect (glasses powered back on) → clear idle, cancel auto-sleep
        wakeWordService.onBluetoothReconnected = { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.cancelAutoSleepTimer()
                self.glassesIdle = false
                PrivacyLog.device(.glasses, .reconnected)
            }
        }

        transcriptionService.onTranscriptionComplete = { [weak self] text in
            Task { @MainActor in
                guard let self = self else { return }
                self.dictationIsFollowUp = false   // Plan JM P0: this turn heard something
                self.noteTypeInstead(TypeInsteadPolicy.event(forTranscript: text))   // Plan JM P1
                self.noteUserInteraction()   // Plan W: a spoken command is an explicit engagement
                // Plan LC §4: the final transcript always reaches the Listening card (an empty one
                // clears it).
                self.hudTurnState.heard(text)
                // While Assistive Mode (A3) is active it owns the loop — feed the transcript to bias
                // Scene vs Social routing instead of starting a normal turn.
                if AssistiveModeService.shared.isActive {
                    self.hudTurnState.end()
                    AssistiveModeService.shared.noteTranscription(text)
                    return
                }
                // Plan CV P2: "start narrating" / "stop narrating" drive the narration mode rather
                // than becoming a turn of their own.
                if self.handleNarrationCommand(text) {
                    self.hudTurnState.end()
                    return
                }
                // Plan JM P1: "Check what I said before sending" — the transcript waits in the chat
                // bar, and its countdown (or the wearer) runs the turn below.
                if self.beginSendReviewIfWanted(text) { return }
                await self.runSpokenTurn(text)
            }
        }

        // Local LLM Only, in a language only Apple's servers can hear: say why, and stop.
        transcriptionService.onRecognitionRefused = { [weak self] refusal in
            Task { @MainActor in
                guard let self else { return }
                self.hudTurnState.end()
                let line = refusal.localizedDescription
                NoticeCenter.shared.post(line, severity: .warning, source: .app)
                await self.speechService.speak(line, source: .errorLine)
                await self.returnToWakeWord()
            }
        }

        // When user doesn't say anything after Claude responds, end conversation
        transcriptionService.onSilenceTimeout = { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.noteDictationHeardNothing()
                self.hudTurnState.end()   // Plan LC §4: nothing was heard
                PrivacyLog.app(.conversationEnded, detail: PrivacyToken("silence"))
                await self.returnToWakeWord()
            }
        }
    }

    /// True once the Wearables listeners below are installed — this function is reachable from
    /// more than one startup path, and installing the listeners twice doubles every event
    /// (and the camera-permission pre-request chain).
    // MARK: - Scan Assist (Plan FB P2)

    /// The output route Scan Assist was on when something paused it, so a later "interruption
    /// ended" can say whether we came back to the same thing.
    private var scanAssistPausedRoute: String?

    /// Give the Scan Assist session the two things it cannot see for itself: what else is using the
    /// audio route, and when the OS takes the route away.
    ///
    /// Wiring, not starting. Everything below installs a pointer or an observer; no session
    /// begins, no audio is claimed and nothing is scheduled until a wearer taps Start or says so.
    /// Scan Assist never acquires an audio lease of its own — it speaks through the speech
    /// service's, on whatever output the wearer already chose — so there is deliberately no
    /// `AudioSessionCoordinator` call anywhere in this method.
    private func configureScanAssist() {
        let scanAssist = ScanAssistService.shared
        scanAssist.configure(speech: speechService)

        // What the route looks like, read fresh at the moment each reminder comes due.
        scanAssist.signals = { [weak self] in
            guard let self else { return .clear }
            var signals = ScanAssistAudioSignals()
            // The best "the wearer is talking" signal the app has: a capture turn is open. It is
            // deliberately broad — waiting through a turn that turns out to be silence costs one
            // reminder, and talking over someone costs their sentence.
            signals.userIsSpeaking = self.isListening || self.wakeWordService.isListening
            signals.assistantIsSpeaking = self.speechService.isSpeaking
            // A lifecycle notice (session usable / lost / restored) outranks a scan reminder:
            // a queued or in-flight one holds the reminder back until it has been said.
            signals.lifecycleAnnouncementInFlight = (self.audibleLifecycle?.hasPendingWork ?? false)
                || SessionAnnouncer.isAnnouncingToVoiceOver
            // A realtime session owns the route outright, and an answer being composed is about to
            // need it. Both outrank a reminder that describes nothing new.
            signals.higherPriorityNoticeInFlight = self.isProcessing
                || self.geminiLiveSession.isActive
                || self.openAIRealtimeSession.isActive
            return signals
        }
        scanAssist.voiceOverRunning = { SessionAnnouncer.voiceOverRunning }

        // An interruption is how a phone call reaches an audio app, so the call observer is read
        // here rather than subscribed to separately — same source `WakeWordService` uses, and it
        // tells the wearer *which* kind of interruption stopped their session.
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] notification in
            guard let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            MainActor.assumeIsolated {
                guard let self else { return }
                switch type {
                case .began:
                    let onCall = CXCallObserver().calls.contains { !$0.hasEnded }
                    self.sendToScanAssist(onCall ? .callBegan : .interruptionBegan)
                case .ended:
                    let options = (notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt)
                        .map(AVAudioSession.InterruptionOptions.init(rawValue:)) ?? []
                    self.sendToScanAssist(.interruptionEnded(
                        shouldResume: options.contains(.shouldResume),
                        routeUnchanged: self.currentOutputRouteIdentifier() == self.scanAssistPausedRoute))
                @unknown default:
                    break
                }
            }
        }

        // The output the wearer was listening on went away. Pausing is the honest answer: a
        // reminder played into a route nobody is wearing is a session that looks like it is
        // running and is not.
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
        ) { [weak self] notification in
            let raw = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            let reason = raw.flatMap(AVAudioSession.RouteChangeReason.init(rawValue:))
            let lostOutput = AVAudioSession.sharedInstance().currentRoute.outputs.isEmpty
            guard reason == .oldDeviceUnavailable || lostOutput else { return }
            MainActor.assumeIsolated { self?.sendToScanAssist(.outputLost) }
        }

        // First release: no cueing from the background and no keep-alive audio, so backgrounding
        // or locking the phone pauses the session and says why (docs/plans/FB-scan-assist.md P2).
        for name in [UIApplication.didEnterBackgroundNotification,
                     UIApplication.protectedDataWillBecomeUnavailableNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.sendToScanAssist(.enteredBackground) }
            }
        }
        NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.sendToScanAssist(.becameActive) }
        }
    }

    /// Forward one audio event, remembering the route first when the event is one that pauses.
    private func sendToScanAssist(_ event: ScanAssistAudioEvent) {
        switch event {
        case .callBegan, .interruptionBegan, .outputLost, .enteredBackground:
            scanAssistPausedRoute = currentOutputRouteIdentifier()
        case .interruptionEnded, .becameActive:
            break
        }
        ScanAssistService.shared.handleAudioEvent(event)
    }

    /// Identifies the current output well enough to answer "is this the same thing I was paused
    /// on?" — port unique IDs, which distinguish two pairs of headphones, not merely two types.
    private func currentOutputRouteIdentifier() -> String {
        AVAudioSession.sharedInstance().currentRoute.outputs
            .map(\.uid).sorted().joined(separator: "|")
    }

    private var glassesObserversInstalled = false
    /// Plan OC: Meta's registration listener was left out of this run because another glasses
    /// family was chosen when the observers were installed. It is not installed later.
    private var metaSetupSkippedThisRun = false

    private func observeGlassesConnection() {
        guard !glassesObserversInstalled else { return }
        glassesObserversInstalled = true
        // Monitor Bluetooth audio route changes independently of WakeWordService.
        // This catches disconnects when in realtime mode or silent mode.
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let reason = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue else { return }
            let route = AVAudioSession.sharedInstance().currentRoute
            let hasBluetooth = route.outputs.contains { $0.portType == .bluetoothA2DP || $0.portType == .bluetoothHFP || $0.portType == .bluetoothLE }
            if !hasBluetooth {
                // Stop audio immediately on the main thread before it can reroute to phone speaker.
                // `releaseGlassesHardware()` also calls stopSpeaking() but goes via async Task — too late.
                MainActor.assumeIsolated {
                    self?.speechService.stopSpeaking()
                }
                // The route is not the link (see `onBluetoothDisconnected`): release the
                // glasses' audio, and leave "connected" to the SDK's link state.
                Task { @MainActor in
                    guard let self, self.isConnected else { return }
                    self.releaseGlassesHardware()
                    PrivacyLog.device(.glasses, .disconnected, state: PrivacyToken("routeLost"))
                }
            }
        }

        #if !AVENKIN_PHONE_ONLY
        // Plan OC: the registration listener is Meta's. With another family chosen at launch it
        // stays off, and the SDK unconfigured, for this run; the route observer above still runs.
        guard GlassesSupportPolicy.metaLinkRuns else {
            metaSetupSkippedThisRun = GlassesSupportPolicy.isSupported
            return
        }
        // Every SDK access below traps if configure() never succeeded. Registration stays at 0 and
        // the UI shows the unregistered state, which is the honest outcome.
        guard WearablesBootstrap.ensureConfigured() else {
            addDebugEvent("Wearables SDK unavailable — glasses features disabled")
            return
        }

        // Registration is watched here for its own consequences — the raw state the UI and the
        // wake-word gates read. It does not make the glasses connected: `glassesService` owns
        // that, from each device's link state. Nor does it ask for the Meta camera permission any
        // more (Plan HX P3): this listener used to call `ensurePermission()` whenever it heard
        // "registered" with the permission not cached, and that function requests as well as
        // checks, so a launch or a registration change could leave for Meta AI unasked.
        // `glassesService` now reads the permission when registration lands and asks only inside
        // a Connect the wearer pressed.
        let regToken = Wearables.shared.addRegistrationStateListener { [weak self] newState in
            Task { @MainActor in
                guard let self else { return }
                PrivacyLog.device(.glasses, .registrationState, state: PrivacyToken(String(newState.rawValue)))
                self.addDebugEvent("Registration state -> \(newState.rawValue)")
                self.registrationStateRaw = newState.rawValue
                if newState.rawValue >= 3 {
                    // State 3 = fully registered
                    Config.hasRegisteredWithMeta = true
                }
            }
        }
        cancellables.append(regToken)

        // Check initial state
        let initialState = WearablesBootstrap.registrationSnapshot
        PrivacyLog.device(.glasses, .registrationState, state: PrivacyToken(String(initialState.rawValue)))
        addDebugEvent("Initial registration state: \(initialState.rawValue)")
        registrationStateRaw = initialState.rawValue
        if initialState.rawValue >= 3 {
            Config.hasRegisteredWithMeta = true
            PrivacyLog.device(.glasses, .alreadyRegistered)
        }
        #endif
    }

    /// Observe SDK registration state on launch.
    /// NEVER auto-calls startRegistration() — that must be user-initiated only.
    /// The SDK may auto-reconnect via Bluetooth if previously registered.
    ///
    /// Devices won't appear in `addDevicesListener` until a permission is granted in Meta AI.
    /// Launch never asks for it: `glassesService` reads the camera permission when registration
    /// lands (`checkCameraPermission()`), and a missing one shows as "camera access needed" with
    /// a button, instead of throwing a registered wearer into the Meta AI app at every launch.
    #if !AVENKIN_PHONE_ONLY
    private func autoConnectGlasses() {
        Task {
            // Small delay to let SDK initialize
            try? await Task.sleep(nanoseconds: 500_000_000)  // 0.5s
            guard WearablesBootstrap.ensureConfigured() else {
                self.addDebugEvent("Wearables SDK unavailable — skipping launch state check")
                return
            }
            let state = WearablesBootstrap.registrationSnapshot
            self.registrationStateRaw = state.rawValue
            self.addDebugEvent("Launch state check: state=\(state.rawValue)")

            if state.rawValue >= 3 {
                // Already registered this session
                self.addDebugEvent("Already registered on launch")
            } else {
                // Wait briefly for SDK to auto-reconnect via Bluetooth
                try? await Task.sleep(nanoseconds: 3_000_000_000)  // 3s
                let settledState = WearablesBootstrap.registrationSnapshot
                self.registrationStateRaw = settledState.rawValue
                if settledState.rawValue >= 3 {
                    self.addDebugEvent("SDK auto-reconnected to state \(settledState.rawValue)")
                } else {
                    self.addDebugEvent("State \(settledState.rawValue) — tap Connect to register")
                }
            }
        }
    }
    #else
    private func autoConnectGlasses() {
        return
    }
    #endif

    /// Auto-start wake word listener on app launch (don't wait for "Connect" or "Test Mic")
    private func autoStartListening() {
        Task {
            // Small delay to let the app finish initializing
            try? await Task.sleep(nanoseconds: 1_000_000_000)  // 1s

            // Avoid starting audio capture while glasses registration is still negotiating, as
            // Bluetooth route churn can destabilize registration state transitions. Only someone
            // with glasses has a registration to protect, and the wait never cancels the start:
            // phone-first, the wake word comes up on whatever mic there is (`WakeLaunchPolicy`).
            // Plan OC: there is no Meta registration to protect while another family is chosen.
            if GlassesSupportPolicy.metaLinkRuns,
               WakeLaunchPolicy.awaitsRegistrationOnLaunch(stateRaw: registrationStateRaw,
                                                           glassesAdded: glassesAdded) {
                addDebugEvent("Wake word auto-start deferred: registration state=\(registrationStateRaw)")
                let settled = await waitForRegistration(minState: 3, timeoutSeconds: 20)
                registrationStateRaw = settled
                addDebugEvent("Wake word auto-start registration wait result: state=\(settled)")
            }

            // Don't auto-start in silent mode — saves battery, user uses tap-to-talk
            if Config.silentMode {
                return
            }

            if !wakeWordService.isListening {
                // Not fatal if it fails — user can still use Test Microphone button.
                await startWakeWordIfListeningEnabled(PrivacyToken("launch"))
            }
        }
    }

    // MARK: - A few words over a reply

    /// The reply being said, for reading "okay", "hold on" and "go on" over it. Nil while those
    /// words belong to something else: an approval, a card read aloud, the teleprompter, or a
    /// procedure, where "go on" is the next step.
    private var replyMoment: ReplyInterjection.Moment? {
        guard speechService.isSayingReply, let heard = speechService.heardOfReply(),
              toolConfirmationCoordinator.pending == nil, preparedCardSpeech.reading == nil,
              !teleprompterService.isActive, !hudRouter.isPresentingTask, playbookStore.activeSession == nil,
              ProcedureRunModeEnvironment.activeDecision(isOnline: reachability.isOnline) == nil
        else { return nil }
        return .init(isHeld: speechService.isHeld, isAsking: heard.isAsking)
    }

    private func answerReplyInterjection(_ request: WakeWordService.ReplyRequest) {
        replyHoldLimit?.cancel()
        replyHoldLimit = nil
        switch request {
        case .pause:
            speechService.holdSpeech()
            addDebugEvent("Reply paused")
        case .keepWaiting:
            // It may have been given up in the meantime.
            guard speechService.isHeld else { return }
            startStopListener()
            replyHoldLimit = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(ReplyInterjection.longestWait * 1_000_000_000))
                guard !Task.isCancelled, let self, self.speechService.isHeld else { return }
                self.addDebugEvent("Paused reply given up")
                self.noteReplyCut()
                self.speechService.stopSpeaking()
            }
        case .goOn:
            guard speechService.isHeld else { return }
            speechService.goOnSpeaking()
            addDebugEvent("Reply resumed")
            startStopListener()
        }
    }

    /// The reply being said is about to be cut off: tell the model how much of it was heard. Call it
    /// before the voice is stopped. One still being written is noted when it is accepted.
    private func noteReplyCut() {
        guard let cut = speechService.heardOfReply() else { return }
        if replyInWriting == nil { llmService.noteCutReply(cut) } else { replyCutWhileWritten = cut }
    }

    private func beginWritingReply(to question: String) -> UUID {
        let id = UUID()
        replyInWriting = (id, question)
        replyCutWhileWritten = nil
        return id
    }

    /// The reply is in the history, or never will be.
    private func endWritingReply(_ id: UUID, accepted: Bool) {
        guard replyInWriting?.id == id else { return }
        replyInWriting = nil
        if accepted, let replyCutWhileWritten { llmService.noteCutReply(replyCutWhileWritten) }
        replyCutWhileWritten = nil
    }

    func stopSpeakingAndResume() {
        PrivacyLog.app(.playbackStopped)
        noteReplyCut()
        speechService.stopSpeaking()
        turnAnnouncement.cancel()
        isProcessing = false
        speechService.stopThinkingSound()
        // Stay in conversation — listen for follow-up right away
        if inConversation {
            isListening = true
            dictationIsFollowUp = true
            transcriptionService.startRecording()
        } else {
            Task { await returnToWakeWord() }
        }
    }

    /// Handle voice-activity barge-in: user started speaking during TTS.
    /// Stop the current response now, and answer what they say once they have finished saying it.
    /// `bargeInText` is only the first words heard.
    func handleBargeIn(_ bargeInText: String) {
        PrivacyLog.app(.bargeIn, characters: bargeInText.count)
        let replacementID = spokenTurnGate.beginReplacement(interruption: bargeInText)
        let held = heldUtterance
        let interruptedAt = Date()
        heldUtterance = nil
        // One owner for cancellation cleanup and its replacement. The previous waiter must not
        // compete with a newer interruption for the microphone or the next model request.
        bargeInReplacementTask?.cancel()
        // Plan CU P1: read before `stopSpeaking()` clears it. A barge-in over playback is a turn
        // that worked and was cut short — its stage times are sound data. A barge-in while the
        // model is still generating is a turn that never delivered, and the cancellation path tags
        // that one `abandoned` instead.
        if speechService.isSpeaking { TurnRecorder.noteInterrupted() }
        // A reply still being written is cancelled below, and its question goes with it.
        let cut = speechService.heardOfReply(), cutQuestion = replyInWriting?.question
        let conversation = conversationReset.currentGeneration
        if cutQuestion == nil { noteReplyCut() }
        // Plan FE P4: name the cause. A result the wearer talked over is one they chose to cut
        // short; the same teardown from a disconnect is one they never got. Both used to be
        // `stopSpeaking()`, and the replay offer depends on telling them apart.
        speechService.stopSpeaking(interruption: .bargeIn)
        turnAnnouncement.cancel()
        let interruptedTask = currentLLMTask
        interruptedTask?.cancel()
        // Retain the cancelled task until cleanup ends: a second barge-in must wait for the
        // same task, rather than seeing nil and starting a request ahead of its cleanup.
        isProcessing = false
        speechService.stopThinkingSound()

        guard inConversation else {
            wakeWordService.cancelInterruption()
            _ = spokenTurnGate.endReplacement(replacementID)
            Task { await returnToWakeWord() }
            return
        }
        isListening = true

        // Let the cancelled turn finish its cleanup before starting the replacement. Otherwise its
        // finish closure can race the new turn and reset processing/listening state mid-flight.
        bargeInReplacementTask = Task { @MainActor [weak self] in
            let whole = await self?.wakeWordService.wholeInterruption()
            await interruptedTask?.value
            guard let self, !Task.isCancelled,
                  self.spokenTurnGate.endReplacement(replacementID) else { return }
            self.bargeInReplacementTask = nil
            self.currentLLMTask = nil
            if let cut, let cutQuestion, self.conversationReset.isCurrent(conversation) {
                self.llmService.addCutReply(cut, question: cutQuestion)
            }
            // Nil: something else took the microphone, and has the next turn.
            guard let whole else { return }
            guard self.inConversation, self.listeningEnabled, !self.isProcessing else { return }
            await self.handleTranscription(SpokenTurnGate.replacementText(
                held: held?.text, heldAt: held?.heldAt, interruption: whole, now: interruptedAt))
        }
    }

    /// The agent context (soul.md + skills.md + memory.md) if personality mode is enabled.
    var currentAgentContext: String? {
        Config.agentModeEnabled ? agentDocs.agentContext() : nil
    }

    /// Master listening toggle — stops/starts wake word detection and Live Activity.
    ///
    /// Off then on is awake again (Plan ON). The sleep is read back rather than set, because the
    /// widget may have switched listening off and on, and so cleared it, while the app was away.
    func setListeningEnabled(_ enabled: Bool) {
        let changed = listeningEnabled != enabled
        listeningEnabled = enabled
        Config.setListeningEnabled(enabled)
        assistantAsleep = Self.savedAssistantAsleep()
        // The widget and the listening control draw the shared flag; tell them it moved. Only on
        // a change: WidgetKit budgets reloads, and this is called again with the same value on
        // every foreground sync.
        if changed { WidgetCenterReloader().reloadListeningSurfaces() }

        if enabled {
            // Restart wake word detection and Live Activity
            liveActivityManager.start(glassesName: glassesService.deviceName ?? "Avenkin")
            if voiceInputAvailable() {
                Task { try? await wakeWordService.startListening() }
            }
            PrivacyLog.app(.listeningEnabled)
        } else {
            // Stop everything: wake word, transcription, TTS, Live Activity — including any
            // in-flight LLM turn, whose finish stage would otherwise resume listening.
            spokenTurnGate.invalidate()
            bargeInReplacementTask?.cancel()
            bargeInReplacementTask = nil
            wakeWordService.cancelInterruption()
            heldUtterance = nil
            currentLLMTask?.cancel()
            currentLLMTask = nil
            wakeWordService.stopListening()
            transcriptionService.stopRecording()
            speechService.stopSpeaking()
            turnAnnouncement.cancel()
            liveActivityManager.end()
            // Release any audio pause held by an in-flight conversation so Music/Podcasts resume.
            Task { await wakeWordService.forceResumeOtherAudio() }
            isListening = false
            isProcessing = false
            inConversation = false
            activePersona = agentNotificationQueue.noticeMode.modeAfterConversation
            PrivacyLog.app(.listeningDisabled)
        }
    }

    /// Push current state to the Live Activity on Lock Screen / Dynamic Island.
    func updateLiveActivity() {
        liveActivityManager.update(
            isConnected: isConnected,
            isListening: isListening,
            isSpeaking: speechService.isSpeaking,
            isProcessing: isProcessing,
            lastResponse: lastResponse,
            deviceName: glassesService.deviceName,
            batteryLevel: glassesService.batteryLevel,
            instantReplayRunning: instantReplay.isRunning,
            liveHintsRunning: liveHintsSessionActive,
            talkThroughRunning: talkThroughRunning,
            asleep: assistantAsleep
        )
    }

    /// Cancel current LLM processing or TTS playback and return to wake word listening.
    /// `source` is logged, and a question dropped before its answer is said aloud
    /// (`TurnCancelCue`), so a stray press is never a silent no-answer.
    func cancelCurrentResponse(source: TurnCancelSource) {
        PrivacyLog.app(.responseCancelled, detail: PrivacyToken(source.rawValue))
        cancelLiveStartAfterTurn()
        let saysCancelled = TurnCancelCue.speaksCancelled(source: source, wasProcessing: isProcessing)
        spokenTurnGate.invalidate()
        bargeInReplacementTask?.cancel()
        bargeInReplacementTask = nil
        wakeWordService.cancelInterruption()
        heldUtterance = nil
        currentLLMTask?.cancel()
        currentLLMTask = nil
        speechService.stopSpeaking()
        turnAnnouncement.cancel()
        isProcessing = false
        speechService.stopThinkingSound()
        isListening = false
        inConversation = false
        lastResponse = String(localized: "Cancelled")
        activePersona = agentNotificationQueue.noticeMode.modeAfterConversation
        updateLiveActivity()
        Task {
            if saysCancelled {
                await speechService.speak(String(localized: "Cancelled"), source: .acknowledgement)
            }
            await returnToWakeWord()
        }
    }

    /// End the Direct-mode conversation from wherever it is — listening, thinking or speaking —
    /// the way a temple tap assigned to "hang up" means it (Plan GJ). The same teardown as
    /// cancelling a response, plus the recorder, which otherwise only stops on silence.
    func hangUpConversation(source: TurnCancelSource) async {
        PrivacyLog.app(.responseCancelled, detail: PrivacyToken(source.rawValue))
        cancelLiveStartAfterTurn()
        spokenTurnGate.invalidate()
        bargeInReplacementTask?.cancel()
        bargeInReplacementTask = nil
        wakeWordService.cancelInterruption()
        heldUtterance = nil
        currentLLMTask?.cancel()
        currentLLMTask = nil
        transcriptionService.stopRecording()
        speechService.stopSpeaking()
        turnAnnouncement.cancel()
        speechService.stopThinkingSound()
        isProcessing = false
        await returnToWakeWord()
    }

    /// Stop the reply being spoken and listen — a temple-tap barge-in (Plan GJ). Inside a
    /// conversation this is exactly `stopSpeakingAndResume()`; outside one (a Quick Action's answer)
    /// it opens a conversation instead of dropping back to the wake word.
    func interruptSpeechAndListen() async {
        if inConversation {
            stopSpeakingAndResume()
            return
        }
        PrivacyLog.app(.playbackStopped)
        noteReplyCut()
        speechService.stopSpeaking()
        turnAnnouncement.cancel()
        speechService.stopThinkingSound()
        isProcessing = false
        await handleWakeWordDetected(manual: true)
    }

    /// Hand one utterance to the wearer's agent (a temple tap assigned to "ask my agent", Plan
    /// GJ). Goes through the tool router as a user-origin `execute` call, so the gateway's Agent
    /// Mode gate and the authorization policy apply exactly as they do to any other delegation.
    /// - Parameter threadId: the saved conversation the question went into, so the reply follows
    ///   it there; nil files it in whichever thread is active.
    func runAgentTurn(_ query: String, threadId: String? = nil, admissionID: UUID) async {
        guard Config.isOpenClawAgentActive, let router = llmService.nativeToolRouter else {
            // A voice turn's conversation cue (Plan KL P4) is not cut off by either line here.
            await turnAnnouncement.waitUntilSpoken()
            await speechService.speak(String(localized: "Your agent isn't set up."), source: .errorLine)
            guard spokenTurnGate.ownsRouting(admissionID) else { return }
            await resumeListeningOrReturnToWakeWord(ensureEngine: true)
            return
        }
        isProcessing = true
        if !turnAnnouncement.isPending { speechService.startThinkingSound() }
        TurnRecorder.beginTurn()
        let outcome = await router.execute(.root(
            name: "execute",
            arguments: ToolArguments(["task": query]),
            origin: .user))
        guard spokenTurnGate.ownsRouting(admissionID) else { return }
        speechService.stopThinkingSound()
        let reply = outcome.text
        lastResponse = reply
        llmService.recordExternalExchange(user: query, assistant: reply)
        if persistsConversation {
            conversationStore.appendMessage(role: "assistant", content: reply, toThread: threadId)
        } else {
            notePrivateTurn(role: "assistant", content: reply)
        }
        await turnAnnouncement.waitUntilSpoken()
        guard spokenTurnGate.ownsRouting(admissionID) else { return }
        isProcessing = false
        startStopListener()
        TurnRecorder.handOffToSpeech()
        await speechService.speak(reply, source: .reply)
        guard spokenTurnGate.ownsRouting(admissionID) else { return }
        stopStopListener()
        TurnRecorder.endTurn()
        await resumeListeningOrReturnToWakeWord(ensureEngine: true)
    }

    // MARK: - Manual figures (Plan EK)

    /// What the figure sheet is showing, or nil when it is closed. Identified by the citation, so
    /// re-staging the drawing already on screen does not reopen the sheet over itself.
    struct ManualFigureRequest: Identifiable, Equatable {
        let presenter: ManualFigurePresenter
        /// What the sheet draws: which document, which pages, and the hash the manufacturer's file
        /// is checked against (Plan EK P3).
        let sheet: ManualPageSheetModel
        /// Further cited pages, after the first, when "show me the relevant pages" asked for all
        /// of them (Plan IN P2). Paged in the answer's order, each in its own document.
        var others: [Stop] = []
        /// Which of `stops` the sheet opens on.
        var opening = 0

        struct Stop: Equatable {
            let presenter: ManualFigurePresenter
            let sheet: ManualPageSheetModel
        }

        var stops: [Stop] { [Stop(presenter: presenter, sheet: sheet)] + others }
        var id: String { Self.identity(of: stops.map(\.presenter.figure)) }

        /// What identifies a request on screen: each page's citation and what it marks (Plan JW
        /// P0). The same page with the same marks is the sheet already open — a follow-up about it
        /// does not blink it or lose the reading position — while the same page with other marks
        /// is a new sheet, with a new controller and a viewer that marks afresh.
        static func identity(of figures: [FieldSessionService.StagedFigure]) -> String {
            figures.map { $0.citation + $0.marksKey }.joined(separator: " | ")
        }
    }

    /// The picker edits this conversation even if the live thread changes while it is open.
    var manualPickerThreadID: String?
    @Published var showManualPicker = false
    /// The Field Assist tile needs a vault for its job (Plan NN): the picker, and the tile to carry
    /// on with once one is chosen.
    @Published var jobVaultPickerPresented = false
    private var quickActionAwaitingVault: QuickAction?
    /// Plan NH: the Standard subscription sheet, opened by a refusal at zero, by the Home line and
    /// by the allowance notification. Presented from the root, like the manual picker.
    @Published var subscriptionSheetPresented = false
    /// Non-nil while the manual figure sheet should be presented.
    @Published var manualFigureRequest: ManualFigureRequest?
    /// Counts every time a page is put in front of the technician — including the page already
    /// open, asked for again. The Voice tab's feed scrolls to the page on each one: a page that is
    /// open but scrolled out of view does not change `manualFigureRequest`, and "show me the page"
    /// answered with nothing moving reads as nothing happening.
    @Published private(set) var manualPageReveals = 0

    // MARK: - Job reports (Plan EM P2)

    /// A composer waiting to be shown, with the channel already resolved against what this device
    /// can actually do. Identified by the request, so re-staging the same report does not blink it.
    struct DeliveryComposerRequest: Identifiable, Equatable {
        let request: DeliveryRequest
        let model: ReportComposerModel
        var id: String { request.id }
        var channel: DeliveryChannel { request.channel }
    }

    /// Non-nil while the Mail or Messages composer should be presented.
    @Published var deliveryComposerRequest: DeliveryComposerRequest?
    @Published var closedJobReportReview: ClosedJobReportReview?
    private var approvedClosedJobReport: (ClosedJobReportReview, ReportTranscriptPolicy.Choice)?

    private func prepareClosedJobReport(_ sessionID: String) -> String {
        let policy = DeliveryPolicy(settings: Config.deliverySettings)
        guard let channel = policy.defaultChannel else {
            return String(localized: "No channel is allowed for job reports. Set one up under Settings → Field Assist → Job Reports.")
        }
        switch policy.decide(channel: channel) {
        case .refused(let reason): return reason
        case .allowed(let recipients):
            closedJobReportReview = ClosedJobReportReview(
                sessionID: sessionID, plan: .make(channel: channel, recipients: recipients))
            return String(localized: "The report is ready to review on this device.")
        }
    }

    private func appendingPendingJobClose(to reply: String, after utterance: String,
                                          generation: UInt64) -> String {
        guard conversationReset.isCurrent(generation),
              let line = guidedJobFlow.finishPendingVoiceClose(after: utterance) else { return reply }
        return [reply, line].filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    func approveClosedJobReport(_ review: ClosedJobReportReview, choice: ReportTranscriptPolicy.Choice) {
        guard closedJobReportReview?.id == review.id else { return }
        approvedClosedJobReport = (review, choice)
        closedJobReportReview = nil
    }

    func presentApprovedClosedJobReport() {
        guard let (review, choice) = approvedClosedJobReport else { return }
        approvedClosedJobReport = nil
        guard let record = FieldSessionService.shared.workRecord(sessionId: review.sessionID) else { return }
        presentJobReport(record, sessionID: review.sessionID, plan: review.plan, choice: choice)
    }

    func presentJobReport(_ record: WorkRecord, sessionID: String, plan: ReportSendPlan,
                          choice: ReportTranscriptPolicy.Choice) {
        let delivery = FieldSessionService.shared.reportDelivery(
            for: plan.channel, canSendAttachments: plan.canSendAttachments, sessionId: sessionID,
            recipients: plan.recipients, transcriptChoice: choice)
        presentDelivery(DeliveryRequest.make(
            record: record, channel: plan.channel, recipients: plan.recipients,
            attachments: delivery.attachments, clipPlan: delivery.clipPlan,
            clipItems: delivery.clipItems, transcript: delivery.transcript))
    }
    /// A My Day card's draft in the platform composer (Plan KT §7.1), presented from the root.
    @Published var draftComposerRequest: DraftComposerRequest?
    /// The My Day page, asked for by a card's notification (Plan KT §5.3).
    @Published var myDayPageRequested = false
    /// The My Day page is up as a sheet, so it — not the root — presents a card's composer.
    @Published var draftComposerOnPage = false
    /// Plan KT §6.2: the few cards shown on the lens unasked.
    lazy var preparedCardGlances = PreparedCardGlances(display: glassesDisplay, router: hudRouter)
    /// Plan KT §6.4: "Send on phone" from the lens.
    let preparedCardStager = PreparedCardStager()
    /// Plan KT §6.5: the cards by voice — "what's ready?" read aloud, and pushed cards said.
    let preparedCardSpeech = PreparedCardSpeech()
    /// Plan KT §6.7: presses on the wrist's cards.
    let watchPreparedCardHandler = WatchPreparedCardHandler()
    /// A staged card's notification tapped before the feed had the card (a cold launch).
    var pendingStagedCard: PreparedCardID?
    /// The My Day cards' own facts (Plan KT P1).
    lazy var preparedCardContext = LivePreparedCardContextSource(
        location: locationService, travel: travelTimeSource,
        jobFeed: { [weak self] in self?.jobDayFeed },
        fieldAssistOn: { UserDefaults.standard.bool(forKey: "fieldAssistEnabled") && Config.fieldAssistUnlocked })
    /// Posts a card's one notification when it becomes immediate (Plan KT §5.3).
    let preparedCardNotifier = PreparedCardNotifier()
    /// The Evening Check-in's notifications: one per evening, content-free (Plan LE §5, P2).
    lazy var checkInNotifications = MyDayNotificationScheduler(
        rules: CheckInNotificationPolicy.self,
        center: SystemMyDayNotificationCenter(rules: CheckInNotificationPolicy.self),
        lastDayKey: { Config.myDayLastCheckInDeliveryDay })
    /// The morning briefing's notifications: one per morning, content-free (Plan PS P0).
    lazy var morningNotifications = MyDayNotificationScheduler(
        rules: MorningBriefingNotificationPolicy.self,
        center: SystemMyDayNotificationCenter(rules: MorningBriefingNotificationPolicy.self),
        lastDayKey: { Config.myDayLastMorningDeliveryDay })
    /// The tours' booking reminders: check-in, the airport and stays (Plan OK P2).
    lazy var bookingReminders = BookingReminderScheduler(center: SystemBookingReminderCenter())
    /// The model asked, a document at a time and only when pressed, about bookings no reader found
    /// (Plan OK P4). A UI test puts a stand-in here.
    lazy var bookingModel = BookingModelAsker.live(llm: llmService)
    /// What the check-in's wiring watches (Plan LE P2).
    var checkInSubscriptions: Set<AnyCancellable> = []
    /// Held so the notification centre's delegate is not deallocated the moment it is set.
    var jobSendNotificationRouter: JobSendNotificationRouter?
    /// The job report in the share sheet, for a channel that has no composer of its own.
    @Published var deliveryShareItem: ShareItem?
    /// The offer to send a support report, raised when an AI turn fails (support ask 2026-09-26).
    @Published var supportPrompt: SupportPrompt?
    /// The report screen, from any way in but *Report this reply*, which opens it over the
    /// conversation it's in.
    @Published var reportRequest: ReportScreenRequest?
    /// What the self-test last came to, by test, since the app opened. A report has each test's
    /// name, pass or fail, time and fixed reason, and never its message.
    var selfTestOutcomes: [String: SubsystemTestRunner.Outcome] = [:]
    @Published var pilotReportDays: [Date] = []

    // MARK: - Display offer (Plan LC §1)

    /// True while the "Your glasses have a display" banner is up. Raised once Display glasses have
    /// been connected for `DisplayOfferPolicy.settleSeconds` with the HUD off and the offer never
    /// answered; nothing turns the display on but the wearer's **Turn on**.
    @Published private(set) var displayOfferShowing = false
    private var displayOfferTask: Task<Void, Never>?

    /// The link changed: consider the offer once it has settled, or withdraw it when the link drops.
    func glassesLinkChangedForDisplayOffer(_ connected: Bool) {
        displayOfferTask?.cancel()
        guard connected else {
            displayOfferShowing = false
            return
        }
        displayOfferTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(DisplayOfferPolicy.settleSeconds * 1_000_000_000))
            guard let self, !Task.isCancelled else { return }
            let offer = DisplayOfferPolicy.shouldOffer(
                supported: GlassesSupportPolicy.isSupported,
                connected: self.glassesService.isConnected,
                hasDisplay: self.glassesDisplay.deviceSupportsDisplay(),
                hudEnabled: Config.glassesDisplayEnabled,
                answered: Config.displayOfferAnswered)
            if offer { self.addDebugEvent("Display offer shown") }
            self.displayOfferShowing = offer
        }
    }

    /// The wearer answered the offer. **Turn on** is the explicit start KP decision 8 names.
    func answerDisplayOffer(_ answer: DisplayOfferPolicy.Answer) {
        displayOfferTask?.cancel()
        displayOfferShowing = false
        let enabled = DisplayOfferPolicy.hudEnabled(after: answer, current: Config.glassesDisplayEnabled)
        Config.setGlassesDisplayEnabled(enabled)   // marks the offer answered
        if answer == .turnOn { glassesDisplay.wearerTurnedLensOn() }
        addDebugEvent(answer == .turnOn ? "Display offer: turned on" : "Display offer: not now")
    }

    /// When the wearer last dismissed the offer — it is not raised again for a while after that.
    var supportPromptDismissedAt: Date?

    /// Put a staged report in front of the operator.
    ///
    /// The channel the technician asked for is not always one this device has: a phone with no Mail
    /// account cannot show a mail composer, and the honest fallback is the share sheet with both
    /// files rather than a composer that never appears. Whatever happens, `completeDelivery` is
    /// what the record follows — a dismissed composer leaves it queued.
    func presentDelivery(_ staged: DeliveryRequest) {
        let session = FieldSessionService.shared
        session.clearStagedDelivery()
        let resolution = ReportComposerAvailability.resolveOnDevice(staged.channel)
        // A report prepared for the office that has to leave by the share sheet instead is rebuilt
        // for the share sheet (Plan HD): the technician picks where it goes there, so the audience
        // follows the route it actually takes. Their own "going to my office" is carried over.
        var request: DeliveryRequest
        if case .workRecord(let record, let partsRequestIds) = staged.payload,
           resolution.channel != staged.channel, let transcript = staged.transcript,
           (transcript.carriesTranscript || staged.attachments.contains(where:{$0.kind == .capturedManualPDF || $0.kind == .capturedManualText})) {
            let delivery = session.reportDelivery(for: resolution.channel,
                                                  sessionId: staged.sessionId,
                                                  recipients: staged.recipients,
                                                  transcriptChoice: transcript.choice)
            request = DeliveryRequest.make(record: record, channel: resolution.channel,
                                           recipients: staged.recipients,
                                           attachments: delivery.attachments,
                                           partsRequestIds: partsRequestIds,
                                           clipPlan: delivery.clipPlan,
                                           clipItems: delivery.clipItems,
                                           transcript: delivery.transcript)
        } else {
            request = staged
        }
        request = CapturedManualOutbox.shared.forPresentation(request)
        if let note = resolution.note {
            addDebugEvent("Report route changed from \(staged.channel.rawValue) to \(resolution.channel.rawValue)")
            Task { await speechService.speak(note, source: .job) }
        }
        switch resolution.channel {
        case .email:
            deliveryComposerRequest = DeliveryComposerRequest(
                request: request, model: ReportComposerModel(request: request))
        case .messages:
            deliveryComposerRequest = DeliveryComposerRequest(
                request: request,
                model: ReportComposerModel(
                    request: request,
                    canSendAttachments: ReportComposerAvailability.messagesCanAttach))
        case .shareSheet:
            let model = ReportComposerModel(request: request)
            var items: [Any] = [model.filledBody]
            items.append(contentsOf: request.attachments.map(\.url))
            deliveryShareItem = ShareItem(items: items) { [weak self] completed in
                self?.finishDelivery(request, outcome: completed ? .sent : .cancelled)
            }
        case .whatsapp, .telegram:
            // The URL-scheme channels: the existing send_via path opens the app with the summary
            // filled in, and can never tell us whether the person tapped Send — so the report is
            // recorded as handed off and the record stays in the queue.
            let channel = resolution.channel.rawValue
            let body = ReportComposerModel(request: request).filledBody
            Task { [weak self] in
                let reply = try? await MultiChannelMessageTool().execute(args: [
                    "channel": channel,
                    "to": request.recipients.first ?? "",
                    "body": body
                ])
                await MainActor.run {
                    guard let self else { return }
                    // Never the tool's reply, which can name who it went to.
                    if reply != nil { self.addDebugEvent("Handed to \(channel)") }
                    self.finishDelivery(request, outcome: .handedOff)
                }
            }
        case .endpoint:
            // Nobody taps anything: the record goes into the durable queue and the endpoint sink
            // delivers it. "Sent" is what the queue says, not what this method hopes.
            // A parts order adds nothing to the queue: each of its requests was queued on its own
            // when it was asked for, so "sent" is those requests having left.
            queueWorkizReport(request)
            let op = request.payload.queuedOp()
            if let op { offlineQueue.enqueue(op) }
            Task { [weak self] in
                guard let self else { return }
                await self.syncEngine.flush()
                let ops = self.offlineQueue.all(limit: 200)
                let stillQueued: Bool
                if let order = request.payload.partsOrder {
                    let ids = Set(order.partsRequestIds)
                    stillQueued = ops.contains { queued in
                        queued.kind == .partsRequest && queued.sessionId == order.sessionId
                            && QueuedRecordRows.outstandingStates.contains(queued.state)
                            && (queued.payloadJSON["id"] as? String).map(ids.contains) ?? false
                    }
                } else if request.payload.learningBundle != nil, let op {
                    // A bundle belongs to no job, so it is followed by its own op, not a job's count.
                    stillQueued = ops.contains { $0.id == op.id && QueuedRecordRows.outstandingStates.contains($0.state) }
                } else {
                    stillQueued = QueuedRecordRows.outstandingCount(in: ops, sessionId: request.sessionId) > 0
                }
                self.finishDelivery(request, outcome: stillQueued ? .handedOff : .sent)
            }
        }
    }

    // MARK: - Parts orders

    /// "Email parts request" from the Jobs tab: the same order `parts_request` action `send`
    /// stages, for a job's requests still waiting to go, opened in the composer. Returns why it
    /// cannot go, or nil once it is in front of the technician.
    @discardableResult
    func emailPartsOrder(sessionId: String) -> String? {
        let sessions = FieldSessionService.shared
        guard let order = sessions.partsOrder(sessionId: sessionId) else {
            return String(localized: "Nothing on that job is waiting to be ordered.")
        }
        switch PartsOrder.route(policy: DeliveryPolicy(settings: Config.deliverySettings)) {
        case .refused(let reason):
            return reason
        case .ready(let channel, let recipients):
            presentDelivery(DeliveryRequest.make(partsOrder: order, channel: channel, recipients: recipients))
            return nil
        }
    }

    // MARK: - Team-learning bundles (Plan FP P3)

    /// Queue this phone's candidates for the organisation's endpoint, replacing any candidates
    /// bundle still waiting there (each bundle carries every candidate not yet answered, so the
    /// newest is all that needs to go). Does nothing without an allowed endpoint, under HIPAA
    /// mode, or without the capability.
    func queueTeamLearningCandidates(_ changed: LearningCandidate? = nil) {
        // Plan NG §4: one route per company. On the portal route the candidate goes to the
        // company's administrator over the seat channel, and no bundle goes to an endpoint.
        if TeamLearningRoute.current() == .portal {
            if let changed, LearningPortalOutbox.shared.enqueue(changed, in: offlineQueue) {
                Task { [weak self] in _ = await self?.syncEngine.flush() }
            }
            return
        }
        let policy = DeliveryPolicy(settings: Config.deliverySettings)
        guard Config.deliverySettings.hasEndpoint, policy.decide(channel: .endpoint).isAllowed,
              case .success(let bundle) = LearningBundleOutbox.shared.composeCandidates(),
              case .success(let op) = LearningBundleOutbox.shared.queuedOp(for: bundle) else { return }
        for waiting in offlineQueue.all(limit: 500)
        where waiting.kind == .teamLearning && waiting.state == .pending
            && waiting.payloadJSON["direction"] as? String == LearningBundle.Direction.candidates.rawValue {
            offlineQueue.delete(id: waiting.id)
        }
        offlineQueue.enqueue(op)
        Task { [weak self] in _ = await self?.syncEngine.flush() }
    }

    /// Plan NG: after a foreground, queue any candidate still owed to the portal, send what is
    /// queued, then hear back the administrator's decisions. Nothing off the portal route.
    func refreshTeamLearningPortal() async {
        guard TeamLearningRoute.current() == .portal else { return }
        let outbox = LearningPortalOutbox.shared
        if outbox.enqueueOwed(in: offlineQueue) > 0 || !offlineQueue.pending(limit: 1).isEmpty {
            _ = await syncEngine.flush()
        }
        await outbox.refreshStatuses()
    }

    /// Stage a team-learning bundle on a channel — the composer, share sheet or endpoint the
    /// delivery policy allows — exactly as a job report is staged. Returns why not, or nil once it
    /// is in front of the person. No screen calls this yet; P4's review queue will.
    func presentTeamLearningBundle(_ bundle: LearningBundle, channel: DeliveryChannel) -> String? {
        let policy = DeliveryPolicy(settings: Config.deliverySettings)
        let recipients: [String]
        switch policy.decide(channel: channel) {
        case .refused(let reason): return reason
        case .allowed(let allowed): recipients = allowed
        }
        switch LearningBundleOutbox.shared.deliveryRequest(for: bundle, channel: channel, recipients: recipients) {
        case .failure(let refusal): return refusal.message
        case .success(let request):
            presentDelivery(request)
            return nil
        }
    }

    /// A team-learning file opened from Mail, Messages, AirDrop or Files.
    func openTeamLearningFile(_ url: URL) {
        LearningBundleIntake.shared.open(url)
        addDebugEvent("Team-learning file opened")
    }

    /// A composer closed, a share finished, or a hand-off returned. One place, so the record's own
    /// state and the audit line cannot be updated by one path and skipped by another.
    func finishDelivery(_ request: DeliveryRequest, outcome: DeliveryOutcome) {
        deliveryComposerRequest = nil
        deliveryShareItem = nil
        // A team-learning bundle belongs to no job: its candidates follow the outcome, and no
        // job's log or "report not sent" flag does (Plan FP P3). Only a confirmed send is `sent`.
        if request.payload.learningBundle != nil {
            LearningBundleOutbox.shared.completed(request, outcome: outcome)
            addDebugEvent(outcome.isSent
                ? "Team learnings sent by \(request.channel.rawValue)."
                : "Team learnings not confirmed sent — they stay waiting on this phone.")
            return
        }
        // A handover to an expert is not the job report (Plan KM P1): no report flag, send-queue
        // entry or stock check follows it. A confirmed send becomes a generation on the job.
        if let sent = request.payload.expertHandover {
            ExpertHandoverService.shared.completed(request, outcome: outcome)
            addDebugEvent(outcome.isSent
                ? "Job handover sent by \(request.channel.rawValue), update \(sent.generation)."
                : "Job handover not confirmed sent.")
            return
        }
        // Kept rule chains belong to no job either (Plan JJ P3): no job's log or report flag
        // follows them, and the chains stay kept on the phone whatever happened to the share.
        if request.payload.ruleChains != nil {
            addDebugEvent(outcome.isSent
                ? "Kept rule chains shared by \(request.channel.rawValue)."
                : "Kept rule chains not shared; they stay kept on this phone.")
            return
        }
        FieldSessionService.shared.completeDelivery(request, outcome: outcome)
        // A parts order is not the job report: no send-queue entry follows it, and what is said
        // about it names the order, never the report.
        if request.payload.partsOrder != nil {
            switch outcome {
            case .sent:
                addDebugEvent("Parts order sent by \(request.channel.rawValue).")
            case .failed:
                addDebugEvent("Parts order failed.")
                Task { await speechService.speak(String(localized: "The parts order could not be sent. The request is still waiting on the job."), source: .job) }
            case .cancelled, .saved, .handedOff:
                addDebugEvent("Parts order not confirmed sent — the request stays waiting on the job.")
            }
            return
        }
        // A staged send from the car ends here too, and its entry follows the same rule the record
        // does: only a confirmed send moves it, and a cancelled one stays queued (Plan FO P3b).
        if outcome.isSent { queueWorkizReport(request) }
        if jobSends.owns(request) { jobSends.completePresented(outcome: outcome) }
        switch outcome {
        case .sent:
            addDebugEvent("Job report sent by \(request.channel.rawValue).")
        case .failed:
            addDebugEvent("Job report failed.")
            Task { await speechService.speak(String(localized: "The job report could not be sent. It is still saved and queued."), source: .job) }
        case .cancelled, .saved, .handedOff:
            addDebugEvent("Job report not confirmed sent — it stays in the queue.")
        }
    }

    // MARK: - Job clips (Plan FO P2b)

    /// Start a clip on the open job.
    ///
    /// **`outboundFrames.publisher`, never `cameraService.framePublisher`.** The relay is where the
    /// bystander blur runs, once, for every camera-rate consumer; a clip that read the raw
    /// publisher would write unblurred faces into a file that then goes out with a customer's work
    /// order. `OutboundFrameConsumer.jobClipRecording` is the roster entry, and
    /// `OutboundFrameConsumerTests` asserts this from the source.
    @discardableResult
    func startJobClip(caption: String? = nil,
                      seconds: TimeInterval? = nil) -> Result<TimeInterval, JobClipRecorder.StartRefusal> {
        jobClips.start(from: outboundFrames.publisher, caption: caption, seconds: seconds)
    }

    /// Start a clip, bringing the glasses stream up first when it isn't producing pictures
    /// (Plan GB P4). What `record_clip` calls.
    func startJobClipClaimingStream(caption: String? = nil,
                                    seconds: TimeInterval? = nil) async -> Result<TimeInterval, JobClipRecorder.StartRefusal> {
        await jobClips.startClaimingStream(from: outboundFrames.publisher, caption: caption, seconds: seconds)
    }

    @discardableResult
    func stopJobClip() async -> JobClipRecorder.Finished? {
        await jobClips.stop()
    }

    /// Hand one clip, as it was stored, to the system share sheet — the route for a clip a channel
    /// would not carry. Same rule as the photographs: the sheet opens on a tap and the technician
    /// picks the destination.
    func presentClipShare(_ url: URL) {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        deliveryShareItem = ShareItem(items: [url])
    }

    /// Hand the selected evidence, full size, to the system share sheet (Plan FO P2a).
    ///
    /// The files are the stored ones — already privacy-filtered at capture, never re-encoded — so
    /// the technician can put the originals wherever the job actually needs them (AirDrop, Files,
    /// a job system's share extension) while the work order keeps its downscaled copies. Nothing
    /// is chosen here and nothing is sent: the sheet opens on a tap and the technician picks the
    /// route, which is the same rule the report composer follows.
    func presentEvidenceShare(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        deliveryShareItem = ShareItem(items: urls)
    }

    /// Hand a job's transcript, or a whole day's, to the system share sheet as a text file.
    ///
    /// Encrypted conversations are unlocked first (Face ID), because a transcript built while they
    /// are locked would say every job's replies are gone. The file is a protected, short-lived
    /// lease: it is removed when the share finishes, however it finishes. Returns what went wrong,
    /// in words for the screen, or nil once the sheet is up.
    func presentTranscriptExport(_ scope: JobTranscriptExport.Scope) async -> String? {
        if conversationStore.isLocked {
            _ = await conversationStore.unlock()
        }
        let document: JobTranscriptExport.Document
        switch JobTranscriptExporter.document(scope, sessions: FieldSessionService.shared,
                                              store: conversationStore,
                                              environment: .init(from: Config.reportIdentity?.fromLine)) {
        case .success(let built): document = built
        case .failure(let failure): return failure.message
        }
        let coordinator = StagedExportCoordinator.fieldSession
        guard let lease = try? JobTranscriptExporter.lease(for: document, coordinator: coordinator) else {
            return JobTranscriptExporter.Failure.writeFailed.message
        }
        coordinator.beginShare(lease)
        deliveryShareItem = ShareItem(
            items: [ProtectedExportActivityItem(fileURL: lease.fileURL,
                                                displayName: lease.displayName)]
        ) { completed in
            coordinator.finishShare(lease, outcome: completed ? .completed : .cancelled)
        }
        return nil
    }

    /// Send a record the queue is still holding, by email, from the sync screen. Summary only:
    /// the exported files belong to a session that may be long finished, and a body a person can
    /// read is better than an attachment that may no longer be on disk.
    func deliverQueuedRecord(_ row: QueuedRecordRow) {
        guard let record = row.record else { return }
        let policy = DeliveryPolicy(settings: Config.deliverySettings)
        guard case .allowed(let recipients) = policy.decide(channel: .email) else {
            // The share sheet's destination is unknown: the customer's copy (Plan KM P4).
            deliveryShareItem = ShareItem(items: [record.forCustomer(showsExpertTime: Config.customerReportShowsExpertTime).summary])
            return
        }
        presentDelivery(DeliveryRequest.make(record: record, channel: .email,
                                             recipients: recipients, attachments: []))
    }

    /// A core file of the active vault, opened from a citation so the technician can check it and
    /// an author can correct it on the spot.
    struct VaultFileRequest: Identifiable, Equatable {
        let vaultId: String
        let filename: String
        /// The `##` section the citation named, when it named one.
        let section: String?
        var id: String { "\(vaultId)/\(filename)#\(section ?? "")" }
    }

    @Published var vaultFileRequest: VaultFileRequest?

    /// A recording to show, and the time in it to show it at.
    struct RecordingRequest: Identifiable, Equatable {
        let sessionID: UUID
        var time: TimeInterval? = nil
        var id: String { "\(sessionID.uuidString)@\(time ?? -1)" }
    }

    /// The recording open over whichever tab is showing (`RecordingSheetHost`).
    @Published var recordingRequest: RecordingRequest?

    /// Open a recording at a time in it. Does nothing when it has been deleted.
    func openRecording(_ sessionID: UUID, at time: TimeInterval? = nil) {
        guard recordedSessionStore.sessions.contains(where: { $0.id == sessionID }) else { return }
        recordingRequest = RecordingRequest(sessionID: sessionID, time: time)
    }

    /// An audio file shared to the app or opened in it: added to Recordings and shown there, or the
    /// reason it couldn't be.
    func openAudioFile(_ url: URL) async {
        defer { OpenedFileCopy.discard(url) }
        do {
            openRecording(try await sessionRecorder.importRecording(from: url).id)
        } catch {
            NoticeCenter.shared.post(error.localizedDescription, severity: .advisory, source: .app)
        }
    }

    /// How the chat surfaces open a citation. Handed down the view tree rather than reached for,
    /// so a message bubble stays ignorant of vaults.
    var citationOpener: CitationOpener {
        CitationOpener(canOpen: { [weak self] in self?.canOpenCitation($0) ?? false },
                       open: { [weak self] in self?.openCitation($0) },
                       recordingTitle: { [weak self] in self?.recordedSessionStore.title(of: $0) },
                       openRecording: { [weak self] in self?.openRecording($0.recording, at: $0.time) })
    }

    /// Whether this vault can put the page behind a citation on screen. Deliberately cheap — it is
    /// asked once per citation per drawn message — so it checks that the tier exists rather than
    /// resolving the document, which the tap then does.
    func canOpenCitation(_ citation: Citation) -> Bool {
        guard Config.fieldAssistActive, let store = FieldSessionService.shared.activeVault else { return false }
        switch citation.kind {
        case .manual:
            return FieldSessionService.shared.activeVaultHasManuals
        case .coreFile:
            return store.manifest.files.contains { $0.lowercased() == citation.title.lowercased() }
        case .teamLearning:
            // There is no page behind a team learning; the corpus browser that opens one is P4.
            return false
        }
    }

    /// Open the page a citation names: a manual page in the figure sheet, a core file in the
    /// vault's own editor. Nothing is logged when nothing opens — an audit line saying a page was
    /// opened when it was not is worse than a chip that does nothing.
    func openCitation(_ citation: Citation,
                      origin: FieldSessionService.CitationOrigin = .chip) {
        let session = FieldSessionService.shared
        switch citation.kind {
        case .manual:
            // A citation outlives the manual it names. Tapping one whose manual has been removed
            // has to say so — silence reads as a broken chip, and opening a page that is no longer
            // part of the vault is the thing removal promised would not happen.
            // The chip opens on its passage, marked, when the answer's passage is still known.
            switch session.resolveCitedPage(citation, store: documentStore) {
            case .figure(let staged):
                session.logCitationOpened(staged.opened(from: citation), origin: origin)
                presentManualFigure(staged)
            case .removed(let title):
                errorMessage = VaultManualRemovalPresentation.removedCitationNotice(manual: title)
            case .unknown(let title):
                errorMessage = VaultManualRemovalPresentation.unknownCitationNotice(manual: title)
            }
        case .coreFile:
            guard let store = session.activeVault,
                  let filename = store.manifest.files.first(where: { $0.lowercased() == citation.title.lowercased() })
            else { return }
            session.logCitationOpened(citation, origin: origin)
            vaultFileRequest = VaultFileRequest(vaultId: store.manifest.id, filename: filename,
                                                section: citation.section)
        case .teamLearning:
            // Nothing opens, so nothing is logged (Plan FP P2; the corpus browser is P4).
            return
        }
    }

    /// Put a staged figure in front of the technician: the page on the phone, the page (or its
    /// **Show here** cue) on the lens, and a line in the session's audit log. Returns what the sheet
    /// will draw so a caller (the `manual_figure` tool) can say whether a picture was available.
    @discardableResult
    func presentManualFigure(_ staged: FieldSessionService.StagedFigure) -> ManualFigurePresenter {
        // Plan KV §4: the lens first, so a page asked for again after its view was closed opens
        // again; the session itself ignores the page already in the view.
        presentOnLens([staged], opening: 0)
        manualPageReveals += 1
        // Already on screen: staging the same drawing again (a follow-up question about it, or
        // "show that again" while it is still up) must not re-log it or blink the sheet — but the
        // feed still brings it into view (`manualPageReveals`).
        if let open = manualFigureRequest, open.id == ManualFigureRequest.identity(of: [staged]) { return open.presenter }
        let presenter = ManualFigurePresenter.present(staged, session: FieldSessionService.shared)
        manualFigureRequest = ManualFigureRequest(
            presenter: presenter,
            sheet: FieldSessionService.shared.manualPageSheet(for: staged))
        return presenter
    }

    /// Plan KV §4: a staged page on the lens. A page the technician asked for opens the page view;
    /// one the app put up by itself gets the **Show here** cue; a lens that can't draw it gets the
    /// one-line cue, as before. The turn's answer card offers **Page** when the view can open.
    func presentOnLens(_ pages: [FieldSessionService.StagedFigure], opening: Int = 0) {
        lensPage.stage(pages, opening: opening)
        if lensPage.canOpenOnLens() { hudAnswerCard.notePageStaged() }
    }

    /// Put several cited pages in front of the technician at once — "show me the relevant pages"
    /// (Plan IN P2). The first is presented the way a single page is; the rest page after it.
    func presentSourcePages(_ pages: [FieldSessionService.StagedFigure], opening: Int = 0) {
        guard pages.indices.contains(opening) else { return }
        let session = FieldSessionService.shared
        // A page before the opening one is on the phone already, and was logged going up.
        let stops = pages.enumerated().map { index, staged in
            AppState.ManualFigureRequest.Stop(
                presenter: index < opening ? ManualFigurePresenter(figure: staged, sourceURL: session.sourcePDFURL(for: staged))
                    : ManualFigurePresenter.present(staged, session: session),
                sheet: session.manualPageSheet(for: staged))
        }
        manualFigureRequest = ManualFigureRequest(presenter: stops[0].presenter, sheet: stops[0].sheet,
                                                  others: Array(stops.dropFirst()), opening: opening)
        manualPageReveals += 1
        // The lens got these pages when they were requested (`ShowSourceCenter.lensRequest`), so a
        // request made with the phone locked was already on the glasses.
    }

    /// A manual has just been removed from an installed vault (Plan FN).
    ///
    /// Everything durable is already done by the time this runs; what is left is the state the app
    /// is holding in front of the reader — a figure sheet open on a page that has gone, and the
    /// session reading from a vault that has changed under it. The session keeps its job, its
    /// tasks and its chat; see `FieldSessionService.vaultDidRemoveManual`.
    func vaultDidRemoveManual(_ result: VaultManualRemoval.RemovalResult) {
        VaultRegistry.shared.reloadUserManifests()
        if let open = manualFigureRequest,
           open.presenter.figure.documentId == result.documentId
            || open.presenter.figure.sourceFile == result.file {
            manualFigureRequest = nil
        }
        // Plan KV: nor on the lens.
        if lensPage.pages.contains(where: { $0.staged.documentId == result.documentId || $0.staged.sourceFile == result.file }) {
            lensPage.forget()
        }
        FieldSessionService.shared.vaultDidRemoveManual(result)
    }

    // MARK: - Phone-camera fallback (photo actions when glasses are off)

    /// Non-nil while the phone-camera fallback sheet should be presented.
    @Published var phoneCameraRequest: PhoneCameraRequest?

    private func presentPhoneCamera(prompt: String, userLog: String) {
        phoneCameraRequest = PhoneCameraRequest(prompt: prompt, userLog: userLog)
    }

    // MARK: - Phone camera for tools (Plan GV)

    /// Connects the coordinator a camera tool waits on to the camera, the screen and the turn's
    /// audio. Called once from init.
    private func wirePhonePhotos() {
        cameraService.phonePhotos = phonePhotos
        phonePhotos.isAppActive = { UIApplication.shared.applicationState == .active }
        // The thinking pad would play under the camera for as long as the user takes to frame the
        // shot; it steps aside and comes back for the rest of the turn.
        phonePhotos.onWaitBegan = { [weak self] in
            guard let self else { return }
            self.thinkingSoundPausedForPhonePhoto = self.speechService.isPlayingThinkingSound
            self.speechService.stopThinkingSound()
        }
        phonePhotos.onWaitEnded = { [weak self] in
            guard let self, self.thinkingSoundPausedForPhonePhoto else { return }
            self.thinkingSoundPausedForPhonePhoto = false
            self.speechService.startThinkingSound(resuming: true)
        }
        let token = phonePhotos.$pending
            .removeDuplicates()
            .sink { [weak self] request in
                DispatchQueue.main.async { self?.toolPhotoRequest = request }
            }
        cancellables.append(token)
    }

    /// The root sheet's binding: dismissing the sheet by a swipe is a cancel.
    func dismissToolPhotoRequest() {
        guard let request = phonePhotos.pending else { return }
        phonePhotos.cancel(request.id)
    }

    /// Called by the phone-camera sheet once a still is captured: save it, then run the
    /// same image+prompt → LLM → speak flow the glasses photo path uses.
    func handlePhoneCapture(_ data: Data) {
        guard let req = phoneCameraRequest else { return }
        phoneCameraRequest = nil
        cameraService.saveToPhotoLibrary(data)
        // Plan FO P2a: a picture taken on the phone while a job is open belongs to that job, with
        // its time, its task and what it was taken for. The service filters it first — the pixels
        // never went near `CameraService`, so nothing upstream of this has blurred them — and
        // stores nothing at all when the blur must run and cannot.
        jobPhotoEvidence.attach(imageData: data, origin: .phoneCamera, caption: req.prompt)
        Task { await sendPhotoToLLM(imageData: data, prompt: req.prompt, userLog: req.userLog) }
    }

    private func sendPhotoToLLM(imageData: Data, prompt: String, userLog: String) async {
        isProcessing = true
        speechService.startThinkingSound()
        // Plan CU P1: the phone-camera fallback and the photo command below are a second, hand-rolled
        // turn spine — they predate `ConversationTurnRunner` and never went through it, so the marks
        // that spine carries have to be repeated here or every "take a photo and…" turn is invisible.
        TurnRecorder.beginTurn()
        TurnRecorder.noteAppPrompt()   // the prompt is the button's or quick action's, not words said
        didNarrateModelSwitchThisTurn = false
        stageAnswerPicture(imageData)   // Plan LC §5
        do {
            TurnRecorder.mark(.commit)
            let rawResponse = try await llmService.sendMessageCascading(
                ReplyLanguagePolicy.photoRequest(prompt),
                locationContext: locationService.locationContext,
                imageData: imageData,
                memoryContext: memoryContextForPrompt(query: prompt),
                onModelSwitch: { [self] from, to, failure, error in
                    await narrateModelSwitch(from: from, to: to, failure: failure, error: error)
                }
            )
            TurnRecorder.mark(.generationDone)
            let response = Config.userMemoryEnabled ? userMemory.parseAndExecuteCommands(in: rawResponse, userUtterance: prompt, threadID: conversationStore.activeThreadId, readUntrustedOutput: llmService.turnToolLedger.readUntrustedOutput) : rawResponse
            lastResponse = response
            if persistsConversation {
                conversationStore.appendMessage(role: "user", content: userLog)
                conversationStore.appendMessage(role: "assistant", content: response)
            } else {
                notePrivateTurn(role: "user", content: userLog)
                notePrivateTurn(role: "assistant", content: response)
            }
            // A switch notice still playing finishes before the reply takes the speaker.
            await turnAnnouncement.waitUntilSpoken()
            isProcessing = false
            speechService.stopThinkingSound()
            TurnRecorder.handOffToSpeech()
            await speechService.speak(response, source: .reply)
        } catch {
            TurnRecorder.noteAbandoned()
            TurnRecorder.noteFailure(error)
            isProcessing = false
            speechService.stopThinkingSound()
            errorMessage = String(localized: "Photo analysis failed: \(error.localizedDescription)")
        }
        hudAnswerCard.dropStagedPicture()   // Plan LC §5: no later answer takes this frame
        TurnRecorder.endTurn()
    }

    /// Capture a photo and send it to the LLM with a custom prompt.
    ///
    /// - Parameter phoneCameraFallback: with no glasses, open the phone camera to aim and take the
    ///   picture. False for a request from the watch (Plan LT §3): nobody is looking at the phone,
    ///   so it does nothing and says the glasses aren't connected.
    /// - Returns: how the turn ended (`PhotoTurnResult`), for a caller that has to report it — the
    ///   watch. Other callers ignore it.
    @discardableResult
    func capturePhotoAndSend(prompt: String, phoneCameraFallback: Bool = true) async -> PhotoTurnResult {
        guard !currentMode.isRealtime || realtimeSupportsVision else {
            errorMessage = String(localized: "The selected model cannot see images. Choose a vision model.")
            return .cannotSee
        }
        guard cameraService.hasPhotoLink else {
            guard phoneCameraFallback else { return .glassesNotConnected }
            // No glasses — fall back to the phone camera (live preview to aim + frame).
            presentPhoneCamera(prompt: prompt, userLog: "[Phone photo] \(prompt)")
            return .phoneCameraOpened
        }
        isProcessing = true
        speechService.startThinkingSound()
        TurnRecorder.beginTurn()
        TurnRecorder.mark(.commit)
        TurnRecorder.noteAppPrompt()   // the prompt is the button's or quick action's, not words said
        didNarrateModelSwitchThisTurn = false
        // Which half failed decides what the wearer is told: a camera that would not take the
        // picture, or a picture taken that no model could answer about (a missing key, an
        // exhausted cascade). The second used to be reported as the first.
        var photoCaptured = false
        var result: PhotoTurnResult
        do {
            let grabStartedAt = Date()
            let photoData = try await cameraService.capturePhoto(allowPhoneFallback: phoneCameraFallback)
            TurnRecorder.addFrameGrabTime(since: grabStartedAt)
            if currentMode == .direct {
                cameraService.restoreAudioForWakeWord()
            }

            photoCaptured = true
            try PictureCheck.requireSomethingToSee(photoData)   // Plan PF
            stageAnswerPicture(photoData)   // Plan LC §5
            let rawResponse = try await llmService.sendMessageCascading(
                ReplyLanguagePolicy.photoRequest(prompt),
                locationContext: locationService.locationContext,
                imageData: photoData,
                memoryContext: memoryContextForPrompt(query: prompt),
                onModelSwitch: { [self] from, to, failure, error in
                    await narrateModelSwitch(from: from, to: to, failure: failure, error: error)
                }
            )
            TurnRecorder.mark(.generationDone)
            let response = Config.userMemoryEnabled ? userMemory.parseAndExecuteCommands(in: rawResponse, userUtterance: prompt, threadID: conversationStore.activeThreadId, readUntrustedOutput: llmService.turnToolLedger.readUntrustedOutput) : rawResponse
            lastResponse = response
            result = .answered(response)
            if persistsConversation {
                conversationStore.appendMessage(role: "user", content: "[Photo] \(prompt)")
                conversationStore.appendMessage(role: "assistant", content: response)
            } else {
                notePrivateTurn(role: "user", content: "[Photo] \(prompt)")
                notePrivateTurn(role: "assistant", content: response)
            }

            // A switch notice still playing finishes before the reply takes the speaker.
            await turnAnnouncement.waitUntilSpoken()
            isProcessing = false
            speechService.stopThinkingSound()
            startStopListener()
            TurnRecorder.handOffToSpeech()
            await speechService.speak(response, source: .reply)
            stopStopListener()

            let generator = UINotificationFeedbackGenerator()
            generator.notificationOccurred(.success)
        } catch {
            TurnRecorder.noteAbandoned()
            TurnRecorder.noteFailure(error)
            if currentMode == .direct {
                cameraService.restoreAudioForWakeWord()
            }
            isProcessing = false
            speechService.stopThinkingSound()
            errorMessage = photoCaptured
                ? String(localized: "Photo analysis failed: \(error.localizedDescription)")
                : String(localized: "Photo failed: \(error.localizedDescription)")
            result = photoCaptured ? .modelFailed : .captureFailed
            let generator = UINotificationFeedbackGenerator()
            generator.notificationOccurred(.error)
            let photoSaved = photoCaptured ? await cameraService.lastPhotoIsSaved() : false
            // A tap or a quick action has no screen in view on the glasses: say it, as the voice
            // photo turn does. Never after a cancellation — the wearer stopped it.
            if !Task.isCancelled,
               let line = SpokenErrorPolicy.photoFailureLine(
                   for: error, photoCaptured: photoCaptured,
                   narrateModelFailures: Config.narrateModelSwitchesEnabled,
                   gap: llmService.credentialGap(behind: error),
                   perMinute: llmService.perMinuteNotice(behind: error),
                   photoSaved: photoSaved) {
                await turnAnnouncement.waitUntilSpoken()
                await speechService.speak(line, source: .errorLine)
            }
        }
        hudAnswerCard.dropStagedPicture()   // Plan LC §5: no later answer takes this frame
        TurnRecorder.endTurn()
        return result
    }

    /// Toggle Assistive Mode (A3). Wires the shared service to this AppState's camera/LLM/TTS.
    func toggleAssistiveMode() {
        AssistiveModeService.shared.toggle(camera: cameraService, llm: llmService, tts: speechService)
    }

    // MARK: - Scene Narration (Plan CV P2)

    /// Wire continuous scene narration to this AppState's services.
    ///
    /// Local inference only, deliberately: Plan CV makes cloud narration a v1 non-goal, because a
    /// continuously-running loop becomes a continuous egress *and* a continuous bill, and both
    /// deserve their own decision rather than riding in on an accessibility feature. There is no
    /// cloud fallback here on purpose — when the on-device VLM isn't usable the loop describes
    /// nothing, which P3 turns into an explanation the wearer can hear.
    func configureSceneNarration() {
        let narration = SceneNarrationService.shared

        // FD P0: narration says what is in front of the wearer, so a picture that is no longer a
        // current view is worse than no picture — the loop would describe the room they left. No
        // frame this tick is already a case the loop handles; it simply describes nothing.
        narration.currentFrame = { [weak self] in
            guard let self, self.cameraService.readinessNow.hasFreshVisualEvidence else { return nil }
            return self.cameraService.latestFrame
        }

        narration.describeFrame = { [weak self] data in
            guard let self else { return nil }
            let local = self.localLLMService
            guard local.isModelLoaded, let modelId = local.loadedModelId,
                  local.isVisionUsable(modelId: modelId) else { return nil }
            do {
                return try await local.generate(
                    userMessage: AssistiveRouter.narrationUserText,
                    systemPrompt: AssistiveRouter.narrationSystemPrompt,
                    imageData: data)
            } catch {
                // Backgrounded, already generating, or the model went away mid-loop. All of these
                // mean "no description this tick", not an error worth putting in the wearer's ear.
                PrivacyLog.vision(.sceneNarration, .recognitionFailed, error: SafeErrorSummary(error))
                return nil
            }
        }

        // `mirrorToHUD: false`, and this is the whole caption/narration boundary in one argument.
        // `speak()` defaults to mirroring, and `showText` *replaces* the lens line persistently —
        // so with the default, every description silently overwrote whatever ambient captions had
        // put there, mid-sentence, with no way for the wearer to know a sentence was lost. That is
        // the same unexplained-silence failure P3 exists to fix, in the visual channel. Narration
        // owns the ear; captions own the lens. This is *not* an answer to the plan's open question
        // about narration on the lens — it removes an accidental yes so the question stays open,
        // and whenever it is answered it inherits the same precedence.
        // Reported, not just spoken: narration counts a line as said only once it has played.
        narration.speakUtterance = { [weak self] text in
            guard let self else { return .failed(reason: "app not ready") }
            return await self.speechService.speakReporting(text, source: .narration, mirrorToHUD: false)
        }
        narration.isTTSBusy = { [weak self] in self?.speechService.isSpeaking ?? false }

        // Plan CV P3: the halt explanation and the camera-tier refusal. A notice is spoken with
        // `.medium` urgency — it is not an emergency, but it must not be read in the same flat
        // register as the descriptions whose absence it is explaining.
        narration.speakNotice = { [weak self] text in
            await self?.speechService.speak(text, source: .narration, urgency: .medium, mirrorToHUD: false)
        }
        narration.cameraAvailability = { [weak self] in
            self?.cameraService.availability(of: .sceneNarration) ?? .available
        }

        // Plan CV, camera ownership: narration starts the camera. Through a *claim* rather than a
        // bare `startStreaming()`/`stopStreaming()` pair, because narration is the longest-lived
        // camera consumer in the app — it runs for as long as the wearer is walking — and is
        // therefore the one most likely to be underneath somebody else's stop.
        narration.claimCamera = { [weak self] in
            guard let self else { return String(localized: "The app isn't ready yet.") }
            do {
                try await self.cameraService.claimStream(for: .sceneNarration)
                return nil
            } catch {
                return error.localizedDescription
            }
        }
        narration.releaseCamera = { [weak self] in
            await self?.cameraService.releaseStream(for: .sceneNarration)
        }
        narration.isCameraStreaming = { [weak self] in self?.cameraService.isStreaming ?? false }
        narration.powerPosture = { PowerPolicyService.shared.posture }
    }

    /// Route a transcription to scene narration if it is one of its commands.
    ///
    /// Returns true when the utterance was a narration command and has been handled, so the caller
    /// does not also start a normal turn with it.
    func handleNarrationCommand(_ text: String) -> Bool {
        guard Config.sceneNarrationEnabled,
              let command = AssistiveRouter.narrationCommand(in: text) else { return false }
        SceneNarrationService.shared.handle(command)
        return true
    }

    /// The organisation policy in force changed (Plan CT PR 2). `Config` already answers with the
    /// clamped values; this brings the few things that hold a value from earlier into line with it:
    /// the live privacy filter, and anything running that the policy has now switched off.
    func applyOrgPolicyChange() {
        privacyFilter.isEnabled = Config.privacyFilterEnabled
        // Plan LU §8: the organisation's pin arriving ends a private conversation already open.
        if PolicyEnvelope.isLocked(.privateConversationsAllowed) {
            notePrivateEvent(.organisationSwitchedOff)
        }
        // A profile that pins the blur on during a phone stream is the same case as the switch.
        enforceBroadcastRules()
        if !Config.agentModeEnabled {
            agentScheduler.stop()
            // Gated on agent mode at start; one already running would otherwise outlive a policy
            // that has just switched agent mode off.
            if !hermesBridge.isEnabled { hermesBridge.disconnect() }
        }
        if !(Config.agentModeEnabled && Config.mcpServerEnabled) {
            MCPGlassesServer.shared.stop()
        }
        // Plan NJ §7: a profile that pins Medical Compliance or Local Only on, or stops pinning it.
        hipaaService.applyOrganisationPin()
        MedicalEgressCoordinator.announceModeChange()
    }

    /// Start the dev-only MCP glasses server (Plan E) with this AppState's services.
    func startMCPServer() {
        MCPGlassesServer.shared.configure(camera: cameraService, tts: speechService,
                                          glassesDisplay: glassesDisplay)
        MCPGlassesServer.shared.start()
    }

    /// Capture a photo from the glasses camera and present the share sheet.
    /// Capture a photo and send it to the LLM for analysis (manual camera button).
    /// Execute a QuickAction by type — used by widget deep links and overlay.
    func executeQuickAction(_ action: QuickAction) async {
        await executeQuickAction(action, jobVaultId: nil)
    }

    /// The vault was picked on the phone for the tile that asked: carry on with it.
    func continueQuickAction(jobVaultId: String) async {
        guard let action = quickActionAwaitingVault else { return }
        quickActionAwaitingVault = nil
        errorMessage = nil
        await executeQuickAction(action, jobVaultId: jobVaultId)
    }

    /// `jobVaultId` is the vault picked for the job this action starts; nil uses the settled one.
    private func executeQuickAction(_ action: QuickAction, jobVaultId: String?) async {
        if action.id == QuickAction.myManuals.id {
            guard PersonalManualLibrary.canManage else { return }
            manualPickerThreadID = conversationStore.activeThreadId
            showManualPicker = true
            return
        }
        // Plan FO P1: starting a job is an app action, not a sentence the model may or may not act
        // on. The prompt that follows is only the introduction.
        if action.id == QuickAction.fieldAssist.id, Config.fieldAssistActive,
           FieldSessionService.shared.activeSession == nil {
            let selection = JobVaults.shared.decision().selection
            guard let vaultId = jobVaultId ?? selection.vaultId else {
                // Plan NN: the phone asks, or says why not. The watch, a temple tap and the lens run
                // this tile too, so it is also said where they show it.
                errorMessage = JobVaults.shared.message(for: selection)
                glassesDisplay.flash(JobVaults.shared.lensMessage(for: selection))
                quickActionAwaitingVault = action
                jobVaultPickerPresented = true
                return
            }
            do {
                JobVaults.shared.showVault(vaultId)
                try guidedJobFlow.startJob(vaultId: vaultId)
            } catch {
                errorMessage = error.localizedDescription
                return
            }
        }
        switch action.type {
        case .prompt:
            guard var text = action.promptText, !text.isEmpty else { return }
            // Plan GV: a camera job tile with no glasses opens the phone camera before its prompt,
            // so the tool the prompt calls has its photo without a model round trip first. A
            // cancel sends nothing; the photo is kept for this turn only.
            if let hint = PhoneCapturePolicy.preCaptureHint(forQuickAction: action.id,
                                                            glassesConnected: cameraService.hasPhotoLink) {
                let outcome = await phonePhotos.preCapture(hint: hint)
                guard let photo = outcome.photo else {
                    if let notice = outcome.userNotice { errorMessage = notice }
                    return
                }
                phonePhotos.stage(photo)
                text += " " + PhoneCapturePolicy.stagedPhotoPromptSuffix
            }
            defer { phonePhotos.clearStaged() }
            // The Field Assist introduction is the app talking to the model, not the technician
            // talking: the job's log records it as an app instruction (Plan GB P0).
            if action.id == QuickAction.fieldAssist.id {
                FieldSessionService.shared.expectAppInstruction(text)
            }
            speechService.startThinkingSound()
            do {
                let response = try await llmService.sendMessage(
                    text,
                    locationContext: locationService.locationContext,
                    memoryContext: memoryContextForPrompt(query: text)
                )
                lastResponse = response
                await speechService.speak(response, source: .reply)
            } catch {
                speechService.stopThinkingSound()
                errorMessage = error.localizedDescription
            }
        case .photo:
            await captureAndAnalyzePhoto()
        case .photoThenPrompt:
            let prompt = action.promptText ?? "Describe what you see."
            await capturePhotoAndSend(prompt: prompt)
        case .homeAssistant:
            guard let service = action.haService else { return }
            var command = "Call Home Assistant service '\(service)'"
            if let entity = action.haEntityId, entity != "all" {
                command += " on entity '\(entity)'"
            }
            if let data = action.haData, !data.isEmpty {
                command += " with data: \(data)"
            }
            speechService.startThinkingSound()
            do {
                let response = try await llmService.sendMessage(command, locationContext: nil, memoryContext: nil)
                lastResponse = response
                await speechService.speak(response, source: .reply)
            } catch {
                speechService.stopThinkingSound()
                errorMessage = error.localizedDescription
            }
        case .siriShortcut:
            guard let name = action.shortcutName, !name.isEmpty else { return }
            if let encoded = name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
               let url = URL(string: "shortcuts://run-shortcut?name=\(encoded)") {
                await UIApplication.shared.open(url)
            }
        case .openApp:
            guard let scheme = action.urlScheme, let url = URL(string: scheme) else { return }
            await UIApplication.shared.open(url)
        case .toggleRecording:
            if sessionRecorder.isRecording {
                await sessionRecorder.stop()
            } else {
                do {
                    try await sessionRecorder.start()
                } catch {
                    errorMessage = error.localizedDescription
                }
            }
        }
    }

    /// - Parameter glassesOnly: a temple tap (Plan GJ) — the glasses camera or nothing: no
    ///   reconnect wait, no phone-camera screen, no phone-camera capture.
    /// - Parameter phoneCameraFallback: false for a request from the watch (Plan LT §3): no
    ///   phone-camera screen and no phone-camera capture, though a link coming up is still waited on.
    /// - Returns: how the turn ended, for the watch's reply; other callers ignore it.
    @discardableResult
    func captureAndAnalyzePhoto(glassesOnly: Bool = false,
                                phoneCameraFallback: Bool = true) async -> PhotoTurnResult {
        guard !currentMode.isRealtime || realtimeSupportsVision else {
            errorMessage = String(localized: "The selected model cannot see images. Choose a vision model.")
            return .cannotSee
        }
        if glassesOnly && !cameraService.hasPhotoLink {
            errorMessage = String(localized: "The glasses camera isn't available.")
            return .glassesNotConnected
        }
        if cameraService.waitsForMetaLink && glassesPhase.isConnecting {
            // A link that is coming up is worth a short wait before surrendering to the phone
            // camera. A pair that is not connecting (in its case, off, never added) is not: the
            // phase is the SDK's own link state, not a flag that might be stale, so waiting on it
            // was a dead pause before the phone camera every time.
            PrivacyLog.camera(.glasses, .captureFallbackUsed, detail: PrivacyToken("awaitLink"))
            for _ in 0..<20 where !isConnected && glassesPhase.isConnecting {   // up to 5s
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
        }
        guard cameraService.hasPhotoLink else {
            // Plan LT §3: a watch request opens no phone camera nobody is looking at.
            guard phoneCameraFallback else { return .glassesNotConnected }
            // Genuinely no glasses — fall back to the phone camera (explicit UI).
            presentPhoneCamera(prompt: "Describe what you see in this image.", userLog: "[Phone photo]")
            return .phoneCameraOpened
        }
        isProcessing = true
        speechService.startThinkingSound()
        TurnRecorder.beginTurn()
        TurnRecorder.mark(.commit)
        TurnRecorder.noteAppPrompt()   // the prompt is the button's or quick action's, not words said
        didNarrateModelSwitchThisTurn = false
        // Which half failed decides what the wearer is told: a camera that would not take the
        // picture, or a picture taken that no model could answer about (a missing key, an
        // exhausted cascade). The second used to be reported as the first.
        var photoCaptured = false
        var result: PhotoTurnResult
        do {
            let grabStartedAt = Date()
            // Plan OX: a photo was asked for, and no question, so it may be full size.
            let photoData = try await WearersPhotoScope.$isActive.withValue(true) {
                try await cameraService.capturePhoto(allowPhoneFallback: !glassesOnly && phoneCameraFallback)
            }
            TurnRecorder.addFrameGrabTime(since: grabStartedAt)
            if currentMode == .direct {
                cameraService.restoreAudioForWakeWord()
            }

            let prompt = "Describe what you see in this image."
            photoCaptured = true
            try PictureCheck.requireSomethingToSee(photoData)   // Plan PF
            stageAnswerPicture(photoData)   // Plan LC §5
            let rawResponse = try await llmService.sendMessageCascading(
                ReplyLanguagePolicy.photoRequest(prompt),
                locationContext: locationService.locationContext,
                imageData: photoData,
                memoryContext: memoryContextForPrompt(query: prompt),
                onModelSwitch: { [self] from, to, failure, error in
                    await narrateModelSwitch(from: from, to: to, failure: failure, error: error)
                }
            )
            TurnRecorder.mark(.generationDone)
            var response = Config.userMemoryEnabled ? userMemory.parseAndExecuteCommands(in: rawResponse, readUntrustedOutput: llmService.turnToolLedger.readUntrustedOutput) : rawResponse
            // A phone-camera capture must SAY so — the phone sees the desk, not what the
            // glasses are pointed at, and an unannounced camera swap reads as hallucination.
            if GlassesSupportPolicy.isSupported, cameraService.lastCaptureSource == .phone {
                response = "From the phone camera — the glasses weren't available. " + response
            }
            lastResponse = response
            result = .answered(response)
            if persistsConversation {
                conversationStore.appendMessage(role: "user", content: "[Photo taken manually]")
                conversationStore.appendMessage(role: "assistant", content: response)
            } else {
                notePrivateTurn(role: "user", content: "[Photo taken manually]")
                notePrivateTurn(role: "assistant", content: response)
            }

            // A switch notice still playing finishes before the reply takes the speaker.
            await turnAnnouncement.waitUntilSpoken()
            isProcessing = false
            speechService.stopThinkingSound()
            startStopListener()
            TurnRecorder.handOffToSpeech()
            await speechService.speak(response, source: .reply)
            stopStopListener()

            let generator = UINotificationFeedbackGenerator()
            generator.notificationOccurred(.success)
        } catch {
            TurnRecorder.noteAbandoned()
            TurnRecorder.noteFailure(error)
            if currentMode == .direct {
                cameraService.restoreAudioForWakeWord()
            }
            isProcessing = false
            speechService.stopThinkingSound()
            errorMessage = photoCaptured
                ? String(localized: "Photo analysis failed: \(error.localizedDescription)")
                : String(localized: "Photo failed: \(error.localizedDescription)")
            result = photoCaptured ? .modelFailed : .captureFailed
            let generator = UINotificationFeedbackGenerator()
            generator.notificationOccurred(.error)
            let photoSaved = photoCaptured ? await cameraService.lastPhotoIsSaved() : false
            // A tap or a quick action has no screen in view on the glasses: say it, as the voice
            // photo turn does. Never after a cancellation — the wearer stopped it.
            if !Task.isCancelled,
               let line = SpokenErrorPolicy.photoFailureLine(
                   for: error, photoCaptured: photoCaptured,
                   narrateModelFailures: Config.narrateModelSwitchesEnabled,
                   gap: llmService.credentialGap(behind: error),
                   perMinute: llmService.perMinuteNotice(behind: error),
                   photoSaved: photoSaved) {
                await turnAnnouncement.waitUntilSpoken()
                await speechService.speak(line, source: .errorLine)
            }
        }
        hudAnswerCard.dropStagedPicture()   // Plan LC §5: no later answer takes this frame
        TurnRecorder.endTurn()
        return result
    }

    /// - Parameter allowingPhoneCamera: the live preview's phone viewfinder, which handed the camera
    ///   over first. `capturePhoto()` takes the phone path by itself with no glasses connected.
    func captureAndSharePhoto(allowingPhoneCamera: Bool = false) async {
        guard cameraService.hasPhotoLink || allowingPhoneCamera else {
            errorMessage = String(localized: "Connect glasses first")
            errorMessageIsGlassesConnection = true
            return
        }
        do {
            // Plan LU decision 3: the wearer's own shot, filed in Photos even while private.
            let photoData = try await CaptureLibraryScope.$explicitPhoto.withValue(true) {
                try await cameraService.captureShapedPhoto().chosen
            }
            // Restore audio for wake word if in direct mode (camera reconfigured audio for Bluetooth)
            if currentMode == .direct {
                cameraService.restoreAudioForWakeWord()
            }
            if let image = UIImage(data: photoData) {
                pendingShareItem = ShareItem(items: [image])
                let generator = UINotificationFeedbackGenerator()
                generator.notificationOccurred(.success)
            }
        } catch {
            // Restore audio even on failure
            if currentMode == .direct {
                cameraService.restoreAudioForWakeWord()
            }
            errorMessage = String(localized: "Photo failed: \(error.localizedDescription)")
            let generator = UINotificationFeedbackGenerator()
            generator.notificationOccurred(.error)
        }
    }

    /// Legacy capture that saves directly to camera roll (used by voice command).
    /// Capture a photo silently — no LLM call, no TTS, transcription keeps running.
    /// Saves to Documents/Photos/ and injects a timestamped note into the ambient
    /// caption history so the meeting transcript references the photo at the right moment.
    func capturePhotoSilently() async {
        guard cameraService.hasPhotoLink else { return }
        do {
            // Start camera briefly if needed (audio recording doesn't use it). Glasses that only
            // take stills have no stream to start.
            let startsStream = !cameraService.isStreaming && cameraService.activeCapabilities?.liveFrames != false
            if startsStream {
                try await cameraService.startStreaming()
                // Give camera a moment to warm up before capturing
                try? await Task.sleep(nanoseconds: 500_000_000)
            }

            // Plan LU decision 3: an explicit photo, filed as the wearer asked even while private.
            let photoData = try await CaptureLibraryScope.$explicitPhoto.withValue(true) {
                try await cameraService.captureShapedPhoto().chosen
            }

            if currentMode == .direct {
                cameraService.restoreAudioForWakeWord()
            }
            // Stop camera again if we only started it for the capture
            if startsStream {
                await cameraService.stopStreaming()
            }

            // Save to Documents/Photos/ with a timestamped name
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            let dir = docs.appendingPathComponent("Photos", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
            let type = PhotoFileFacts(photoData)?.fileExtension ?? "jpg"   // full-size ones may be HEIC
            let filename = "OG_\(formatter.string(from: Date())).\(type)"
            let fileURL = dir.appendingPathComponent(filename)
            try? photoData.write(to: fileURL)

            // Insert a timestamped note into the caption stream so the transcript records it
            let timeStr = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .medium)
            ambientCaptions.insertVisualNote("Photo captured at \(timeStr) — \(filename)")

            // Soft bing through the glasses + taptic on the watch
            speechService.playPhotoTone()
            let generator = UINotificationFeedbackGenerator()
            generator.notificationOccurred(.success)
            PrivacyLog.photoLibrary(.saved, asset: .image)
        } catch {
            PrivacyLog.photoLibrary(.saveFailed, asset: .image, error: SafeErrorSummary(error))
        }
    }

    /// - Parameter glassesOnly: a temple tap (Plan GJ) — never the phone-camera fallback.
    func capturePhotoFromGlasses(glassesOnly: Bool = false) async {
        guard cameraService.hasPhotoLink else {
            errorMessage = String(localized: "Connect glasses first")
            errorMessageIsGlassesConnection = true
            return
        }
        do {
            // The data is discarded on purpose: `capturePhoto()` saves every capture to the
            // "Glasses" album itself, and this path only reports that it landed.
            // Plan LU decision 3: "take a photo" is filed in Photos even in a private conversation.
            _ = try await CaptureLibraryScope.$explicitPhoto.withValue(true) {
                try await cameraService.capturePhoto(allowPhoneFallback: !glassesOnly)
            }
            // Restore audio for wake word if in direct mode
            if currentMode == .direct {
                cameraService.restoreAudioForWakeWord()
            }
            let generator = UINotificationFeedbackGenerator()
            generator.notificationOccurred(.success)
            // Plan FF P0/PR2: the wearer asked for this photo, and it exists. The haptic and the
            // banner below are both sighted-or-handheld feedback.
            noteRequestedCaptureSucceeded()
            lastResponse = String(localized: "Photo saved to camera roll")
        } catch {
            if currentMode == .direct {
                cameraService.restoreAudioForWakeWord()
            }
            errorMessage = String(localized: "Photo failed: \(error.localizedDescription)")
            let generator = UINotificationFeedbackGenerator()
            generator.notificationOccurred(.error)
        }
    }

    /// Toggle video recording on/off.
    func toggleRecording() async {
        if videoRecorder.isRecording {
            // The recorder has already filed the recording by the time this returns, so the
            // share sheet is an offer rather than the only chance to keep it — dismissing it
            // no longer throws the footage away.
            if let url = await videoRecorder.stopRecording() {
                pendingShareItem = ShareItem(items: [url])
            }
            if let note = videoRecorder.lastSaveNote {
                errorMessage = note
            }
        } else {
            do {
                if !cameraService.isStreaming {
                    try await cameraService.startStreaming()
                }
                let frameSize = cameraService.latestStillSize ?? CGSize(width: 720, height: 1280)
                try videoRecorder.startRecording(
                    // CP: blurred before it reaches disk
                    from: twoCameraRecording.frames(from: outboundFrames.publisher),
                    bitrate: Config.recordingBitrateOverride,   // nil → derived from frameSize
                    outputSize: frameSize
                )
            } catch {
                twoCameraRecording.stop()
                errorMessage = String(localized: "Recording failed: \(error.localizedDescription)")
            }
        }
    }

    /// Something is on air to people watching now. Blur Bystander Faces asks before going off then.
    var isStreamingLive: Bool { broadcastService.isBroadcasting || webRTCStreaming.isStreaming }

    /// Plan PM: a new install in the EEA starts with the blur on. Does nothing on any other launch.
    private func settleBystanderBlurDefault() {
        guard BystanderBlurRegionDefault.isPending() else { return }
        Task { [weak self] in
            await MarketAvailability.shared.refresh()
            guard BystanderBlurRegionDefault.settle(storefront: MarketAvailability.shared.storefront),
                  let self else { return }
            self.privacyFilter.isEnabled = Config.privacyFilterEnabled
        }
    }

    /// Blur Bystander Faces, from wherever it is changed (`BystanderBlurControl`).
    func setBystanderBlur(_ enabled: Bool) {
        Config.setPrivacyFilterEnabled(enabled)
        // Read back rather than trusting the switch: an organisation profile may pin the filter on
        // (Plan CT), and then the setter above was refused.
        privacyFilter.isEnabled = Config.privacyFilterEnabled
        enforceBroadcastRules()
    }

    /// Plan KH: bring a running stream into line with the rules it started under. Called whenever
    /// one of them can change, from every place that changes it. Nothing here runs off air.
    func enforceBroadcastRules() {
        switch BroadcastGoLive.whileLive(.init(
            isBroadcasting: broadcastService.isBroadcasting,
            activeSource: broadcastService.activeSource,
            phoneInsetOn: broadcastService.isPhoneInsetOn,
            faceBlurOn: privacyFilter.isEnabled,
            glassesConnected: isConnected,
            medicalCompliance: Config.hipaaMode)) {
        case .carryOn:
            break
        case .dropPhoneInset:
            broadcastService.leavePhoneCamera()
            tellWearerAboutBroadcast(BroadcastGoLive.insetDroppedMessage)
        case .moveToGlasses:
            #if AVENKIN_PHONE_ONLY
            // Nothing to move to: the stream ends, like a phone stream with no glasses connected.
            endBroadcast(.blurNeedsGlasses)
            #else
            // The phone comes off first, so nothing unblurred goes out while the glasses start.
            broadcastService.leavePhoneCamera()
            tellWearerAboutBroadcast(BroadcastGoLive.movedToGlassesMessage)
            Task { @MainActor in
                let picture = await self.glassesPictureIsUp()
                guard !picture, self.broadcastService.isBroadcasting else { return }
                self.endBroadcast(.glassesGaveNoPicture)
            }
            #endif
        case .end(let reason):
            endBroadcast(reason)
        }
    }

    /// A live expert stream cannot outlive Medical Compliance coming on. The escalation and the job
    /// carry on: only the stream ends, and the wearer is told.
    func enforceExpertStreamRules() {
        let escalation = EscalationCoordinator.shared
        guard ExpertStreamMedicalPolicy.whileRunning(
            isStreaming: escalation.bridge.isConnected || webRTCStreaming.isStreaming,
            mode: MedicalEgressGuard.currentMode()) == .end else { return }
        // Before the disconnect, which forgets the call. It keeps going in its own app regardless.
        let externalCall = escalation.bridge.isCallInAnotherApp
        webRTCStreaming.stopStreaming()
        Task { @MainActor in await escalation.endLiveView() }
        let message = ExpertStreamMedicalPolicy.endedMessage(externalCall: externalCall)
        NoticeCenter.shared.post(message, severity: .warning, source: .camera)
        Task { @MainActor in await self.speechService.speak(message, source: .statusNotice) }
    }

    private func endBroadcast(_ reason: BroadcastGoLive.EndReason) {
        broadcastService.stopBroadcast()
        chatReadback.stop()
        tellWearerAboutBroadcast(BroadcastGoLive.endMessage(reason))
    }

    /// Said aloud and shown: the wearer may be holding the phone or may have it in a pocket.
    private func tellWearerAboutBroadcast(_ message: String) {
        broadcastService.notices.send(message)
        NoticeCenter.shared.post(message, severity: .warning, source: .camera)
        Task { @MainActor in await self.speechService.speak(message, source: .statusNotice) }
    }

    /// Whether the glasses camera is giving a picture, starting it if it is not. The claim is
    /// given back when the stream ends. Runs as the app's own start, so it never leaves for Meta
    /// AI to ask for a permission: nobody is looking at a prompt.
    private func glassesPictureIsUp() async -> Bool {
        do {
            try await CameraPermissionRequestPolicy.startedByApp {
                try await cameraService.claimStream(for: .broadcast)
            }
        } catch {
            return false
        }
        let deadline = Date().addingTimeInterval(BroadcastGoLive.glassesPictureTimeout)
        while Date() < deadline, !Task.isCancelled {
            if cameraService.readiness.phase == .ready { return true }
            try? await Task.sleep(for: .milliseconds(200))
        }
        await cameraService.releaseStream(for: .broadcast)
        return false
    }

    /// Whether the phone camera gives a picture, without leaving it running for anyone. iOS will
    /// not run it for an app in the background, so this is also how an intent finds that out.
    private func phonePictureIsUp(_ source: BroadcastVideoSource) async -> Bool {
        guard let position = source.phonePosition else { return false }
        let camera = broadcastService.phoneVideoSource
        if camera.statusPublisher.value == .running { return true }
        camera.claimPreview(position: position)
        let deadline = Date().addingTimeInterval(BroadcastGoLive.phonePictureTimeout)
        while Date() < deadline, !Task.isCancelled {
            if camera.statusPublisher.value == .running { return true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        camera.releasePreview()
        return false
    }

    /// Start or stop a stream from Siri or a Shortcut (Plan KH).
    ///
    /// Goes through `BroadcastGoLive` as the preview does, and on top of that proves there is a
    /// picture first: nothing else starts the camera here, and the microphone goes on air with the
    /// stream, so a stream with no picture would be an open microphone over a black screen.
    func toggleBroadcastFromIntent() async -> (isLive: Bool, message: String) {
        let camera = AVCaptureDevice.authorizationStatus(for: .video)
        let decision = BroadcastGoLive.decideForIntent(.init(
            isBroadcasting: broadcastService.isBroadcasting,
            isConfigured: Config.isBroadcastConfigured,
            preferredSource: BroadcastVideoSource.resolved(Config.broadcastDefaultSource),
            glassesConnected: isConnected,
            faceBlurOn: privacyFilter.isEnabled,
            phoneCameraDenied: camera == .denied || camera == .restricted,
            setupReachable: true,
            dualCaptureOn: Config.broadcastDualCapture,
            medicalCompliance: Config.hipaaMode), phoneCameraNotAsked: camera == .notDetermined)
        switch decision {
        case .stop:
            await toggleBroadcast()
            return (false, String(localized: "Broadcasting stopped."))
        case .refuse(let refusal):
            return (false, BroadcastGoLive.spokenRefusal(refusal))
        case .start(let source):
            let hadPhoneCamera = broadcastService.phoneVideoSource.statusPublisher.value == .running
            guard await source.isPhone ? phonePictureIsUp(source) : glassesPictureIsUp() else {
                return (false, BroadcastGoLive.spokenRefusal(.noPicture))
            }
            await toggleBroadcast(startSource: source)
            // The stream's own claim has the camera now, if it went live. One the check took is
            // given back either way; one the preview holds is not this code's to give.
            if source.isPhone && !hadPhoneCamera { broadcastService.phoneVideoSource.releasePreview() }
            guard broadcastService.isBroadcasting else {
                await cameraService.releaseStream(for: .broadcast)
                return (false, BroadcastGoLive.spokenRefusal(.couldNotConnect))
            }
            return (true, String(localized: "Broadcasting started."))
        }
    }

    /// Toggle live broadcast on/off.
    ///
    /// - Parameter startSource: the camera to start on, chosen by whichever of the live preview or
    ///   `toggleBroadcastFromIntent()` ran the `BroadcastGoLive` checks. Call one of those, not this.
    /// - Parameter onError: lets a presented preview show failures beside its own controls.
    ///   Other callers use the main screen's error banner.
    func toggleBroadcast(startSource: BroadcastVideoSource? = nil,
                         onError: ((String) -> Void)? = nil) async {
        if broadcastService.isBroadcasting {
            broadcastService.stopBroadcast()
            chatReadback.stop()
        } else {
            do {
                try await broadcastService.startBroadcast(
                    rtmpURL: Config.broadcastRTMPURL,
                    streamKey: Config.broadcastStreamKey,
                    from: outboundFrames.publisher,   // CP: blurred before it reaches the wire
                    source: startSource
                )
                startChatReadbackIfConfigured()
                // Connecting takes seconds, and a rule can change inside them.
                enforceBroadcastRules()
            } catch {
                if let onError {
                    onError(error.localizedDescription)
                } else {
                    errorMessage = error.localizedDescription
                }
            }
        }
    }

    /// Start chat read-aloud alongside a live broadcast (Plan CI) — opt-in, and only when a
    /// channel is configured (the RTMP stream key is opaque, so the channel can't be derived).
    private func startChatReadbackIfConfigured() {
        guard Config.broadcastChatReadbackEnabled else { return }
        let channel = Config.broadcastChatChannel.trimmingCharacters(in: .whitespaces)
        guard !channel.isEmpty else {
            PrivacyLog.app(.chatReadbackUnconfigured)
            return
        }
        chatReadback.ttsBusy = { [weak self] in
            guard let self else { return true }
            return self.speechService.isSpeaking || self.inConversation || self.isProcessing
        }
        chatReadback.realtimeSessionActive = { [weak self] in
            (self?.geminiLiveSession.isActive ?? false) || (self?.openAIRealtimeSession.isActive ?? false)
        }
        chatReadback.speak = { [weak self] item in
            // Low urgency; the built-in HUD mirror doubles as the plan's ambient chat line.
            await self?.speechService.speak(item.text, source: .alert, urgency: .low)
        }
        chatReadback.showSilently = { [weak self] item in
            self?.glassesDisplay.showNotification(title: nil, body: item.text, icon: .info, duration: 8)
            AgentMessageNotification.postToCenter(StreamChatNotification.request(line: item.text))
        }
        chatReadback.clearSilent = { StreamChatNotification.clear() }
        chatReadback.start(channel: channel, rules: Config.broadcastChatRules)
    }

    // MARK: - Background Resource Optimization

    /// Whether we applied background optimizations that need reverting.
    private var isBackgroundOptimized = false

    /// Optimize resource allocation when the app moves to background during active streaming.
    /// Reduces non-essential work to prioritize the encoding pipeline.
    func optimizeForBackground() {
        let isStreaming = broadcastService.isBroadcasting || webRTCStreaming.isStreaming
        guard isStreaming else {
            PrivacyLog.app(.backgroundOptimizationSkipped)
            return
        }

        isBackgroundOptimized = true
        PrivacyLog.app(.backgroundOptimized)

        // Pause proactive alerts (non-essential background work)
        proactiveAlerts.pauseAlerts()

        // The blur needs the GPU, which a backgrounded app is refused. Suspended means the relay
        // drops every frame while the blur is on, never that frames go out unblurred, so a stream
        // with the blur on holds its last picture until the app is back
        // (`BroadcastFrameKeepAlive`, `LiveStreamAwayNotice`).
        privacyFilter.suspend()

        // Log the optimization for diagnostics
        addDebugEvent("Background optimization: streaming priority mode enabled")
    }

    /// Recompute the health summary numbers kept for locked-phone answers (Plan GI). A no-op until
    /// the wearer has been asked for Health access, or with the feature or the tool switched off.
    func refreshHealthSummaryCache() async {
        guard let tool = nativeToolRegistry.tool(named: "health_summary") as? HealthSummaryTool else { return }
        await tool.refreshCache()
    }

    /// Restore normal resource allocation when the app returns to foreground.
    func restoreFromBackground() {
        guard isBackgroundOptimized else { return }
        isBackgroundOptimized = false
        PrivacyLog.app(.foregroundRestored)

        proactiveAlerts.resumeAlerts()
        privacyFilter.resume()

        addDebugEvent("Background optimization: normal mode restored")
    }

    // MARK: - Presence-Aware Throttle (Plan W)

    /// Wire the presence monitor's signal sources, the loops it throttles, and re-engagement
    /// surfacing. Called once at launch after the services exist.
    private func configurePresence() {
        // Signal sources (cheap, on-device): scene-phase foreground (MLX is foreground-only), live
        // voice activity, and the last explicit command timestamp — spoken or typed. The glasses'
        // link is not one of them: the open app is just as much a way in as the glasses.
        presenceMonitor.foreground = { [weak self] in self?.isForegroundActive ?? true }
        presenceMonitor.voiceActive = { [weak self] in self?.wakeWordService.isListening ?? false }
        presenceMonitor.lastInteraction = { [weak self] in self?.lastInteractionAt ?? Date() }
        // CoreMotion activity (Plan W v2): a moving-but-quiet user reads as present, not idle.
        presenceMonitor.motionActive = { [weak self] in self?.motionProvider.isActive ?? false }
        motionProvider.start()

        // Surface anything the supervisor held while the user was away, on re-engagement: a quiet
        // notification (and the lens, where there is one), never speech. Re-engagement fires on
        // motion and the wake word with the phone locked beside the wearer, and a spoken line was
        // heard back by the phone's own mic as a request (`HeldRecommendationNotification`).
        presenceMonitor.onReEngage = { [weak self] in
            guard let self, let line = self.heldRecommendations.drainSummary() else { return }
            HeldRecommendationNotification.post(body: line)
            self.glassesDisplay.showNotification(
                title: String(localized: "Held while away",
                              comment: "Glasses display heading: actions held while the user was away, shown when they come back."),
                body: line, icon: .info)
        }

        // The periodic loops that read the throttle decision each tick. Assistive Mode (A3) is an
        // accessibility loop, so it floors at `.present` inside its own tick (never paused by idle).
        LiveCoachService.shared.presence = presenceMonitor
        proactiveAlerts.presence = presenceMonitor
        AssistiveModeService.shared.presence = presenceMonitor
        // Plan CV P2: wire the narration seams at setup, not on first command. The Settings switch
        // can start the loop directly, and a loop with no camera or model seam attached watches
        // nothing while reporting that it is watching.
        configureSceneNarration()
        // Plan CV: a live realtime voice session takes the ear from narration — two voices in the
        // ear is chaos. `.realtimeSession` shipped in P1 declared, documented and tested, but
        // nothing ever raised it, so narration could speak into a live duplex session: the exact
        // failure the case was written to prevent. This is the edge that was missing.
        //
        // `CombineLatest` rather than a sink per manager reading the other one: `@Published` fires
        // on `willSet`, so a sink that re-read its *own* service's `isActive` would see the value
        // it is being notified about as the old one, and the first session start would not raise.
        let realtimeNarrationToken = Publishers.CombineLatest(
            geminiLiveSession.$isActive, openAIRealtimeSession.$isActive)
            .map { $0 || $1 }
            .removeDuplicates()
            .sink { active in
                SceneNarrationService.shared.noteInterruption(.realtimeSession, active: active)
            }
        cancellables.append(realtimeNarrationToken)
        // Plan GE: a live session that has just ended is a conversation that has just ended. The
        // first value is the state at launch, not an ending.
        let realtimeEndedToken = Publishers.CombineLatest(
            geminiLiveSession.$isActive, openAIRealtimeSession.$isActive)
            .map { $0 || $1 }
            .removeDuplicates()
            .dropFirst()
            .filter { !$0 }
            .sink { [weak self] _ in self?.recentConversation.liveSessionEnded(at: Date()) }
        cancellables.append(realtimeEndedToken)
        // …and the same omission again: `.cameraUnavailable` shipped with halt copy, a Settings
        // line and tests, and nothing raised it either. Narration reads `cameraService.latestFrame`
        // and never starts the camera, so with no stream the loop ticked against a nil or frozen
        // frame, described nothing, and kept reporting "Watching…" — unexplained silence, which is
        // the failure P3 exists to prevent, with the explanation already written and never spoken.
        //
        // `isStartingStream` is part of the condition, not a detail: a cold start can take ~20s,
        // and treating that gap as unavailable would announce a halt and a resume either side of
        // every stream start.
        //
        // Narration's own claim window is the third input, and it is not a detail either. The
        // decision that narration *does* start the camera (Plan CV, camera ownership) makes the
        // interesting moment the one right after the wearer flips the switch: the stream is not up
        // yet, `isStartingStream` has not been set yet because the claim is async — and without
        // this term the wearer would be told "there's no live camera feed from your glasses" a
        // fraction of a second before narration starts the very feed they were told they lacked.
        // `SceneNarrationService.isStartingCamera` is set synchronously on the request so the
        // honest window opens before the async work does.
        let cameraNarrationToken = Publishers.CombineLatest3(
            cameraService.$isStreaming,
            cameraService.$isStartingStream,
            SceneNarrationService.shared.$isStartingCamera)
            .map { streaming, starting, claiming in !streaming && !starting && !claiming }
            .removeDuplicates()
            .sink { unavailable in
                SceneNarrationService.shared.noteInterruption(.cameraUnavailable, active: unavailable)
            }
        cancellables.append(cameraNarrationToken)
        // Reading is the same shape as captions, not a tick loop: a reader is motionless and silent
        // (so, `.idle`) but very much engaged, and it checks the same `.away`-only gate internally.
        ReadingCompanionService.shared.presence = presenceMonitor

        // Continuous ambient captions can't take a tick multiplier (Plan W v2): a user reading them
        // silently is still engaged, so suspend ONLY when fully away (disconnected/backgrounded) and
        // auto-resume on return. Driven by mode transitions, not the periodic tick.
        let captionToken = presenceMonitor.$mode.sink { [weak self] mode in
            guard let self else { return }
            if CaptionPresenceGate.shouldSuspend(mode: mode) {
                self.ambientCaptions.suspendForPresence()
            } else {
                self.ambientCaptions.resumeForPresence()
            }
            // Plan MO P2: a live-hints session ends by the same rule captions suspend by.
            self.applyLiveHintsPresence(mode)
        }
        cancellables.append(captionToken)

        // Periodic re-evaluation; also nudged immediately on interaction / scene-phase change.
        presenceTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.presenceMonitor.update() }
        }
        presenceMonitor.update()
    }

    // MARK: - Accessibility Announcements (Plan DF P2)

    /// Report session transitions to VoiceOver from the one place the state actually flips.
    ///
    /// Deliberately here and not in the views. A view announces only while it is on screen, and
    /// the session runs hands-free with the phone in a pocket — the moment worth reporting is
    /// usually the moment nothing is rendering it. Subscribing to the `@Published` flips means
    /// every surface (voice tab, CarPlay, a future one) inherits the same narration for free, and
    /// there is a single list to read when asking "what is a blind user told?".
    ///
    /// `SessionAnnouncementPolicy` decides what is actually said; several of the sinks below are
    /// wired knowing it currently withholds them, because the app already makes its own sound for
    /// them. That is the point — the subtraction lives in one reviewable place, so removing a tone
    /// is one edit rather than a silence nobody notices.
    private func configureAccessibilityAnnouncements() {
        let announcer = SessionAnnouncer(context: { [weak self] in
            guard let self else { return AnnouncementContext() }
            return AnnouncementContext(
                voiceOverRunning: SessionAnnouncer.voiceOverRunning,
                assistantIsSpeaking: self.speechService.isSpeaking
                    || self.geminiLiveSession.isModelSpeaking
                    || self.openAIRealtimeSession.isModelSpeaking,
                thinkingSoundPlaying: self.speechService.isPlayingThinkingSound,
                blindAssistantCuesActive: Self.blindAssistantCuesActive,
                glassesLossCuePlayed: self.glassesLinkCues.appOwnsLossCue,
                liveStartCueOwned: self.liveByVoice.startTeller != .screenReader,
                liveEndCueOwned: self.liveByVoice.endTeller != .screenReader)
        })
        sessionAnnouncer = announcer

        /// Every sink uses the value Combine hands it, never a re-read of the property: `@Published`
        /// fires on `willSet`, so the object still holds the *old* value when the sink runs.
        func observe<P: Publisher>(_ publisher: P, _ transition: @escaping (P.Output) -> SessionTransition)
        where P.Output: Equatable, P.Failure == Never {
            let token = publisher
                .removeDuplicates()
                .dropFirst()          // the value on subscribe is the status quo, not a transition
                .sink { value in
                    Task { @MainActor in announcer.announce(transition(value)) }
                }
            cancellables.append(token)
        }

        // Silent transitions — the ones this phase exists for.
        observe(geminiLiveSession.$isActive) { .liveSession(mode: "Gemini Live", active: $0) }
        observe(openAIRealtimeSession.$isActive) { [weak self] in
            .liveSession(mode: self?.openAIRealtimeSession.sessionMode.displayName ?? "Live session", active: $0)
        }
        observe(cameraService.$isStreaming) { .cameraStreaming($0) }
        observe($micMuted) { .micMuted($0) }
        observe($isProcessing) { .thinking($0) }

        // A drop mid-session is the one the wearer can act on; a recovery is covered by the
        // session's own resumption, so only the drop is reported.
        let reconnectToken = Publishers.CombineLatest(
            geminiLiveSession.$reconnecting, openAIRealtimeSession.$reconnecting)
            .map { $0 || $1 }
            .removeDuplicates()
            .dropFirst()
            .filter { $0 }
            .sink { [weak self] _ in
                let mode = self?.currentMode.displayName ?? "Live session"
                Task { @MainActor in announcer.announce(.reconnecting(mode: mode)) }
            }
        cancellables.append(reconnectToken)

        // The thing the user asked for did not happen — the only line allowed to interrupt.
        // No `removeDuplicates` here on purpose: a failure that happens twice happened twice, and
        // the announcer's repeat window already absorbs a republish of the same value.
        let errorToken = $errorMessage
            .compactMap { $0 }
            .sink { message in
                Task { @MainActor in announcer.announce(.error(message)) }
            }
        cancellables.append(errorToken)

        // Wired, and currently withheld by the policy: the listen chime, the end-listening tone
        // and the assistant's own voice already cover these.
        observe($isListening) { .listening($0) }
        observe(speechService.$isSpeaking) { .speaking($0) }
        // The glasses: up is covered by the connect tone, down by the link-lost cue when the app
        // plays one. A loss that is silent by policy (Disconnect, glasses taken off) is announced.
        // `observe` announces on the next main-actor turn, after `isConnected`'s `didSet` has
        // decided the cue, so the context it reads already says whether the app took it.
        observe($isConnected) { .glassesConnected($0) }

        configureAudibleLifecycle()
    }

    /// Whether the audible lifecycle is the wearer's chosen experience.
    ///
    /// Read live rather than captured: the preset is a setting the wearer can change between
    /// sessions, and a coordinator that decided once at launch would keep cueing a wearer who has
    /// since switched away — or stay silent for one who has just switched in.
    static var blindAssistantCuesActive: Bool {
        Config.activeLiveAIModeId == BlindAssistanceContract.presetID
            || LiveWatchPolicy.carriesBlindAssistance(Config.activeLiveAIModeId)
    }

    // MARK: - Audible Lifecycle (Plan FF P0/PR2)

    /// Build the coordinator and hand each realtime backend the seam it reports through.
    ///
    /// The sinks are the app's existing ones: the earcons are `TextToSpeechService`'s tones and the
    /// lines go through the same `speak` every other spoken response uses, so the lifecycle
    /// inherits ducking, the glasses route and the HUD mirror rather than opening a second player.
    private func configureAudibleLifecycle() {
        let lifecycle = AudibleLifecycleCoordinator(
            isActive: { Self.blindAssistantCuesActive },
            style: { Config.blindAssistantCueStyle },
            route: { [weak self] in self?.speechRoute ?? .init() },
            visualEvidence: { [weak self] in
                self?.cameraService.readinessNow.hasFreshVisualEvidence ?? false
            },
            sessionRunning: { [weak self] in
                self?.geminiLiveSession.isActive == true || self?.openAIRealtimeSession.isActive == true
            },
            playEarcon: { [weak self] earcon in
                self?.speechService.playLifecycleEarcon(earcon)
            },
            speak: { [weak self] line, interrupts in
                guard let self else { return }
                // An interrupting line is the terminal failure: it takes the floor, because there
                // is nothing further coming and the wearer is otherwise left waiting on silence.
                if interrupts { self.speechService.stopSpeaking() }
                Task { @MainActor in
                    await self.speechService.speak(line, source: .lifecycle, urgency: interrupts ? .high : .low)
                }
            })
        audibleLifecycle = lifecycle

        // Plan GE P3: a live session that gave up reconnecting because the signal is gone hands the
        // conversation to the phone instead of ending; the claim keeps the manager's own "couldn't
        // reconnect" line from being said over the handoff's.
        geminiLiveSession.onLifecycle = { [weak self] signal in
            if case .reconnectExhausted = signal, self?.handOffLostLiveSession(.geminiLive) == true { return true }
            let claimed = lifecycle.handle(signal)
            if case .sessionStarted = signal { self?.tellLiveStarted(claimed: claimed) }
            if !claimed, let self { self.announceMissingPictures(signal, in: self.geminiLiveSession) }
            return claimed
        }
        openAIRealtimeSession.onLifecycle = { [weak self] signal in
            if case .reconnectExhausted = signal, let self,
               self.handOffLostLiveSession(self.openAIRealtimeSession.sessionMode) { return true }
            let claimed = lifecycle.handle(signal)
            if case .sessionStarted = signal { self?.tellLiveStarted(claimed: claimed) }
            if !claimed, let self { self.announceMissingPictures(signal, in: self.openAIRealtimeSession) }
            return claimed
        }
        // Plan NA §5: the reply check's correction, in the app's own voice — never the provider's
        // supplied speech and never a model turn asked to say it (decision 6).
        let replyCheckLine: (String) -> Void = { [weak self] line in
            guard let self else { return }
            Task { @MainActor in
                await self.speechService.speak(line, source: .replyCheck)
            }
        }
        geminiLiveSession.onReplyCheckLine = replyCheckLine
        openAIRealtimeSession.onReplyCheckLine = replyCheckLine
        // A goodbye is the wearer stopping the session, so it latches as a stop does.
        geminiLiveSession.onSaidGoodbye = { [weak self] in
            self?.stopLiveSession(.geminiLive, source: .voice)
        }
        openAIRealtimeSession.onSaidGoodbye = { [weak self] in
            guard let self else { return }
            self.stopLiveSession(self.openAIRealtimeSession.sessionMode, source: .voice)
        }
        // "Go to sleep" said to a live session (Plan ON): it has ended, now the assistant sleeps.
        for session in [geminiLiveSession as RealtimeSessionManager, openAIRealtimeSession] {
            session.onAskedToSleep = { [weak self] in
                Task { @MainActor in await self?.putAssistantToSleep(.live) }
            }
        }
        // A bare "new topic" in a live session resets the conversation even when the model forgets
        // its `new_topic` tool, by Direct's own Tier-0 test (`LiveNewTopicBackstop`).
        for session in [geminiLiveSession as RealtimeSessionManager, openAIRealtimeSession] {
            session.resetGeneration = { [weak self] in self?.conversationReset.currentGeneration ?? 0 }
            session.onWearerTurnFinished = { [weak self, weak session] turn in
                guard let self, let session else { return }
                self.applyLiveNewTopicBackstop(turn, interpreting: session.interpreterPair != nil)
            }
        }
        geminiLiveSession.onInterpreterEnded = { [weak self] in
            Task { @MainActor in
                await self?.returnFromInterpreter()
                // What was held back for the session can be said now.
                self?.agentNotificationQueue.onGlassesReconnected()
            }
        }
        speechService.routeHeld = { [weak self] in self?.geminiLiveSession.interpreterIsOpen == true }
    }

    /// Tell a VoiceOver user why a live session cannot see, when the lifecycle cues are not the ones
    /// telling them. Waits for the assistant to finish, and is dropped if the camera starts or the
    /// session ends first.
    private func announceMissingPictures(_ signal: AudibleLifecycleCoordinator.Signal,
                                         in session: RealtimeSessionManager) {
        guard case .startedWithoutPictures(let absence) = signal, let sessionAnnouncer else { return }
        let identity = session.liveSessionIdentity
        noPicturesTask?.cancel()
        noPicturesTask = Task { @MainActor [weak session] in
            await sessionAnnouncer.announceWhenQuiet(.noPictures(absence)) {
                guard let session, session.isActive, session.liveSessionIdentity == identity else { return false }
                return !(absence.endsWhenPicturesArrive && session.isCameraStreaming)
            }
        }
    }

    // MARK: - Pictures while the app is away (Plan OT)

    private func configureLockedSessions() {
        for session in [geminiLiveSession as RealtimeSessionManager, openAIRealtimeSession] {
            session.lockedSession = { [weak self] in
                guard let self else {
                    return .init(presence: .foreground, phase: nil, cameraWanted: false, blurOn: false, blurCanRun: true)
                }
                let readiness = self.cameraService.readinessNow
                return .init(presence: self.cameraService.presence, phase: readiness.phase,
                             cameraWanted: readiness.userWantsStream && self.cameraService.compatibilityNotice == nil,
                             blurOn: self.privacyFilter.isEnabled,
                             blurCanRun: !self.privacyFilter.isSuspendedForBackground)
            }
            session.onLockedLine = { [weak self, weak session] line in
                guard let self, let session else { return }
                self.sayLockedLine(line, in: session)
            }
        }
    }

    /// Say it in the app's own voice, for every wearer: a locked phone has no screen to show it on.
    /// Waits for a quiet moment, is dropped if it stops being true first, and leaves the audio
    /// session as the conversation set it up, which iOS would not let the app change from here.
    private func sayLockedLine(_ line: LockedSessionWatch.Line, in session: RealtimeSessionManager) {
        let identity = session.liveSessionIdentity
        lockedLineTask?.cancel()
        lockedLineTask = Task { @MainActor [weak self, weak session] in
            while !Task.isCancelled {
                guard let self, let session, session.liveSessionIdentity == identity else { return }
                switch LockedSessionPolicy.delivery(stillOwed: session.owesLockedLine(line), route: self.speechRoute,
                                                    sessionQuiet: session.isQuietForLockedLine) {
                case .drop:
                    return
                case .wait:
                    try? await Task.sleep(nanoseconds: UInt64(GlassesLinkCuePolicy.pollSeconds * 1_000_000_000))
                case .play:
                    let outcome = await self.speechService.speakReporting(line.wearerLine, source: .statusNotice,
                                                                          takesConversationRoute: false)
                    guard session.liveSessionIdentity == identity else { return }
                    session.noteLockedLine(line, heard: CompatibilityNoticePolicy.wasHeard(outcome))
                    return
                }
            }
        }
    }

    /// The picture a live model may be sent, or `nil` for none. Never an opaque one in its place:
    /// the model would be asked about a blank image and answer as though it could see.
    private func liveSessionFrame(_ image: UIImage) -> UIImage? {
        guard LockedSessionPolicy.sendsFrames(blurOn: privacyFilter.isEnabled,
                                              blurCanRun: !privacyFilter.isSuspendedForBackground) else { return nil }
        return privacyFilter.filteredOrUnavailable(image, for: .liveSession)
    }

    /// A capture the wearer asked for produced an image. Called from `look_closely` and from the
    /// voice/photo capture path — never from the live session's periodic frame sampling.
    func noteRequestedCaptureSucceeded() {
        audibleLifecycle?.handle(.requestedCaptureSucceeded)
    }

    // MARK: - Power Policy (Plan BV P2)

    // MARK: - Price watches (Plan IZ P2)

    /// The price watches' twice-daily check over the live stores and signals. Its search is the
    /// registry's unattended one, which never puts a permission question on the screen. Held while
    /// the tool is switched off or in HIPAA mode (where the tool to stop a watch is off too),
    /// offline, or saving power.
    private func makePriceCheckService() -> PriceCheckService {
        PriceCheckService(seams: .init(
            watches: { PriceWatchStore.shared.watches },
            saveWatches: { _ = PriceWatchStore.shared.replace(with: $0) },
            ledger: { Config.priceCheckLedger },
            saveLedger: { Config.priceCheckLedger = $0 },
            conditions: { [weak self] in
                PriceCheckPlanner.Conditions(
                    enabled: Config.priceChecksEnabled && Config.isToolEnabled("price_watch"),
                    localOnly: Config.hipaaMode,
                    online: (self?.reachability.isOnline ?? false) && !Config.offlineModeEnabled,
                    reservePower: PowerPolicyService.shared.posture == .reserve)
            },
            search: nativeToolRegistry.unattendedSearch,
            deliver: { [weak self] notice, watch in self?.deliverPriceNotice(notice, for: watch) }))
    }

    /// What a check found, filed in the digest: one item per watch, so a later notice replaces the
    /// earlier one. A firm drop is also shown on the lens and said aloud, but only to someone who
    /// is there, outside quiet hours and not mid-turn. Found with the app out of sight, it is one
    /// notification; otherwise the digest and My Day carry it.
    private func deliverPriceNotice(_ notice: PriceWatchPhraser.Notice, for watch: PriceWatch) {
        let id = "price-watch-\(watch.id.uuidString)"
        // The shop's name was read off a web page, so the line is shown as it is and no model
        // rewrites a digest that holds it.
        notificationDigest.ingest(id: id, source: .shopping, title: notice.text,
                                  priority: notice.isDrop ? .high : .medium, threadKey: id,
                                  isOutsideText: true)
        guard notice.isDrop else { return }
        glassesDisplay.showNotification(title: nil, body: notice.text, icon: .info, duration: 8)
        func request(sound: Bool) -> UNNotificationRequest {
            AgentMessageNotification.request(id: id, from: String(localized: "The price dropped"),
                                             message: notice.text, sound: sound)
        }
        switch FindingDelivery.decide(canBeHeard: canBeHeardUnprompted,
                                      inFront: UIApplication.shared.applicationState == .active, quiet: isQuietNow) {
        case .say: Task { await sayUnprompted(notice.text, orPost: request(sound: true), mirrorToHUD: false) }
        case .notify(let sound): AgentMessageNotification.postToCenter(request(sound: sound))
        case .none: break
        }
    }

    /// Wire `PowerPolicyService.shared`'s signal sources to the live device signals and drive its
    /// re-evaluation. Phone signals are real (battery / thermals / Low Power Mode); glasses battery
    /// and glasses thermal ride `GlassesConnectionService`, which publishes both only while the
    /// link is up (nil when the glasses are away or do not report them), so without glasses this
    /// is a phone-only posture, which the plan requires to stand on its own. Presence decides
    /// *whether* a loop runs; this decides *how expensively* — deliberately independent services.
    private func configurePower() {
        UIDevice.current.isBatteryMonitoringEnabled = true
        let power = PowerPolicyService.shared

        power.phoneBatteryFraction = {
            let level = UIDevice.current.batteryLevel   // -1 when unknown/monitoring off
            return level >= 0 ? Double(level) : nil
        }
        power.phoneCharging = {
            let state = UIDevice.current.batteryState
            return state == .charging || state == .full
        }
        power.phoneThermal = { ThermalPressure(ProcessInfo.processInfo.thermalState) }
        power.glassesBatteryPercent = { [weak self] in self?.glassesService.batteryLevel }
        // Plan HX P1. Nil while the link is down: a reading from glasses the app can no longer
        // hear would hold the posture down with nothing left to lift it.
        power.glassesThermal = { [weak self] in
            self?.glassesService.thermal.map { ThermalPressure($0) }
        }
        power.lowPowerMode = { ProcessInfo.processInfo.isLowPowerModeEnabled }

        // Live spenders read the posture in their own terms. Live-mode frame throttlers stretch
        // their interval; more consumers (camera snapshot-first, local-model tier) adopt it as
        // their device passes land.
        let postureToken = power.$posture.sink { posture in
            PrivacyLog.app(.powerPosture, detail: PrivacyToken.caseName(of: posture))
        }
        cancellables.append(postureToken)

        // Re-evaluate on the OS signals that move the posture, plus a slow periodic backstop for
        // the battery percentage (which has no fine-grained notification).
        let center = NotificationCenter.default
        for name in [UIDevice.batteryLevelDidChangeNotification,
                     UIDevice.batteryStateDidChangeNotification,
                     ProcessInfo.thermalStateDidChangeNotification,
                     Notification.Name.NSProcessInfoPowerStateDidChange] {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.powerPolicy.update() }
            }
            cancellables.append(token)
        }
        powerTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.powerPolicy.update() }
        }
        power.update()
    }

    /// Convenience alias for the shared power service (mirrors `presenceMonitor` as a stored ref).
    var powerPolicy: PowerPolicyService { PowerPolicyService.shared }

    // MARK: - Remote Agent Harness (Plan N)

    /// Build the agent harness registry from current config: the OpenClaw gateway adapter plus the
    /// Custom URL adapter (configured from `Config.customAgentHarness`). Rebuilt on settings change.
    private func makeAgentRegistry() -> AgentHarnessRegistry {
        let openClaw = OpenClawAgentHarness(
            send: { [weak self] method, params in
                guard let self else { throw AgentHarnessError.transport("App unavailable.") }
                return try await self.openClawBridge.agentRequest(method: method, params: params)
            },
            runState: { [weak self] runId in
                self?.openClawBridge.runTracker.state(runId: runId)
            })
        let custom = CustomAgentHarness(config: Config.customAgentHarness ?? CustomHarnessConfig())

        // Codex (Plan N Phase 3) — a preset-backed HTTP harness, ready when a token is set.
        let codex = CustomAgentHarness(
            kind: .codexCloud,
            config: AgentHarnessPreset.codexCloud(token: Config.codexAgentToken, baseURL: Config.codexAgentBaseURL),
            displayName: AgentHarnessKind.codexCloud.displayName,
            isConfigured: !Config.codexAgentToken.isEmpty)
        let claudeCode = ClaudeTaskHarness(trigger: ClaudeTaskTrigger(address: Config.claudeTaskFireURL,
                                                                      token: Config.claudeRemoteToken))

        return AgentHarnessRegistry([openClaw, custom, codex, claudeCode])
    }

    /// Re-read the Custom endpoint config into the session's registry — call after the user edits the
    /// Coding agents settings so a new/changed endpoint takes effect without relaunch.
    func rebuildAgentHarnessRegistry() {
        AgentSessionService.shared.setRegistry(makeAgentRegistry())
    }

    /// Note an explicit user interaction (wake word / transcription / typed turn) for the presence
    /// `lastInteraction` signal, re-evaluating at once so throttled loops resume promptly.
    func noteUserInteraction() {
        lastInteractionAt = Date()
        presenceMonitor.update()
    }

    /// Track foreground/background for the presence `foreground` signal (background ⇒ `away`).
    func notePresenceForeground(_ active: Bool) {
        isForegroundActive = active
        presenceMonitor.update()
    }

    /// Start listening directly — no wake word needed.
    /// Called from Action Button intent or manual mic button.
    /// Transcription will check for persona names in the spoken text.
    func startDirectTranscription() {
        addDebugEvent("ActionButton: direct transcription requested (bg=\(UIApplication.shared.applicationState == .background))")
        Task {
            // Configure audio (uses glasses mic if connected, phone mic otherwise)
            await wakeWordService.configureAudioSession()
            // manual: true — this is an explicit user trigger (Action Button / Siri / tap),
            // so the reply speaks through the phone speaker even with no glasses connected.
            await handleWakeWordDetected(manual: true)
            addDebugEvent("ActionButton: listening started (isListening=\(isListening))")
        }
    }

    /// End the current voice session immediately — backs the in-app "Tap to stop"
    /// button and any explicit Push-to-Talk end. Stops the recorder (which otherwise
    /// only ends on silence) and resets conversation state.
    func endListeningSession() {
        // The press often lands on the last word: capture runs on for a beat so it is heard, and
        // the turn's release (its tone, the engine down) waits for that, so the tone is not in it.
        // Pressed while talking over a reply, it means the same as for any turn: that was all of it.
        if wakeWordService.isHearingInterruption {
            wakeWordService.finishInterruption()
            return
        }
        Task {
            await transcriptionService.stopRecordingAfterTail()
            await returnToWakeWord()
        }
    }

    /// Whether the current conversation was started by an explicit user tap (not wake word).
    /// When true, TTS speaks through the phone speaker even without glasses connected.
    private(set) var manuallyTriggered: Bool = false

    func handleWakeWordDetected(manual: Bool = false) async {
        // Plan ON: every conversation starts here, so whatever was pressed wakes the assistant.
        wakeAssistant(PrivacyToken(manual ? "button" : "start"))
        manuallyTriggered = manual
        // Plan KQ P2: read the search-trained model's pages back in while the wearer speaks, so the
        // first question after a lock doesn't pay for them (P0: 4.7 s without, ~0.13 s with).
        SearchModelRuntime.warmUp(vaultOpen: FieldSessionService.shared.activeSession != nil)
        // The engine-before-listening ordering lives (tested) in ConversationStartSequence.
        await ConversationStartSequence.run(.init(
            beginConversation: { [self] in inConversation = true },
            configureAudioSession: { [self] in await wakeWordService.configureAudioSession() },
            ensureAudioEngineRunning: { [self] in try await wakeWordService.ensureAudioEngineRunning() },
            markListening: { [self] in isListening = true },
            snapshotNowPlaying: { [self] in nowPlayingAtStart = NowPlayingSnapshot.current() },
            pauseOtherAudio: { [self] in await wakeWordService.pauseOtherAudio() },
            handOffMic: { [self] in await wakeWordService.handOffMic() },
            playAcknowledgmentTone: { [self] in speechService.playConversationSound(.listening) },
            startRecording: { [self] in
                dictationIsFollowUp = false
                // Plan LC §4: the wearer started this turn; the lens shows Listening.
                hudTurnState.beginListening()
                transcriptionService.startRecording()
            },
            updateLiveActivity: { [self] in updateLiveActivity() }
        ))
    }

    // MARK: - Voice Commands

    /// Pure recognizer for the pre-LLM voice commands (Plan BG P2 groundwork). AppState still owns
    /// the side effects; the phrase matching + persona-prefix stripping live in a tested unit.
    private var voiceCommandParser: VoiceCommandParser { .default.named(Config.assistantName) }

    private func isStopCommand(_ text: String) -> Bool { voiceCommandParser.isStop(text) }
    private func isGoodbyeCommand(_ text: String) -> Bool { authorises(.goodbye, text) }
    private func isPhotoCommand(_ text: String) -> Bool { authorises(.photo, text) }
    private func isSleepCommand(_ text: String) -> Bool { VoiceCommandParser.wearers.isSleep(text) }

    /// Rebuild the registry's skill-pack tools after an install/remove/enable change (Plan BX).
    func refreshSkillPackTools() {
        nativeToolRegistry.registerSkillPackTools(from: skillPackStore, authority: nativeToolRouter)
    }

    // MARK: - Add-ons (Plan GF P2)

    /// The app's own tool names, which an add-on's definitions are screened against: never a
    /// pack action or another add-on's skill, so an installed one can't launder a name.
    static func addOnNativeToolNames(_ registry: NativeToolRegistry) -> Set<String> {
        Set(registry.allTools.compactMap { ($0 is SkillPackToolWrapper || $0 is AddOnToolWrapper) ? nil : $0.name })
    }

    /// What admission judges an add-on against right now.
    func addOnAdmissionContext() -> AddOnAdmission.Context {
        AddOnLiveContext.admission(nativeToolNames: Self.addOnNativeToolNames(nativeToolRegistry))
    }

    /// Build the runner and its sinks, then merge the installed add-ons. Called once from init.
    private func wireAddOns() {
        let store = addOnStore
        let location = locationService
        addOnRunService = AddOnRunService(
            runner: RecipeRunner(transport: BoundedAddOnHTTPTransport()),
            lookup: { id in try? store.loaded(id: id).get() },
            conditions: { AddOnLiveContext.conditions() },
            context: { permissions in
                if permissions.location { _ = await location.fixForRequest() }
                let fix = permissions.location ? location.currentLocation?.coordinate : nil
                return AddOnRunContextSource.context(permissions: permissions,
                                                     latitude: fix?.latitude, longitude: fix?.longitude)
            },
            sinks: AddOnRunService.Sinks(
                remember: { [weak self] addOnID, key, value in
                    guard let self else { return false }
                    // The add-on's own namespace, attributed to it; it can never read any of it back.
                    let kept = self.userMemory.remember("addon.\(addOnID).\(key)", value: value,
                                                        origin: .fromAddOn(addOnID), sourceRef: addOnID)
                    BrainStore.shared.ingest(text: "\(key): \(value)", sourceRef: addOnID,
                                             sourceKind: "addon", origin: .fromAddOn(addOnID))
                    return kept
                },
                display: { [weak self] addOnName, payload in
                    let lines = payload.items + payload.markers.map(\.label)
                    let body = lines.isEmpty ? payload.title : lines.joined(separator: "\n")
                    NoticeCenter.shared.post("\(addOnName): \(payload.title)" + (lines.isEmpty ? "" : "\n" + body),
                                             severity: .advisory, source: .app)
                    self?.glassesDisplay.showNotification(title: payload.title, body: body, icon: .info, duration: 6)
                },
                announce: { [weak self] text in
                    await self?.speechService.speak(text, source: .acknowledgement)
                }))
        addOnInstall.onChange = { [weak self] in self?.refreshAddOnTools() }
        wireAddOnAuthoring()
        // An organisation profile arriving or leaving changes which signatures the phone trusts.
        NotificationCenter.default.addObserver(forName: .orgPolicyDidChange, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refreshAddOnTools() }
        }
        refreshAddOnTools()
    }

    /// The assistant's add-on builder: the wearer's cloud model off the conversation, web search
    /// through the router like any tool call, documentation over the hardened client, the test over
    /// the add-on transport, and the consent asked on the shared confirmation surface (phone card
    /// and voice). Re-registers `build_addon` with it.
    private func wireAddOnAuthoring() {
        let location = locationService
        let registry = nativeToolRegistry
        let memory = userMemory
        let llm = llmService
        let service = AddOnAuthoringService(
            store: addOnStore, drafts: addOnDrafts, install: addOnInstall,
            dependencies: AddOnAuthoringService.Dependencies(
                model: LiveAddOnAuthoringModel(fallback: { system, user in
                    try await llm.completeStateless(user, system: system)
                }),
                search: { [weak self] query in
                    guard let self else { return "" }
                    let outcome = await self.nativeToolRouter.execute(
                        .root(name: "web_search", arguments: ["query": query], origin: .appInternal))
                    return outcome.text
                },
                docs: BoundedAddOnDocsFetcher(),
                transport: BoundedAddOnHTTPTransport(),
                consent: { [weak self] request in
                    guard let self else { return .declined }
                    return await self.toolConfirmationCoordinator.requestConfirmation(
                        toolName: BuildAddOnTool.toolName, summary: request.line, spokenPrompt: request.line)
                },
                announce: { [weak self] line in
                    NoticeCenter.shared.post(line, severity: .advisory, source: .app)
                    await self?.speechService.speak(line, source: .acknowledgement)
                },
                conditions: { BuildAddOnTool.liveConditions() },
                nativeCapabilities: {
                    registry.listedTools.compactMap { tool in
                        (tool is SkillPackToolWrapper || tool is AddOnToolWrapper) ? nil
                            : AddOnAuthoringPreflight.Capability(name: tool.name, summary: tool.description)
                    }
                },
                nativeToolNames: { AppState.addOnNativeToolNames(registry) },
                wearerFacts: { memory.allEntries().map(\.value) },
                runContext: { permissions in
                    if permissions.location { _ = await location.fixForRequest() }
                    let fix = permissions.location ? location.currentLocation?.coordinate : nil
                    return AddOnRunContextSource.context(permissions: permissions,
                                                         latitude: fix?.latitude, longitude: fix?.longitude)
                }))
        addOnAuthoring = service
        nativeToolRegistry.register(BuildAddOnTool(service: { [weak service] in service }))
    }

    /// Rebuild the registry's add-on skills after an install, edit, removal or switch (Plan GF).
    func refreshAddOnTools() {
        guard let runService = addOnRunService else { return }
        addOnStore.refreshTrust()
        let report = nativeToolRegistry.registerAddOnTools(
            addOnStore.loadedAddOns(),
            conditions: { AddOnLiveContext.conditions() },
            run: { [weak runService] addOnID, skill, arguments in
                guard let runService else { return String(localized: "That add-on isn't available right now.") }
                return await runService.run(addOnID: addOnID, skill: skill, arguments: arguments)
            })
        if !report.collisions.isEmpty {
            PrivacyLog.transfer(.addOn, .quarantined, count: report.collisions.count)
        }
    }

    /// Resolve a command candidate, logging any demotion so a field miss is traceable to the clause
    /// that caused it. Counts only, never the words — transcripts stay out of the log.
    private func authorises(_ command: VoiceCommandParser.Command, _ text: String) -> Bool {
        guard let match = voiceCommandParser.match(command, in: text) else { return false }
        if let rule = match.demotedBy {
            PrivacyLog.app(.voiceCommandDemoted, detail: PrivacyToken(command.rawValue),
                           state: PrivacyToken(rule.rawValue),
                           count: PhraseMatcher.tokenize(text).count)
            addDebugEvent("Voice \(command.rawValue) demoted: \(rule.rawValue)")
        }
        return match.authorises
    }

    /// After finishing or short-circuiting a turn, either keep listening for a follow-up (while a
    /// conversation is active) or drop back to wake-word detection. Replaces the 8+ copy-pasted
    /// `if inConversation { … } else { await returnToWakeWord() }` blocks (Plan BG P2).
    /// - Parameter ensureEngine: run the audio-engine keepalive first — needed after TTS playback,
    ///   which may have interrupted the engine.
    private func resumeListeningOrReturnToWakeWord(ensureEngine: Bool = false) async {
        // Plan LC §4: the turn is over. Its Listening or Thinking card clears if no answer card
        // replaced it (a command handled it, or it was answered by voice only).
        hudTurnState.end()
        // Barge-in owns the next input. The cancelled task still restores its resources, but
        // must not start dictation or replay held speech while its replacement is waiting.
        guard !spokenTurnGate.isReplacing else { return }
        // Plan OU: the assistant said it is starting a live conversation. This is where it does.
        if liveStartAwaitsTurnEnd {
            await closeTurnForLive()
            return
        }
        // Plan FO P1: the turn is over, so this is the moment the app's own question goes out —
        // after whatever was being said, and before the microphone re-arms, so the next thing
        // heard is the answer. Speaks only when something is genuinely due, and the ask budget
        // means a technician who ignores it is not nagged.
        // Plan KT P4: a card read aloud is waiting for its answer ("yes", "next", "later").
        let appAskedQuestion = await guidedJobFlow.speakPendingQuestionIfDue() || preparedCardSpeech.isAwaitingAnswer
        guard !spokenTurnGate.isReplacing else { return }
        // The user may have disabled listening while the turn was finishing — a finish stage must
        // never turn the microphone back on behind their back. But it must still CLOSE the
        // conversation: returning with `inConversation` left true stranded the app until a
        // force-quit, because every later wake word was then dropped as `alreadyProcessing`.
        // `returnToWakeWord()` re-checks the toggle before it goes near the mic.
        // Plan KD P1: with "One Question at a Time" on, the answer ends the conversation — unless
        // the turn asked the wearer something back, which still gets its one capture.
        let singleQuestion = Config.singleQuestionPerActivation
        let answerOwed = FinishStagePolicy.answerOwed(lastSpoken: speechService.lastSpokenText,
                                                      appAskedQuestion: appAskedQuestion,
                                                      handsFreeModeRunning: teleprompterService.isActive)
        assistantAskedLast = answerOwed
        if FinishStagePolicy.action(listeningEnabled: listeningEnabled,
                                    inConversation: inConversation,
                                    singleQuestion: singleQuestion,
                                    answerOwed: answerOwed) == .endConversation {
            if !listeningEnabled {
                PrivacyLog.wakeWord(.listenerSkippedDisabled)
            } else if singleQuestion && inConversation {
                PrivacyLog.app(.conversationEnded, detail: PrivacyToken("singleQuestion"))
            }
            await returnToWakeWord()
            return
        }
        do {
            if ensureEngine { try? await wakeWordService.ensureAudioEngineRunning() }
            guard !spokenTurnGate.isReplacing else { return }
            // The engine keepalive suspends; re-check the user didn't flip the toggle meanwhile —
            // and close the conversation if they did, for the same reason as above.
            guard listeningEnabled else {
                PrivacyLog.wakeWord(.listenerSkippedDisabled)
                await returnToWakeWord()
                return
            }
            // Someone else ended the conversation while we were suspended; they own the teardown.
            guard inConversation else { return }
            // Plan GU §4: after a full-quality reply the hands-free link was released; take it
            // back (switch first, then listen) before the follow-up records. Likewise when the
            // conversation landed on the phone from the background and the app is now in front.
            await wakeWordService.retakeConversationMicIfNeeded()
            guard inConversation, !spokenTurnGate.isReplacing else { return }
            isListening = true
            // CO Item 4: if what we just said was a question, give the user room to think before
            // the silence window ends the conversation out from under them.
            transcriptionService.noteAssistantSpoke(speechService.lastSpokenText)
            dictationIsFollowUp = true
            transcriptionService.startRecording()
            // CO Item 3: a turn is over, so anything held while it ran can be answered now.
            replayHeldUtteranceIfFresh()
        }
    }

    /// The ordered pre-LLM voice-command chain (Plan BG P2). Each handler checks the transcript and,
    /// if it applies, drives its mode and resumes listening, reporting that it consumed the turn so
    /// the flow stops before the LLM. Order is preserved exactly from the original if-ladder:
    /// teleprompter → HUD task → launcher select → launcher open → intent-ignore filter.
    private func preLLMHandlers() -> [VoiceCommandHandler] {
        [
            // Guided job flow (Plan FO P1). First in the chain because the app asked a direct
            // question a moment ago and this is its answer: a bare "1005" would otherwise be
            // filtered as bystander speech by `intent-ignore`, and the one thing the whole visit
            // is filed under would be lost. The flow only consumes an utterance that genuinely
            // answers an outstanding question — "what's this error code?" returns false here and
            // goes to the model untouched, with the question still open.
            VoiceCommandHandler(label: "job-question") { [weak self] text in
                guard let self, await self.guidedJobFlow.handleUtterance(text) else { return false }
                PrivacyLog.app(.voiceCommandHandled, detail: PrivacyToken("jobQuestion"))
                await self.resumeListeningOrReturnToWakeWord()
                return true
            },
            // Plan JI §7a: "talk me through it", "stop talking me through", "just go", and a yes or
            // no to a step talk-through proposed. Ahead of the no-model procedure, which takes
            // every utterance; a yes or no the procedure needs (a yes/no step, a read-back) is
            // left to it, and anything else goes on.
            VoiceCommandHandler(label: "talk-through") { [weak self] text in
                guard let self, await self.handleTalkThroughVoice(text) else { return false }
                PrivacyLog.app(.voiceCommandHandled, detail: PrivacyToken("talkThrough"))
                await self.resumeListeningOrReturnToWakeWord()
                return true
            },
            // Plan MN §4: a procedure running with no model takes every utterance — its step
            // words, its answer, or one fixed line — so nothing waits on a model that isn't there.
            // After the job question, which is answering something the app asked a moment ago.
            VoiceCommandHandler(label: "procedure-no-model") { [weak self] text in
                guard let self, await self.answerProcedureWithoutModel(text) else { return false }
                await self.resumeListeningOrReturnToWakeWord()
                return true
            },
            // Plan KT §6.5: while the day's cards are being read aloud, "yes" (stages the draft —
            // never sends), "next", "skip", "later", "not useful", "stop" answer the reading. Only
            // inside its answer window; anything else ends the reading and goes on.
            VoiceCommandHandler(label: "prepared-card-reading") { [weak self] text in
                guard let self, self.preparedCardSpeech.reading != nil,
                      await self.preparedCardSpeech.handle(text) else { return false }
                PrivacyLog.app(.voiceCommandHandled, detail: PrivacyToken("preparedCardReading"))
                await self.resumeListeningOrReturnToWakeWord()
                return true
            },
            // Plan MO P2: "start live hints", "stop hints", "show hints", "hint me about …". Whole
            // utterances only; stop, show and a keyword only while a session runs, so anything
            // else goes on to the assistant.
            VoiceCommandHandler(label: "live-hints") { [weak self] text in
                guard let self, await self.handleLiveHintsVoiceCommand(text) else { return false }
                PrivacyLog.app(.voiceCommandHandled, detail: PrivacyToken("liveHints"))
                await self.resumeListeningOrReturnToWakeWord()
                return true
            },
            // "Start captions", "captions off". Whole utterances only, like live hints'.
            VoiceCommandHandler(label: "captions") { [weak self] text in
                guard let self, await self.handleCaptionsVoiceCommand(text) else { return false }
                PrivacyLog.app(.voiceCommandHandled, detail: PrivacyToken("captions"))
                await self.resumeListeningOrReturnToWakeWord()
                return true
            },
            // "Start a live conversation", "start reading assistant" (Plan OU). Whole utterances only.
            // Once one is starting, the turn is closed and nothing listens for a follow-up.
            VoiceCommandHandler(label: "live-start") { [weak self] text in
                guard let self, let command = LiveStartVoiceCommand.parse(text) else { return false }
                PrivacyLog.app(.voiceCommandHandled, detail: PrivacyToken("liveStart"))
                self.hudTurnState.end()
                if await !self.startLiveByPhrase(command) {
                    await self.resumeListeningOrReturnToWakeWord()
                }
                return true
            },
            // Teleprompter (Phase 2): while a session is running it owns the display, so
            // "next/back/pause/resume/restart/faster/slower/stop" drive the prompter rather than
            // the LLM. Checked first since it's a focused, full-screen mode.
            VoiceCommandHandler(label: "teleprompter") { [weak self] text in
                guard let self, self.teleprompterService.isActive,
                      self.teleprompterService.handleVoiceCommand(text) else { return false }
                PrivacyLog.app(.voiceCommandHandled, detail: PrivacyToken("teleprompter"))
                await self.resumeListeningOrReturnToWakeWord()
                return true
            },
            // HUD task control (Display Phase 3 / Plan X): while a Now/Next card is on the glasses,
            // "next/done/skip/back" drive the task instead of the LLM. Before intent classification
            // so these short commands aren't filtered.
            VoiceCommandHandler(label: "hud-task") { [weak self] text in
                guard let self, await self.hudRouter.handleVoiceCommand(text) else { return false }
                PrivacyLog.app(.voiceCommandHandled, detail: PrivacyToken("hudTask"))
                await self.resumeListeningOrReturnToWakeWord()
                return true
            },
            // HUD launcher voice nav (Display Phase 4 / Plan Y): while a menu is open, a spoken item
            // label (or "back"/"close") selects it. Before the open command so saying a leaf name
            // inside the menu navigates instead of re-opening the root.
            VoiceCommandHandler(label: "hud-launcher-select") { [weak self] text in
                guard let self, self.hudLauncher.handleVoiceSelection(text) else { return false }
                PrivacyLog.app(.voiceCommandHandled, detail: PrivacyToken("hudLauncherSelect"))
                await self.resumeListeningOrReturnToWakeWord()
                return true
            },
            // Plan LG: "done" or "not today" in the ten minutes after a reminder asked. After every
            // question of the app's own and the task card, whose "done" these words would also be, and
            // never while a job is open. Whole utterances only; anything else goes on.
            VoiceCommandHandler(label: "keep-asking") { [weak self] text in
                guard let self, await self.handleKeepAskingVoice(text) else { return false }
                PrivacyLog.app(.voiceCommandHandled, detail: PrivacyToken("keepAsking"))
                await self.resumeListeningOrReturnToWakeWord()
                return true
            },
            // HUD launcher (Display Phase 4 / Plan Y): "menu" opens the band-navigable launcher.
            // Plan LC §4: so does "show my day", at the same Today glance — but only while the lens
            // can show it, so without a display the words still reach My Day as a spoken briefing.
            VoiceCommandHandler(label: "hud-launcher-open") { [weak self] text in
                guard let self else { return false }
                let asked = HUDLauncher.isOpenCommand(text)
                    || (HUDLauncher.isTodayCommand(text) && self.glassesDisplay.answerSurface != .none)
                guard asked, self.hudLauncher.hasContent else { return false }
                PrivacyLog.app(.voiceCommandHandled, detail: PrivacyToken("hudLauncherOpen"))
                self.hudLauncher.open()
                await self.resumeListeningOrReturnToWakeWord()
                return true
            },
            // Plan MG §7: "show that again" brings the last answer back to the lens, on the page
            // the wearer was reading — after the glasses' Back gesture, Close or its lifetime. With
            // a page view up over that answer, the words close the view back to it. With no answer
            // to bring back, or a lens that cannot take it, the words go on as a request.
            VoiceCommandHandler(label: "hud-answer-reopen") { [weak self] text in
                guard let self, HUDReopenCommand.matches(text) else { return false }
                if self.lensPage.isViewOnLens, self.glassesDisplay.holdsAnswerCardUnderPage {
                    self.lensPage.close()
                } else {
                    guard self.hudAnswerCard.reopen() else { return false }
                }
                PrivacyLog.app(.voiceCommandHandled, detail: PrivacyToken("hudAnswerReopen"))
                await self.resumeListeningOrReturnToWakeWord()
                return true
            },
            // Plan MG §2: while an answer is on the lens, "earlier" / "previous answer" opens the
            // answer before the one at the top, "latest" goes back to the newest. With nothing to
            // do, the words go on as a request. ("Say that again" is taken below, after the quiet
            // turn's own replay has had its chance.)
            VoiceCommandHandler(label: "hud-answer-reading") { [weak self] text in
                guard let self, let command = HUDReadingCommand.parse(text), command != .sayAgain,
                      self.hudAnswerCard.handleReadingCommand(command) else { return false }
                PrivacyLog.app(.voiceCommandHandled, detail: PrivacyToken("hudAnswerReading"))
                await self.resumeListeningOrReturnToWakeWord()
                return true
            },
            // Notification digest (Plan BZ): "what's new" / "catch me up" pulls up the glance.
            // Global — works with or without a task card; strict whole-phrase match only.
            VoiceCommandHandler(label: "digest-briefing") { [weak self] text in
                guard let self, HUDVoiceCommand.parse(text) == .briefing else { return false }
                // Plan KT §6.2: with cards ready and a lens to show them, the same words open the
                // card stack; with none, the digest as before.
                if self.glassesDisplay.answerSurface == .display, self.glassesDisplay.displayAvailability == .ours,
                   self.hudRouter.openCards() {
                    PrivacyLog.app(.voiceCommandHandled, detail: PrivacyToken("preparedCards"))
                    await self.resumeListeningOrReturnToWakeWord()
                    return true
                }
                // Plan KT §6.5: no lens to show them (no display, another app has it, or it is off):
                // the cards are read aloud, one at a time.
                if await self.preparedCardSpeech.readStack() {
                    PrivacyLog.app(.voiceCommandHandled, detail: PrivacyToken("preparedCardsSpoken"))
                    await self.resumeListeningOrReturnToWakeWord()
                    return true
                }
                guard Config.digestEnabled else { return false }
                PrivacyLog.app(.voiceCommandHandled, detail: PrivacyToken("digestBriefing"))
                await self.notificationDigest.presentGlance()
                await self.resumeListeningOrReturnToWakeWord()
                return true
            },
            // Plan LA decision 7: "what was that?" in the 30 seconds after a quiet turn says the
            // reply that was not spoken — the stored text, no model call. Before the bystander
            // filter, which would read a bare "say it" as filler.
            VoiceCommandHandler(label: "quiet-replay") { [weak self] text in
                guard let self, let reply = self.quietReplayReply(for: text) else { return false }
                PrivacyLog.app(.quietTurnReplayed, characters: reply.count)
                self.quietReplay.close()
                self.startStopListener()
                let outcome = await self.speechService.speakReporting(reply, source: .reply)
                self.stopStopListener()
                self.noteReplySpoken(.reported(outcome))
                await self.resumeListeningOrReturnToWakeWord()
                return true
            },
            // Plan MG §2: "say that again" with the reading view on the lens says its top answer
            // again — after the quiet turn's replay, which owns those words for its 30 seconds.
            VoiceCommandHandler(label: "hud-answer-say-again") { [weak self] text in
                guard let self, HUDReadingCommand.parse(text) == .sayAgain, self.hudAnswerCard.showsReadingView,
                      self.hudAnswerCard.handleReadingCommand(.sayAgain) else { return false }
                PrivacyLog.app(.voiceCommandHandled, detail: PrivacyToken("hudAnswerSayAgain"))
                await self.resumeListeningOrReturnToWakeWord()
                return true
            },
            // Intent classification — filter bystander/filler speech.
            VoiceCommandHandler(label: "intent-ignore") { [weak self] text in
                guard let self, self.intentClassifier.isEnabled,
                      !self.isPhotoCommand(text), !self.isStopCommand(text), !self.isGoodbyeCommand(text),
                      !self.isSleepCommand(text)
                else { return false }
                guard await self.intentClassifier.classify(transcript: text) == .ignore else { return false }
                PrivacyLog.app(.intentIgnored)
                await self.resumeListeningOrReturnToWakeWord()
                return true
            },
        ]
    }

    /// End the conversation with a spoken goodbye: "goodbye", and "go to sleep" in Push-to-Talk.
    func endConversationWithGoodbye() async {
        speechService.stopSpeaking()
        inConversation = false
        lastResponse = String(localized: "Goodbye!")
        await speechService.speak(String(localized: "Goodbye!"), source: .acknowledgement)
        await returnToWakeWord()
    }

    /// The post-store voice-command chain (Plan BG P2): stop, sleep, goodbye, and photo. These run after
    /// the user's turn is persisted to the conversation store and after persona detection, so the
    /// photo handler prompts the LLM with the persona-stripped `query` while command matching uses
    /// the raw transcript. Same first-consumer-wins contract as `preLLMHandlers`.
    /// `talksAboutView`: Plan OD, a "talk about what I see" turn. The photo handler takes it
    /// whatever was said, from the glasses camera only, with the wearer's words as the prompt.
    private func postStoreHandlers(query: String, threadId: String?, admissionID: UUID,
                                   talksAboutView: Bool = false) -> [VoiceCommandHandler] {
        [
            // "stop" — interrupt TTS, stay in conversation
            VoiceCommandHandler(label: "stop") { [weak self] text in
                guard let self, self.isStopCommand(text) else { return false }
                PrivacyLog.app(.voiceCommandHandled, detail: PrivacyToken("stop"))
                self.speechService.stopSpeaking()
                await self.resumeListeningOrReturnToWakeWord()
                return true
            },
            // "go to sleep" — end the conversation and ignore the wake phrase until "wake up"
            VoiceCommandHandler(label: "sleep") { [weak self] text in
                guard let self, self.isSleepCommand(text) else { return false }
                PrivacyLog.app(.voiceCommandHandled, detail: PrivacyToken("sleep"))
                await self.putAssistantToSleep(.voice)
                return true
            },
            // "goodbye" — end conversation, back to wake word
            VoiceCommandHandler(label: "goodbye") { [weak self] text in
                guard let self, self.isGoodbyeCommand(text) else { return false }
                PrivacyLog.app(.voiceCommandHandled, detail: PrivacyToken("goodbye"))
                await self.endConversationWithGoodbye()
                return true
            },
            // "take a picture" — capture photo from glasses camera, describe via the vision LLM
            VoiceCommandHandler(label: "photo") { [weak self] text in
                guard let self, talksAboutView || self.isPhotoCommand(text) else { return false }
                PrivacyLog.app(.voiceCommandHandled, detail: PrivacyToken(talksAboutView ? "talkAboutView" : "photo"))
                self.isProcessing = true
                guard self.spokenTurnGate.ownsRouting(admissionID) else { return true }
                // Start capture immediately — play the shutter tone, no spoken "taking a picture".
                // Plan OD decision 5: a "talk about what I see" turn adds no tone; the thinking
                // sound says the question went.
                if !talksAboutView { self.speechService.playShutterTone() }
                // "Take a photo and save it" and nothing more: no model is asked.
                let saveOnly = !talksAboutView && self.voiceCommandParser.isPhotoToSave(query)
                // Plan HP P2 item 10: the first answer of the launch is preceded by "Connecting to
                // Avenkin AI." It plays while the camera works and the reply waits for it
                // (`waitForAnnouncement`): said first, the longer introduction held the shutter for
                // seven seconds. A photo that is only saved uses no AI, so it leaves the line unsaid.
                if !saveOnly { self.announceConversationCueIfDue() }
                if !self.turnAnnouncement.isPending { self.speechService.startThinkingSound() }
                // Plan OD: the wearer's own words are the prompt either way; this says whether the
                // still went with them.
                let prompt = talksAboutView ? TalkAboutViewTurn.prompt(for: query) : query
                var stillTaken = true
                // Plan PI: "take a landscape photo". Otherwise the Photo Shape setting decides.
                let landscapeAsked = !talksAboutView && self.voiceCommandParser.isLandscapePhoto(text)
                var savedAsLandscape = false

                // The conversation this answer will belong to. A reset advances the generation,
                // so an answer that arrives after one is stale and must reach neither the
                // transcript nor the speaker.
                let turnGeneration = self.conversationReset.currentGeneration
                // Which half failed decides what is spoken (see `capturePhotoAndSend`).
                var photoCaptured = false
                var devicePhoto: Data?
                var photoFilingLine: String?
                var savedReply: String?
                var devicePhotoFiled = false
                let photoTurnWasPrivate = PrivateConversationGate.skips(.photoTurnToLibrary)
                self.didNarrateModelSwitchThisTurn = false

                self.turnBackgroundTime.turnBegan(appInBackground: UIApplication.shared.applicationState == .background)
                self.currentLLMTask = Task { [self] in
                    await ConversationTurnRunner.run(.init(
                        send: {
                            let grabStartedAt = Date()
                            let photoData: Data?
                            if talksAboutView {
                                // The glasses camera or nothing, as for every tap photo.
                                photoData = try await self.talkAboutViewStill()
                            } else if saveOnly, self.cameraService.hasPhotoLink {
                                let taken = try await PhotoShapeScope.$asked.withValue(landscapeAsked ? .landscape : nil) {
                                    try await self.cameraService.captureAndSavePhoto()
                                }
                                photoData = taken.photo.original
                                if FieldSessionService.shared.activeSession != nil {
                                    let result = self.jobPhotoEvidence.attach(imageData: taken.photo.original, origin: .photoLog)
                                    photoFilingLine = result.problem ?? String(localized: "The photo is on the job.")
                                }
                                savedReply = SavedPhotoReply.reply(for: taken.save, jobLine: photoFilingLine)
                            } else if self.cameraService.hasPhotoLink {
                                // Plan OX: "take a picture" is the wearer's own photo, so it may be full size.
                                let photo = try await WearersPhotoScope.$isActive.withValue(true) {
                                    try await PhotoShapeScope.$asked.withValue(landscapeAsked ? .landscape : nil) {
                                        try await self.cameraService.captureShapedPhoto()
                                    }
                                }
                                // Avenkin looks at the whole photo, whatever shape is saved.
                                photoData = photo.original
                                savedAsLandscape = landscapeAsked && photo.landscape != nil
                            } else {
                                let sessions = FieldSessionService.shared
                                let jobID = sessions.activeSession?.id
                                let outcome = await self.phonePhotos.preCapture(hint: PhoneCapturePolicy.framingHint(
                                    forTool: jobID == nil ? nil : "photo_log"))
                                try Task.checkCancellation()
                                if outcome == .cancelled { throw CancellationError() }
                                guard let captured = outcome.photo else { throw PhonePhotoError(outcome: outcome) }
                                devicePhoto = captured
                                photoData = captured
                                PrivacyLog.camera(.phone, .photoCaptured, bytes: captured.count)
                                if let jobID, sessions.activeSession?.id == jobID {
                                    let result = self.jobPhotoEvidence.attach(imageData: captured, origin: .photoLog)
                                    photoFilingLine = result.problem ?? String(localized: "The photo is on the job.")
                                }
                                if saveOnly {
                                    devicePhotoFiled = true
                                    let save = await self.cameraService.savePhotoReporting(ShapedPhoto(original: captured))
                                    savedReply = SavedPhotoReply.reply(for: save, jobLine: photoFilingLine)
                                }
                            }
                            TurnRecorder.addFrameGrabTime(since: grabStartedAt)
                            try Task.checkCancellation()
                            // Restore audio for wake word after camera capture (camera reconfigures for Bluetooth)
                            self.cameraService.restoreAudioForWakeWord()
                            if let savedReply { return savedReply }
                            if let photoData {
                                photoCaptured = true
                                // Plan PF. Not a photo framed on the phone's own screen: the wearer
                                // saw that one, and it may already be on the job.
                                if devicePhoto == nil { try PictureCheck.requireSomethingToSee(photoData) }
                                self.stageAnswerPicture(photoData)   // Plan LC §5
                            } else {
                                // Plan OD: no still, so the question goes alone and the reply says so.
                                // The camera half is over: a failure from here on is the model's.
                                stillTaken = false
                                photoCaptured = true
                            }

                            return try await PhotoLogTool.$existingVoicePhoto.withValue(photoFilingLine) {
                                try await self.llmService.sendMessageCascading(
                                    PhotoShapePolicy.prompt(prompt == TalkAboutViewTurn.describePrompt
                                                                ? ReplyLanguagePolicy.photoRequest(prompt) : prompt,
                                                            savedAsLandscape: savedAsLandscape),
                                    locationContext: self.locationService.locationContext,
                                    imageData: photoData,
                                    memoryContext: self.memoryContextForPrompt(query: prompt),
                                    onModelSwitch: { [weak self] from, to, failure, error in
                                        await self?.narrateModelSwitch(from: from, to: to, failure: failure, error: error)
                                    }
                                )
                            }
                        },
                        postProcess: { rawResponse in
                            // The app's own words, not a model's: nothing to screen or remember.
                            if savedReply != nil {
                                return devicePhoto == nil && GlassesSupportPolicy.isSupported
                                    && self.cameraService.lastCaptureSource == .phone
                                    ? "From the phone camera — the glasses weren't available. " + rawResponse : rawResponse
                            }
                            var response = Config.userMemoryEnabled ? self.userMemory.parseAndExecuteCommands(in: rawResponse, userUtterance: query, threadID: self.conversationStore.activeThreadId, readUntrustedOutput: self.llmService.turnToolLedger.readUntrustedOutput) : rawResponse
                            // Plan NN §5: the model's own words, before the app's notices are added.
                            response = self.screenDirectReply(response, question: query, noManualOnly: true)
                            // Phone-camera captures must announce themselves (see captureAndAnalyzePhoto).
                            if devicePhoto != nil {
                                let notice = String(localized: "Photo taken with this device's camera.")
                                response = [notice, photoFilingLine, response].compactMap { $0 }.joined(separator: " ")
                            } else if stillTaken, GlassesSupportPolicy.isSupported,
                                      self.cameraService.lastCaptureSource == .phone {
                                response = "From the phone camera — the glasses weren't available. " + response
                            }
                            // Plan OD: an answer given without the picture the wearer asked about says so.
                            response = TalkAboutViewTurn.reply(response, stillTaken: stillTaken)
                            // Plan NA §4: a photo answer is a Direct reply too.
                            return self.screenDirectReply(response, question: query, noManualOnly: false)
                        },
                        accept: { response in
                            guard self.conversationReset.isCurrent(turnGeneration) else {
                                PrivacyLog.app(.utteranceStaleDropped, detail: PrivacyToken("conversationReset"))
                                return
                            }
                            self.lastResponse = response
                            if self.persistsConversation {
                                self.conversationStore.appendMessage(role: "assistant", content: response,
                                                                     toThread: threadId)
                            } else {
                                self.notePrivateTurn(role: "assistant", content: response)
                            }

                            // If an audio or video recording is active, inject the description
                            // into the caption history so the meeting assistant has visual context.
                            if savedReply == nil, self.audioRecorder.isRecording || self.videoRecorder.isRecording {
                                self.ambientCaptions.insertVisualNote(response)
                            }
                        },
                        speak: { response in
                            guard self.conversationReset.isCurrent(turnGeneration) else { return }
                            // Start wake word listener during TTS so user can say "stop"
                            self.startStopListener()
                            let outcome = await self.speechService.speakReporting(response, source: .reply)
                            self.stopStopListener()
                            self.noteReplySpoken(.reported(outcome))
                        },
                        onCancelled: {
                            PrivacyLog.app(.turnCancelled, detail: PrivacyToken("photo"))
                        },
                        onError: { error in
                            self.cameraService.restoreAudioForWakeWord()
                            // Speak a human sentence; raw error internals (DecodingError
                            // paths, model module trees) go to the log only — live-traced:
                            // TTS once read out "keyNotFound(path: [language_model…".
                            // Filed here rather than in `finish`, so the line can say it is saved.
                            if let devicePhoto, !devicePhotoFiled {
                                devicePhotoFiled = true
                                self.cameraService.fileCaptureToLibrary(devicePhoto, fromPrivateTurn: photoTurnWasPrivate)
                            }
                            let photoSaved = photoCaptured ? await self.cameraService.lastPhotoIsSaved() : false
                            let line = (error as? PhonePhotoError)?.outcome.userNotice ?? SpokenErrorPolicy.photoFailureLine(
                                for: error, photoCaptured: photoCaptured,
                                narrateModelFailures: Config.narrateModelSwitchesEnabled,
                                gap: self.llmService.credentialGap(behind: error),
                                perMinute: self.llmService.perMinuteNotice(behind: error),
                                photoSaved: photoSaved)
                            if photoCaptured {
                                self.lastResponse = String(localized: "Photo analysis failed: \(error.localizedDescription)")
                            } else {
                                PrivacyLog.camera(error is PhonePhotoError ? .phone : .glasses,
                                                  .captureRejected, error: SafeErrorSummary(error))
                                self.lastResponse = String(localized: "Photo failed: \(error.localizedDescription)")
                            }
                            if let line { await self.speechService.speak(line, source: .errorLine) }
                        },
                        finish: {
                            self.hudAnswerCard.dropStagedPicture()   // Plan LC §5
                            self.isProcessing = false
                            self.speechService.stopThinkingSound()
                            self.turnBackgroundTime.turnEnded()
                            await self.resumeListeningOrReturnToWakeWord(ensureEngine: true)
                            // Ask for Photos access after this turn's camera and model have finished.
                            if let devicePhoto, !devicePhotoFiled {
                                self.cameraService.fileCaptureToLibrary(devicePhoto, fromPrivateTurn: photoTurnWasPrivate)
                            }
                        },
                        waitForAnnouncement: { await self.turnAnnouncement.waitUntilSpoken() },
                        utterance: query
                    ))
                }
                return true
            },
        ]
    }

    /// Plan OD: the still for a "talk about what I see" turn, from the glasses camera only (no
    /// phone fallback, as for every tap photo), through the same `capturePhoto` path as a spoken
    /// "take a picture". Nil when the glasses are not connected or would not take it: the question
    /// then goes without it. A cancellation still ends the turn.
    func talkAboutViewStill() async throws -> Data? {
        guard cameraService.hasPhotoLink else {
            PrivacyLog.camera(.glasses, .captureRejected, detail: PrivacyToken("talkAboutViewNoLink"))
            return nil
        }
        do {
            return try await cameraService.capturePhoto(allowPhoneFallback: false)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            try Task.checkCancellation()
            PrivacyLog.camera(.glasses, .captureRejected, error: SafeErrorSummary(error))
            return nil
        }
    }

    /// Reuse an already-available live frame for vision-capable models without trying to
    /// start the camera. This avoids re-triggering fragile Meta camera permission flows.
    ///
    /// Plan JP: `scope` and `requiresVisionModel` let a Hermes API turn reuse the same decision
    /// under its own privacy scope, without the selected-model gate (Hermes decides vision itself).
    private func currentVisionFrameDataIfAvailable(scope: PrivacyFilterScope = .directModelTurn,
                                                   requiresVisionModel: Bool = true) -> Data? {
        if requiresVisionModel, !Config.hasVisionCapableModel { return nil }
        // Frame pinning (Plan CE): a held pin IS the referent — multi-turn "and the label? and
        // the connector?" interrogates the same scene, whether or not the camera still streams.
        if Config.framePinEnabled, let pinned = framePin.pinnedFrame,
           let pinnedData = pinned.jpegData(compressionQuality: Config.geminiLiveVideoJPEGQuality),
           !LLMImagePreparer.isDegenerate(pinnedData) {
            return pinnedData
        }
        // FD P0: `isStreaming` said a stream object existed, which a paused or stalled stream
        // also satisfies — so a vision turn could be answered from the last picture of the
        // previous room. What this needs is a current view, and the absence of one is a text-only
        // turn rather than a confident wrong answer.
        guard cameraService.readinessNow.hasFreshVisualEvidence,
              let frame = cameraService.latestFrame else { return nil }
        let outbound = privacyFilter.filtered(frame, for: scope)   // CO Item 0
        guard let data = outbound.jpegData(compressionQuality: Config.geminiLiveVideoJPEGQuality),
              !LLMImagePreparer.isDegenerate(data) else { return nil }
        return data
    }

    // MARK: - Frame Pinning (Plan CE)

    /// Pin the current camera frame: the model receives nothing newer until release. The exact
    /// pinned frame is pushed to the live session immediately (sharp-inject, bypassing the
    /// throttler), so the model's referent is the on-screen frame, not whatever the throttler
    /// last sampled. Returns false when there's nothing to pin.
    @discardableResult
    func pinCurrentFrame() -> Bool {
        // A pin freezes what the model may see for the rest of the conversation, so pinning a
        // picture that is already stale would make one moment's staleness permanent.
        guard Config.framePinEnabled, cameraService.readinessNow.hasFreshVisualEvidence,
              let frame = cameraService.latestFrame,
              let pinned = privacyFilter.filteredOrUnavailable(frame, for: .pinnedFrame) else { return false }
        // CO Item 0: filter once, here. Every downstream use of a pin — the immediate sharp-inject,
        // the heartbeat resends, the Direct-mode reuse, the pinned card on screen, a CN agent
        // attachment — then carries the same blurred pixels without repeating the Vision pass.
        framePin.pin(frame: pinned)
        framePinGate.reset()
        injectPinnedFrame()
        framePinGate.notePinnedPushed(now: Date().timeIntervalSinceReferenceDate)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        glassesDisplay.flash(String(localized: "📌 Pinned"))
        PrivacyLog.camera(.glasses, .framePinned,
                          width: Int(frame.size.width), height: Int(frame.size.height))
        return true
    }

    /// Release a held pin for `trigger` (policy-gated; a no-op when nothing is pinned). The
    /// per-session frame gates reset so the first live frame after release goes through as a
    /// keyframe rather than being deduped against the pin.
    func releaseFramePin(trigger: FramePinReleaseTrigger) {
        guard FramePinReleasePolicy.shouldRelease(on: trigger), framePin.unpin() else { return }
        framePinGate.reset()
        geminiLiveSession.resetFrameGateAfterPin()
        openAIRealtimeSession.resetFrameGateAfterPin()
        if trigger == .explicitUnpin {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            glassesDisplay.flash(String(localized: "Pin released"))
        }
        PrivacyLog.camera(.glasses, .framePinReleased,
                          detail: PrivacyToken.caseName(of: trigger))
    }

    /// Sharp-inject the pinned frame into the active live session (no-op outside live modes —
    /// Direct mode reads the pin at photo time instead).
    private func injectPinnedFrame() {
        guard let frame = framePin.pinnedFrame,
              let jpeg = frame.jpegData(compressionQuality: 0.8) else { return }
        activeLiveInjector?.injectSharpImage(jpegData: jpeg)
    }

    // MARK: - Smart Camera Activation

    /// Timestamp of the last smart camera activation (for cooldown window).
    private var lastSmartCameraActivation: Date?

    /// Smart camera's claim on the glasses stream, handed back once the follow-up window passes.
    /// A hold left behind by a stream someone else stopped (the glasses went away, the wearer's
    /// Stop) is given back before a new one is taken, or the claim would block the restart.
    private lazy var smartCameraHold = SmartCameraStreamHold(
        claim: { [weak self] in
            guard let camera = self?.cameraService else { return }
            if camera.holdsStreamClaim(.smartCamera), !camera.isStreaming {
                await camera.releaseStream(for: .smartCamera)
            }
            try await camera.claimStream(for: .smartCamera)
        },
        release: { [weak self] in
            await self?.cameraService.releaseStream(for: .smartCamera)
        })

    /// Re-arm smart camera's release after a use of the stream it holds (no-op when it holds none).
    private func keepSmartCameraStream() {
        smartCameraHold.keep(for: SmartCameraStreamHold.releaseDelay(
            cameraBehavior: Config.activePresetCameraBehavior,
            cooldown: Config.smartCameraCooldown))
    }

    /// Decide routing before an automatic capture suspends the turn. Every path that may
    /// attach a camera image must keep the model shown in the picker.
    private func expectsCameraImage(for query: String) -> Bool {
        guard Config.hasVisionCapableModel else { return false }
        let context = smartCameraContext
        // Plan JW P0: "show me the table" with cited pages to show is `show_source`'s turn, and a
        // fault code to look up in the manuals is the manuals' turn.
        if SmartCameraPolicy.isManualTurn(query, context: context) || readsSafetyNotes(for: query) { return false }
        if cameraService.readinessNow.hasFreshVisualEvidence { return true }
        let behavior = Config.activePresetCameraBehavior
        if behavior == "always" { return true }
        guard Config.smartCameraEnabled || behavior == "smart" else { return false }
        if let activation = lastSmartCameraActivation,
           Date().timeIntervalSince(activation) < Config.smartCameraCooldown { return true }
        return SmartCameraPolicy.intent(for: query, context: context) == .vision
    }

    /// What smart camera knows about a turn beyond its words (Plan JW P0): whether the last answer
    /// cited manual pages `show_source` can open — in the active Field Assist session, or in the
    /// personal library's scope, which is where `ShowSourceCenter` keeps them — and whether a manual
    /// page sheet is open on the phone now (Plan JW P1a), and whether there are manuals to look a
    /// fault code up in (a Field Assist vault or the personal library). Read by `look_closely` and
    /// `vision_assess` too, so the camera tools and smart camera decide alike.
    var smartCameraContext: SmartCameraPolicy.Context {
        var context = SmartCameraPolicy.Context(manualPageOnScreen: manualFigureRequest != nil)
        context.manualsToSearch = (Config.fieldAssistActive && FieldSessionService.shared.activeVault != nil)
            || (PersonalManualLibrary.permitted && !PersonalManualLibrary.shared.manuals.isEmpty)
        let memory = ShowSourceCenter.shared.memory
        guard !memory.citations.isEmpty, let scope = memory.sessionId else { return context }
        let session = FieldSessionService.shared
        let inSession = Config.fieldAssistActive && session.activeSession?.id == scope
        context.citedManualPagesOpen = inSession || PersonalManualLibrary.shared.sourceScope == scope
        return context
    }

    /// Determine image data for a query using smart camera logic:
    /// 1. If camera is already streaming, reuse the latest frame (existing behavior).
    /// 2. If smart camera is enabled and query is vision-related, activate camera and capture.
    /// 3. If preset has "always" camera behavior, keep camera on.
    /// 4. Otherwise, no image.
    ///
    /// Plan JP: a Hermes API turn asks the same question with `scope: .agentAttachment` and
    /// `requiresVisionModel: false` — the frame goes to a remote agent, and whether it can see is
    /// Hermes's business, not the selected cloud model's.
    private func smartCameraImageData(for query: String,
                                      scope: PrivacyFilterScope = .directModelTurn,
                                      requiresVisionModel: Bool = true) async -> Data? {
        if requiresVisionModel, !Config.hasVisionCapableModel { return nil }

        // Plan JW P0: a turn asking to see the cited pages takes no frame of any kind — not the
        // live one, not a capture, not the cooldown's follow-up. Nor does a fault code to look up
        // in the manuals there are to search.
        let context = smartCameraContext
        if SmartCameraPolicy.isManualTurn(query, context: context) || readsSafetyNotes(for: query) { return nil }

        // Already have a live frame? Use it (cheapest path).
        if let existing = currentVisionFrameDataIfAvailable(scope: scope,
                                                            requiresVisionModel: requiresVisionModel) {
            lastSmartCameraActivation = Date()
            keepSmartCameraStream()
            return existing
        }

        // Check camera behavior from active preset
        let cameraBehavior = Config.activePresetCameraBehavior

        // "always" mode: try to keep camera on and capture
        if cameraBehavior == "always" {
            return await smartCameraCapture(reason: "always-on mode", scope: scope)
        }

        // Smart camera detection
        guard Config.smartCameraEnabled || cameraBehavior == "smart" else { return nil }

        // Within cooldown window from last vision query? Auto-activate for follow-ups.
        if let lastActivation = lastSmartCameraActivation,
           Date().timeIntervalSince(lastActivation) < Config.smartCameraCooldown {
            return await smartCameraCapture(reason: "cooldown follow-up", scope: scope)
        }

        // Classify the query
        let intent = SmartCameraPolicy.intent(for: query, context: context)
        guard intent == .vision else {
            return nil
        }

        lastSmartCameraActivation = Date()
        return await smartCameraCapture(reason: "vision query detected", scope: scope)
    }

    #if !AVENKIN_PHONE_ONLY
    /// The wearer chose a glasses family (Plan OC), in onboarding or in the glasses settings. The
    /// answer is stored at once. The camera is handed to that family now when it is idle and the
    /// gate allows, so glasses chosen in onboarding work without reopening the app; otherwise it
    /// follows at the next launch, and the screens say so (`cameraWaitsForRelaunch`).
    func chooseGlassesFamily(_ family: GlassesFamily) {
        let leavingRokid = GlassesFamily.chosen == .rokid && family != .rokid
        let leavingEven = GlassesFamily.chosen == .even && family != .even
        let leavingEyevue = GlassesFamily.chosen == .eyevue && family != .eyevue
        GlassesFamily.choose(family)
        if leavingEyevue { EyevueGlassesSession.shared.disconnect() }
        if leavingRokid && Config.glassesDisplayChoice != .rokidRV101 {
            RokidSession.shared.disconnect()
        }
        if leavingEven && Config.glassesDisplayChoice != .evenG2 {
            EvenSession.shared.disconnect()
        }
        Task { @MainActor [weak self] in
            guard let self,
                  GlassesFamily.cameraBuiltFor != family,
                  GlassesFamilyGate.cameraFollowsNow(to: family, metaSetupSkipped: self.metaSetupSkippedThisRun,
                                                     cameraIdle: self.cameraService.isIdle) else { return }
            // Re-read at the swap: a second choice may have landed while this one waited.
            let swapped = await self.cameraService.replaceBackendIfIdle { GlassesBackendFactory.camera() }
            if swapped { self.objectWillChange.send() }
        }
    }
    #endif

    /// Attempt to activate the camera and capture a frame for smart camera.
    /// Returns nil on failure (doesn't crash the flow — text-only fallback).
    private func smartCameraCapture(reason: String,
                                    scope: PrivacyFilterScope = .directModelTurn) async -> Data? {
        PrivacyLog.camera(.glasses, .captureRequested)
        // Whatever this capture comes to, a stream smart camera holds is given back once the
        // follow-up window has passed with no further use.
        defer { keepSmartCameraStream() }

        // If camera is already streaming, just grab the frame — but never a degenerate
        // placeholder (don't restart a running stream over a bad frame; just send no image).
        //
        // W04.1: this grab used to read `latestFrame` and JPEG it straight into the turn, which
        // made "smart camera" the one Direct-mode vision path the bystander blur never saw —
        // `currentVisionFrameDataIfAvailable` three functions up had been filtered since CO Item 0.
        // Same scope, same chokepoint, now genuinely the same treatment.
        // FD P0: the gate is fresh evidence, not the existence of a stream. The accessor enforces
        // the same rule underneath, so the check here is about not paying for a filter pass on a
        // picture that is going to be refused anyway.
        if cameraService.readinessNow.hasFreshVisualEvidence {
            let still = await cameraService.filteredStill(for: scope)
            if let data = still.jpegData(compressionQuality: Config.geminiLiveVideoJPEGQuality) {
                guard !LLMImagePreparer.isDegenerate(data) else { return nil }
                return data
            }
            // A picture that could not be prepared for privacy reasons is the end of the road; one
            // that was merely absent or stale still has the capture path below.
            if still.unavailableReason?.mayFallBackToCapture != true { return nil }
        }

        // Plan OC: glasses that take photos and stream nothing have no frame to wait for and are
        // not on Meta's link. Reachable ones are asked for one photo, through the same chokepoint;
        // `activeCapabilities` is nil for a pair that is away, so this never reaches for the phone.
        let reachable = cameraService.activeCapabilities
        if SmartCameraPolicy.captureRoute(liveFrames: reachable?.liveFrames,
                                          stillCapture: reachable?.stillCapture) == .photo {
            let grabStartedAt = Date()
            defer { TurnRecorder.addFrameGrabTime(since: grabStartedAt) }
            let captured = await cameraService.filteredStill(for: scope, source: .photoOnly)
            guard cameraService.lastCaptureSource == .glasses,
                  let photoData = captured.jpegData(compressionQuality: Config.geminiLiveVideoJPEGQuality),
                  !LLMImagePreparer.isDegenerate(photoData) else {
                PrivacyLog.camera(.glasses, .captureRejected,
                                  detail: PrivacyToken(captured.unavailableReason?.rawValue ?? "noStill"))
                return nil
            }
            PrivacyLog.camera(.glasses, .photoCaptured)
            return photoData
        }

        // Plan JW P0: with the glasses link down a glasses capture cannot succeed, and trying ran
        // the three-attempt permission check (about eight seconds) before the model was called. No
        // picture, at once — and never the phone camera in its place for a capture nobody framed.
        guard SmartCameraPolicy.mayStartGlassesCapture(linkUp: cameraService.isGlassesLinkUp()) else {
            PrivacyLog.camera(.glasses, .unavailable)
            return nil
        }

        // Plan CU P1: the grab sits between commit and first token, so a vision turn's raw TTFT
        // contains it — uncorrected, the Bluetooth stream's wait reads as model latency. Timed from
        // here rather than from the top of the function: the already-streaming path above returns a
        // frame we already had, and charging that to the model would be just as wrong in reverse.
        let grabStartedAt = Date()
        defer { TurnRecorder.addFrameGrabTime(since: grabStartedAt) }

        // Try to start streaming and capture. The app begins this start, not the wearer: with the
        // camera permission missing it fails with the notice instead of leaving for Meta AI
        // mid-turn (`CameraPermissionRequestPolicy`).
        do {
            // Claimed, not started outright: a bare start was never stopped, and one vision
            // question left the glasses camera streaming until they disconnected.
            try await CameraPermissionRequestPolicy.startedByApp {
                try await self.smartCameraHold.take()
            }
            // Brief wait for first frame
            try await Task.sleep(nanoseconds: 500_000_000)
            if let data = await cameraService.filteredStill(for: scope)
                .jpegData(compressionQuality: Config.geminiLiveVideoJPEGQuality),
               !LLMImagePreparer.isDegenerate(data) {
                PrivacyLog.camera(.glasses, .frameReceived)
                return data
            }
            // Try photo capture as fallback — through the same chokepoint, because it is the same
            // model turn. An unfilterable photo is no photo.
            let captured = await cameraService.filteredStill(for: scope,
                                                             source: .photoOnly)
            guard let photoData = captured
                .jpegData(compressionQuality: Config.geminiLiveVideoJPEGQuality) else {
                PrivacyLog.camera(.glasses, .captureRejected,
                                  detail: PrivacyToken(captured.unavailableReason?.rawValue ?? "noStill"))
                return nil
            }
            cameraService.restoreAudioForWakeWord()
            PrivacyLog.camera(.glasses, .photoCaptured)
            return photoData
        } catch {
            PrivacyLog.camera(.glasses, .captureRejected, error: SafeErrorSummary(error))
            return nil
        }
    }

    /// BK P2c — speak a one-line "switching model" notice on the FIRST fallback hop of a turn.
    /// Only wired into the interactive voice/typed send paths (notification triage / scheduled runs
    /// don't cascade), so this is inherently interactive-only per Plan W's presence principle.
    ///
    /// Returns without waiting for playback: the cascade has already picked the next model, and its
    /// request runs while the notice plays. `turnAnnouncement` restarts the thinking sound when the
    /// notice ends (`speak()` stops it), and the turn's reply waits for the notice to finish.
    ///
    /// Plan CU P1 used to bracket the notice with `TurnRecorder.addNonModelTime`, because an awaited
    /// notice sat inside the commit → generationDone span as the app talking, not the model. It no
    /// longer blocks the backend leg — the model is working the whole time it plays — so taking it
    /// out of `modelSeconds` would now under-report the model instead.
    ///
    /// A hop away from a missing or refused sign-in or key (Plan KL P0) names the service instead,
    /// and is said once per process per service: `credentialNoticeLatch` keeps it quiet until that
    /// service's credential state changes. The hop itself is still logged by the cascade.
    @MainActor
    private func narrateModelSwitch(from: ModelConfig?, to: ModelConfig?,
                                    failure: ModelFallbackChain.FailureClass, error: Error?) async {
        guard Config.narrateModelSwitchesEnabled, !didNarrateModelSwitchThisTurn else { return }
        let gap = CredentialGap.classify(error, model: from)
        if let gap, let from {
            let fingerprint = CredentialNoticeLatch.Fingerprint(
                provider: from.llmProvider, hasKey: CredentialGap.hasKey(from),
                keyDigest: from.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).hashValue,
                chatgptConnected: ChatGPTOAuthService.shared.isConnected,
                googleConnected: GoogleOAuthService.shared.isConnected,
                xaiConnected: XAIOAuthService.shared.isConnected)
            guard credentialNoticeLatch.shouldNarrate(gap, fingerprint: fingerprint) else { return }
        }
        didNarrateModelSwitchThisTurn = true
        let phrase = ModelSwitchNarrator.fallbackPhrase(
            from: .init(name: from?.name ?? "the model", isLocal: from?.llmProvider == .local),
            to: .init(name: to?.name ?? "another model", isLocal: to?.llmProvider == .local,
                      isOnDevice: to.map { LLMService.isOnDeviceProvider($0.llmProvider) } ?? false),
            failure: failure, gap: gap,
            perMinute: error.flatMap { PerMinuteNotice.from($0, provider: from?.llmProvider) })
        turnAnnouncement.announce(phrase, source: .switchNotice)
    }

    /// Plan KL P4 — a voice turn's conversation cue (`speakConversationCueIfDue`'s line), started
    /// through `turnAnnouncement` instead of awaited, so the turn is classified and its model
    /// started while the line plays. The photo command does the same, so the camera is not held up
    /// by it. Only the realtime sessions still await `speakConversationCueIfDue`: one must not open
    /// its own audio over the line.
    func announceConversationCueIfDue() {
        AIDisclosureLedger.shared.announceConversationCue(cueEnabled: Config.aiConnectionCueEnabled,
                                                          through: turnAnnouncement)
    }

    /// Plan CG: render an explicit multiple-choice reply as band-selectable HUD buttons.
    /// Selection re-enters the conversation exactly like a spoken utterance would.
    private func presentChoiceButtonsIfDetected(in response: String) {
        guard Config.hudChoiceButtonsEnabled else { return }
        let choices = ChoiceDetector.detect(in: response)
        guard !choices.isEmpty else { return }

        let items = choices.enumerated().map { index, choice in
            HUDItem(id: "choice-\(index)", label: choice.label, action: {})
        }
        glassesDisplay.present(screen: HUDScreen(title: String(localized: "Choose"), items: items)) { [weak self] id in
            guard let self,
                  let index = Int(id.dropFirst("choice-".count)),
                  choices.indices.contains(index) else { return }
            Task { await self.sendTextMessage(choices[index].spokenForm) }
        }
    }

    /// Plan KP P1: the answer card's actions, each through the path the same request takes
    /// without the card.
    ///
    /// - More, Send and a follow-up are the wearer's next turn, through `sendTextMessage` (the
    ///   entry point a typed request and Plan CG's choice buttons use). Send asks the assistant to
    ///   send the answer: it asks who to, and `send_via` is a messaging tool, so its bound approval
    ///   holds the send until the wearer confirms. The press itself sends nothing.
    /// - Repeat says the answer again through the ordinary speech path, not mirrored, so it does
    ///   not rebuild the card.
    /// - Save runs `save_note` through the tool router — and so `ToolAuthorizationPolicy` — as a
    ///   tapped control (`.user`), never by writing the note directly.
    /// Plan KV: the page on the lens. Its pages come from the vault session (or the personal
    /// library), its audit lines go to the trail the figure sheet keeps, its voice words through
    /// the HUD router, its send timings from the display, and the answer card's **Page** opens it.
    private func wireLensPage() {
        lensPage.sourceURL = { FieldSessionService.shared.sourcePDFURL(for: $0) }
        lensPage.audit = { FieldSessionService.shared.logPageOnGlasses($0) }
        hudRouter.pageView = lensPage
        glassesDisplay.onPictureSent = { [weak self] bytes, ms in
            self?.lensPage.notePictureSent(bytes: bytes, milliseconds: ms)
        }
        hudAnswerCard.pageCanOpen = { [weak self] in self?.lensPage.canOpenStaged ?? false }
        hudAnswerCard.openPage = { [weak self] in self?.lensPage.openStaged() }
        // Plan MU §6: the page's table for Rows and the row's words under the whole page, and a
        // pressed row said aloud the way Repeat says an answer.
        lensPage.pageTables = { FieldSessionService.shared.lensPageTables(for: $0) }
        lensPage.speak = { [weak self] text in self?.repeatAnswerCard(text) }
        // Plan MU §0: the fit check's reading is kept per glasses model, and every picture is sent
        // shrunk by its factor.
        LensPictureScale.activeModel = { [weak self] in self?.glassesDisplay.glassesModel }
        lensFitCheck.router = hudRouter
        hudRouter.fitCheck = lensFitCheck
    }

    private func wireAnswerCard() {
        speechService.answerCard = hudAnswerCard
        hudRouter.answerCard = hudAnswerCard
        wireTurnState()
        // Plan KP P2: the Direct prompt asks for follow-ups only while this says something shows them.
        FollowUpPrompt.currentSurface = { [weak display = glassesDisplay] in display?.answerSurface ?? .none }
        hudAnswerCard.submitTurn = { [weak self] text in self?.submitAnswerCardTurn(text) }
        hudAnswerCard.speakAgain = { [weak self] text in self?.repeatAnswerCard(text) }
        // Plan MG §2: the reading view on the Meta Display unless Display & HUD says Pages.
        hudAnswerCard.usesReadingView = { HUDAnswerCard.activeUsesReadingView() }
        // Plan LC §5: the live modes' turns reach the card through one adapter, from the shared
        // coordinator both managers are.
        geminiLiveSession.onAnswerEvent = { [weak self] event in self?.liveAnswerFeed.handle(event) }
        openAIRealtimeSession.onAnswerEvent = { [weak self] event in self?.liveAnswerFeed.handle(event) }
        hudAnswerCard.saveNote = { [weak self] title, content in
            guard let self else { return false }
            let outcome = await self.nativeToolRouter.execute(
                .root(name: "save_note", arguments: ["content": content, "title": title], origin: .user))
            if case .completed = outcome { return true }
            return false
        }
    }

    /// Plan LC §5: the live session a live-mode answer card's presses reach, or nil in Direct mode.
    private var answerCardLiveSession: RealtimeSessionManager? {
        currentMode.isRealtime ? realtimeManager(for: currentMode) : nil
    }

    /// More, Send or a follow-up on the answer card: the wearer's next turn. In Direct mode the
    /// typed-turn path; in a live mode a text turn into the live session, which answers it on the
    /// card in turn (`LiveAnswerCardRouting`).
    private func submitAnswerCardTurn(_ text: String) {
        let live = answerCardLiveSession
        switch LiveAnswerCardRouting.submit(realtimeMode: currentMode.isRealtime,
                                            canInject: live?.canInject ?? false,
                                            textTurns: live?.supportsTextInjection ?? false) {
        case .direct:
            Task { @MainActor in await self.sendTextMessage(text) }
        case .liveTurn:
            liveAnswerFeed.wearerAsked()
            noteLiveSessionActivity()
            live?.injectText(text, completeTurn: true)
        case .liveSpeech, .unavailable:
            glassesDisplay.flash(LiveAnswerCardRouting.unavailableLine, duration: 2)
        }
    }

    /// Repeat on the answer card: the answer again, without mirroring it. In a live mode, through the
    /// session's own voice.
    private func repeatAnswerCard(_ text: String) {
        let live = answerCardLiveSession
        switch LiveAnswerCardRouting.repeatAnswer(realtimeMode: currentMode.isRealtime,
                                                  canInject: live?.canInject ?? false,
                                                  textTurns: live?.supportsTextInjection ?? false,
                                                  suppliedSpeech: live?.supportsSuppliedSpeech ?? false) {
        case .direct:
            Task { @MainActor in
                await self.speechService.speak(text, source: .readAloud, mirrorToHUD: false)
            }
        case .liveSpeech:
            liveAnswerFeed.wearerAsked()
            noteLiveSessionActivity()
            live?.speakSuppliedText(text)
        case .liveTurn:
            liveAnswerFeed.wearerAsked()
            noteLiveSessionActivity()
            live?.injectText(LiveAnswerCardRouting.repeatRequest, completeTurn: true)
        case .unavailable:
            glassesDisplay.flash(LiveAnswerCardRouting.unavailableLine, duration: 2)
        }
    }

    /// Plan LC §5: a turn is sending the model this camera frame, so its answer card's first page
    /// carries a thumbnail of it. Only when the lens would draw it (the HUD on, a display that draws
    /// pictures); decoded and downscaled off the main actor, while the model thinks.
    private func stageAnswerPicture(_ imageData: Data?) {
        guard let imageData, glassesDisplay.wantsAnswerPictures else { return }
        let ticket = hudAnswerCard.expectPicture()
        let capturedAt = Date()
        Task { @MainActor [weak self] in
            let picture = await Task.detached(priority: .userInitiated) {
                HUDAnswerThumbnail.picture(fromImageData: imageData, capturedAt: capturedAt)
            }.value
            self?.hudAnswerCard.stagePicture(picture, ticket: ticket)
        }
    }

    /// Plan LC §4: the Listening and Thinking cards. The recogniser's live transcript feeds the
    /// Listening card (the card ignores it unless a turn the wearer started has its card up); Stop
    /// on Listening is the phone's Tap to stop, and on Thinking the phone's cancel.
    private func wireTurnState() {
        let partials = transcriptionService.$currentTranscription
            .removeDuplicates()
            .sink { [weak self] text in self?.hudTurnState.partial(text) }
        cancellables.append(partials)
        hudTurnState.onStopListening = { [weak self] in self?.endListeningSession() }
        hudTurnState.onCancelTurn = { [weak self] in self?.cancelCurrentResponse(source: .lens) }
        // Plan OJ P2: the wearer's sticker over both cards. As the turn arrow, it stays off a lens
        // that draws no pictures, and off for a while after a slow or failed picture.
        hudTurnState.sticker = { [weak self] mood in
            guard let self, Config.characterOnLensEnabled, self.glassesDisplay.wantsGuidancePictures else { return nil }
            return self.characterOnLens.still(for: mood, fieldAssistOn: Config.fieldAssistActive,
                                              jobOpen: FieldSessionService.shared.activeSession != nil,
                                              medical: Config.hipaaMode)
        }
    }

    /// Plan GE: close a phone turn that needed no model — a deterministic tool answer or the hold
    /// line — in the tier-0 shape: record it (marked as answered on the phone), speak, resume.
    private func finishPhoneTurnWithoutModel(_ reply: String, threadId: String?,
                                             admissionID: UUID, useLocalVoice: Bool = false,
                                             manual: ManualReply? = nil) async {
        lastResponse = reply
        var messageID: String?
        if persistsConversation {
            messageID = conversationStore.appendMessage(role: "assistant", content: reply, answeredOnDevice: true,
                                                        toThread: threadId)
        } else {
            notePrivateTurn(role: "assistant", content: reply)
        }
        // A conversation cue still playing finishes before the answer takes the speaker.
        await turnAnnouncement.waitUntilSpoken()
        guard spokenTurnGate.ownsRouting(admissionID) else { return }
        startStopListener()
        TurnRecorder.handOffToSpeech()
        await sayReply(reply, manual: manual, messageID: messageID, source: .phoneAnswer, onDeviceOnly: useLocalVoice)
        guard spokenTurnGate.ownsRouting(admissionID) else { return }
        stopStopListener()
        isProcessing = false
        TurnRecorder.endTurn()
        await connectivityHandoff.turnEnded()
        guard spokenTurnGate.ownsRouting(admissionID) else { return }
        await resumeListeningOrReturnToWakeWord(ensureEngine: true)
    }

    /// Persist a spoken question, opening a thread if none is active, and return the thread it went
    /// into — the one its reply must be filed in. Nil with conversation history switched off, and in
    /// a private conversation, whose question goes to its transcript instead (Plan LU §3).
    private func recordVoiceQuestion(_ text: String) -> (threadId: String?, messageId: String?) {
        guard persistsConversation else {
            notePrivateTurn(role: "user", content: text)
            return (nil, nil)
        }
        if conversationStore.activeThreadId == nil {
            conversationStore.startThread(mode: currentMode.rawValue, personaId: activePersona?.id)
        }
        let messageId = conversationStore.appendMessage(role: "user", content: text)
        guard let threadId = conversationStore.activeThreadId else { return (nil, nil) }
        timelineQuestion = messageId.map { (threadId, $0) }
        // Named from its first question now rather than when it ends: a voice conversation stays
        // open across turns, and the history list should not show it as untitled meanwhile.
        conversationStore.applyAutoTitleIfNeeded(threadId)
        return (threadId, messageId)
    }

    /// Plan KK P3: the saved question of the turn in flight, named so a request can hold it back
    /// from the timeline's count. Read only while it is still the newest user message of the
    /// active thread, so a value left over from an earlier turn names nothing.
    private var timelineQuestion: (threadId: String, messageId: String)?

    /// Plan KK P3: the active thread as the request builder's timeline block reads it, or nil
    /// with no thread (persistence off, nothing started) or the store locked.
    func timelineRequestThread() -> TimelineRequestBlock.Thread? {
        // Plan LU: a private turn's request carries no stored conversation's timeline.
        guard !privateConversation.isActive, !conversationStore.isLocked, let id = conversationStore.activeThreadId,
              let thread = conversationStore.threads.first(where: { $0.id == id }) else { return nil }
        let messages = TimelineMessage.reduce(thread.messages)
        let newestQuestion = messages.last { $0.role == "user" }?.id
        let answering = timelineQuestion.flatMap { question in
            question.threadId == id && question.messageId == newestQuestion ? question.messageId : nil
        }
        return TimelineRequestBlock.Thread(messages: messages, entries: thread.timeline ?? [],
                                           answeringMessageID: answering)
    }

    /// Plan KK P2: after a reply is accepted, start the conversation timeline's summary pass for
    /// the thread it was filed in. Started, never awaited: the reply is already accepted, and the
    /// pass refuses itself when the conditions are not met. `answeringMessageId` is the saved
    /// question the reply answered, when it was saved; the reading is what this turn's last cloud
    /// request carried, taken now, before another turn can replace it.
    func startTimelinePass(threadId: String?, answeringMessageId: String?) {
        guard let threadId else { return }
        let turn = TimelineSummaryPass.Turn(threadID: threadId, answeringMessageID: answeringMessageId,
                                            reading: llmService.lastTimelineReading)
        let settings = TimelineSummaryPass.Settings(
            enabled: Config.conversationTimelineEnabled, hipaaMode: Config.hipaaMode,
            provider: Config.activeModel?.llmProvider,
            atSpendCap: llmService.timelineSpendCapReached())
        let pass = timelineSummaryPass
        Task { @MainActor in await pass.run(turn, settings: settings) }
        // Plan LQ: a conversation this turn left behind gets its note now the reply is in.
        drainConversationDigests()
    }

    // MARK: - Conversation notes (Plan LQ)

    /// The settings a note's call is decided on, read afresh for every call.
    func conversationDigestSettings() -> ConversationDigestPass.Settings {
        let sessions = FieldSessionService.shared
        var jobThreads = Set(sessions.history.compactMap(\.conversationThreadId))
        if let active = sessions.activeSession?.conversationThreadId { jobThreads.insert(active) }
        if let debrief = guidedJobFlow.debrief?.threadId { jobThreads.insert(debrief) }
        return ConversationDigestPass.Settings(
            orgPinnedOff: PolicyEnvelope.isLocked(.conversationDigestsEnabled),
            enabled: Config.conversationDigestsEnabled, hipaaMode: Config.hipaaMode,
            provider: Config.activeModel?.llmProvider,
            inForeground: UIApplication.shared.applicationState == .active,
            atSpendCap: llmService.timelineSpendCapReached(),
            jobThreadIDs: jobThreads)
    }

    /// A conversation was left. Its note waits for the turn that left it to be answered; with no
    /// turn running (start fresh, an end from the screen), it is written now.
    func noteConversationLeft(_ threadID: String) {
        conversationDigestPass.enqueue(threadID)
        if !isProcessing { drainConversationDigests() }
    }

    func drainConversationDigests() {
        let pass = conversationDigestPass
        guard !pass.pending.isEmpty else { return }
        Task { @MainActor [weak self] in
            await pass.drain { self?.conversationDigestSettings() ?? .refused }
        }
    }

    /// The app is in front: write the notes that were missed, one at a time, under the daily cap.
    func runConversationDigestBacklog() {
        let pass = conversationDigestPass
        Task { @MainActor [weak self] in
            await pass.runBacklog(settings: { self?.conversationDigestSettings() ?? .refused },
                                  ledger: ConversationDigestBacklogLedger())
        }
    }

    /// Plan KR P5: how a Direct turn's reply ended, for `TurnBackgroundTime`. Whether it went
    /// unheard is `TurnBackgroundTime.replyWentUnheard`: a reply the wearer muted or silenced is
    /// not, and a streamed one (no outcome) only when it finished with the app away on the phone's
    /// own speaker or earpiece.
    func noteReplySpoken(_ delivery: TurnBackgroundTime.ReplyDelivery) {
        let away = UIApplication.shared.applicationState == .background
        let worn = TurnBackgroundTime.routePlaysWhileAway(
            AVAudioSession.sharedInstance().currentRoute.outputs.map(\.portType))
        let unheard = TurnBackgroundTime.replyWentUnheard(delivery, appInBackground: away, routePlaysWhileAway: worn)
        turnBackgroundTime.replyFinished(spoken: !unheard, appInBackground: away)
    }

    /// Plan KR P5: the app is in front again; a reply that finished unheard while it was away is
    /// mentioned once.
    func sayReplyWaitingIfAny() {
        guard let notice = turnBackgroundTime.appReturnedToForeground() else { return }
        Task { await speechService.speak(notice, source: .statusNotice) }
    }

    /// Plan LU §2: what a turn's words asked of the private conversation.
    enum PrivatePhraseOutcome: Equatable {
        /// An ordinary turn: carry on with the words as they were.
        case ordinary
        /// The phrase was the whole turn (or a start was refused): it has been answered.
        case handled
        /// Carry on with this question instead — the first private question after a start, or an
        /// ordinary one after an end.
        case continueWith(String)
    }

    /// Plan LU §2 and §8: the start and end phrases, and the private conversation's quiet gap,
    /// read before anything saves the turn. The lines are spoken on the voice path (a start's
    /// alongside the answer, through `turnAnnouncement`) and, when `speak`, on the typed one.
    func routePrivatePhrase(_ words: String, voice: Bool, speak: Bool) async -> PrivatePhraseOutcome {
        // Said before an answer that follows, or alone when nothing does.
        func say(_ line: String, alongside: Bool) async {
            if !voice { lastResponse = line }
            guard speak else { return }
            if voice, alongside {
                turnAnnouncement.announce(line, source: .acknowledgement)
            } else {
                await turnAnnouncement.waitUntilSpoken()
                await speechService.speak(line, source: .acknowledgement)
            }
        }

        // The quiet gap, checked at the turn that comes after it: the wearer is here to hear it.
        var endedLine: String?
        if privateConversation.isActive,
           notePrivateEvent(.turnStarting(quietFor: privateConversation.quietFor), announce: false) != nil {
            endedLine = PrivateConversationLines.ended
        }

        let wakePhrases = [Config.wakePhrase] + Config.allActiveWakePhrases
        guard let match = PrivateStartPhrase.match(words, language: SpeechLocaleResolver.current.identifier,
                                                   wakePhrases: wakePhrases) else {
            if let endedLine { await say(endedLine, alongside: true) }
            return .ordinary
        }

        switch match {
        case .end(let remainder):
            if privateConversation.isActive {
                endPrivate(reason: .endPhrase)
                endedLine = PrivateConversationLines.ended
            }
            // "End private" with nothing open is an ordinary turn.
            guard let endedLine else { return .ordinary }
            switch remainder {
            case .question(let question):
                await say(endedLine, alongside: true)
                return .continueWith(question)
            case .nothingFollowed:
                await say(endedLine, alongside: false)
                return .handled
            }

        case .start(let remainder):
            if let refusal = beginPrivate(entry: .voicePhrase) {
                await say(refusal.reason, alongside: false)
                return .handled
            }
            switch remainder {
            case .question(let question):
                await say(PrivateConversationLines.startedWithQuestion, alongside: true)
                return .continueWith(question)
            case .nothingFollowed:
                await say(PrivateConversationLines.startedAlone, alongside: false)
                return .handled
            }
        }
    }

    func handleTranscription(_ transcript: String) async {
        // The dictation engines correct their own; words that interrupt an answer come straight
        // from the wake listener.
        let transcript = RecognizedBrandName.correctedForWearer(transcript)
        // Plan GE: the wearer is here, and hears what the network does next.
        if !transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            recentConversation.wearerSpoke(at: Date())
        }
        // The electrical trade's spoken sizes, written as printed (Plan KD P0), before anything
        // reads the words — the job question, the commands and the model alike.
        let heard = Config.fieldAssistEnabled
            ? DictationVocabulary.postProcess(transcript, trades: FieldTradeSetting.current.trades) : transcript
        // Shared consent surface, voice half (BN P1): while an approve/deny prompt is pending, a
        // short spoken yes/no answers THE PROMPT — never the model. Checked before the
        // isProcessing guard because the turn that raised the prompt is still in flight,
        // suspended on the coordinator.
        if toolConfirmationCoordinator.pending != nil, toolConfirmationCoordinator.resolveByVoice(heard) {
            currentTranscription = heard
            PrivacyLog.app(.consentAnsweredByVoice)
            return
        }
        guard !isProcessing, let admissionID = spokenTurnGate.beginRouting() else {
            PrivacyLog.app(.alreadyProcessing)
            return
        }
        defer {
            spokenTurnGate.endRouting(admissionID)
            // A command may have completed without dispatching a model task. Release any speech
            // held during that routing too, after its reservation is gone.
            if !isProcessing, !spokenTurnGate.isReserved, inConversation {
                replayHeldUtteranceIfFresh()
            }
        }

        currentTranscription = heard
        previousTurnUtterance = turnUtterance
        turnUtterance = heard
        isListening = false
        errorMessage = nil
        speechService.playConversationSound(.heard)
        PrivacyLog.speech(.dictation, .transcriptDelivered, characters: heard.count)
        // Plan LU §6: the length only, for every conversation. The debug log has no switch, is
        // shown in the Developer panel and goes in the support report, so it never keeps the words.
        addDebugEvent("Transcription: \(heard.count) characters")

        // Plan LU §2: "off the record" and "end private", and the private conversation's quiet gap,
        // before anything reads the words or saves them — so the turn that asks for privacy is
        // never saved anywhere. A start with a question carries on as the first private turn.
        let text: String
        switch await routePrivatePhrase(heard, voice: true, speak: true) {
        case .handled:
            guard spokenTurnGate.ownsRouting(admissionID) else { return }
            await resumeListeningOrReturnToWakeWord(ensureEngine: true)
            return
        case .continueWith(let question):
            text = question
            currentTranscription = question
            turnUtterance = question
        case .ordinary:
            text = heard
        }
        guard spokenTurnGate.ownsRouting(admissionID) else { return }
        // Whether this turn is saved, decided once, now: a private conversation that ends while the
        // turn is still running (a disconnect) never lets its reply into the stored conversation.
        let turnPersists = persistsConversation

        // Plan OD: this is the turn a "talk about what I see" action asked for, whatever handles
        // it; the photo handler below takes the still. Taken now, so it never outlives this turn.
        let talksAboutView = talkAboutView.take()

        // Help questions get a phone answer before the job and action handlers see them.
        if let request = AppHelp.request(text) {
            pendingAgentTurn = false
            let reply = AppHelpEnvironment.current().answer(request)
            guidedJobFlow.prepareThreadForTurn(manuallyTriggered ? .tapToTalk : .wakeWord)
            let (threadID, _) = recordVoiceQuestion(text)
            isProcessing = true
            TurnRecorder.beginTurn()
            hudAnswerCard.beginTurn(question: text)
            await finishPhoneTurnWithoutModel(reply, threadId: threadID, admissionID: admissionID,
                                               useLocalVoice: true)
            return
        }

        // Pre-LLM voice-command chain (Plan BG P2): teleprompter, HUD task card, HUD launcher
        // selection/open, and the intent-ignore filter each get first crack at the transcript. The
        // first one that consumes it drives its own mode and short-circuits before the LLM. Order
        // matters and is preserved from the original if-ladder (see `preLLMHandlers`).
        if await ConversationFlowEngine(handlers: preLLMHandlers()).route(text) != nil {
            return
        }
        guard spokenTurnGate.ownsRouting(admissionID) else { return }

        // Will be updated below if persona detected in text
        var query = text

        // Check for persona names in the transcription (for Action Button / push-to-talk mode)
        // e.g. "Hey Claude, what's the weather" → activate Claude persona, strip prefix.
        // Recognition + stripping is pure (VoiceCommandParser); AppState applies the match.
        // Runs even with a persona active so "hey travel" can switch away from another persona
        // mid-session (wake-word mode always could); re-matching the ACTIVE persona's own
        // phrase just strips the prefix without re-applying routing.
        do {
            let personas = Config.enabledPersonas, language = SpeechLocaleResolver.current.identifier
            let personaPhrases = personas.map {
                VoiceCommandParser.PersonaPhrases(id: $0.id, phrases: $0.phrases(heardIn: language))
            }
            if let match = voiceCommandParser.detectPersona(in: text, personas: personaPhrases),
               let persona = personas.first(where: { $0.id == match.personaId }) {
                if persona.id != activePersona?.id {
                    applyPersonaRouting(persona)
                }
                query = match.query
            }
        }

        // Track in conversation store. While a Field Assist job is running the thread is the
        // job's, whichever wake-word cycle this turn belongs to (Plan FO P1) — the flow binds or
        // resumes it before anything is appended, so a turn is never filed in the wrong
        // conversation and moved afterwards.
        //
        // The same call decides whether this turn continues the open conversation or, after the
        // idle gap, starts a new one. The thread the question lands in is captured here and every
        // reply below is filed against it: in push-to-talk `returnToWakeWord()` runs as soon as
        // the release delivers this transcript, before the model has answered.
        guidedJobFlow.prepareThreadForTurn(manuallyTriggered ? .tapToTalk : .wakeWord)
        addSpokenResultsToConversation()
        let (turnThreadId, turnQuestionId) = recordVoiceQuestion(text)

        // Post-store voice-command chain (Plan BG P2): stop, goodbye, photo. Runs after the user
        // turn is persisted (so "stop"/"goodbye" still appear in the thread) and after persona
        // detection (the photo prompt uses the persona-stripped `query`). The first consumer
        // short-circuits before the LLM; order is preserved from the original if-ladder.
        if await ConversationFlowEngine(handlers: postStoreHandlers(query: query, threadId: turnThreadId,
                                                                   admissionID: admissionID,
                                                                   talksAboutView: talksAboutView))
            .route(text) != nil {
            return
        }
        guard spokenTurnGate.ownsRouting(admissionID) else { return }

        // Plan HP P2 item 10: everything below answers the wearer — the agent, a direct tool, the
        // phone's own model or the cloud — so the first answer of the launch is preceded by
        // "Connecting to Avenkin AI." Here, before any thinking sound starts; once per launch, so
        // every later turn passes straight through.
        //
        // Plan KL P4: started, not awaited. The once-ever introduction is 94 spoken characters,
        // about six seconds, and the turn used to sit through all of it before being classified.
        // It now plays alongside the work, as the switch notice does: every path below that
        // speaks waits on `turnAnnouncement` first, so the disclosure is still heard whole.
        announceConversationCueIfDue()
        // Plan LC §4: everything below answers the wearer, so the lens says Thinking (with what was
        // heard) until the answer card replaces it.
        hudTurnState.thinking(question: text)

        // A temple tap assigned to "ask my agent" opened this turn (Plan GJ): the utterance goes to
        // the agent. After the stop/goodbye handlers, so those still end the conversation.
        if pendingAgentTurn {
            pendingAgentTurn = false
            await runAgentTurn(query, threadId: turnThreadId, admissionID: admissionID)
            return
        }

        // Classify the request before deciding how to handle it
        let turnCount = conversationStore.threads
            .first(where: { $0.id == conversationStore.activeThreadId })?
            .messages.filter({ $0.role == "user" }).count ?? 0
        let hasImage = isPhotoCommand(query) || expectsCameraImage(for: query)
        let classification = conversationClassifier.classify(query, hasImage: hasImage, conversationTurnCount: turnCount)
        PrivacyLog.app(.turnClassified, detail: PrivacyToken(classification.modelTier.rawValue),
                       tool: classification.directToolCall.map { PrivacyToken($0.toolName) })

        // A bare reset phrase is not an ordinary tool call: `new_topic`'s tool return is a neutral
        // acknowledgement, and the confirmation belongs to the coordinator — speaking the tool's
        // line here as well would announce the reset twice, once before it had happened. Same
        // classifier decision, same coordinator as the model-invoked and UI routes.
        if classification.directToolCall?.toolName == "new_topic" {
            isProcessing = true
            TurnRecorder.beginTurn()
            // The reset stops speech and says its own line: the conversation cue finishes first.
            await turnAnnouncement.waitUntilSpoken()
            guard spokenTurnGate.ownsRouting(admissionID) else { return }
            await conversationReset.requestReset(source: .voiceCommand)
            guard spokenTurnGate.ownsRouting(admissionID) else { return }
            isProcessing = false
            TurnRecorder.endTurn()
            await resumeListeningOrReturnToWakeWord(ensureEngine: true)
            return
        }

        // Tier 0: Direct tool call — skip LLM entirely
        if let directCall = classification.directToolCall,
           let router = llmService.nativeToolRouter {
            isProcessing = true
            // Plan CU P1: tier-0 is a turn shape in its own right and the fastest one the app has —
            // no backend is ever dispatched, so `commitAt`/`firstTokenAt`/`generationDoneAt` stay
            // nil by construction. Leaving it unrecorded would mean the aggregate only ever
            // described the slow turns.
            TurnRecorder.beginTurn()
            let toolStartedAt = Date()
            // Tier-0 skips the model, never the authorization boundary: the classifier's allowlist
            // is a routing shortcut, not a permission to act unchecked.
            //
            // A Tier-0 turn is never written to a job's log, so it gets a source id of its own for
            // the length of the call: a team learning it files (Plan FP P1) then withholds that id,
            // which matches nothing, instead of guessing at a neighbouring turn.
            let fieldSessions = FieldSessionService.shared
            let previousTurnSourceID = fieldSessions.turnSourceID
            fieldSessions.turnSourceID = "tier0-" + UUID().uuidString
            let outcome = await router.execute(.root(
                name: directCall.toolName,
                arguments: ToolArguments(directCall.arguments),
                origin: .user))
            fieldSessions.turnSourceID = previousTurnSourceID
            guard spokenTurnGate.ownsRouting(admissionID) else { return }
            if case .completed(let result) = outcome {
                TurnRecorder.addToolTime(since: toolStartedAt)
                lastResponse = result
                PrivacyLog.app(.directToolAnswered, tool: PrivacyToken(directCall.toolName),
                               characters: result.count)

                // Follow-up continuity: the LLM never saw this exchange (tier-0 bypasses
                // it) — record it in the model's history so "what about tomorrow?" can
                // refer back to the forecast just spoken.
                llmService.recordExternalExchange(user: query, assistant: result)

                if turnPersists {
                    conversationStore.appendMessage(role: "assistant", content: result,
                                                    toolNames: [directCall.toolName],
                                                    toThread: turnThreadId)
                } else {
                    notePrivateTurn(role: "assistant", content: result)
                }

                // The tool ran while the conversation cue played; the answer waits for it to end.
                await turnAnnouncement.waitUntilSpoken()
                guard spokenTurnGate.ownsRouting(admissionID) else { return }
                startStopListener()
                TurnRecorder.handOffToSpeech()
                await speechService.speak(result, source: .phoneAnswer)
                guard spokenTurnGate.ownsRouting(admissionID) else { return }
                stopStopListener()
            } else {
                // Fall through to normal LLM path if the direct call didn't produce an answer. A
                // policy refusal lands here too, and re-reaches the same gate through the model —
                // never around it. An unresolved outcome falls through as well. Most of the
                // classifier's allowlist is read-only; its two writes (`scan_assist`, `team_learning`)
                // are local and return as soon as they run, so the outcome that falls through for
                // them is a tool that was not there or was refused, not one that half-ran.
                PrivacyLog.app(.directToolFellBack, tool: PrivacyToken(directCall.toolName))
                // Plan CU P1: the LLM turn below answers this same utterance, so seal this attempt
                // as its own abandoned record and hand back the stamps it claimed. Sealed here
                // rather than at the gate below, which `isProcessing = false` is about to skip.
                TurnRecorder.abandonTurnReleasingUtterance()
                isProcessing = false
                // Don't return — continue to normal LLM path below
            }

            if isProcessing {
                isProcessing = false
                // Sealed before resuming: the resume path replays a held utterance, which starts
                // the next turn.
                TurnRecorder.endTurn()
                await resumeListeningOrReturnToWakeWord(ensureEngine: true)
                return
            }
        }

        // Plan GE: without signal the conversation carries on on the phone. A request a native tool
        // can serve with no model is answered here; one nothing on the phone can think through is
        // held for the cloud; anything else goes to the on-device model through the route below.
        var handoffPlan = connectivityHandoff.planTurn(query)
        if handoffPlan.answersWithoutModel {
            isProcessing = true
            TurnRecorder.beginTurn()
            let generation = conversationReset.currentGeneration
            if let reply = await phoneReplyWithoutModel(handoffPlan, query: query) {
                guard spokenTurnGate.ownsRouting(admissionID) else { return }
                let reply = appendingPendingJobClose(to: reply, after: query, generation: generation)
                await finishPhoneTurnWithoutModel(reply, threadId: turnThreadId, admissionID: admissionID,
                                                  manual: handoffPlan.manualReply)
                return
            }
            guard spokenTurnGate.ownsRouting(admissionID) else { return }
            TurnRecorder.abandonTurnReleasingUtterance()
            isProcessing = false
            handoffPlan = connectivityHandoff.modelPlan()
        }
        if case .hold = handoffPlan {
            isProcessing = true
            TurnRecorder.beginTurn()
            let line = await phoneReplyWithoutModel(.hold, query: query) ?? HandoffAnnouncer.heldFirstLine
            guard spokenTurnGate.ownsRouting(admissionID) else { return }
            await finishPhoneTurnWithoutModel(line, threadId: turnThreadId, admissionID: admissionID)
            return
        }
        var phoneModelId: String?
        if case .phoneModel(let configId) = handoffPlan { phoneModelId = configId }
        let answeredOnPhone = phoneModelId != nil

        // Tier 2: Model selection (Plan BG P2). The pure `ModelRoutingPolicy` decides between the
        // on-device agent model, a temporary switch to the tier-recommended model, and keeping the
        // active one; this applies the chosen route's side effects.
        didNarrateModelSwitchThisTurn = false   // BK P2c: fresh per-turn narration budget
        _ = nativeToolRouter.takeTurnToolNames()  // a cancelled or failed prior turn's tools are not this turn's
        _ = RecallService.shared.takeReplyRecordings()
        // The turn's model is borrowed and handed back in `finish`. Nothing is stored, so the
        // wearer's choice survives a turn that never gets there.
        var turnModelBorrow: BorrowedModels.Token?
        var tookOfflineHandoff = false
        var useLocalAgent = false
        let cloudAgentId = Config.savedModels
            .first { $0.id == Config.agentModelId && !LLMService.isOnDeviceProvider($0.llmProvider) }?.id
        let tierModel = Config.modelForTier(classification.modelTier)
        switch ModelRoutingPolicy.decide(
            isFastTier: classification.modelTier == .fast,
            agentModeEnabled: Config.agentModeEnabled,
            agentModelDownloaded: Config.agentModelDownloaded,
            cloudAgentId: cloudAgentId,
            activeIsOnDevice: Config.activeModel.map { LLMService.isOnDeviceProvider($0.llmProvider) } ?? false,
            localAgentEnabled: Config.localAgentEnabled,
            isPhoto: hasImage,
            autoRoutingEnabled: Config.autoModelRoutingEnabled,
            tierModelId: tierModel?.id,
            activeModelId: Config.activeModelId,
            phoneModelId: phoneModelId
        ) {
        case .phoneHandoff(let id):
            // Plan GE: straight to the on-device model with the offline tool set — no cloud attempt
            // to time out first. Announced once by the handoff, so no per-turn switch narration.
            turnModelBorrow = Config.borrowModel(id)
            llmService.refreshActiveModel()
            llmService.offlineHandoffTurn = true
            tookOfflineHandoff = true
            llmService.lastLocalTurnMissed = false
            PrivacyLog.model(.offlineTurn, detail: PrivacyToken("phoneModel"))
        case .localAgent:
            useLocalAgent = true
            PrivacyLog.model(.agentSelected, detail: PrivacyToken("onDevice"))
        case .cloudAgent(let id):
            // Not narrated like a tier switch: this runs on every fast turn, by the wearer's choice.
            if id != Config.activeModelId {
                turnModelBorrow = Config.borrowModel(id)
                llmService.refreshActiveModel()
            }
            PrivacyLog.model(.agentSelected, model: PrivacyToken(modelName: id), detail: PrivacyToken("cloud"))
        case .switchModel(let id):
            turnModelBorrow = Config.borrowModel(id)
            llmService.refreshActiveModel()
            PrivacyLog.model(.agentSelected, model: PrivacyToken(modelName: id),
                             detail: PrivacyToken(classification.modelTier.rawValue))
            // BK P2c: narrate the auto-routing switch too, so the principle holds everywhere a model
            // changes under the user (not just on failure). Started, not awaited: the request below
            // runs while it plays, and the thinking sound waits for it to end.
            // Not when the cascade will start elsewhere (a hold after this model's last failure,
            // or a photo's Vision model): the line would name a model the turn does not use.
            if Config.narrateModelSwitchesEnabled, let dest = tierModel,
               !llmService.cascadeStartsElsewhere(lead: id, imageAttached: hasImage) {
                didNarrateModelSwitchThisTurn = true
                turnAnnouncement.announce(
                    ModelSwitchNarrator.routingPhrase(to: .init(name: dest.name, isLocal: dest.llmProvider == .local)),
                    source: .switchNotice)
            }
        case .keepCurrent:
            break
        }

        // Normal message — send to LLM (with Tier 1 prompt trimming via sections)
        guard spokenTurnGate.ownsRouting(admissionID) else {
            // Nothing suspends between the routing check before the route above and this one, so
            // this is not taken today. A turn that does leave here never reaches `finish`, so its
            // model goes back now.
            if tookOfflineHandoff { llmService.offlineHandoffTurn = false }
            if let turnModelBorrow {
                Config.returnModel(turnModelBorrow)
                llmService.refreshActiveModel()
            }
            return
        }
        isProcessing = true
        if !turnAnnouncement.isPending { speechService.startThinkingSound() }

        // See the photo turn: the generation this answer belongs to.
        let turnGeneration = conversationReset.currentGeneration
        // Holds left by a turn that never reached its reply (or a live session) are not this one's.
        _ = nativeToolRouter.takeTurnUnrunActions()
        // Plan HZ P1: with the switch on, the reply is spoken a sentence at a time as it is written.
        // Nil — today's path, unchanged — when it is off.
        let replyStream = makeReplySpeechStream(turnGeneration: turnGeneration, threadId: turnThreadId,
                                                spokenTurn: true)
        // Plan NA: the reply check — this turn's reading evidence starts empty, and a streamed
        // reply checks each sentence before it is queued.
        beginDirectReplyCheck(question: query, stream: replyStream)
        // Plan KP P1: this reply's sentences collect into one answer card on the glasses, with what
        // the app heard over its first page (Plan KV §7).
        hudAnswerCard.beginTurn(question: turnUtterance)
        // Plan KR P5: the turn finishes even if the phone goes in a pocket now.
        turnBackgroundTime.turnBegan(appInBackground: UIApplication.shared.applicationState == .background)
        // Plan LA: the quiet-ending verdict, decided once in `accept` (so the saved reply carries
        // its mark) and acted on in `speak`. Stays nil with the setting off.
        let quietEnding = QuietEndingBox()
        // Plan MV P1: a reply the app wrote with safety notes in it, in pieces, for saying it.
        let manualReply = ManualReplyScope.Box()
        let mapsTurn = googleMapsTurn(isSaved: turnPersists)
        let ledgerGenerationAtStart = llmService.turnToolLedger.generation
        let writingReply = beginWritingReply(to: query)

        // Run the turn inside a tracked, cancellable task (Plan BG P2). Barge-in / stop / cancel
        // cancel it, so a normal text turn no longer speaks its now-stale response after the user
        // interrupts — previously only the photo path was cancellable, so a barged-in text turn
        // would still speak the earlier answer once the LLM call returned.
        currentLLMTask = Task {
            await ConversationTurnRunner.run(.init(
                send: { [self] in
                    let rawResponse: String
                    let backgrounded = UIApplication.shared.applicationState == .background
                    // A location-flavored turn with no fix yet gets a brief one-shot await
                    // (cold launch / backgrounded when-in-use) instead of a location-less prompt.
                    let locationCtx: String?
                    if classification.relevantSections.contains(.location) {
                        // Plan CU P1: a cold fix blocks for up to `awaitLocationContext`'s timeout
                        // between commit and the backend call. Not a tool and not a frame grab, so
                        // without this bracket it is charged in full to TTFT and `modelSeconds`, and
                        // only on location-flavoured turns — skewing one slice of a cohort rather
                        // than shifting the whole distribution, which is harder to notice.
                        let locationWaitStartedAt = Date()
                        locationCtx = await locationService.awaitLocationContext()
                        TurnRecorder.addNonModelTime(since: locationWaitStartedAt)
                    } else {
                        locationCtx = nil
                    }
                    let memoryCtx = memoryContextForPrompt(query: query)
                    // Cloud send with automatic model fall-over (BK P2b): active model leads, then
                    // the user's fallback order — spills on overflow / rate-limit / empty completion.
                    func cloudCascade() async throws -> String {
                        let imageData = await smartCameraImageData(for: query)
                        // Plan LC §5. This nested function is not itself isolated (see `onToken`).
                        await MainActor.run { self.stageAnswerPicture(imageData) }
                        return try await llmService.sendMessageCascading(
                            query,
                            locationContext: locationCtx,
                            imageData: imageData,
                            memoryContext: memoryCtx,
                            // Unconditional like the photo path: the classifier never sets .playbook
                            // (mid-playbook utterances — "done", "next" — match no keyword list), and
                            // playbookContext() already returns nil when no playbook is active.
                            playbookContext: playbookStore.playbookContext(),
                            nowPlayingContext: nowPlayingAtStart?.promptContext,
                            shortcutsContext: ShortcutsCatalog.shared.promptBlock(),
                            promptSections: classification.relevantSections,
                            backgrounded: backgrounded,
                            // Plan HZ P1: tokens are only asked for when the reply will be streamed
                            // to speech; with the switch off both stay nil, as before.
                            // `LLMService` delivers both on the main thread, in order. A cloud
                            // reply calls them from its own main-actor code. A local backend can
                            // produce tokens on its own thread (llama.cpp, MLX Gemma 4 and vision),
                            // so `sendLocal` hops them through `LocalPreviewDelivery.Serial`
                            // (builds 821 and 846 trapped here on a GGUF reply). This nested
                            // function is not itself isolated, so the hop is asserted rather than
                            // assumed.
                            onToken: replyStream.map { stream in
                                { chunk in MainActor.assumeIsolated { stream.ingest(chunk) } }
                            },
                            onStreamReset: replyStream.map { stream in
                                { MainActor.assumeIsolated { stream.streamDidReset() } }
                            },
                            onModelSwitch: { [self] from, to, failure, error in
                                await narrateModelSwitch(from: from, to: to, failure: failure, error: error)
                            }
                        )
                    }
                    // Hermes agent bridge (Plan CL P5): when enabled (Agent Mode), the
                    // bridge is the brain for the turn — it runs its own tools/memory and
                    // may request a photo mid-query. Any failure falls through to the
                    // normal local/cloud path so the bridge can never strand a turn.
                    //
                    // Plan JP: by connection kind. The bridge script asks for a photo when it
                    // needs one; the API server cannot ask, so a visual turn carries one
                    // filtered still, chosen by the same decision the cloud path makes.
                    if hermesBridge.isEnabled || hermesAgent.isEnabled, !answeredOnPhone {
                        do {
                            let bridged: String
                            if hermesBridge.isEnabled {
                                bridged = try await hermesBridge.ask(query)
                            } else {
                                let picture = await smartCameraImageData(for: query, scope: .agentAttachment,
                                                                         requiresVisionModel: false)
                                bridged = try await hermesAgent.ask(query, imageJPEG: picture)
                            }
                            nowPlayingAtStart = nil
                            return bridged
                        } catch is CancellationError {
                            throw CancellationError()
                        } catch let refusal as CloudProcessingRefusal {
                            // Unlike a fault, this must not fall through: the person hasn't agreed
                            // to Hermes, and hasn't agreed to their turn going elsewhere instead.
                            throw refusal
                        } catch {
                            addDebugEvent("Hermes failed (\(SafeErrorSummary(error))) — using normal path")
                        }
                    }
                    if useLocalAgent {
                        // Weather-decision turn ("do I take a jacket"): pre-fetch the forecast
                        // into the prompt. A 2B model asked to *act* stalls in ever-new
                        // phrasings (live-traced); handed the data, it just answers. ~200ms,
                        // local path only — cloud models tool-call fine on their own.
                        var weatherCtx: String?
                        if classification.relevantSections.contains(.weather),
                           case .completed(let forecast) = await nativeToolRouter.execute(
                               .root(name: "get_weather", origin: .appInternal)) {
                            weatherCtx = forecast
                        }
                        // Fast path: on-device Gemma 4 agent — but spill to the cloud cascade if it
                        // can't serve the turn (BK P2b: prefer local for cost, fall over to cloud).
                        do {
                            rawResponse = try await llmService.sendViaLocalAgent(
                                query,
                                locationContext: locationCtx,
                                memoryContext: memoryCtx,
                                weatherContext: weatherCtx
                            )
                        } catch is CancellationError {
                            throw CancellationError()
                        } catch {
                            guard Config.modelCascadeEnabled,
                                  ModelFallbackChain.classify(error) != .terminalForTurn,
                                  !Task.isCancelled else { throw error }
                            PrivacyLog.model(.cascadeSwitched, error: SafeErrorSummary(error))
                            rawResponse = try await cloudCascade()
                        }
                    } else {
                        rawResponse = try await cloudCascade()
                    }
                    // Plan KP P2: the reply's follow-ups (its tail, already off the reply) go to
                    // this turn's answer card, read the moment the model's call returns.
                    hudAnswerCard.offerFollowUps(llmService.replyFollowUps)
                    // Plan KZ: and the card's line pointing at the sources on the phone.
                    hudAnswerCard.offerWebSources(count: llmService.replyWebSources.count,
                                                  hasSearchSuggestions: llmService.replySearchSuggestions != nil)
                    if mapsTurn?.use != nil { hudAnswerCard.offerGoogleMaps() }
                    nowPlayingAtStart = nil  // consumed for this turn
                    return settlePhoneModelReply(rawResponse, query: query, answeredOnPhone: answeredOnPhone)
                },
                postProcess: { [self] sent in
                    let rawResponse = appendingPendingJobClose(to: sent, after: query, generation: turnGeneration)
                    // Plan MV P1: the app wrote it, so there is nothing in it to run or to check,
                    // and its safety notes are kept word for word.
                    if manualReply.holds(sent) { return rawResponse }
                    // Parse and execute memory commands from the response
                    guard Config.userMemoryEnabled else {
                        return screenDirectReply(rawResponse, question: query)   // Plan NA §4
                    }
                    // Plan LN §3: only this turn's ledger says what it read — a brain that keeps
                    // none left an earlier turn's.
                    let readUntrusted = llmService.turnToolLedger.generation != ledgerGenerationAtStart
                        && llmService.turnToolLedger.readUntrustedOutput
                    let response = userMemory.parseAndExecuteCommands(in: rawResponse, userUtterance: query, threadID: conversationStore.activeThreadId, readUntrustedOutput: readUntrusted)

                    // Periodic nudge: after N turns, inject a hidden review prompt
                    // into the LLM history so the next response considers what to remember
                    if userMemory.incrementTurnAndCheckNudge() {
                        llmService.injectSystemMessage(userMemory.reviewPrompt)
                    }
                    // Plan NA §4: screened by the function the stream used, so `accept`, the card,
                    // the whole-reply speech and the history all get what is heard.
                    return screenDirectReply(response, question: query)
                },
                accept: { [self] response in
                    guard conversationReset.isCurrent(turnGeneration) else {
                        PrivacyLog.app(.utteranceStaleDropped, detail: PrivacyToken("conversationReset"))
                        return
                    }
                    lastResponse = response
                    // A held question is not an answer: the cloud answers it on return.
                    if answeredOnPhone, !llmService.lastLocalTurnMissed {
                        connectivityHandoff.recordOnDeviceAnswer(question: query, answer: response)
                    }

                    let usedToolNames = nativeToolRouter.takeTurnToolNames()
                    // What the turn held and did not run goes with the reply: on screen under it,
                    // and to the model with its words, so "which Shortcut?" has an answer later.
                    let heldActions = nativeToolRouter.takeTurnUnrunActions()
                    llmService.noteHeldActions(heldActions)
                    let mapsUse = mapsTurn?.use
                    if mapsUse != nil { llmService.noteGoogleMapsUse() }
                    endWritingReply(writingReply, accepted: true)

                    // Plan LA §2: the judge runs once, on the final reply, before any of it is said.
                    // A brain that keeps no ledger (the Hermes agent runs its own tools) left the
                    // ledger as an earlier turn's: nothing is concluded from it, and the reply speaks.
                    let ledgerIsThisTurns = llmService.turnToolLedger.generation != ledgerGenerationAtStart
                    // A reply with safety notes is never ended with a tone (Plan MV P1).
                    quietEnding.verdict = !ledgerIsThisTurns || manualReply.hasNotes || mapsTurn?.use != nil ? nil : judgeQuietEnding(
                        utterance: query, reply: response,
                        hasFollowUps: !llmService.replyFollowUps.isEmpty || quietEnding.sawFollowUps)

                    // Save to conversation store — in the thread the question went into, which in
                    // push-to-talk is no longer guaranteed to be the active one by now. A private
                    // turn's reply goes to its transcript (Plan LU §3), decided when the turn began.
                    if !turnPersists {
                        notePrivateTurn(role: "assistant", content: response)
                    } else {
                        // Plan KZ: the reply's web sources and Google's Search Suggestions go with it.
                        let attachments = llmService.takeReplyWebAttachments()
                        manualReply.messageID = conversationStore.appendMessage(
                            role: "assistant", content: response,
                            answeredOnDevice: answeredOnPhone,
                            toolNames: usedToolNames,
                            webSources: attachments.sources,
                            searchSuggestions: attachments.suggestions,
                            endedQuietly: quietEnding.verdict?.isQuiet == true,
                            heldActions: heldActions,
                            recordingCitations: RecallService.shared.takeReplyRecordings(),
                            googleMaps: mapsUse,
                            toThread: turnThreadId)
                    }

                    // Memory loop (Phase 3), on the spoken path as on the typed one: a stated fact
                    // or a repeated request is worth an offer whichever way it arrived.
                    // What Google Maps said stays in the conversation: it is not remembered elsewhere.
                    MemoryLoopService.shared.observeTurn(userText: query, assistantText: mapsUse == nil ? response : "",
                                                         toolNames: usedToolNames)

                    // Plan KK P2: write up what has left the request, after the reply, unawaited.
                    startTimelinePass(threadId: turnThreadId, answeringMessageId: turnQuestionId)
                },
                speak: { [self] response in
                    guard conversationReset.isCurrent(turnGeneration) else { return }
                    // Plan LA §4–§6: everything asked for happened — the done tone instead of the
                    // reply. The reply still shows on the phone and the glasses, untouched.
                    if case .quiet = quietEnding.verdict {
                        hudAnswerCard.finishTurn(reply: response)
                        if let replyStream {
                            await replyStream.finishQuietly()
                            releaseReplyStreamStopListener(replyStream)
                        }
                        guard conversationReset.isCurrent(turnGeneration), !Task.isCancelled else { return }
                        await playQuietEnding(reply: response)
                        noteReplySpoken(.quiet)
                        return
                    }
                    quietReplay.close()
                    // Plan HZ P1: the reply has been speaking since its first sentence (and the
                    // stop listener with it) — say what is left of it.
                    if let replyStream, replyStream.didStream {
                        // Plan KP P1: the reply is final, so the whole card can show now.
                        hudAnswerCard.finishTurn(reply: response)
                        await replyStream.finish(reply: response, pageCorrections: llmService.citedPageReplacements)
                        releaseReplyStreamStopListener(replyStream)
                        // A streamed reply reports no outcome: away from the screen on the
                        // phone's own speaker, it counts as unheard, and the conversation holds it.
                        noteReplySpoken(.streamed(stoppedByWearer: replyStream.wasStopped))
                        if !replyStream.wasStopped { await sayGoogleMapsNotice(after: mapsTurn) }
                        return
                    }
                    // Start wake word listener during TTS so user can say "stop"
                    startStopListener()
                    let outcome = await sayReply(response, manual: manualReply.reply, messageID: manualReply.messageID,
                                                 source: .reply)
                    if outcome == .completed { await sayGoogleMapsNotice(after: mapsTurn) }
                    stopStopListener()
                    noteReplySpoken(.reported(outcome))
                },
                onCancelled: { [self] in
                    _ = nativeToolRouter.takeTurnToolNames()
                    PrivacyLog.app(.turnCancelled)
                },
                onError: { [self] error in
                    _ = nativeToolRouter.takeTurnToolNames()
                    errorMessage = String(localized: "Failed to get response: \(error.localizedDescription)")
                    // BK P2c: when the cascade is exhausted, speak the real reason instead of the
                    // generic line (e.g. "the last one was rate-limited"), so the app stays honest
                    // about what happened. Off ⇒ the generic line.
                    await speechService.speak(ModelSwitchNarrator.failureLine(
                        error, narrate: Config.narrateModelSwitchesEnabled, gap: llmService.credentialGap(behind: error),
                        perMinute: llmService.perMinuteNotice(behind: error)), source: .errorLine)
                },
                finish: { [self] in
                    endWritingReply(writingReply, accepted: false)
                    if let replyStream { endReplyStream(replyStream) }
                    endDirectReplyCheck()
                    hudAnswerCard.endTurn()
                    llmService.offlineHandoffTurn = false
                    // Hand back the model borrowed for this request
                    if let turnModelBorrow {
                        Config.returnModel(turnModelBorrow)
                        llmService.refreshActiveModel()
                    }

                    // After responding, stay in conversation — listen for follow-up
                    isProcessing = false
                    speechService.stopThinkingSound()
                    turnBackgroundTime.turnEnded()
                    // Plan GE: a route change that waited for this turn applies now.
                    await connectivityHandoff.turnEnded()
                    await resumeListeningOrReturnToWakeWord(ensureEngine: true)
                },
                waitForAnnouncement: { [self] in await turnAnnouncement.waitUntilSpoken() },
                // The wearer's words, so a timer or reminder the model sets can be checked against
                // them (`RelativeTimeGuard`).
                utterance: query,
                // Plan KP P2: a tail the spine took off (another brain's reply) goes to the card.
                onFollowUps: { [self] questions in
                    quietEnding.sawFollowUps = true
                    hudAnswerCard.offerFollowUps(questions)
                },
                manualReply: manualReply,
                googleMaps: mapsTurn
            ))
        }
    }

    /// Plan LA: one Direct turn's quiet-ending verdict, shared by its `accept` and `speak` stages.
    @MainActor
    final class QuietEndingBox {
        var verdict: QuietTurnVerdict?
        /// The spine took a follow-ups tail off the reply (another brain's).
        var sawFollowUps = false
    }

    // MARK: - Text Message Input

    /// Send a typed text message (with optional image) to the LLM — same pipeline as voice.
    /// Send a text query through the full LLM/persona pipeline.
    /// - Parameter speakResponse: when `false`, the answer is not read aloud via the
    ///   internal TTS engine. Used by the Siri "ask a question" intent, where Siri
    ///   itself speaks the returned dialog (avoids the response being spoken twice).
    /// - Parameter recordUserTurn: `false` when the question is already in the saved conversation —
    ///   the offline handoff's replay of a held question on return (Plan GE).
    func sendTextMessage(_ text: String, imageData: Data? = nil, speakResponse: Bool = true,
                         recordUserTurn: Bool = true) async {
        guard acceptsTypedTurn else { return }
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else { return }
        // Plan LU §2: a typed "off the record" starts a private conversation as a spoken one does,
        // before anything is saved. A held question replayed on return is not typed now.
        var routed = PrivatePhraseOutcome.ordinary
        if recordUserTurn { routed = await routePrivatePhrase(typed, voice: false, speak: speakResponse) }
        let query: String
        switch routed {
        case .handled: return
        case .continueWith(let question): query = question
        case .ordinary: query = typed
        }
        noteTypeInstead(.typedTurn)   // Plan JM P1: a typed turn clears the "Type instead" chip
        // Plan W: a typed turn is the person being here, as a spoken one is. A held question
        // replayed on return is not a fresh interaction.
        if recordUserTurn { noteUserInteraction() }
        // Plan GE: an answer that isn't spoken (a Shortcut, possibly an automation) is no sign
        // that anyone is listening.
        if recordUserTurn, speakResponse { recentConversation.wearerSpoke(at: Date()) }

        currentTranscription = query
        previousTurnUtterance = turnUtterance
        turnUtterance = query
        isListening = false
        errorMessage = nil
        // Plan HY P1: a typed message is the wearer being there, whichever brain answers it.
        noteLiveSessionActivity()

        // A typed turn belongs to the job's conversation exactly as a spoken one does (Plan FO P1).
        guidedJobFlow.prepareThreadForTurn(.typed)
        // Not for a Shortcut's unspoken question: it is no answer to what was just said.
        if recordUserTurn, speakResponse { addSpokenResultsToConversation() }

        if recordUserTurn, imageData == nil, let request = AppHelp.request(query) {
            let reply = AppHelpEnvironment.current().answer(request)
            let (threadID, _) = recordVoiceQuestion(query)
            if persistsConversation, let threadID {
                conversationStore.appendMessage(role: "assistant", content: reply, answeredOnDevice: true,
                                                toThread: threadID)
            } else {
                notePrivateTurn(role: "assistant", content: reply)
            }
            lastResponse = reply
            if speakResponse {
                isProcessing = true
                defer { isProcessing = false }
                await speechService.speak(reply, source: .phoneAnswer, onDeviceOnly: true)
            }
            return
        }

        // The app's job-number question, answered by typing (Plan KD P0). A spoken answer reaches
        // the flow through `preLLMHandlers`, which a typed turn never runs; without this, "job
        // number 1005" typed into the chat went to the model and the question stayed open. Only
        // a message the person typed: a held question replayed, or one carrying a picture, is not
        // an answer to it.
        if recordUserTurn, imageData == nil, let reply = guidedJobFlow.handleTypedAnswer(query) {
            PrivacyLog.app(.voiceCommandHandled, detail: PrivacyToken("jobQuestionTyped"))
            if persistsConversation {
                if conversationStore.activeThreadId == nil {
                    conversationStore.startThread(mode: currentMode.rawValue, personaId: activePersona?.id)
                }
                conversationStore.appendMessage(role: "user", content: query)
                conversationStore.appendMessage(role: "assistant", content: reply, answeredOnDevice: true)
            }
            lastResponse = reply
            if speakResponse { await speechService.speak(reply, source: .job) }
            return
        }

        // Track in conversation store — or, in a private conversation, in its transcript only.
        var turnQuestionId: String?
        let turnPersists = persistsConversation
        if !turnPersists {
            if recordUserTurn { notePrivateTurn(role: "user", content: query) }
        } else {
            if conversationStore.activeThreadId == nil {
                conversationStore.startThread(mode: currentMode.rawValue, personaId: activePersona?.id)
            }
            // User-correction signal (Plan AW): before logging this turn, if it corrects the
            // previous answer, feed it to the skill-evolution loop (Agent-Mode-gated, no-op otherwise).
            if recordUserTurn {
                if let prev = conversationStore.lastExchange() {
                    await SkillEvolutionService.shared.noteUserTurn(
                        message: query, priorPrompt: prev.prompt, priorResponse: prev.response)
                }
                turnQuestionId = conversationStore.appendMessage(role: "user", content: query,
                                                                 imageAttached: imageData != nil)
                if let threadId = conversationStore.activeThreadId, let turnQuestionId {
                    timelineQuestion = (threadId, turnQuestionId)
                }
            }
        }
        let answeringMessageId = turnQuestionId
        // The thread this question went into; the reply is filed there even if the wearer moves to
        // another conversation while the model is thinking.
        let turnThreadId = turnPersists ? conversationStore.activeThreadId : nil

        // Plan GE: a typed turn without signal is served on the phone exactly as a spoken one is.
        var handoffPlan = connectivityHandoff.planTurn(query)
        if handoffPlan.answersWithoutModel {
            let generation = conversationReset.currentGeneration
            if let reply = await phoneReplyWithoutModel(handoffPlan, query: query) {
                guard conversationReset.isCurrent(generation) else { return }
                let reply = appendingPendingJobClose(to: reply, after: query, generation: generation)
                lastResponse = reply
                var messageID: String?
                if turnPersists {
                    messageID = conversationStore.appendMessage(role: "assistant", content: reply,
                                                                answeredOnDevice: true, toThread: turnThreadId)
                } else {
                    notePrivateTurn(role: "assistant", content: reply)
                }
                if speakResponse {
                    await sayReply(reply, manual: handoffPlan.manualReply, messageID: messageID, source: .phoneAnswer)
                }
                return
            }
            handoffPlan = connectivityHandoff.modelPlan()
        }
        if case .hold = handoffPlan {
            let line = await phoneReplyWithoutModel(.hold, query: query) ?? HandoffAnnouncer.heldFirstLine
            lastResponse = line
            if turnPersists {
                conversationStore.appendMessage(role: "assistant", content: line, answeredOnDevice: true,
                                                toThread: turnThreadId)
            } else {
                notePrivateTurn(role: "assistant", content: line)
            }
            if speakResponse { await speechService.speak(line, source: .phoneAnswer) }
            return
        }
        var phoneModelBorrow: BorrowedModels.Token?
        var answeredOnPhone = false
        if case .phoneModel(let configId) = handoffPlan {
            phoneModelBorrow = Config.borrowModel(configId)
            llmService.refreshActiveModel()
            llmService.offlineHandoffTurn = true
            llmService.lastLocalTurnMissed = false
            answeredOnPhone = true
            PrivacyLog.model(.offlineTurn, detail: PrivacyToken("phoneModelTyped"))
        }

        isProcessing = true
        didNarrateModelSwitchThisTurn = false   // BK P2c: fresh per-turn narration budget
        _ = nativeToolRouter.takeTurnToolNames()  // a cancelled or failed prior turn's tools are not this turn's
        _ = RecallService.shared.takeReplyRecordings()
        speechService.startThinkingSound()

        // Live-stream the reply into the Chat thread (where the provider supports it). A private
        // reply never streams into the stored conversation's page.
        let streamThreadId = turnPersists ? conversationStore.activeThreadId : nil
        if let streamThreadId { streamingTurn = StreamingTurn(threadId: streamThreadId, text: "") }

        // See the photo turn: the generation this answer belongs to.
        let turnGeneration = conversationReset.currentGeneration
        // Holds left by a turn that never reached its reply (or a live session) are not this one's.
        _ = nativeToolRouter.takeTurnUnrunActions()
        // Plan HZ P1: spoken a sentence at a time when the switch is on and the reply is spoken here.
        let replyStream = speakResponse
            ? makeReplySpeechStream(turnGeneration: turnGeneration, threadId: turnThreadId) : nil
        // Plan NA: as on the voice path. A reply Siri reads back is checked too.
        beginDirectReplyCheck(question: query, stream: replyStream)
        // Plan KP P1: a spoken reply collects into one answer card, as on the voice path.
        if speakResponse { hudAnswerCard.beginTurn(question: turnUtterance) }
        let manualReply = ManualReplyScope.Box()   // Plan MV P1: as on the voice path
        let mapsTurn = googleMapsTurn(isSaved: turnPersists)
        let writingReply = beginWritingReply(to: query)

        // Typed turns run the same skeleton as voice turns, tracked in `currentLLMTask` so
        // barge-in / cancel stops a typed turn too (Plan BG P2: every turn is cancellable).
        // Awaited so callers (Siri intent, askUnderPersona) still see the turn complete.
        let turn = Task {
            await ConversationTurnRunner.run(.init(
                send: { [self] in
                    // Use provided image, or fall back to smart camera if no image attached
                    let image: Data?
                    if let imageData {
                        image = imageData
                    } else {
                        image = await smartCameraImageData(for: query)
                    }
                    if speakResponse { stageAnswerPicture(image) }   // Plan LC §5
                    let reply = try await llmService.sendMessageCascading(
                        query,
                        locationContext: locationService.locationContext,
                        imageData: image,
                        memoryContext: memoryContextForPrompt(query: query),
                        playbookContext: playbookStore.playbookContext(),
                        shortcutsContext: ShortcutsCatalog.shared.promptBlock(),
                        backgrounded: UIApplication.shared.applicationState == .background,
                        onToken: { [weak self] chunk in
                            replyStream?.ingest(chunk)
                            guard let self, let id = streamThreadId else { return }
                            // Plan KP P2: the bubble never shows a follow-ups tail as it arrives.
                            if self.streamingTurn?.threadId == id { self.streamingTurn?.append(chunk) }
                        },
                        onStreamReset: { [weak self] in
                            replyStream?.streamDidReset()
                            // A new tool-loop iteration is starting (BM P9): drop the previous
                            // iteration's text so the bubble never shows intermediate+final concatenated.
                            guard let self, let id = streamThreadId else { return }
                            if self.streamingTurn?.threadId == id { self.streamingTurn?.restart() }
                        },
                        onModelSwitch: { [self] from, to, failure, error in
                            guard speakResponse else { return }   // silent when Siri speaks the reply
                            await narrateModelSwitch(from: from, to: to, failure: failure, error: error)
                        }
                    )
                    // Plan KP P2: the reply's follow-ups go to this turn's answer card.
                    if speakResponse {
                        hudAnswerCard.offerFollowUps(llmService.replyFollowUps)
                        hudAnswerCard.offerWebSources(count: llmService.replyWebSources.count,
                                                      hasSearchSuggestions: llmService.replySearchSuggestions != nil)
                        if mapsTurn?.use != nil { hudAnswerCard.offerGoogleMaps() }
                    }
                    return settlePhoneModelReply(reply, query: query, answeredOnPhone: answeredOnPhone)
                },
                postProcess: { [self] sent in
                    let rawResponse = appendingPendingJobClose(to: sent, after: query, generation: turnGeneration)
                    if manualReply.holds(sent) { return rawResponse }   // Plan MV P1: as on the voice path
                    let response = Config.userMemoryEnabled ? userMemory.parseAndExecuteCommands(in: rawResponse, userUtterance: query, threadID: conversationStore.activeThreadId, readUntrustedOutput: llmService.turnToolLedger.readUntrustedOutput) : rawResponse
                    return screenDirectReply(response, question: query)   // Plan NA §4
                },
                accept: { [self] response in
                    guard conversationReset.isCurrent(turnGeneration) else {
                        streamingTurn = nil
                        PrivacyLog.app(.utteranceStaleDropped, detail: PrivacyToken("conversationReset"))
                        return
                    }
                    lastResponse = speakResponse ? response : addingGoogleMapsNotice(to: response, turn: mapsTurn)
                    streamingTurn = nil  // clear before persisting so the live bubble doesn't duplicate the saved message
                    // A held question is not an answer: the cloud answers it on return.
                    if answeredOnPhone, !llmService.lastLocalTurnMissed {
                        connectivityHandoff.recordOnDeviceAnswer(question: query, answer: response)
                    }

                    let usedToolNames = nativeToolRouter.takeTurnToolNames()
                    // What the turn held and did not run goes with the reply (see the spoken path).
                    let heldActions = nativeToolRouter.takeTurnUnrunActions()
                    llmService.noteHeldActions(heldActions)
                    let mapsUse = mapsTurn?.use
                    if mapsUse != nil { llmService.noteGoogleMapsUse() }
                    endWritingReply(writingReply, accepted: true)
                    if !turnPersists {
                        notePrivateTurn(role: "assistant", content: response)
                    } else {
                        // Plan KZ: the reply's web sources and Google's Search Suggestions go with it.
                        let attachments = llmService.takeReplyWebAttachments()
                        manualReply.messageID = conversationStore.appendMessage(
                            role: "assistant", content: response,
                            answeredOnDevice: answeredOnPhone,
                            toolNames: usedToolNames,
                            webSources: attachments.sources,
                            searchSuggestions: attachments.suggestions,
                            heldActions: heldActions,
                            recordingCitations: RecallService.shared.takeReplyRecordings(),
                            googleMaps: mapsUse,
                            toThread: turnThreadId)
                    }

                    // Memory loop (Phase 3): spot a durable fact or a repeated multi-step request and
                    // offer to remember it (or silently save it in Agent Mode).
                    // What Google Maps said stays in the conversation: it is not remembered elsewhere.
                    MemoryLoopService.shared.observeTurn(userText: query, assistantText: mapsUse == nil ? response : "",
                                                         toolNames: usedToolNames)

                    // ...and, if the wearer has asked for it, one structured pass over the same
                    // turn for the relationships the patterns can't see. Started rather than
                    // awaited: the reply is already accepted, and a memory pass is never
                    // something to wait for. It refuses itself when the conditions aren't met.
                    let enrichedTurn = CompletedTurn(userText: query, assistantText: response)
                    let enrichedSession = turnThreadId
                    if mapsUse == nil {
                        Task {
                            await MemoryLoopService.shared.enrich(turn: enrichedTurn,
                                                                  sessionID: enrichedSession)
                        }
                    }

                    // Plan KK P2: write up what has left the request, after the reply, unawaited.
                    startTimelinePass(threadId: turnThreadId, answeringMessageId: answeringMessageId)

                    // Plan CG: an explicit multiple-choice reply renders as band-selectable
                    // HUD buttons; selecting one feeds the option back as the next user turn.
                    if speakResponse { presentChoiceButtonsIfDetected(in: response) }
                },
                speak: { [self] response in
                    // Speak the response (user can still say "stop")
                    guard speakResponse, conversationReset.isCurrent(turnGeneration) else { return }
                    if let replyStream, replyStream.didStream {
                        hudAnswerCard.finishTurn(reply: response)
                        await replyStream.finish(reply: response, pageCorrections: llmService.citedPageReplacements)
                        releaseReplyStreamStopListener(replyStream)
                        if !replyStream.wasStopped { await sayGoogleMapsNotice(after: mapsTurn) }
                        return
                    }
                    startStopListener()
                    let outcome = await sayReply(response, manual: manualReply.reply, messageID: manualReply.messageID,
                                                 source: .reply)
                    if outcome == .completed { await sayGoogleMapsNotice(after: mapsTurn) }
                    stopStopListener()
                },
                onCancelled: { [self] in
                    _ = nativeToolRouter.takeTurnToolNames()
                    streamingTurn = nil
                    PrivacyLog.app(.turnCancelled, detail: PrivacyToken("text"))
                },
                onError: { [self] error in
                    _ = nativeToolRouter.takeTurnToolNames()
                    streamingTurn = nil
                    errorMessage = String(localized: "Failed to get response: \(error.localizedDescription)")
                    // Siri and the Watch read this back. Left alone, it's the previous answer.
                    lastResponse = ModelSwitchNarrator.exhaustionPhrase(
                        lastError: error, gap: llmService.credentialGap(behind: error),
                        perMinute: llmService.perMinuteNotice(behind: error))
                    if speakResponse {
                        // BK P2c: speak the real exhaustion reason, not the generic line.
                        await speechService.speak(ModelSwitchNarrator.failureLine(
                            error, narrate: Config.narrateModelSwitchesEnabled, gap: llmService.credentialGap(behind: error),
                            perMinute: llmService.perMinuteNotice(behind: error)), source: .errorLine)
                    }
                },
                finish: { [self] in
                    endWritingReply(writingReply, accepted: false)
                    if let replyStream { endReplyStream(replyStream) }
                    endDirectReplyCheck()
                    if speakResponse { hudAnswerCard.endTurn() }
                    if answeredOnPhone {
                        llmService.offlineHandoffTurn = false
                        if let phoneModelBorrow {
                            Config.returnModel(phoneModelBorrow)
                            llmService.refreshActiveModel()
                        }
                    }
                    isProcessing = false
                    speechService.stopThinkingSound()
                    await connectivityHandoff.turnEnded()   // Plan GE: apply a change that waited
                },
                waitForAnnouncement: { [self] in await turnAnnouncement.waitUntilSpoken() },
                // The wearer's words, so a timer or reminder the model sets can be checked against
                // them (`RelativeTimeGuard`).
                utterance: query,
                onFollowUps: { [self] questions in
                    if speakResponse { hudAnswerCard.offerFollowUps(questions) }
                },
                manualReply: manualReply,
                googleMaps: mapsTurn
            ))
        }
        currentLLMTask = turn
        await turn.value
    }

    /// Run a one-shot query under a specific persona, then restore the prior
    /// active model/preset/persona. Used by the Siri persona intent so a persona
    /// ask doesn't permanently switch the user's active setup. `sendMessage`
    /// reads `Config.activeModel` per call, so borrowing here routes this turn to
    /// the persona's model. The wake-word path (`applyPersonaRouting`) is a pick and
    /// stores it; this one is a borrow and stores nothing.
    func askUnderPersona(_ persona: Persona, question: String) async {
        let prevPersona = activePersona

        activePersona = persona
        let modelBorrow = Config.borrowPersonaModel(persona.modelId)
        let promptBorrow = Config.borrowPrompt(persona.presetId)
        llmService.invalidateOnDeviceSession()
        llmService.refreshActiveModel()

        await sendTextMessage(question, speakResponse: false)

        Config.returnModel(modelBorrow)
        Config.returnPrompt(promptBorrow)
        activePersona = prevPersona
        llmService.invalidateOnDeviceSession()
        llmService.refreshActiveModel()
    }

    /// Single owner of the push-to-talk switch (Settings toggle + home-screen BarButton both
    /// call this): persists the flag and stops/starts the always-on wake-word mic to match.
    func setPushToTalk(_ enabled: Bool) {
        Config.setSilentMode(enabled)
        if enabled {
            // Nothing listens for a wake phrase now, so there is nothing to be asleep to (Plan ON).
            wakeAssistant(PrivacyToken("pushToTalk"))
            wakeWordService.stopListening()
            isListening = false
        } else {
            Task { await startWakeWordIfListeningEnabled(PrivacyToken("pushToTalkOff")) }
        }
    }

    /// Restart the wake-word listener after settings changes that affect it. Not under a live
    /// conversation, which has the microphone; its end re-arms the listener.
    func restartWakeWordIfIdle() {
        guard !liveHoldsMicrophone else { return }
        // Not under a conversation: closing a settings screen would stop the engine it is being
        // dictated on. Its end re-arms the listener, which reads the settings afresh.
        guard !inConversation else { return }
        Task {
            wakeWordService.stopListening()
            try? await Task.sleep(nanoseconds: 300_000_000)
            // Plan GU: a changed mic setting must reach the idle session itself, not just the
            // listener — re-apply the idle plan when the app is idle and holds a session.
            if wakeWordService.appliedIdlePlan != nil,
               GlassesAudioHandoffPolicy.mayHandOff(inConversation: inConversation, isListening: isListening,
                                                     isProcessing: isProcessing,
                                                     isSpeaking: speechService.isSpeaking) {
                await wakeWordService.reconfigureAudioSession()
            }
            await startWakeWordIfListeningEnabled(PrivacyToken("settingsChanged"))
        }
    }

    /// Start the always-on listener from a path the app owns — launch, a settings change, a mode
    /// switch, push-to-talk or mute being turned off — but only while the master listening switch
    /// is on.
    ///
    /// Build 420: these paths started the listener whatever the switch said, while the end of
    /// every turn (`returnToWakeWord`) honoured it. With the switch off that is a wake word that
    /// works exactly once per launch — or once per trip into Settings — and then never re-arms,
    /// logged as `listeningDisabled detail=masterOff`. The switch now wins everywhere, and
    /// Settings › Assistant › Voice & Triggers shows it so an "off" left by the Lock Screen button, Control Center or
    /// Siri can be seen and undone.
    ///
    /// Not used by `setListeningEnabled(true)` (that *is* the switch) or by the TTS stop
    /// listener, which only listens for "stop" over a reply the wearer asked for.
    func startWakeWordIfListeningEnabled(_ source: PrivacyToken) async {
        guard listeningEnabled else {
            PrivacyLog.wakeWord(.listenerSkippedDisabled, reason: source)
            return
        }
        guard !setupShowing else {
            PrivacyLog.wakeWord(.listenerPausedDeliberately, reason: PrivacyToken("setup"))
            return
        }
        do {
            try await wakeWordService.startListening()
        } catch {
            PrivacyLog.wakeWord(.listenAttemptFailed, error: SafeErrorSummary(error))
            if let refusal = error as? SystemRequestRefusal {
                wakeListenerFailed = true
                errorMessage = refusal.errorDescription
                errorMessageIsListenerFailure = true
            }
        }
    }

    /// Apply a persona's routing: persona + prompt preset, and its model ONLY when it names one.
    /// All built-in mode templates ship `modelId: ""` meaning "keep the user's current model" —
    /// setting that blindly hit `activeModelId`'s empty-id fallback and silently reset the
    /// active model to the FIRST saved model (live-traced: "hey travel" kicked the user off
    /// their selected local model).
    func applyPersonaRouting(_ persona: Persona) {
        activePersona = persona
        Config.adoptPersonaModel(persona.modelId)
        applyActivePresetChange(persona.presetId, clearActivePersona: false)
    }

    /// Switch the active system-prompt preset and make every copy of the old prompt stale.
    ///
    /// **Conversation history is deliberately kept.** Nothing needs it cleared: the cloud paths
    /// rebuild the system prompt on every send (`buildSystemPrompt` runs per turn), so a new preset
    /// is in force on the very next reply regardless of what history holds. Only two things cache
    /// instructions — the on-device Apple session, which is invalidated here, and the two realtime
    /// sessions, which are restarted — and both are handled below. Dropping the conversation would
    /// be a UX choice wearing correctness clothing, and a surprising one: a wearer mid-conversation
    /// who says a persona wake phrase ("hey travel") reaches this through `applyPersonaRouting`,
    /// and losing the thread they were in the middle of is the opposite of what they asked for.
    /// Starting fresh already has its own affordance; it does not need a second, implicit one.
    ///
    /// - Parameter promptTextChanged: the *contents* of the active preset were edited. The id is
    ///   unchanged, so nothing below would fire, but every cached copy of the prompt is stale.
    func applyActivePresetChange(_ id: String, promptTextChanged: Bool = false, clearActivePersona: Bool = true) {
        // Against the choice as well as the prompt in use: picking the prompt a run has borrowed
        // must still store it, or the pick is gone when the run hands its prompt back.
        let presetChanged = Config.activePresetId != id || Config.chosenPresetId != id
        guard presetChanged || promptTextChanged else { return }

        Config.setActivePresetId(id)
        if presetChanged && clearActivePersona {
            activePersona = nil
        }
        llmService.invalidateOnDeviceSession()
        Task {
            if geminiLiveSession.isActive {
                geminiLiveSession.stopSession()
                await geminiLiveSession.startSession()
            }
            if openAIRealtimeSession.isActive {
                openAIRealtimeSession.stopSession()
                await openAIRealtimeSession.startSession()
            }
        }
        llmService.refreshActiveModel()
    }

    /// Start wake word listener in "stop detection" mode during TTS playback.
    /// With .playAndRecord audio session (Bluetooth HFP), mic works during TTS.
    private func startStopListener() {
        wakeWordService.listenForStop = true
        let replyRoute = currentReplyRoute()
        Task {
            // Plan GU §4: "Reply audio" — full quality releases the hands-free link before the
            // stop listener starts, so the listener runs on the phone mic. Call quality (the
            // default) changes nothing.
            await wakeWordService.applyReplyRoute(replyRoute)
            do {
                try await wakeWordService.startListening()
            } catch {
                PrivacyLog.wakeWord(.listenAttemptFailed, error: SafeErrorSummary(error))
            }
            noteLoudspeakerEcho()
        }
    }

    /// With "Talk over the iPhone speaker" on, one line per reply on that speaker: whether iOS is
    /// cancelling its echo. Without it, a reply that can't be talked over looks the same as one iOS
    /// never helped with.
    private func noteLoudspeakerEcho() {
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs.map(\.portType)
        guard Config.talkOverLoudspeakerEnabled, MicRoutePolicy.isOpenSpeaker(outputs) else { return }
        let outcome = AudioSessionCoordinator.shared.echoCancelledInputOutcome
        PrivacyLog.audio(.session, .echoCancelledInput, detail: PrivacyToken(outcome.rawValue))
        switch outcome {
        case .on: addDebugEvent("Speaker echo cancelling: on")
        case .unavailable: addDebugEvent("Speaker echo cancelling: this iPhone doesn't offer it here")
        case .notHonoured: addDebugEvent("Speaker echo cancelling: asked for, not turned on")
        }
    }

    // MARK: - Sentence-streamed replies (Plan HZ P1)

    /// A streamed reply for one Direct turn, or nil when the switch is off — today's path.
    /// `spokenTurn`: a turn the wearer spoke, the only kind that can end with the done tone (Plan
    /// LA rule 1). A typed turn's stream keeps today's rules whatever the setting says.
    private func makeReplySpeechStream(turnGeneration: UInt64,
                                       threadId: String?,
                                       spokenTurn: Bool = false) -> DirectReplySpeechStream? {
        guard Config.directSentenceStreamingEnabled else { return nil }
        // Held whole, as today: a reply post-processing rewrites (memory commands), and one opening
        // with a choice list while the buttons are on, so the spoken options and the buttons agree.
        let choiceButtons = Config.hudChoiceButtonsEnabled
        var rules = StreamSpeechGate.Rules(
            holdWholeReply: StreamSpeechGate.looksLikeMemoryCommand,
            looksLikeChoiceList: { choiceButtons && StreamSpeechGate.looksLikeChoiceListOpening($0) })
        // Plan LA §3/§4: with Quiet After Actions on, a round of reviewed actions says no preamble,
        // and a round that all reported done holds the reply whole until the judge has decided.
        // Off, the rules are exactly today's.
        if spokenTurn, quietAfterActionsActive {
            rules.holdPreamble = QuietTurnJudge.holdsPreamble(forRound:)
            rules.holdNextIteration = QuietTurnJudge.holdsNextIteration(afterRound:)
        }
        let stream = DirectReplySpeechStream(
            speaker: speechService, rules: rules,
            isCurrent: { [weak self] in self?.conversationReset.isCurrent(turnGeneration) ?? false },
            turnCalls: { [weak self] in self?.quietTurnCalls() ?? [] })
        // The wearer can say "stop" from the first sentence on, as from the start of `speak`.
        stream.onSpeechBegan = { [weak self] in self?.startStopListener() }
        // Open question 1: a preamble said before a tool runs stays in the transcript as its own
        // line, so what was heard is what is shown.
        stream.onPreamble = { [weak self] line in
            guard let self else { return }
            guard self.persistsConversation else {
                self.notePrivateTurn(role: "assistant", content: line)
                return
            }
            self.conversationStore.appendMessage(role: "assistant", content: line, toThread: threadId)
        }
        return stream
    }

    /// The streamed reply has been said: its stop listener goes the way `speak`'s does.
    private func releaseReplyStreamStopListener(_ stream: DirectReplySpeechStream) {
        guard stream.holdsStopListener else { return }
        stream.holdsStopListener = false
        stopStopListener()
    }

    /// The turn is over. A streamed reply nobody finished (an error, a cancellation) is stopped,
    /// and a stop listener it started is released.
    private func endReplyStream(_ stream: DirectReplySpeechStream) {
        if let queue = stream.queue, !queue.isClosed, !queue.isCancelled,
           speechService.activeStreamedReply === queue {
            speechService.stopSpeaking(interruption: .stop)
        }
        releaseReplyStreamStopListener(stream)
    }

    /// How the next reply plays (`ReplyRoutePolicy`): the "Reply audio" setting, the measured switch
    /// time for the device the conversation is on, and the exclusions.
    private func currentReplyRoute() -> ReplyRoute {
        guard inConversation, let route = wakeWordService.turnMicRoute else { return .holdCallLink }
        let decision = ReplyRoutePolicy.decide(.init(
            mode: Config.replyAudioMode,
            measuredSwitchSeconds: wakeWordService.measuredSwitchSeconds(),
            thresholdSeconds: Config.replySwitchTimeLimit,
            conversationRoute: route,
            displayGlasses: glassesDisplay.isDisplayActive,
            realtime: geminiLiveSession.isActive || openAIRealtimeSession.isActive,
            carPlay: wakeWordService.carPlayMode,
            backgrounded: !wakeWordService.appInForeground()))
        return decision
    }

    /// Stop the stop-detection listener before resuming normal flow
    /// Uses pauseRecognition to keep the engine alive
    private func stopStopListener() {
        wakeWordService.listenForStop = false
        wakeWordService.pauseRecognitionPublic()
    }

    // MARK: - Remote Invoke (Plan BH)

    /// Build the remote-invoke pipeline: pure parser/policy/reply + an executor whose stage
    /// bodies map onto the live services. Capture-class commands confirm via the same
    /// `ToolConfirmationCoordinator` UX as high-impact tools, then announce over TTS before any
    /// sensor starts — nothing remote is ever silent.
    private func makeRemoteInvokeService() -> RemoteInvokeService {
        let executor = RemoteCommandExecutor(deps: .init(
            confirmCapture: { [weak self] summary in
                guard let self else { return .declined }
                return await self.toolConfirmationCoordinator.requestConfirmation(
                    toolName: "remote_invoke", summary: summary)
            },
            announce: { [weak self] text in
                await self?.speechService.speak(text, source: .agent)
            },
            capturePhoto: { [weak self] in
                guard let self else { throw RemoteInvokeError.unavailable }
                // Discarded on purpose — `capturePhoto()` files it in the "Glasses" album; the
                // remote caller only needs the capture to have happened.
                _ = try await self.cameraService.capturePhoto()
                self.cameraService.restoreAudioForWakeWord()
                // A phone-camera capture must SAY so (see `captureAndAnalyzePhoto`). The
                // executor's pre-capture "Remote photo" announcement promises a glasses photo;
                // if the fallback fired, the wearer just had their phone's view — of whatever
                // pocket or desk it was on — sent off at a remote agent's request, and only
                // this correction tells them.
                if GlassesSupportPolicy.isSupported, self.cameraService.lastCaptureSource == .phone {
                    await self.speechService.speak(
                        String(localized: "That photo came from the phone camera — the glasses weren't available."), source: .statusNotice)
                }
            },
            startAudioRecording: { [weak self] in
                guard let self else { throw RemoteInvokeError.unavailable }
                try self.audioRecorder.startRecording()
            },
            stopAudioRecording: { [weak self] in
                guard let self else { return nil }
                return await self.audioRecorder.stopRecording()?.lastPathComponent
            },
            startVideo: { [weak self] in
                guard let self else { throw RemoteInvokeError.unavailable }
                if !self.cameraService.isStreaming {
                    try await self.cameraService.startStreaming()
                }
                let frameSize = self.cameraService.latestStillSize ?? CGSize(width: 720, height: 1280)
                try self.videoRecorder.startRecording(
                    // CP. The glasses alone: a remote agent never turns the phone camera on (Plan OM).
                    from: self.outboundFrames.publisher,
                    bitrate: Config.recordingBitrateOverride,   // nil → derived from frameSize
                    outputSize: frameSize
                )
            },
            stopVideo: { [weak self] in
                guard let self else { return nil }
                return await self.videoRecorder.stopRecording()?.lastPathComponent
            },
            startTranslation: { [weak self] source, target in
                Task { await self?.liveTranslation.start(from: source ?? "auto", to: target ?? "en") }
            },
            stopTranslation: { [weak self] in
                self?.liveTranslation.stop()
            },
            startTranscription: { [weak self] in
                self?.ambientCaptions.start()
            },
            stopTranscription: { [weak self] in
                self?.ambientCaptions.stop()
            },
            speak: { [weak self] text in
                guard AgentSpeechRoute.maySpeakNow else {
                    AgentMessageNotification.postToCenter(AgentMessageNotification.request(from: nil, message: text))
                    return
                }
                await self?.speechService.speak(text, source: .agent)
            },
            displayShow: { [weak self] text, icon in
                guard let self, self.glassesDisplay.deviceSupportsDisplay() else { return false }
                self.glassesDisplay.showNotification(title: String(localized: "Agent"), body: text, icon: Self.remoteHUDIcon(for: icon))
                return true
            },
            displayClear: { [weak self] in
                self?.glassesDisplay.clear()
            },
            deviceStatus: { [weak self] in
                guard let self else { return [:] }
                return [
                    "glasses_connected": String(self.isConnected),
                    "device_name": self.glassesService.deviceName ?? "none",
                    "battery": self.glassesService.batteryLevel.map(String.init) ?? "unknown",
                    "listening": String(self.isListening),
                    "recording_audio": String(self.audioRecorder.isRecording),
                    "recording_video": String(self.videoRecorder.isRecording),
                    "transcribing": String(self.ambientCaptions.isActive),
                    "translating": String(self.liveTranslation.isActive),
                ]
            },
            deviceCapabilities: { [weak self] in
                guard let self else { return [:] }
                // What is *currently* true, not what the app theoretically has.
                return [
                    "camera": String(self.isConnected),
                    "display": String(self.glassesDisplay.deviceSupportsDisplay()),
                    "speak": "true",
                    "audio_recording": "true",
                    "video_recording": String(self.isConnected),
                    "transcription": "true",
                    "translation": "true",
                    "notes": "true",
                ]
            },
            addNote: { [weak self] text in
                guard let self else { throw RemoteInvokeError.unavailable }
                // A remote caller's note still goes through the authority; the remote-invoke
                // consent gate above it decides *who* may ask, not what may run unchecked.
                switch await self.nativeToolRouter.execute(
                    .root(name: "save_note", arguments: ["content": text], origin: .appInternal)) {
                case .completed(let confirmation): return confirmation
                case .rejected, .failedBeforeExecution, .outcomeUnknown:
                    throw RemoteInvokeError.unavailable
                }
            },
            getTranscript: { [weak self] in
                guard let self else { return "" }
                // History is newest-first; reply chronologically, bounded.
                return self.ambientCaptions.captionHistory.prefix(20).reversed()
                    .map { $0.text }.joined(separator: "\n")
            },
            stopAll: { [weak self] in
                guard let self else { return }
                self.speechService.stopSpeaking()
                if self.audioRecorder.isRecording { _ = await self.audioRecorder.stopRecording() }
                if self.videoRecorder.isRecording { _ = await self.videoRecorder.stopRecording() }
                self.stopActiveLiveHints()
                if self.ambientCaptions.isActive { self.ambientCaptions.stop() }
                if self.liveTranslation.isActive { self.liveTranslation.stop() }
            }
        ))
        return RemoteInvokeService(
            environment: .init(
                agentModeEnabled: { Config.agentModeEnabled },
                toggles: { Config.remoteInvokeToggles },
                now: { Date() }
            ),
            executor: executor
        )
    }

    private static func remoteHUDIcon(for name: String?) -> GlassesDisplayService.HUDIcon {
        switch name?.lowercased() {
        case "success": return .success
        case "warning": return .warning
        case "error": return .error
        default: return .info
        }
    }

    // MARK: - OpenClaw Notification Triage

    /// Assess an incoming OpenClaw notification through the agent.
    /// The agent decides: summarize it, query OpenClaw for clarification, or skip.
    func triageOpenClawNotification(_ rawMessage: String) async {
        // BK P0: triaging untrusted gateway output through the LLM (whose CLARIFY/FIX branches call
        // delegateTask) is an autonomous action — don't run it with Agent Mode off.
        guard Config.isOpenClawAgentActive else { return }
        let trimmed = rawMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count > 5 else { return }

        // The notification body is what the wearer's agent was told about their world — the
        // one string this whole path exists to reason over, and never a log field.
        PrivacyLog.gatewayNotification(.triage, characters: trimmed.count)

        let triagePrompt = """
        An automated task from OpenClaw (a background service) produced this output:

        ---
        \(trimmed.prefix(1500))
        ---

        You have four options:
        1. SUMMARY: If this is useful and actionable, summarize in 2-3 chatty spoken sentences. \
        Start with "From OpenClaw:" so the user knows the source. Keep it short and natural.
        2. CLARIFY: If the output is confusing or incomplete but looks like it was trying to do \
        something useful, write a question to send back to OpenClaw for clarification. \
        Start with "CLARIFY:" followed by your question.
        3. FIX: If the output shows an error or the task failed/broke, send a request back to \
        OpenClaw to investigate and fix the issue. Start with "FIX:" followed by what to fix.
        4. SKIP: If the task had nothing to report ("no results", "nothing to do", idle status) \
        or the output is completely useless gibberish. Stay quiet — don't bother the user.

        Quality bar: Only speak to the user if you have something genuinely worth their attention. \
        Idle reports, empty results, and "task completed with no output" are all SKIP.

        Reply with one of: your spoken summary, "CLARIFY: question", "FIX: instruction", or "SKIP".
        """

        do {
            // Plan CU P1: triage runs on OpenClaw's schedule, not the wearer's, and traverses the
            // same `sendMessage` / `runToolLoop` a voice turn does — see `TurnRecorder.offTurn`.
            let response = try await TurnRecorder.offTurn {
                try await llmService.sendMessage(
                    triagePrompt,
                    memoryContext: memoryContextForPrompt(query: triagePrompt),
                    agentContext: currentAgentContext
                )
            }

            let cleaned = response.trimmingCharacters(in: .whitespacesAndNewlines)

            if cleaned.uppercased() == "SKIP" || cleaned.uppercased().hasPrefix("SKIP") {
                PrivacyLog.gatewayOperation("triage.skip", outcome: .succeeded)
                return
            }

            if cleaned.uppercased().hasPrefix("CLARIFY:") {
                let question = String(cleaned.dropFirst(8)).trimmingCharacters(in: .whitespacesAndNewlines)
                PrivacyLog.gatewayOperation("triage.clarify", outcome: .succeeded,
                                           characters: question.count)
                await clarifyWithOpenClaw(originalMessage: trimmed, question: question)
                return
            }

            if cleaned.uppercased().hasPrefix("FIX:") {
                let instruction = String(cleaned.dropFirst(4)).trimmingCharacters(in: .whitespacesAndNewlines)
                PrivacyLog.gatewayOperation("triage.fix", outcome: .succeeded,
                                           characters: instruction.count)
                await requestOpenClawFix(originalMessage: trimmed, instruction: instruction)
                return
            }

            // Agent summarized — deliver it
            lastResponse = cleaned
            agentNotificationQueue.enqueue(
                message: cleaned,
                source: "OpenClaw",
                priority: .medium
            )
        } catch {
            PrivacyLog.gatewayFailed(.request, SafeErrorSummary(error))
        }
    }

    /// Query OpenClaw for clarification on a confusing notification, then re-triage.
    private func clarifyWithOpenClaw(originalMessage: String, question: String) async {
        guard Config.isOpenClawConfigured else {
            PrivacyLog.gatewayConnection(.notConfigured)
            return
        }

        let clarifyPrompt = """
        A background task produced this output, and I need clarification:

        Original output: \(originalMessage.prefix(500))

        My question: \(question)

        Please explain briefly what this task was doing and what the result means for the user.
        """

        let result = await openClawBridge.delegateTask(task: clarifyPrompt)

        switch result {
        case .success(let clarification):
            PrivacyLog.gatewayOperation("triage.clarify", outcome: .succeeded,
                                       characters: clarification.count)

            // Now summarize the clarified version for the user
            let summaryPrompt = """
            OpenClaw originally sent this notification:
            \(originalMessage.prefix(500))

            When asked for clarification, it explained:
            \(clarification.prefix(500))

            Summarize this for the user in 2-3 chatty spoken sentences. \
            Start with "From OpenClaw:" so they know the source. Keep it natural and brief.
            """

            do {
                // Off-turn for the same reason as the triage call above.
                let summary = try await TurnRecorder.offTurn {
                    try await llmService.sendMessage(
                        summaryPrompt,
                        memoryContext: memoryContextForPrompt(query: summaryPrompt),
                        agentContext: currentAgentContext
                    )
                }
                let cleaned = summary.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !cleaned.uppercased().hasPrefix("SKIP") else { return }

                lastResponse = cleaned
                agentNotificationQueue.enqueue(
                    message: cleaned,
                    source: "OpenClaw",
                    priority: .medium
                )
            } catch {
                PrivacyLog.gatewayFailed(.request, SafeErrorSummary(error))
            }

        case .failure:
            // The failure is a prose string composed by whatever refused the call — the same
            // shape batch 4 left without a parameter on the offline sink.
            PrivacyLog.gatewayOperation("triage.clarify", outcome: .failed)
        }
    }

    /// Send a fix request to OpenClaw when a task is broken, then optionally notify user.
    private func requestOpenClawFix(originalMessage: String, instruction: String) async {
        guard Config.isOpenClawConfigured else { return }

        let fixPrompt = """
        A background task produced an error or broken output. Please investigate and fix if possible.

        Original output: \(originalMessage.prefix(500))

        Issue to fix: \(instruction)

        Try to resolve the issue. If you can fix it, explain what you did briefly. \
        If you can't, explain why.
        """

        let result = await openClawBridge.delegateTask(task: fixPrompt)

        switch result {
        case .success(let response):
            PrivacyLog.gatewayOperation("triage.fix", outcome: .succeeded,
                                       characters: response.count)
            // Only tell the user if the fix is noteworthy
            let briefCheck = response.lowercased()
            let isNoteworthy = briefCheck.contains("fixed") ||
                briefCheck.contains("resolved") ||
                briefCheck.contains("updated") ||
                briefCheck.contains("can't") ||
                briefCheck.contains("cannot")
            if isNoteworthy {
                // Re-triage the fix response (single level — won't recurse)
                lastResponse = response
                agentNotificationQueue.enqueue(
                    message: "From OpenClaw: \(String(response.prefix(300)))",
                    source: "OpenClaw fix",
                    priority: .low
                )
            }
        case .failure:
            PrivacyLog.gatewayOperation("triage.fix", outcome: .failed)
        }
    }

    // MARK: - Quick Disconnect

    // MARK: - Connect & Listen

    /// The talk capsule's action — and the widget's, the watch's, the Dynamic Island's,
    /// `avenkin://connect`'s and the Siri/Shortcuts connect actions'. Phone-first
    /// (`TalkEntryPolicy`): it starts a turn now, on the phone when the glasses are away, and never
    /// tries to register glasses or reports a glasses error. A link that is coming up gets a short
    /// wait; glasses the wearer stood down are resumed.
    func connectAndListen() async {
        switch TalkEntryPolicy.decide(link: glassesPhase, stoodDown: glassesStoodDown).action {
        case .resumeGlassesThenTalk:
            resumeGlasses()
        case .awaitLinkThenTalk:
            let polls = Int(TalkEntryPolicy.linkWaitSeconds * 4)
            for _ in 0..<polls where !isConnected && glassesPhase.isConnecting {
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
        case .talk:
            break
        }
        await startTalking()
    }

    /// Start a turn on whatever microphone there is — the one entry the capsule, the push-to-talk
    /// tile and `connectAndListen()` share. A wake-word listener still running would contend for
    /// the engine the turn needs, so it is stopped first.
    func startTalking() async {
        wakeWordService.stopListening()
        try? await Task.sleep(nanoseconds: 100_000_000)
        await handleWakeWordDetected(manual: true)
    }

    /// Whether the always-on wake-word listener holds the glasses' own mic open — the only thing
    /// an automatic stand-down exists to release (`GlassesSleepPolicy`). With idle listening on
    /// the iPhone (Plan GU, the default) it does not, and nothing stands down on its own.
    private var idleHoldsGlassesMic: Bool {
        GlassesSleepPolicy.holdsGlassesMic(
            alwaysOnListening: GlassesSleepPolicy.alwaysOnListening(listeningEnabled: listeningEnabled,
                                                                    silentMode: Config.silentMode),
            idleListensOnGlasses: wakeWordService.currentIdlePlan().holdsGlassesMic)
    }

    /// Start the silence countdown for idle glasses (`GlassesSleepPolicy`): only with the
    /// always-on listener running, and not for glasses being worn unless the wearer opted in.
    private func startAutoSleepTimer() {
        cancelAutoSleepTimer()
        let minutes = Config.autoSleepMinutes
        guard GlassesSleepPolicy.shouldArmSilenceSleep(
            holdsGlassesMic: idleHoldsGlassesMic, autoSleepMinutes: minutes,
            worn: glassesService.isWorn,
            sleepWhenQuietWhileWorn: Config.sleepWhenQuietWhileWorn) else { return }

        autoSleepTask = Task { @MainActor [weak self] in
            let seconds = UInt64(minutes) * 60
            try? await Task.sleep(nanoseconds: seconds * 1_000_000_000)
            guard let self, !Task.isCancelled else { return }
            self.autoSleepTask = nil
            // Re-checked here: they may have put the glasses on, or switched listening off.
            guard GlassesSleepPolicy.silenceSleepFires(
                holdsGlassesMic: self.idleHoldsGlassesMic, idle: self.glassesIdle,
                inUse: self.isConnected, worn: self.glassesService.isWorn,
                sleepWhenQuietWhileWorn: Config.sleepWhenQuietWhileWorn) else { return }
            PrivacyLog.device(.glasses, .autoSleepFired, minutes: minutes)
            self.disconnectGlasses(reason: .automatic)
        }
        PrivacyLog.device(.glasses, .autoSleepArmed, minutes: minutes)
    }

    private var doffGraceTask: Task<Void, Never>?

    /// The glasses were put on or taken off (or stopped saying), link up (`GlassesSleepPolicy`).
    private func glassesWornChanged(_ worn: Bool?) {
        switch worn {
        case true?:
            doffGraceTask?.cancel()
            doffGraceTask = nil
            // Back on the face after the app stood down on its own: in use again, no tap. The
            // wearer's own Disconnect is not lifted here.
            if glassesUse.standDownReason == .automatic {
                addDebugEvent("Glasses put back on — resuming")
                glassesUse.donned()
                applyGlassesUse()
            }
            // Worn glasses do not sleep for silence unless the wearer opted in.
            if !GlassesSleepPolicy.silenceRuleApplies(
                worn: true, sleepWhenQuietWhileWorn: Config.sleepWhenQuietWhileWorn) {
                cancelAutoSleepTimer()
            }
        case false?:
            let seenWorn = glassesService.snapshot.seenWornThisConnection
            guard doffGraceTask == nil,
                  GlassesSleepPolicy.doffGraceApplies(holdsGlassesMic: idleHoldsGlassesMic,
                                                      worn: false, inUse: isConnected,
                                                      seenWornThisConnection: seenWorn) else {
                // Plan LT §7: "off" before this connection read "on" is logged, nothing more.
                if !seenWorn, idleHoldsGlassesMic, isConnected {
                    PrivacyLog.device(.glasses, .doffBeforeDon)
                }
                return
            }
            doffGraceTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(GlassesSleepPolicy.doffGraceSeconds * 1_000_000_000))
                guard let self, !Task.isCancelled else { return }
                self.doffGraceTask = nil
                guard GlassesSleepPolicy.doffGraceApplies(
                    holdsGlassesMic: self.idleHoldsGlassesMic, worn: self.glassesService.isWorn,
                    inUse: self.isConnected,
                    seenWornThisConnection: self.glassesService.snapshot.seenWornThisConnection) else { return }
                self.addDebugEvent("Glasses taken off — standing down")
                self.disconnectGlasses(reason: .automatic)
            }
        case nil:
            // The device stopped saying: no grace to run, and the silence rule is the fallback.
            doffGraceTask?.cancel()
            doffGraceTask = nil
            if glassesIdle && autoSleepTask == nil { startAutoSleepTimer() }
        }
    }

    private func cancelAutoSleepTimer() {
        autoSleepTask?.cancel()
        autoSleepTask = nil
    }

    /// Tear down all glasses-dependent services in one tap, and stand the app down from the
    /// glasses. A `.user` stand-down (Disconnect) lifts only on an explicit connect or the link
    /// dropping; an `.automatic` one (taken off, silent too long — `GlassesSleepPolicy`) also lifts
    /// when the glasses are put back on. OpenClaw bridge and agent tasks continue server-side.
    func disconnectGlasses(reason: GlassesUse.StandDownReason = .user) {
        guard isConnected else { return }

        // Plan FF P1/PR3: cancel a live-session startup still in flight — there is nothing to
        // start into a disconnect. Not a *user stop* of the assistant, though: the wearer put the
        // glasses down, they did not ask the assistant to stay down, so this does not latch.
        liveActivator.noteSessionEndedExternally()

        // Stand down. The link is not ours to drop — the SDK has no app-side disconnect — so the
        // wearer's request is kept beside it (`GlassesUse`), and `isConnected` goes false here.
        // Its didSet runs the hardware teardown once: speech, wake word, live sessions, the frame
        // pin, the camera stream. An explicit connect, or the link dropping, lifts it.
        standDownGlasses(reason)

        // Beyond the hardware teardown: recording, ambient features, the conversation thread.
        if videoRecorder.isRecording {
            Task { _ = await videoRecorder.stopRecording() }
        }
        // Audio recording intentionally continues across glasses disconnects —
        // the mic falls back to the phone so the meeting capture keeps going.

        // Stop ambient features that use mic/speakers
        stopActiveLiveHints()
        if ambientCaptions.isActive { ambientCaptions.stop() }

        // End conversation thread — through the job chokepoint, because putting the glasses down
        // mid-job is not finishing the job, and the thread the technician comes back to has to be
        // the same one (Plan FO P1).
        guidedJobFlow.endThreadForDisconnect()

        // Update live activity
        liveActivityManager.end()

        PrivacyLog.app(.quickDisconnect)
    }

    func returnToWakeWord() async {
        // Last of all — after the re-arm — the car screen settles its audio session, so its release
        // is the final word on a conversation that ended in the car.
        defer { CarPlaySceneDelegate.current?.appFinishedEndingConversation() }
        // Capture whether we were in a conversation before resetting state.
        // If the user was actively talking, always restart wake word — even in
        // silent mode (silent mode only suppresses the *initial* auto-start).
        let wasInConversation = inConversation

        isListening = false
        inConversation = false
        // Whatever is said after this isn't the answer to a question the microphone was opened for.
        toolConfirmationCoordinator.stopTakingSpokenWords()
        // No mode, or the one the wearer had before a result's reply borrowed this conversation.
        activePersona = agentNotificationQueue.noticeMode.modeAfterConversation
        manuallyTriggered = false
        pendingAgentTurn = false
        // Plan OD P4: only while the question is still to come. A turn that has taken the flag is
        // using the camera, and in push-to-talk this runs while that turn is still going.
        if talkAboutView.isArmed { cameraService.endGlassesPhotoPreparation() }
        talkAboutView.clear()
        wakeWordService.listenForStop = false
        let resumedMedia = nowPlayingAtStart
        nowPlayingAtStart = nil
        let skipsTone = skipNextDisconnectTone
        skipNextDisconnectTone = false

        // An ask started from an App Intent brought up a Live Activity so iOS would let it record
        // (`startAskWithoutWakeWord`). With always-on listening off nothing else keeps one, so it
        // ends with the conversation; with listening on, the listener's own activity stays.
        if !listeningEnabled { liveActivityManager.end() }

        // Plan GU §3 — the hand-back, in order (`TurnAudioRelease`): the app's own audio first
        // (tone, then "Resuming <media>" — before the release, so it no longer re-pauses the app
        // it names), then the engine down, then a real deactivation with notify so Podcasts or
        // Music resume, then the re-arm into the idle plan — or nothing left running at all.
        let decision = WakeRearmPolicy.decide(rearmInputs(wasInConversation: wasInConversation))
        let rearm = decision == .restart
        // Push-to-talk re-arms "because they were just talking", but the listener refuses push-to-
        // talk anyway — so the engine is wanted only when a listener will actually run.
        let listenerWanted = rearm && !Config.silentMode
        // How long the wearer's sound for the end runs (Plan OO), 0 for none. The standard pair is
        // the one the waits below were made for, so with it they are what they always were.
        let endedSeconds: @MainActor () -> TimeInterval = { [self] in
            skipsTone ? 0 : speechService.endedSoundSeconds
        }
        let overtaken: @MainActor () -> Bool = { [self] in
            inConversation && ConversationSoundTiming.endedHold(seconds: endedSeconds()) > 0
        }
        let released = await TurnAudioRelease.run(.init(
            playDisconnectTone: { [self] in
                guard !skipsTone else { return }
                speechService.playConversationSound(.ended)
            },
            announceResumingMedia: { [self] in
                // Announce what's resuming (e.g. "Resuming Hardcore History by Dan Carlin")
                guard let media = resumedMedia else { return false }
                let hold = ConversationSoundTiming.endedHold(seconds: endedSeconds())
                if hold > 0 {
                    try? await Task.sleep(nanoseconds: UInt64(hold * 1_000_000_000))
                    if overtaken() { return true }
                }
                await speechService.speak(String(localized: "Resuming \(media.displayName)."), source: .acknowledgement)
                return true
            },
            settle: {
                let settle = ConversationSoundTiming.endedSettle(seconds: endedSeconds(),
                                                                 standard: TurnAudioRelease.toneSettleSeconds)
                try? await Task.sleep(nanoseconds: UInt64(settle * 1_000_000_000))
            },
            stopRecognizerAndEngine: { [self] in
                wakeWordService.stopConversationEngine(listenerWanted: listenerWanted)
            },
            handBack: { [self] in await wakeWordService.handBackConversationAudio() },
            rearm: { [self] in
                wakeRearmRetry?.cancel()
                wakeRearmRetry = nil
                await armWakeWord()
            },
            stayReleased: { [self] in wakeWordService.ensureReleasedAfterTurn() },
            overtaken: overtaken
        ), rearm: rearm)
        // The wearer began another conversation during the sound: its own end does the rest.
        guard released else { return }
        updateLiveActivity()
        // The saved conversation carries on: the next turn joins it (`JobThreadPolicy`). A new one
        // starts only on an explicit New conversation or after the idle gap, decided when the
        // next turn begins. In push-to-talk this runs before the reply has arrived — the reply is
        // filed by thread id, so it lands with its question whatever happens here.
        guidedJobFlow.endThreadForVoiceReturn()

        switch decision {
        case .skip(let reason):
            PrivacyLog.app(.listeningDisabled, detail: PrivacyToken(reason.rawValue))
            if reason.isRecoverable {
                scheduleWakeRearm(after: reason, wasInConversation: wasInConversation)
            }
            return
        case .restart:
            break   // re-armed inside the release, after the hand-back
        }
    }

    /// The re-arm decision's inputs — see `voiceInputAvailable()`.
    private func rearmInputs(wasInConversation: Bool) -> WakeRearmPolicy.Inputs {
        WakeRearmPolicy.Inputs(listeningEnabled: listeningEnabled,
                               silentMode: Config.silentMode,
                               wasInConversation: wasInConversation,
                               voiceInputAvailable: voiceInputAvailable(),
                               micMuted: micMuted)
    }

    /// Whether voice may open a microphone on its own — the wake word on launch, foreground,
    /// unmute, the listening toggle, the end-of-turn re-arm.
    ///
    /// Phone-first: the phone's mic is always a good device, so glasses being away (or never
    /// added) is not a reason to keep it shut. The one glasses-shaped reason is the wearer's own
    /// Disconnect: stood down, nothing re-opens a mic — not even with a Bluetooth route present —
    /// until they connect again or the glasses go away (`GlassesUse.voiceInputAvailable`).
    ///
    /// And not during setup. Coming to the front ran the foreground restart with setup on screen, so
    /// iOS asked for the microphone over the first page, and once allowed the app listened all the
    /// way through setup (two TestFlight reports, build 858).
    func voiceInputAvailable() -> Bool {
        WakeAutoRestartPolicy.voiceInputAvailable(setupShowing: setupShowing,
                                                  glassesAllowIt: glassesUse.voiceInputAvailable)
    }

    /// Open the wake-word listener, reporting failure the way the wearer can act on.
    ///
    /// Plan KD P1: a start refused while the app is not in front (the end-of-turn re-arm racing
    /// the app into the background, build 581) is recorded but shows no instruction — the
    /// foreground re-arm is what fixes it. Either way the failure is cleared by the next listener
    /// that starts (`noteWakeListenerRunning`).
    func armWakeWord() async {
        do {
            try await wakeWordService.startListening()
        } catch {
            let appActive = UIApplication.shared.applicationState == .active
            PrivacyLog.wakeWord(.listenAttemptFailed,
                                reason: PrivacyToken(appActive ? "foreground" : "background"),
                                error: SafeErrorSummary(error))
            wakeListenerFailed = true
            if let message = (error as? SystemRequestRefusal)?.errorDescription
                ?? WakeListenerFailurePolicy.message(appActive: appActive) {
                errorMessage = message
                errorMessageIsListenerFailure = true
            }
        }
    }

    /// The foreground's restart of the wake-word listener, through the same failure reporting as
    /// every other re-arm. The caller has already read the master switch (`WakeAutoRestartPolicy`).
    func restartWakeWordOnForeground() async {
        await armWakeWord()
    }

    /// A listener started: the microphone works, so the failure it replaced is over.
    private func noteWakeListenerRunning() {
        if wakeListenerFailed { wakeListenerFailed = false }
        if errorMessageIsListenerFailure { errorMessage = nil }
    }

    /// Try again, a bounded number of times, after a skip whose condition can clear on its own.
    ///
    /// The events that clear it re-arm on their own (the route-change handler, the reconnect
    /// handler, `isConnected`'s smart-connect branch). This covers the gap before one of them
    /// arrives — and the case where none does, because the route never actually changed and the
    /// app had simply stopped believing in the glasses.
    private func scheduleWakeRearm(after reason: WakeRearmPolicy.SkipReason,
                                   wasInConversation: Bool) {
        wakeRearmRetry?.cancel()
        PrivacyLog.app(.listeningRearmScheduled, detail: PrivacyToken(reason.rawValue))
        wakeRearmRetry = Task { @MainActor [weak self] in
            for delay in WakeRearmPolicy.retryDelays {
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                guard !Task.isCancelled, let self else { return }
                // Something else got there first — a reconnect, a new conversation, the wearer
                // tapping the mic. Nothing to re-arm.
                guard !self.wakeWordService.isListening, !self.inConversation, !self.isProcessing else { return }
                // Still the same turn's re-arm: push-to-talk's "they were just talking" allowance
                // belongs to the turn that was skipped, not to the moment the retry fires.
                switch WakeRearmPolicy.decide(
                    self.rearmInputs(wasInConversation: wasInConversation)) {
                case .restart:
                    PrivacyLog.app(.listeningRearmed, detail: PrivacyToken(reason.rawValue))
                    await self.armWakeWord()
                    return
                case .skip(let current) where !current.isRecoverable:
                    // The wearer has since turned listening off (or muted): stop asking.
                    PrivacyLog.app(.listeningRearmAbandoned, detail: PrivacyToken(current.rawValue))
                    return
                case .skip:
                    continue
                }
            }
            PrivacyLog.app(.listeningRearmAbandoned, detail: PrivacyToken(reason.rawValue))
        }
    }
}

// MARK: - Now Playing Snapshot

struct NowPlayingSnapshot {
    let title: String?
    let artist: String?
    let albumTitle: String?

    /// Read what's currently playing from MPNowPlayingInfoCenter.
    static func current() -> NowPlayingSnapshot? {
        let info = MPNowPlayingInfoCenter.default().nowPlayingInfo
        guard let info, !info.isEmpty else { return nil }
        // The temple-tap trigger's silent claim (Plan CH) must not read back as user media.
        guard !SilentNowPlayingClaimer.isOwnInfo(info) else { return nil }
        let title = info[MPMediaItemPropertyTitle] as? String
        let artist = info[MPMediaItemPropertyArtist] as? String
        let album = info[MPMediaItemPropertyAlbumTitle] as? String
        guard title != nil || artist != nil else { return nil }
        return NowPlayingSnapshot(title: title, artist: artist, albumTitle: album)
    }

    /// One-line description, e.g. "Hardcore History by Dan Carlin" or "Blinding Lights by The Weeknd"
    var displayName: String {
        switch (title, artist) {
        case let (t?, a?): return "\(t) by \(a)"
        case let (t?, nil): return t
        case let (nil, a?): return "something by \(a)"
        default: return "what you were listening to"
        }
    }

    /// Short context string injected into the system prompt.
    var promptContext: String {
        var parts: [String] = []
        if let t = title  { parts.append("title: \"\(t)\"") }
        if let a = artist { parts.append("artist: \"\(a)\"") }
        if let al = albumTitle, al != title { parts.append("album: \"\(al)\"") }
        return "NOW PLAYING (paused when user spoke): \(parts.joined(separator: ", ")). If the user asks about the song, podcast, or what was playing, you already know this."
    }
}
