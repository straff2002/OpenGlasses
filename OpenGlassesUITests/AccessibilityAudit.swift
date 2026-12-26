import XCTest

// MARK: - Launch state

/// The launch arguments that put the app into a known state (see `UITestSupport` in the app
/// target). They seed persisted state and nothing else — no screen behaves differently under
/// them, and none of this compiles into a Release build.
enum LaunchState: String {
    case workizFixture = "-UITestWorkizFixture"
    case freshInstall = "-OGUITestFreshInstall"
    case configured = "-OGUITestConfigured"
    case seedCaptions = "-OGUITestSeedCaptions"
    case seedConversations = "-OGUITestSeedConversations"
    case seedConversationList = "-OGUITestSeedConversationList"
    case reinstall = "-OGUITestReinstall"
    /// Field Assist entitled and switched on, with no job open.
    case fieldAssist = "-OGUITestFieldAssist"
    /// The above, plus one finished job in the history.
    case seedFieldHistory = "-OGUITestSeedFieldHistory"
    /// The above, plus a job open with a number, a machine and two tasks on it.
    case seedFieldJob = "-OGUITestSeedFieldJob"
    /// The open job as above, with photographs on it — what the close-job evidence review needs
    /// in order to have anything to review.
    case seedFieldPhotos = "-OGUITestSeedFieldPhotos"
    /// The open job as above, with one length-capped clip on it — what the Photos-and-clips
    /// section and the review's clip row need in order to have anything to measure (Plan FO P2b).
    case seedFieldClips = "-OGUITestSeedFieldClips"
    /// The finished job carries a customer's signature, so the past job's Customer acceptance
    /// block has something in it to audit (Plan FO P2c).
    case seedFieldSignOff = "-OGUITestSeedFieldSignOff"
    /// The finished job carries a saved debrief and three reports are staged in the delivery
    /// queue, so the past job's Debrief section and the Job tab's send card both have something
    /// on screen (Plan FO P3b). Staged, never sent.
    case seedFieldSends = "-OGUITestSeedFieldSends"
    /// Two jobs ahead later today and one tomorrow, for the job-day card (Plan HB).
    case seedFieldDay = "-OGUITestSeedFieldDay"
    /// My Day on and loaded with a full card's worth of rows.
    case seedMyDay = "-OGUITestSeedMyDay"
    /// Plan FS PR2 — the vault-link review sheet, signed and unverified, and a vault already
    /// received from a link so its row shows the badge.
    case vaultLinkSigned = "-OGUITestVaultLinkSigned"
    case vaultLinkUnverified = "-OGUITestVaultLinkUnverified"
    case vaultReceivedBadge = "-OGUITestVaultReceivedBadge"
    /// With `seedFieldJob`, the open job runs the example bottling-line procedure, answered
    /// through its first step (Plan MN P2).
    case seedProcedure = "-OGUITestSeedProcedure"
    /// Dark appearance, for the half of a screenshot pass that is about the dark palette.
    case darkAppearance = "-OGUITestDarkAppearance"
    /// One goal part-way through and a morning's activity trail (Plan IW P2).
    case seedGoals = "-OGUITestSeedGoals"
    /// With `seedMyDay`, two ready cards, the first with a drafted text (Plan KT P1).
    case seedPreparedCard = "-OGUITestSeedPreparedCard"
    /// A plain stand-in where the platform composer would be, which a simulator cannot show.
    case standInComposer = "-OGUITestStandInComposer"
    /// A published vault's managed row — partner, version, manual checklist — on a sheet (Plan LV).
    case publishedVaultRows = "-OGUITestPublishedVaultRows"
    /// A fixture vault's draft review screen, drawn over the app (Plan LW P1).
    case vaultAuthoring = "-OGUITestVaultAuthoring"
    /// A subscriber's phone with no vault, and the setup it offers (Plan NN P1).
    case vaultSetup = "-OGUITestVaultSetup"
    /// The Memory screen over the run's own stores, with an invented paste ready to import (Plan NZ P1).
    case assistantImport = "-OGUITestAssistantImport"
    /// With `assistantImport`, tours already on the phone for a trip to join (Plan NZ P6).
    case assistantImportTours = "-OGUITestAssistantImportTours"
    /// The live-hints demo asks its first question and then stays as it is, for an audit.
    case liveHintsDemoHeld = "-OGUITestLiveHintsDemoHeld"
    /// The report screen on made-up reports (Plan NO P2).
    case reportScreen = "-OGUITestReportScreen"
    /// Buttons that hand the app an invented tour file (Plan OG P1).
    case tourFile = "-OGUITestTourFile"
    /// With `tourFile`, two buttons in place of the seven: a booking email with a tour already here
    /// for it, and the trip reminders (Plan OK P2).
    case tripReminders = "-OGUITestTripReminders"
    /// Plan ND P2: with `freshInstall`, the managed first run for an invented company.
    case managedOnboarding = "-OGUITestManagedOnboarding"
}

// MARK: - Deferrals

/// An audit finding this phase is deliberately not failing on, with the reason it isn't.
///
/// Never a blanket ignore: a deferral names the audit types it covers, the surface it covers them
/// on, and where the work actually lives. Anything outside that still fails, so a *new* problem on
/// a deferred screen is still caught.
struct AuditDeferral {
    let types: XCUIAccessibilityAuditType
    let reason: String
    /// Extra narrowing beyond the audit type — used where only some elements on a screen are
    /// deferred. Defaults to "every element of these types on this screen".
    let matches: (XCUIAccessibilityAuditIssue) -> Bool

    init(
        types: XCUIAccessibilityAuditType,
        reason: String,
        matches: @escaping (XCUIAccessibilityAuditIssue) -> Bool = { _ in true }
    ) {
        self.types = types
        self.reason = reason
        self.matches = matches
    }

    // The three session-surface deferrals this file used to carry — the surface's type scale and
    // colour pairs, the status card's ~33×25 connection pills, and the captions overlay's missing
    // ground plus its ~20pt speaker chip — are **gone rather than relaxed**. The phase they were
    // waiting for restyled that surface: the pills and the chip carry real 44pt targets around
    // their drawn artwork, the caption stack has an opaque media panel under it, and every colour on
    // the screen reads from an audited token. `SessionSurfaceAccessibilityTests` now runs Dynamic
    // Type, clipping, hit regions, traits and descriptions there unfiltered; contrast is the one
    // check that still needs a filter, for a reason that is about the tool — see
    // `contrastThroughGlass`.

    /// Contrast measured *through* Liquid Glass.
    ///
    /// The session surface is the one screen in the app built out of translucent chrome: the
    /// control dock, the hero capsule, the status card and its connection pills are all
    /// `glassEffect`. The audit reports text on them as failing contrast, and the rendered pixels
    /// say otherwise — measured rather than argued, by sampling the screenshot the simulator
    /// produces: the capsule's label ("Tap & Talk", `Color(.label)` on the capsule's glass)
    /// comes out at **20.5:1**, black on near-white.
    ///
    /// The mechanism is visible in what else trips it. A 0.8-alpha caption panel tripped it too,
    /// on a stack whose pixels measure 8.8–11.5:1, and went away when the panel became opaque —
    /// so the check is reading the *declared* background rather than the composite, and any
    /// translucent ground looks like no ground at all to it. It is the same property DF P4
    /// recorded for content scrolled under the translucent tab bar, and the reason that deferral
    /// exists too.
    ///
    /// Deliberately narrow. It covers `.contrast` on this surface and nothing else: Dynamic Type,
    /// clipping, hit regions, traits and descriptions all stay live here, which is where a real
    /// regression on this screen shows up. And the colour work itself is asserted twice over
    /// without this audit — every pair the palette paints is walked by `OGDesignContrastTests` in
    /// both schemes, and after DG P4 nothing on this surface is hand-painted, so there is no
    /// colour here that the headless suite does not already measure.
    static let contrastThroughGlass = AuditDeferral(
        types: .contrast,
        reason: "Text on the session surface's Liquid Glass chrome. The audit samples the declared "
            + "background rather than the composite, so any translucent ground reads as no ground: "
            + "the capsule's label measures 20.5:1 in the rendered pixels. Every other audit type "
            + "stays live on this screen, and the palette's own pairs are asserted headlessly."
    )

    /// A caption in the history is *readable text made focusable*, not a control.
    ///
    /// DF P2 decided this surface is a swipeable history rather than a live region, which means
    /// each past line is its own accessibility element so a VoiceOver user can go back through
    /// what was said. The audit sees an element and asks whether a finger could hit it — but there
    /// is nothing to hit: the line has no action, and the 44pt floor is a *pointer-target*
    /// criterion. Growing every caption row to 44pt would push the stack apart to satisfy a check
    /// on something that is not a target.
    ///
    /// Scoped to non-buttons for exactly that reason, and it is a real scope rather than a
    /// formality: the speaker chip beside these lines *is* a button, it is the control this phase
    /// grew to 44pt, and it still fails this audit if it ever shrinks back.
    static let focusableCaptionHistory = AuditDeferral(
        types: .hitRegion,
        reason: "A caption-history line is focusable text, not a control — it has no action, so "
            + "the 44pt pointer-target floor does not apply to it. Scoped to non-button elements, "
            + "so the speaker chip beside it is still held to the floor.",
        matches: { $0.element?.elementType != .button }
    )

    /// Stock `Form` section headers and footers, rendered by the system in its own secondary
    /// grey, sitting on the OGDesign canvas rather than the system grouped background. Correcting
    /// them means styling every section header in the app — a component-level decision recorded
    /// in the plan rather than taken here.
    static let systemFormChrome = AuditDeferral(
        types: [.contrast, .dynamicType],
        reason: "System-rendered Form section headers/footers on the OGDesign canvas measure "
            + "under AA in the system's own secondary grey. Fixing it is an app-wide Form "
            + "styling change; catalogued in the plan for the phase that owns it."
    )

    /// `OGRow`'s subtitle and the quiet button style both use the system `.secondary` label at
    /// footnote size, which the audit reports as *nearly* passing — over AA for large text, under
    /// it for body text. An audited token for secondary copy would touch every screen in the app.
    static let secondaryCopyContrast = AuditDeferral(
        types: .contrast,
        reason: "System `.secondary` at footnote/subheadline size clears AA only as large text. "
            + "An audited secondary-copy token is an app-wide change; catalogued in the plan."
    )

    /// The tab bar is translucent, so an element scrolled underneath it is composited against a
    /// blur of itself. The audit samples the composited pixels and reports a contrast failure on
    /// text that is fully legible where the user actually reads it — `.primary` label copy, which
    /// cannot fail against the canvas. Scoped to the bottom strip by frame, so a genuine contrast
    /// failure anywhere else on the same screen still fails the test.
    static func contentUnderTheTabBar(of app: XCUIApplication) -> AuditDeferral {
        let screen = app.frame
        return AuditDeferral(
            types: .contrast,
            reason: "Element scrolled under the translucent tab bar; the audit measures the "
                + "composited pixels, not the colours the design specifies.",
            matches: { issue in
                guard let frame = issue.element?.frame else { return false }
                return frame.maxY > screen.maxY - 120
            }
        )
    }

    /// Onboarding is drawn *over* the tab view. Since this phase the tabs are
    /// `.accessibilityHidden` while it is up, so VoiceOver no longer walks into them — but the
    /// audit reads the **render** tree, not the VoiceOver tree, so it still measures a session
    /// surface that is behind a full-screen cover. Which is, in passing, why the bug survived
    /// three phases: the tool that would have caught it and the tool that reports it are looking
    /// at different trees.
    ///
    /// This one survives the session-surface restyle, and for a reason that has nothing to do with
    /// the surface's own quality: contrast measured *through* a full-screen cover is contrast
    /// against the wrong ground. The elements behind onboarding are now audited properly on the
    /// Voice tab — which is the right place to measure them, and the reason this stays scoped to
    /// the cover rather than being widened.
    static let appBehindTheOverlay = AuditDeferral(
        types: [.contrast, .dynamicType, .textClipped, .hitRegion],
        reason: "Session-surface elements rendered behind the full-screen onboarding cover. They "
            + "are hidden from VoiceOver; the audit walks the render tree and still sees them, "
            + "compositing them against onboarding rather than against their own screen. Audited "
            + "for real, and undeferred, on the Voice tab."
    )

    /// An `elementDetection` finding the audit could not attach to any element.
    ///
    /// The check renders the screen and looks for text-like pixels it cannot match to an
    /// accessibility element. When it *can* name the element, the finding is actionable and still
    /// fails here. When `issue.element` is nil there is nothing to act on — and in practice that
    /// is the shape it takes when the reading is wrong.
    ///
    /// Measured 2026-09-24 on an iOS 27 simulator, on the first run in which the Job tab's audits
    /// were ever reached. On a quiet host it appeared twice on the evidence review that carries a
    /// clip and never on the photographs-only review beside it; with a second UI-test run loading
    /// the same machine it appeared on the photographs-only review instead, and the clip review
    /// passed. Same audit, same screens, opposite results — it follows the host, not the app. The
    /// screens it lands on do carry text that is deliberately hidden from VoiceOver (a clip's
    /// "0:12" badge, whose row label already opens "Clip, 12 seconds"), which is the sort of thing
    /// the check is looking at; representing it again would add a focus stop that repeats what the
    /// row just said.
    ///
    /// Scoped to unattributed findings only, so an `elementDetection` issue that names an element
    /// still fails on every screen in the app.
    static let unattributedElementDetection = AuditDeferral(
        types: .elementDetection,
        reason: "An elementDetection finding with no element attached. It cannot be acted on, and "
            + "it follows host load rather than the app: the same two screens swap which of them "
            + "reports it depending on what else is running. An attributed finding still fails.",
        matches: { $0.element == nil }
    )

    /// A one-line text field is a one-line text field. At accessibility sizes iOS scrolls the
    /// text inside it rather than growing the row, and the same is true of a `Picker`'s selected
    /// value in a `Form` — so the audit reports both as text that may clip, on every such row in
    /// the app, whatever the app does. Nothing here is the app's to fix; a multi-line API-key
    /// field would be a worse field.
    static let singleLineTextEntry = AuditDeferral(
        types: .textClipped,
        reason: "Single-line text entry and system picker values scroll rather than wrap at "
            + "accessibility sizes — platform behaviour for text fields, not an app decision."
    )

    // `OGRow`'s value width was the fourth deferral here, and it is gone too. The three strings
    // were only competing because they were asked to share one line: above the accessibility
    // threshold the value now sits *under* the title with the row's full width and no line cap,
    // and below it the shipped side-by-side row is untouched. The settings audits no longer
    // filter it.

    /// The onboarding page indicator: three-to-seven 4pt capsules. It is decoration and hidden
    /// from VoiceOver — where in the flow the user is rides on the page title's value — but it is
    /// still a node in the render tree the audit walks, and 4pt of drawn dots will never be a
    /// 44pt target. Growing it means growing the header on a screen whose look another plan owns,
    /// and at AX5 that is height taken directly off the hero the same phase is trying to fit.
    static let decorativePageIndicator = AuditDeferral(
        types: [.hitRegion, .sufficientElementDescription],
        reason: "The onboarding page dots are 4pt of decoration, hidden from VoiceOver, with the "
            + "page position moved onto the page title's value. They are not a control and have "
            + "no target to grow."
    )
}

// MARK: - Base case

/// Shared machinery for every audit in this target.
///
/// The gate is `XCUIApplication.performAccessibilityAudit()`: the same checks Xcode's Accessibility
/// Inspector runs, driven from a test so they run again on every change. It is not a substitute for
/// a person using the app with VoiceOver — it cannot judge whether a label reads *well* — but it
/// does catch the failures that regress silently: an unlabeled control, a missing trait, text that
/// clips at large sizes, a target under 44pt, a colour pair under AA.
class AccessibilityAuditCase: XCTestCase {
    private var permissionMonitor: NSObjectProtocol?

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        permissionMonitor = addUIInterruptionMonitor(withDescription: "Decline unused system permissions") {
            Self.declineUnusedPermission($0)
        }
    }

    override func tearDown() {
        if let permissionMonitor { removeUIInterruptionMonitor(permissionMonitor) }
        permissionMonitor = nil
        super.tearDown()
    }

    private static func declineUnusedPermission(_ alert: XCUIElement) -> Bool {
        // These workflows use seeded media and never need live audio, HomeKit or a position.
        // A fresh Jobs runner can show microphone permission after the HomeKit alert.
        //
        // The app asks for location at every launch until it is answered. XCTest's own handler
        // usually declines it at the first tap, so it went unnoticed; but when it comes up
        // straight after the HomeKit alert XCTest can fail to see whose alert it is ("Failed to
        // construct element query matching interruption"), runs no handler at all, and the alert
        // then covers the app for the rest of the group: every tap misses and an audit reports
        // "Invalid target app". Declining it here does not depend on that handler.
        let known = alert.staticTexts.matching(NSPredicate(
            format: "label CONTAINS[c] %@ OR label CONTAINS[c] %@ OR label CONTAINS[c] %@",
            "Home data", "microphone", "your location"))
        guard known.firstMatch.exists else { return false }
        let decline = alert.buttons.matching(NSPredicate(
            format: "label IN %@", ["Don’t Allow", "Don't Allow"])).firstMatch
        guard decline.exists else { return false }
        decline.tap()
        return true
    }

    // MARK: Launch

    /// Launch the app in a known state, and wait out the launch screen.
    ///
    /// - Parameter contentSizeCategory: a `UICTContentSizeCategory*` name to run the app at. The
    ///   AX5 sweep uses this; everything else runs at the system default.
    /// - Parameter firstShown: what says the app's UI is up; by default any button. A screen whose
    ///   first page has no button (a list at the largest text size, its rows below the fold) names
    ///   its text instead, or this waits 45 s, twice, and relaunches an app that was up all along.
    @discardableResult
    func launch(
        _ states: [LaunchState],
        contentSizeCategory: String? = nil,
        extraArguments: [String] = [],
        firstShown: (XCUIApplication) -> XCUIElement = { $0.buttons.firstMatch }
    ) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-OGUITest"] + states.map(\.rawValue) + extraArguments
        app.launchArguments += ["-ApplePersistenceIgnoreState", "YES"]
        if let contentSizeCategory {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", contentSizeCategory]
        }
        // A simulator can retain an app started outside this runner. Always start a fresh
        // process so this test's launch arguments seed the intended state.
        app.terminate()
        app.launch()
        waitForLaunchScreenToClear(app, until: firstShown(app))
        relaunchIfTheUINeverCameUp(app, until: firstShown(app))
        return app
    }

    /// The first launch in a run installs a large Debug build and starts it cold, and that launch
    /// occasionally produces a process with no UI in it — the app is "running" and its tree is
    /// empty. Every launch after it in the same run comes up in a couple of seconds. Rather than
    /// let the first case of every run fail for a reason that has nothing to do with
    /// accessibility, give it one clean restart before believing it.
    private func relaunchIfTheUINeverCameUp(_ app: XCUIApplication, until shown: XCUIElement) {
        guard !shown.waitForExistence(timeout: 45) else { return }
        app.terminate()
        app.launch()
        waitForLaunchScreenToClear(app, until: shown)
    }

    /// The launch screen covers the app for two seconds and would otherwise be what the first
    /// audit of a run measured — which is exactly what happened on a slow runner: five
    /// "element has no description" findings on the captions-overlay audit, every one of them the
    /// splash's own `StaticText`, still in the tree when the audit ran.
    ///
    /// Two halves fix it. The screen is now `accessibilityHidden`, so it cannot be audited at all;
    /// and the wait no longer depends on a decorative string being *present*, because a hidden
    /// element is not in the tree to wait for. What is waited on instead is the app underneath:
    /// `RootView` hides `MainView` while the splash is up, so an app button existing means the
    /// splash has gone. Match buttons across native navigation presentations, including a
    /// sidebar or vertical tab rail. The old text wait covers builds with an accessible splash.
    /// A notification banner SpringBoard draws over the app is part of the screen the audit
    /// renders but not part of the app's accessibility tree. On CI (run 42357265176) a fresh
    /// simulator's "Ready for Apple Intelligence" banner sat over the Jobs list for about fifteen
    /// seconds, three minutes after boot, and the audit reported its text as an unattributed
    /// "potentially inaccessible text" finding. So a banner is pushed away, and waited out, before
    /// any audit starts. Matched by SpringBoard's banner identifier, or by that banner's own
    /// title in case the identifier changes; with neither on screen this costs one query.
    private func waitForSystemBannersToClear() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let banner = springboard.descendants(matching: .any).matching(NSPredicate(
            format: "identifier == 'NotificationShortLookView' "
                + "OR label CONTAINS 'Ready for Apple Intelligence'"
        )).firstMatch
        guard banner.exists else { return }
        if banner.isHittable { banner.swipeUp() }
        // A free-standing expectation, so a banner that outlasts the wait is logged rather than
        // failing a test whose app did nothing wrong.
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"),
                                             object: banner)
        if XCTWaiter().wait(for: [gone], timeout: 20) != .completed {
            print("[a11y-audit] a system banner was still on screen after 20 s; auditing anyway")
        }
    }

    private func waitForLaunchScreenToClear(_ app: XCUIApplication, until shown: XCUIElement) {
        // HomeKit may ask on a fresh test simulator before any app controls are hittable.
        // These UI workflows use synthetic data and do not need access to a home.
        let systemAlert = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        for _ in 0..<3 {
            guard systemAlert.waitForExistence(timeout: 2),
                  Self.declineUnusedPermission(systemAlert) else { break }
        }
        let splash = app.staticTexts["Voice & Vision AI Assistant"]
        if splash.exists {
            let gone = expectation(for: NSPredicate(format: "exists == false"),
                                   evaluatedWith: splash)
            wait(for: [gone], timeout: 20)
        }
        _ = shown.waitForExistence(timeout: 45)
    }

    // MARK: Audit

    /// Run the audit over whatever is on screen, failing on anything not explicitly deferred.
    ///
    /// - Parameters:
    ///   - screen: what is being audited, for the failure message and the activity name.
    ///   - deferrals: findings this phase is not failing on, each carrying its reason.
    ///   - types: the audit types to run. Defaults to everything.
    func audit(
        _ app: XCUIApplication,
        screen: String,
        deferring deferrals: [AuditDeferral] = [],
        types: XCUIAccessibilityAuditType = .all,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        waitForSystemBannersToClear()
        XCTContext.runActivity(named: "Accessibility audit — \(screen)") { activity in
            var failures: [String] = []
            var deferred: [String] = []
            var failureKinds: Set<AuditFindingKind> = []
            let policy = AuditRetryPolicy.standard
            var attempt = 1
            let confirmation = AuditConfirmationPolicy.standard
            var confirmations = 0
            var firstPassFindings = 0

            while true {
                // Each attempt reports into empty accumulators, so a service that emitted part of
                // a result before timing out cannot leave duplicates or stale findings behind.
                failures.removeAll(keepingCapacity: true)
                deferred.removeAll(keepingCapacity: true)
                failureKinds.removeAll()
                do {
                    try app.performAccessibilityAudit(for: types) { issue in
                        if let deferral = deferrals.first(where: {
                            $0.types.contains(issue.auditType) && $0.matches(issue)
                        }) {
                            deferred.append(Self.describe(issue, note: "deferred — \(deferral.reason)"))
                            return true
                        }
                        failures.append(Self.describe(issue))
                        failureKinds.insert(issue.auditType == .dynamicType ? .dynamicType : .other)
                        return true
                    }
                    // The Dynamic Type check sweeps the app through a dozen text sizes while it
                    // measures, and a step read before the page has finished reflowing reports
                    // every text element of the lagging container as "partially unsupported".
                    // That reading does not reproduce; a fixed-size font does. So a result whose
                    // only new findings are Dynamic Type is measured once more on the same still
                    // screen, and the second pass is the verdict (`AuditConfirmationPolicy`, which
                    // carries the evidence). Both passes are printed; nothing is deferred.
                    if confirmation.shouldMeasureAgain(findingKinds: failureKinds,
                                                       confirmationsSoFar: confirmations) {
                        firstPassFindings = failures.count
                        let text = failures.joined(separator: "\n\n")
                        activity.add(XCTAttachment(string: "First pass — not yet believed:\n\n\(text)"))
                        print("[a11y-audit] \(screen): \(failures.count) Dynamic Type finding(s) on "
                              + "the first pass and nothing else; measuring again on the still "
                              + "screen in \(Int(confirmation.settleDelay))s before believing "
                              + "them\n\(text)")
                        confirmations += 1
                        Self.pause(for: confirmation.settleDelay)
                        continue
                    }
                    break
                } catch {
                    // Xcode's audit service sometimes times out before returning any findings on
                    // a cold, loaded CI simulator. That infrastructure error, and only that one,
                    // is retried a bounded number of times with a short backoff
                    // (`AuditRetryPolicy`). A real finding comes through the handler above and is
                    // never retried or filtered here.
                    let timedOut = AuditRetryPolicy.isAuditTimeout(error)
                    if timedOut, let delay = policy.delay(afterTimedOutAttempt: attempt) {
                        print("[a11y-audit] \(screen): audit service timed out on attempt "
                              + "\(attempt) of \(policy.maxAttempts); retrying in "
                              + "\(Int(delay))s")
                        Self.pause(for: delay)
                        attempt += 1
                        app.activate()
                        continue
                    }
                    let exhausted = timedOut
                        ? " (timed out on all \(policy.maxAttempts) attempts)" : ""
                    XCTFail("\(screen): the audit itself failed to run\(exhausted) — \(error)",
                            file: file, line: line)
                    return
                }
            }

            if attempt > 1 {
                print("[a11y-audit] \(screen): audit completed on attempt \(attempt) of "
                      + "\(policy.maxAttempts) after retrying")
            }

            if confirmations > 0 {
                // Said either way, so a CI log shows how often the sweep is being caught
                // mid-reflow — a rising count is a runner getting slower, and worth knowing.
                if failures.isEmpty {
                    print("[a11y-audit] \(screen): the \(firstPassFindings) first-pass Dynamic Type "
                          + "finding(s) did not reproduce on the second pass — a reading taken "
                          + "mid-reflow during the audit's own size sweep, not a defect")
                } else {
                    print("[a11y-audit] \(screen): the Dynamic Type findings reproduced on the "
                          + "second pass (\(failures.count) of \(firstPassFindings)) — failing")
                }
            }

            if !deferred.isEmpty {
                let text = deferred.joined(separator: "\n\n")
                activity.add(XCTAttachment(string: text))
                // Deferrals are printed, not silent: a filtered finding that nobody can see is a
                // blanket ignore wearing a comment.
                print("[a11y-audit] \(screen): \(deferred.count) deferred finding(s)\n\(text)")
            }

            if !failures.isEmpty {
                let text = failures.joined(separator: "\n\n")
                activity.add(XCTAttachment(string: text))
                XCTFail("""
                    \(screen): \(failures.count) accessibility audit issue(s).

                    \(text)
                    """, file: file, line: line)
            }
        }
    }

    /// Wait by spinning the run loop, not by blocking the thread, so XCTest's own run-loop
    /// work (activity bookkeeping, query timeouts) continues. The app under test is another
    /// process and carries on regardless.
    fileprivate static func pause(for interval: TimeInterval) {
        RunLoop.current.run(until: Date().addingTimeInterval(interval))
    }

    private static func describe(_ issue: XCUIAccessibilityAuditIssue, note: String? = nil) -> String {
        // The first line of an element's debug description is the one that identifies it — type,
        // frame, label. The rest is the subtree and the path, which buries the finding.
        let element = issue.element
            .map { "\n  element: \($0.debugDescription.split(separator: "\n").first ?? "")" } ?? ""
        let suffix = note.map { "\n  note: \($0)" } ?? ""
        return """
            • [\(name(for: issue.auditType))] \(issue.compactDescription)
              \(issue.detailedDescription)\(element)\(suffix)
            """
    }

    private static func name(for type: XCUIAccessibilityAuditType) -> String {
        switch type {
        case .contrast: return "contrast"
        case .elementDetection: return "elementDetection"
        case .hitRegion: return "hitRegion"
        case .sufficientElementDescription: return "sufficientElementDescription"
        case .dynamicType: return "dynamicType"
        case .textClipped: return "textClipped"
        case .trait: return "trait"
        default: return "audit(\(type.rawValue))"
        }
    }

    /// The settings hub's search field is on screen and named, so a clean audit of the hub
    /// measured it: an audit has nothing to say about a field that is missing.
    func assertNamedSettingsSearchField(in app: XCUIApplication,
                                        file: StaticString = #filePath, line: UInt = #line) {
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 20),
                      "The settings search field is missing", file: file, line: line)
        XCTAssertTrue(field.isHittable,
                      "The settings search field cannot be tapped", file: file, line: line)
        XCTAssertFalse(field.label.isEmpty,
                       "The settings search field reaches VoiceOver unnamed", file: file, line: line)
    }

    // MARK: Navigation helpers

    /// The tab bar's four destinations, by their spoken names.
    func openTab(_ name: String, in app: XCUIApplication,
                 file: StaticString = #filePath, line: UInt = #line) {
        let tab = app.tabBars.buttons[name]
        XCTAssertTrue(tab.waitForExistence(timeout: 60),
                      "The \(name) tab never appeared", file: file, line: line)
        tab.tap()
    }

    /// Tap the first element whose spoken label starts with `prefix` — how the OGDesign rows are
    /// addressed, since a value row combines title, subtitle and value into one label.
    @discardableResult
    func tapRow(startingWith prefix: String, in app: XCUIApplication,
                file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let row = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH %@", prefix))
            .firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 60),
                      "No element labelled “\(prefix)…” on screen", file: file, line: line)
        row.tap()
        return row
    }

    /// Tap `control` until `result` appears, up to `attempts` taps.
    ///
    /// On a loaded CI simulator a single tap is occasionally lost: the onboarding's Get Started
    /// (run 42455776772) and the landscape context's Conversation (run 42462704177) each left the
    /// next screen absent once, on runs where every other case passed, and passed on the rerun.
    /// A wearer whose tap does nothing taps again; so does this, and says so in the log. A control
    /// that never works still fails, after the last attempt.
    func tap(_ control: XCUIElement, until result: XCUIElement, named name: String,
             attempts: Int = 3, timeout: TimeInterval = 15,
             file: StaticString = #filePath, line: UInt = #line) {
        for attempt in 1...attempts {
            if control.waitForExistence(timeout: 10) {
                // Some controls never report hittable — the landscape context's segment buttons
                // among them — though a tap at their centre works, as a plain `tap()` did.
                if control.isHittable {
                    control.tap()
                } else {
                    control.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
                }
            }
            if result.waitForExistence(timeout: timeout) { return }
            print("[a11y-audit] \(name) had not appeared after tap \(attempt) of \(attempts)")
        }
        XCTFail("\(name) never appeared", file: file, line: line)
    }

    /// Whether `element` can be tapped where it sits: on screen, hittable, and above the strip
    /// that rides over the tab bar on every tab (Plan KY).
    ///
    /// `isHittable` alone is not enough since that strip arrived. A row at rest underneath it
    /// still reports hittable, and a tap at its centre lands on the strip: on an iPhone 16e the
    /// Connections page's Custom Vaults row rests at y 701 to 753 with the strip's mic at 707 to
    /// 751, so the tap never opened the row and the case failed as "Custom Vaults never appeared"
    /// from 2026-11-10. A wearer sees the row is half covered and scrolls; so does the test.
    func isClearOfTheBottomStrip(_ element: XCUIElement, in app: XCUIApplication) -> Bool {
        guard element.exists, element.isHittable else { return false }
        var floor = app.frame.maxY
        let tabBar = app.tabBars.firstMatch
        if tabBar.exists { floor = min(floor, tabBar.frame.minY) }
        // The strip's mic, by any of its spoken names; it is on the strip in every placement.
        let mic = app.buttons.matching(NSPredicate(
            format: "label IN %@",
            ["Start talking", "Resume glasses and start talking", "End voice session",
             "Stop speaking", "Cancel"])).firstMatch
        if mic.exists { floor = min(floor, mic.frame.minY) }
        return element.frame.maxY <= floor
    }

    /// Scroll up, slowly so nothing flings past, until `element` is clear of the bottom strip.
    func scrollClearOfTheBottomStrip(_ element: XCUIElement, in app: XCUIApplication,
                                     swipes: Int = 12) {
        for _ in 0..<swipes where !isClearOfTheBottomStrip(element, in: app) {
            app.swipeUp(velocity: .slow)
        }
    }

    /// Bring the dock panel to its grid of actions, and return once it is there.
    ///
    /// The panel opens on its conversation page while things to try are waiting there
    /// (`DockPagerPolicy.openedForShelf`), which a configured launch always has, so a case that
    /// wants the grid asks for it the way a wearer would: the page control's "Show actions".
    func showTheDockActions(in app: XCUIApplication,
                            file: StaticString = #filePath, line: UInt = #line) {
        let showActions = app.buttons["Show actions"]
        let showConversation = app.buttons["Show conversation"]
        let either = app.buttons.matching(
            NSPredicate(format: "label IN %@", ["Show actions", "Show conversation"])).firstMatch
        XCTAssertTrue(either.waitForExistence(timeout: 60),
                      "The dock panel's page control never appeared", file: file, line: line)
        guard !showConversation.exists else { return }
        tap(showActions, until: showConversation, named: "The dock panel's actions",
            file: file, line: line)
    }

    /// Wait for a screen to settle on a marker element before auditing it.
    ///
    /// The timeout is generous on purpose. The first case in a run installs a large app and
    /// launches it cold, and at accessibility text sizes the first layout pass is not cheap — a
    /// 20s ceiling failed there while every later case cleared it in two. A regression gate that
    /// cries wolf on the first case of every run is a gate people learn to ignore.
    func awaitScreen(_ element: XCUIElement, named name: String, timeout: TimeInterval = 60,
                     file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: timeout),
                      "\(name) never appeared", file: file, line: line)
    }

    /// Wait until `element` exists and has stopped moving, then return.
    ///
    /// Existence says an element is in the tree, not that it is where it will stay. An animated
    /// insertion puts a row in the tree on its first frame and then slides it into place, and an
    /// audit run during that slide measures text in mid-transition. That is how the unfold case
    /// produced Dynamic Type findings on copy that passes when still. So sample the element's
    /// `frame` every `sampleInterval` seconds and return once `requiredIdenticalSamples`
    /// consecutive samples are present and exactly equal (`FrameSettleTracker`). A sample where
    /// the element is missing restarts the count.
    ///
    /// The result depends on observed state, not on a guess at how long an animation takes. On a
    /// fast host it returns after about two sample intervals. On a slow one it waits as long as
    /// the movement lasts, up to `timeout`, and then fails and says the element never settled.
    func awaitStableFrame(of element: XCUIElement, named name: String,
                          timeout: TimeInterval = 10, sampleInterval: TimeInterval = 0.3,
                          requiredIdenticalSamples: Int = 3,
                          file: StaticString = #filePath, line: UInt = #line) {
        var tracker = FrameSettleTracker(requiredIdenticalSamples: requiredIdenticalSamples)
        let deadline = Date().addingTimeInterval(timeout)
        var samples = 0

        while true {
            // `frame` on an element with no match raises, so check existence first.
            let frame: CGRect? = element.exists ? element.frame : nil
            samples += 1
            if tracker.record(frame) { return }
            guard Date() < deadline else { break }
            Self.pause(for: sampleInterval)
        }

        let lastSeen = tracker.lastFrame.map { "last frame \($0)" } ?? "element not found"
        XCTFail("\(name) never held a stable frame within \(timeout)s — \(samples) samples, "
                + "\(lastSeen). The audit would have measured it mid-animation.",
                file: file, line: line)
    }
}
