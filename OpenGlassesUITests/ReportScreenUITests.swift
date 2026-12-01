import XCTest

/// Plan NO P2: the report screen, driven as a person would use it, on the runner's small iPhone. The
/// screen, its choices and its file are the shipping ones; what they're given is made up
/// (`UITestReportScreen`). Nothing here opens Mail or the share sheet.
final class ReportScreenUITests: AccessibilityAuditCase {

    private static let largestText = "UICTContentSizeCategoryAccessibilityXXXL"

    private func openReport(size: String? = nil) -> XCUIApplication {
        let app = launch([.configured, .reportScreen], contentSizeCategory: size)
        let open = app.buttons["reportFixture.open"]
        awaitScreen(open, named: "The button that opens the report")
        tap(open, until: app.buttons["report.done"], named: "Send a Report", timeout: 30)
        return app
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    /// Scrolls to `identifier`, whichever way it is. Short drags, so a small screen can't be swiped
    /// past it. It only drags down when there's more above, so it can't close the sheet.
    private func reach(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        let target = element(identifier, in: app)
        XCTAssertTrue(target.waitForExistence(timeout: 30), "no \(identifier)")
        for _ in 0..<25 where !target.isHittable {
            drag(app, towardsTheEnd: target.frame.midY >= app.frame.midY)
        }
        XCTAssertTrue(target.isHittable, "\(identifier) can't be reached")
        return target
    }

    private func drag(_ app: XCUIApplication, towardsTheEnd: Bool) {
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: towardsTheEnd ? 0.7 : 0.45))
        let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: towardsTheEnd ? 0.45 : 0.7))
        from.press(forDuration: 0.05, thenDragTo: to)
    }

    /// The order VoiceOver reads in: why, what, when, who, what's in it, the buttons, then the file.
    func testItReadsInThePlansOrder() {
        let app = openReport()
        XCTAssertTrue(element("report.email", in: app).waitForExistence(timeout: 30), "the report wasn't made")
        let predicate = NSPredicate(format: "identifier BEGINSWITH 'report.'")
        let found = app.descendants(matching: .any).matching(predicate).allElementsBoundByIndex.map(\.identifier)
        let expected = ["report.reason", "report.choice.technical", "report.choice.conversation",
                        "report.choice.day", "report.choice.job", "report.recipient.0", "report.recipient.1",
                        "report.summary", "report.email", "report.share", "report.save", "report.copy"]
        var order: [String] = []
        for identifier in found where expected.contains(identifier) && !order.contains(identifier) {
            order.append(identifier)
        }
        XCTAssertEqual(order, expected)
        XCTAssertFalse(element("report.choice.reply", in: app).exists, "Settings doesn't offer a reply")

        // The choice that's made is said, not only ticked.
        XCTAssertTrue(app.buttons["report.choice.technical"].isSelected)
        XCTAssertFalse(app.buttons["report.choice.day"].isSelected)
        for heading in ["What to send", "Send to", "What's in it"] {
            let matches = app.staticTexts.matching(NSPredicate(format: "label ==[c] %@", heading))
            XCTAssertTrue(matches.firstMatch.exists, "no heading \(heading)")
        }
    }

    /// The developer was chosen, then a day. The report goes to the company and says so, and it
    /// can't be copied.
    func testChoosingADayTakesTheDeveloperOffTheReport() {
        let app = openReport()
        let developer = reach("report.recipient.1", in: app)
        XCTAssertTrue(developer.label.contains("Avenkin's developer"), developer.label)
        developer.tap()
        XCTAssertTrue(element("report.email", in: app).waitForExistence(timeout: 30))

        reach("report.choice.day", in: app).tap()
        let notice = element("report.notice", in: app)
        XCTAssertTrue(notice.waitForExistence(timeout: 30), "nothing said the developer was taken off")
        XCTAssertTrue(notice.label.contains("help@northbridge.example"), notice.label)
        XCTAssertTrue(element("report.save", in: app).waitForExistence(timeout: 30))
        XCTAssertFalse(element("report.copy", in: app).exists)
        XCTAssertFalse(element("report.recipient.1", in: app).exists, "there's nobody else to choose")
        XCTAssertTrue(element("report.otherConversations", in: app).exists)
    }

    func testCopySaysHowLongItLasts() {
        let app = openReport()
        reach("report.copy", in: app).tap()
        let status = element("report.status", in: app)
        XCTAssertTrue(status.waitForExistence(timeout: 15))
        XCTAssertTrue(status.label.contains("10 minutes"), status.label)
        app.buttons["report.done"].tap()
        XCTAssertTrue(app.buttons["reportFixture.open"].waitForExistence(timeout: 15))
    }

    /// Every button can be reached, the file can be scrolled, and the screen passes the audit.
    func testItWorksAtTheLargestTextSize() {
        continueAfterFailure = true
        let app = openReport(size: Self.largestText)
        XCTAssertTrue(element("report.email", in: app).waitForExistence(timeout: 60), "the report wasn't made")
        auditReport(app, "choices")
        for identifier in ["report.email", "report.share", "report.save", "report.copy"] {
            let button = reach(identifier, in: app)
            XCTAssertGreaterThanOrEqual(button.frame.height, 44, identifier)
        }
        // Found before the next audit. An audit tries every text size, which can leave the screen
        // further down the file, where the first line has been let go.
        let firstLine = app.staticTexts
            .matching(NSPredicate(format: "label BEGINSWITH 'Avenkin — Technical report'")).firstMatch
        for _ in 0..<12 where !(firstLine.exists && firstLine.isHittable) { drag(app, towardsTheEnd: true) }
        XCTAssertTrue(firstLine.exists && firstLine.isHittable, "the file can't be read")

        _ = reach("report.copy", in: app)
        auditReport(app, "buttons")
    }

    // MARK: - The audit

    /// iOS doesn't grow a navigation bar's button with the text size.
    private static let barButton = AuditDeferral(
        types: .dynamicType,
        reason: "The system navigation bar doesn't scale its buttons with the text size.",
        matches: { issue in issue.element?.identifier == "report.done" })

    /// A line of the file is text that can be selected, not a control, so it has no target size.
    private static let selectableLines = AuditDeferral(
        types: .hitRegion,
        reason: "The file's lines are selectable text with no action. Every button is still checked.",
        matches: { issue in issue.element?.elementType == .staticText })

    private func auditReport(_ app: XCUIApplication, _ part: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "report-screen-\(part)-ax5"
        shot.lifetime = .keepAlways
        add(shot)
        audit(app, screen: "Send a Report, \(part), AX5",
              deferring: [Self.barButton, Self.selectableLines, .secondaryCopyContrast])
    }
}
