import XCTest

/// Plan MO P2 — the live-hints sheet and its session screen, reached from the Home card. The
/// session is the demo: it plays its own conversation and never opens the microphone, so it runs
/// the same on a simulator as on a phone.
final class LiveHintsAccessibilityTests: AccessibilityAuditCase {

    /// The deferrals any `Form` screen in this app carries.
    private let formDeferrals: [AuditDeferral] = [.systemFormChrome, .secondaryCopyContrast, .singleLineTextEntry]

    /// What the session screen carries instead: it is a scroll view of cards, not a `Form`, so
    /// each of these names the one thing it lets through and everything else still fails. A
    /// "Contrast failed" reading on anything that can be used is not deferred.
    private let sessionDeferrals: [AuditDeferral] = [
        AuditDeferral(
            types: .dynamicType,
            reason: "The system navigation bar doesn't scale its buttons with the text size.",
            matches: { issue in issue.element.map { $0.elementType == .button && $0.label == "Close" } ?? false }),
        AuditDeferral(
            types: .contrast,
            reason: "That's me is off until a voice is chosen, and the system draws a disabled "
                + "button faint. Disabled controls are exempt from the contrast rules.",
            matches: { issue in issue.element.map { $0.elementType == .button && !$0.isEnabled } ?? false }),
        AuditDeferral(
            types: .contrast,
            reason: "Read as nearly passing: system `.secondary` copy at footnote and subheadline "
                + "size. An audited secondary-copy token is an app-wide change; catalogued in the plan.",
            matches: { issue in
                issue.element?.elementType == .staticText
                    && issue.compactDescription.localizedCaseInsensitiveContains("nearly passed")
            }),
    ]

    /// The card is off Home by default (Edit Home › Cards places it); the argument domain places it.
    private static let cardOnHome = ["-liveHintsOnHome", "YES"]

    private func openSheet(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        awaitScreen(app.tabBars.buttons["Avenkin"], named: "The tab bar", file: file, line: line)
        let card = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Live hints'")).firstMatch
        for _ in 0..<6 where !card.isHittable { app.swipeUp() }
        XCTAssertTrue(card.waitForExistence(timeout: 30), "The live hints card is not on Home", file: file, line: line)
        card.tap()
        awaitScreen(app.navigationBars["Live hints"], named: "The live hints sheet", file: file, line: line)
    }

    func testTheSessionSheetPassesAccessibilityAudit() {
        executionTimeAllowance = 600
        let app = launch([.configured], extraArguments: Self.cardOnHome)
        openSheet(app)
        audit(app, screen: "Live hints — session sheet", deferring: formDeferrals)
    }

    /// The demo is held after its first question (`liveHintsDemoHeld`). Played in full it adds a
    /// hint every ten seconds and then ends itself, and this audit used to start two seconds in:
    /// the first hint landed while the audit was walking the screen, and its line was measured
    /// against a picture taken before it arrived. So the audit waits for what a wearer waits for,
    /// the hint, and for the start-of-session notice to have had its time, and then for the
    /// screen to hold still.
    func testTheDemoSessionScreenPassesAccessibilityAudit() {
        executionTimeAllowance = 600
        let app = launch([.configured, .liveHintsDemoHeld], extraArguments: Self.cardOnHome)
        openSheet(app)
        let demo = app.buttons["Try a demo"]
        for _ in 0..<6 where !demo.isHittable { app.swipeUp() }
        demo.tap()
        awaitScreen(app.navigationBars["Live hints demo"], named: "The demo session screen")
        let stop = app.buttons["Stop the demo"]
        XCTAssertTrue(stop.waitForExistence(timeout: 10), "The demo has no Stop")

        let hint = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS %@", "Installation takes 3 days")).firstMatch
        awaitScreen(hint, named: "The demo's first hint", timeout: 30)
        let notice = app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH %@", "This is a demo.")).firstMatch
        let noticeGone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: notice)
        wait(for: [noticeGone], timeout: 30)
        awaitStableFrame(of: stop, named: "The demo session screen", requiredIdenticalSamples: 5)

        audit(app, screen: "Live hints — demo session screen", deferring: sessionDeferrals)
        stop.tap()
    }
}
