import XCTest

/// Plan OC — "which glasses", where a wearer meets it: the first run's device page, and Settings ›
/// Devices & Privacy › Glasses with each family chosen, down to the HeyCyan, EYEVUE and Even G2 pairing, check
/// and What to try screens. No glasses are involved: a simulator has no Bluetooth, so each screen is audited in the
/// state it opens in, which is the state every wearer reads first.
final class GlassesFamilyAccessibilityTests: AccessibilityAuditCase {

    /// The deferrals any `Form` screen in this app carries.
    private let formDeferrals: [AuditDeferral] = [.systemFormChrome, .secondaryCopyContrast,
                                                  .singleLineTextEntry]

    private func openGlassesSettings(_ app: XCUIApplication,
                                     file: StaticString = #filePath, line: UInt = #line) {
        openTab("Settings", in: app, file: file, line: line)
        awaitScreen(app.navigationBars["Settings"], named: "The settings hub", file: file, line: line)
        tapRow(startingWith: "Devices & Privacy", in: app, file: file, line: line)
        // The Glasses row leads the page; its label carries the link's status after the name.
        let glasses = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Glasses'")).firstMatch
        awaitScreen(glasses, named: "The Glasses row", file: file, line: line)
        tap(glasses, until: app.navigationBars["Glasses"], named: "The glasses settings",
            file: file, line: line)
    }

    /// Swipe the page up until `element` is in the tree and sits above `bar`, the buttons that
    /// ride over the page's foot.
    private func bringUp(_ element: XCUIElement, above bar: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<8 {
            if element.exists, element.isHittable, !bar.exists || element.frame.maxY <= bar.frame.minY { return }
            app.swipeUp(velocity: .slow)
        }
    }

    /// Swipe the page back down until `element` can be tapped again.
    private func bringBack(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<8 where !(element.exists && element.isHittable) {
            app.swipeDown(velocity: .slow)
        }
    }

    // MARK: - Settings

    /// A new phone: Meta's glasses are the stored answer, and the choice leads the page.
    func testWhichGlassesInSettingsPassesAccessibilityAudit() {
        executionTimeAllowance = 600
        let app = launch([.configured])
        openGlassesSettings(app)

        let meta = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Meta glasses'")).firstMatch
        let heyCyan = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'HeyCyan glasses'")).firstMatch
        awaitScreen(meta, named: "The Meta glasses choice")
        XCTAssertTrue(heyCyan.exists, "The HeyCyan choice is not offered")
        XCTAssertTrue(meta.isSelected, "The chosen family is not said to be selected")
        XCTAssertFalse(heyCyan.isSelected, "A family that is not chosen reads as selected")

        audit(app, screen: "Glasses settings — which glasses, Meta chosen",
              deferring: formDeferrals + [.contentUnderTheTabBar(of: app)])
    }

    /// HeyCyan chosen, the way a wearer chooses it: the choice, then that family's own section and
    /// the screens it leads to. Every launch starts from wiped settings, so the answer is not kept.
    func testHeyCyanGlassesSettingsPassAccessibilityAudit() {
        executionTimeAllowance = 600
        let app = launch([.configured])
        openGlassesSettings(app)

        let heyCyan = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'HeyCyan glasses'")).firstMatch
        awaitScreen(heyCyan, named: "The HeyCyan glasses choice")
        let pair = app.buttons["Pair glasses"]
        tap(heyCyan, until: pair, named: "The HeyCyan section")
        XCTAssertTrue(heyCyan.isSelected, "The chosen family is not said to be selected")
        audit(app, screen: "Glasses settings — which glasses, HeyCyan chosen",
              deferring: formDeferrals + [.contentUnderTheTabBar(of: app)])

        scrollClearOfTheBottomStrip(pair, in: app)
        tap(pair, until: app.navigationBars["Pair glasses"], named: "The pairing screen")
        awaitScreen(app.buttons["Continue"], named: "The pairing screen's Continue")
        audit(app, screen: "HeyCyan — Pair glasses, before you start",
              deferring: formDeferrals + [.contentUnderTheTabBar(of: app)])
        app.navigationBars["Pair glasses"].buttons.firstMatch.tap()

        let whatToTry = app.buttons["What to try"]
        awaitScreen(whatToTry, named: "The What to try row")
        scrollClearOfTheBottomStrip(whatToTry, in: app)
        tap(whatToTry, until: app.navigationBars["What to try"], named: "The What to try screen")
        audit(app, screen: "HeyCyan — What to try",
              deferring: formDeferrals + [.contentUnderTheTabBar(of: app)])
    }

    /// EYEVUE chosen the same way: its own section, then the screens it leads to. Nothing here scans or
    /// connects, so iOS has no Bluetooth question to ask.
    func testEyevueGlassesSettingsPassAccessibilityAudit() {
        executionTimeAllowance = 600
        let app = launch([.configured])
        openGlassesSettings(app)

        let eyevue = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'EYEVUE glasses'")).firstMatch
        awaitScreen(eyevue, named: "The EYEVUE glasses choice")
        let pair = app.buttons["Pair glasses"]
        tap(eyevue, until: pair, named: "The EYEVUE section")
        XCTAssertTrue(eyevue.isSelected, "The chosen family is not said to be selected")
        audit(app, screen: "Glasses settings — which glasses, EYEVUE chosen",
              deferring: formDeferrals + [.contentUnderTheTabBar(of: app)])

        scrollClearOfTheBottomStrip(pair, in: app)
        tap(pair, until: app.navigationBars["Pair glasses"], named: "The pairing screen")
        awaitScreen(app.buttons["Continue"], named: "The pairing screen's Continue")
        audit(app, screen: "EYEVUE — Pair glasses, before you start",
              deferring: formDeferrals + [.contentUnderTheTabBar(of: app)])
        app.navigationBars["Pair glasses"].buttons.firstMatch.tap()

        let check = app.buttons["Glasses check"]
        awaitScreen(check, named: "The Glasses check row")
        scrollClearOfTheBottomStrip(check, in: app)
        tap(check, until: app.navigationBars["Glasses check"], named: "The Glasses check screen")
        audit(app, screen: "EYEVUE — Glasses check",
              deferring: formDeferrals + [.contentUnderTheTabBar(of: app)])
        app.navigationBars["Glasses check"].buttons.firstMatch.tap()

        let whatToTry = app.buttons["What to try"]
        awaitScreen(whatToTry, named: "The What to try row")
        scrollClearOfTheBottomStrip(whatToTry, in: app)
        tap(whatToTry, until: app.navigationBars["What to try"], named: "The What to try screen")
        audit(app, screen: "EYEVUE — What to try",
              deferring: formDeferrals + [.contentUnderTheTabBar(of: app)])
    }

    /// Even G2 chosen the same way: its own section, then the screens it leads to. Nothing here scans or
    /// connects, so iOS has no Bluetooth question to ask.
    func testEvenGlassesSettingsPassAccessibilityAudit() {
        executionTimeAllowance = 600
        let app = launch([.configured])
        openGlassesSettings(app)

        let even = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Even G2 glasses'")).firstMatch
        awaitScreen(even, named: "The Even G2 glasses choice")
        let pair = app.buttons["Pair glasses"]
        tap(even, until: pair, named: "The Even G2 section")
        XCTAssertTrue(even.isSelected, "The chosen family is not said to be selected")
        audit(app, screen: "Glasses settings — which glasses, Even G2 chosen",
              deferring: formDeferrals + [.contentUnderTheTabBar(of: app)])

        scrollClearOfTheBottomStrip(pair, in: app)
        tap(pair, until: app.navigationBars["Pair glasses"], named: "The pairing screen")
        awaitScreen(app.buttons["Continue"], named: "The pairing screen's Continue")
        audit(app, screen: "Even G2 — Pair glasses, before you start",
              deferring: formDeferrals + [.contentUnderTheTabBar(of: app)])
        app.navigationBars["Pair glasses"].buttons.firstMatch.tap()

        let check = app.buttons["Glasses check"]
        awaitScreen(check, named: "The Glasses check row")
        scrollClearOfTheBottomStrip(check, in: app)
        tap(check, until: app.navigationBars["Glasses check"], named: "The Glasses check screen")
        audit(app, screen: "Even G2 — Glasses check",
              deferring: formDeferrals + [.contentUnderTheTabBar(of: app)])
        app.navigationBars["Glasses check"].buttons.firstMatch.tap()

        let whatToTry = app.buttons["What to try"]
        awaitScreen(whatToTry, named: "The What to try row")
        scrollClearOfTheBottomStrip(whatToTry, in: app)
        tap(whatToTry, until: app.navigationBars["What to try"], named: "The What to try screen")
        audit(app, screen: "Even G2 — What to try",
              deferring: formDeferrals + [.contentUnderTheTabBar(of: app)])
    }

    /// Any other pair, chosen the same way: its section says how to connect it, with nothing to press
    /// (no Bluetooth audio device is in view on a simulator, so no list is drawn).
    func testVoiceOnlyGlassesSettingsPassAccessibilityAudit() {
        executionTimeAllowance = 600
        let app = launch([.configured])
        openGlassesSettings(app)

        let other = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH 'Other Bluetooth glasses'")).firstMatch
        let notInView = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS 'Not in view'")).firstMatch
        awaitScreen(other, named: "The other-glasses choice")
        tap(other, until: notInView, named: "The voice-only section")
        XCTAssertTrue(other.isSelected, "The chosen family is not said to be selected")
        audit(app, screen: "Glasses settings — which glasses, other Bluetooth glasses chosen",
              deferring: formDeferrals + [.contentUnderTheTabBar(of: app)])
    }

    // MARK: - First run

    /// The device page's question, with each answer showing what it shows. Reached by the managed
    /// first run, the one route to this page a simulator walks with no system alert in the way
    /// (`ManagedOnboardingUITests`); the page itself is the same on every route.
    func testWhichGlassesOnTheFirstRunPassesAccessibilityAudit() {
        executionTimeAllowance = 600
        let app = launch([.freshInstall, .managedOnboarding])
        let onboardingDeferrals: [AuditDeferral] = [.secondaryCopyContrast, .systemFormChrome,
                                                    .appBehindTheOverlay, .decorativePageIndicator]

        awaitScreen(app.buttons["Get Started"], named: "The welcome page")
        tap(app.buttons["Get Started"], until: app.staticTexts["Choose your assistant"],
            named: "The company's assistant choices")
        tapRow(startingWith: "ChatGPT", in: app)
        tap(app.buttons["Continue"], until: app.staticTexts["Connect ChatGPT"], named: "The ChatGPT page")
        tap(app.buttons["I'll sign in later"], until: app.staticTexts["Permissions"],
            named: "The permissions page")
        tap(app.buttons["Continue"], until: app.staticTexts["Language"], named: "The language page")
        tap(app.buttons["Continue"], until: app.staticTexts["Add a device"], named: "The device page")

        // The question's answers are one tap away: Add smart glasses opens them.
        let meta = app.buttons["Meta glasses"]
        let heyCyan = app.buttons["HeyCyan glasses (Beta)"]
        let notSure = app.buttons["Not sure yet"]
        let addGlasses = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH 'Add smart glasses'")).firstMatch
        if !meta.exists { tap(addGlasses, until: meta, named: "The which-glasses answers") }
        let other = app.buttons["Other Bluetooth glasses"]
        // The page's buttons ride over its foot, and the list builds only the rows near the
        // screen. With seven answers the last is under the
        // button on a small phone and not built, so each answer is brought up before it is looked
        // for, and the page is put back for the audit.
        let next = app.buttons["Continue"]
        for answer in [meta, heyCyan, other, notSure] {
            bringUp(answer, above: next, in: app)
            XCTAssertTrue(answer.exists, "An answer to the which-glasses question is missing: \(answer)")
        }
        bringBack(app.staticTexts["Add a device"], in: app)
        bringBack(meta, in: app)
        XCTAssertTrue(meta.isSelected, "Meta's glasses are the stored answer on a new phone")
        audit(app, screen: "Onboarding — which glasses, Meta chosen", deferring: onboardingDeferrals)

        // Each answer's own rows are below the question, so they are brought up into reach
        // before they are looked at.
        bringBack(heyCyan, in: app)
        heyCyan.tap()
        XCTAssertTrue(heyCyan.isSelected, "The chosen answer is not said to be selected")
        let pairing = app.buttons["Pair your glasses"]
        bringUp(pairing, above: next, in: app)
        awaitScreen(pairing, named: "The HeyCyan pairing row")
        audit(app, screen: "Onboarding — which glasses, HeyCyan chosen", deferring: onboardingDeferrals)

        bringBack(notSure, in: app)
        notSure.tap()
        let later = app.staticTexts["Add them whenever you like in Settings › Devices & Privacy › Glasses."]
        bringUp(later, above: next, in: app)
        awaitScreen(later, named: "The not-sure-yet line")
        audit(app, screen: "Onboarding — which glasses, not sure yet", deferring: onboardingDeferrals)

        // "Not sure yet" is this phone: Continue ends the step with nothing half set up.
        tap(app.buttons["Continue"], until: app.staticTexts["You're ready"], named: "The Ready page")
    }
}
