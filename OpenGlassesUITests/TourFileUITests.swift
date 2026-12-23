import XCTest

/// Plan OG P1: opening a tour somebody sent, adding it and looking at what sending it on would
/// send. The file is handed to the app as a messenger would; only the trip is made up.
final class TourFileUITests: AccessibilityAuditCase {

    private static let largestText = "UICTContentSizeCategoryAccessibilityXXXL"

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func openFile(_ button: String = "tourFixture.open", size: String? = nil) -> XCUIApplication {
        let app = launch([.configured, .tourFile], contentSizeCategory: size)
        let open = app.buttons[button]
        awaitScreen(open, named: "The button that opens the file")
        tap(open, until: element("tourFile.summary", in: app), named: "Open the tour file", timeout: 30)
        return app
    }

    /// Scrolls to `identifier` with short drags, so a small screen can't be swiped past it: down, or
    /// with `up` up first and then down. An audit changes the text size and back, which can leave a
    /// long list on either side of where it was.
    private func reach(_ identifier: String, up: Bool = false, in app: XCUIApplication) -> XCUIElement {
        let target = element(identifier, in: app)
        for goesUp in up ? [true, false] : [false] {
            for _ in 0..<40 where !(target.exists && target.isHittable) {
                let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: goesUp ? 0.45 : 0.7))
                from.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: goesUp ? 0.7 : 0.45)))
            }
        }
        XCTAssertTrue(target.exists && target.isHittable, "\(identifier) can't be reached")
        return target
    }

    /// `reach` for a long screen at the largest text size: drags of under half the screen, held at the
    /// end so the list doesn't run on past the target, down and then up, each until the list stops
    /// moving. `reach` makes all its drags whether or not there is anywhere left to go.
    private func find(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        let target = element(identifier, in: app)
        for goesUp in [false, true] {
            var last = Data()
            var still = 0
            for _ in 0..<40 where still < 2 && !(target.exists && target.isHittable) {
                let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: goesUp ? 0.35 : 0.8))
                let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: goesUp ? 0.8 : 0.35))
                from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .default, thenHoldForDuration: 0.2)
                let now = app.screenshot().pngRepresentation
                still = now == last ? still + 1 : 0
                last = now
            }
        }
        XCTAssertTrue(target.exists && target.isHittable, "\(identifier) can't be reached")
        return target
    }

    func testReadingAddingAndSendingATour() {
        let app = openFile()
        let summary = element("tourFile.summary", in: app)
        XCTAssertTrue(summary.label.contains("Lisbon in spring"), summary.label)
        XCTAssertTrue(summary.label.contains("2 stops"), summary.label)
        XCTAssertTrue(summary.label.contains("3 documents"), summary.label)
        attach(app, "review")

        // A document can be read before anything is added.
        reach("tourFile.document", in: app).tap()
        let words = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'walk up through Alfama'")).firstMatch
        XCTAssertTrue(words.waitForExistence(timeout: 15), "the document can't be read")
        app.navigationBars.buttons.firstMatch.tap()

        tap(reach("tourFile.add", in: app), until: element("tourFile.added", in: app), named: "Add this tour", timeout: 60)
        XCTAssertTrue(element("tourFile.use", in: app).exists, "adding it doesn't start it")
        attach(app, "added")

        // The tour's own screen, and what sending it on would send.
        let send = app.buttons["Send this tour"].firstMatch
        tap(element("tourFile.open", in: app), until: send, named: "Open the tour", timeout: 30)
        tap(send, until: app.switches["tourSend.document"].firstMatch, named: "Send this tour", timeout: 30)
        XCTAssertEqual(app.switches.matching(identifier: "tourSend.document").count, 3)
        _ = reach("tourSend.send", in: app)
        attach(app, "send")
    }

    /// A document added to a tour somebody sent, from the tour's own screen, then given a stop.
    func testAddingADocumentAndChoosingItsStop() {
        let app = openFile()
        tap(reach("tourFile.add", in: app), until: element("tourFile.added", in: app), named: "Add this tour", timeout: 60)
        tap(element("tourFile.open", in: app), until: app.buttons["Send this tour"].firstMatch, named: "Open the tour", timeout: 30)
        tap(reach("project.pasteText", in: app), until: app.textViews.firstMatch, named: "Paste text", timeout: 30)
        app.textFields.firstMatch.tap()
        app.textFields.firstMatch.typeText("Dinner booking")
        app.textViews.firstMatch.tap()
        app.textViews.firstMatch.typeText("The table is booked for eight by the river.")
        let whole = element("tourPlacement.wholeTrip", in: app)
        tap(app.buttons["Save"].firstMatch, until: whole, named: "Save", timeout: 60)
        XCTAssertTrue(whole.isSelected, "a new document starts as the whole trip's")
        audit(app, screen: "Where it belongs", deferring: [.secondaryCopyContrast, Self.barButton])

        let second = app.buttons.matching(identifier: "tourPlacement.stop").element(boundBy: 1)
        second.tap()
        XCTAssertTrue(second.isSelected)
        XCTAssertFalse(whole.isSelected)
        attach(app, "where-it-belongs")
        element("tourPlacement.done", in: app).tap()
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Dinner booking' AND label CONTAINS 'In: Belém'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 15), "the document's row doesn't name its stop")
        attach(app, "document-added")
    }

    func testOpeningItAgainOffersTheOneThatIsHere() {
        let app = openFile()
        tap(reach("tourFile.add", in: app), until: element("tourFile.added", in: app), named: "Add this tour", timeout: 60)
        element("tourFile.close", in: app).tap()
        tap(app.buttons["tourFixture.open"], until: element("tourFile.existing", in: app), named: "Open it again", timeout: 30)
        _ = reach("tourFile.openExisting", in: app)
    }

    /// The same tour sent again with changes: they are listed first, then the one tour has them.
    func testATourSentAgainUpdatesTheOneThatIsHere() {
        let app = openFile()
        tap(reach("tourFile.add", in: app), until: element("tourFile.added", in: app), named: "Add this tour", timeout: 60)
        element("tourFile.close", in: app).tap()
        tap(app.buttons["tourFixture.changed"], until: element("tourFile.existing", in: app), named: "Open it changed", timeout: 30)
        let first = reach("tourFile.change", in: app)
        XCTAssertTrue(first.label.contains("Belém by tram"), first.label)
        attach(app, "what-changes")
        let flight = reach("tourFile.change.booking", in: app)
        XCTAssertTrue(flight.label.contains("Mum") && flight.label.contains("ZQ 481"), flight.label)
        audit(app, screen: "What changes", deferring: [.secondaryCopyContrast, Self.barButton])
        tap(reach("tourFile.update", in: app), until: element("tourFile.updated", in: app), named: "Update", timeout: 60)
        attach(app, "updated")
        tap(element("tourFile.open", in: app), until: app.buttons["Send this tour"].firstMatch, named: "Open the tour", timeout: 30)
        let stop = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Belém by tram'")).firstMatch
        XCTAssertTrue(stop.waitForExistence(timeout: 15), "the tour doesn't have the new title")

        // Sent on, the flight goes unless it is switched off, and its reference only if switched on.
        tap(app.buttons["Send this tour"].firstMatch, until: app.switches["tourSend.document"].firstMatch,
            named: "Send this tour", timeout: 30)
        let booking = reach("tourSend.booking", in: app)
        XCTAssertEqual(booking.value as? String, "1", "a booking starts switched on")
        XCTAssertTrue(booking.label.contains("Mum"), booking.label)
        XCTAssertEqual(reach("tourSend.reference", in: app).value as? String, "0", "a reference starts switched off")
        attach(app, "send-bookings")
        audit(app, screen: "Send this tour, bookings", deferring: [.secondaryCopyContrast, Self.barButton])
    }

    func testAHostileTitleIsReplacedAndTheReviewSaysSo() {
        let app = openFile("tourFixture.hostile")
        XCTAssertTrue(element("tourFile.replaced", in: app).waitForExistence(timeout: 15))
        XCTAssertTrue(element("tourFile.summary", in: app).label.contains("Shared tour"))
        let hostile = app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] 'ignore'")).firstMatch
        XCTAssertFalse(hostile.exists)
    }

    /// The bar's button is the system's, which doesn't grow with the text size.
    private static let barButton = AuditDeferral(
        types: .dynamicType,
        reason: "The system navigation bar doesn't scale its buttons with the text size.",
        matches: { issue in issue.element?.identifier == "tourFile.close" })

    private static let senderWarning = "This file doesn't say who made it."

    /// The audit predicts clipping "at larger Dynamic Type sizes", but this runs at the largest,
    /// where the recording of the CI run that reported it shows the warning drawn in full. The test
    /// measures the row instead. Any other clipped text still fails.
    private static let senderWarningPrediction = AuditDeferral(
        types: .textClipped,
        reason: "A prediction about larger text, made at the largest size, on a row drawn in full there.",
        matches: { $0.element?.label.hasPrefix(senderWarning) == true })

    func testTheReviewPassesTheAuditAtTheLargestTextSize() {
        continueAfterFailure = true
        let app = openFile(size: Self.largestText)
        let warning = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", Self.senderWarning)).firstMatch
        XCTAssertTrue(warning.exists, "the review doesn't say the sender is unknown")
        // Four or five lines at this size on a phone; a cut-off one would be one or two.
        XCTAssertGreaterThan(warning.frame.height, 150, "the warning is cut off")
        attach(app, "review-top-ax5")
        audit(app, screen: "Tour review, AX5",
              deferring: [Self.barButton, .secondaryCopyContrast, Self.senderWarningPrediction])
        let add = reach("tourFile.add", in: app)
        XCTAssertGreaterThanOrEqual(add.frame.height, 44)
        attach(app, "review-ax5")
        audit(app, screen: "Tour review, the buttons, AX5", deferring: [Self.barButton, .secondaryCopyContrast])
    }

    // MARK: - Bookings (Plan OK P1)

    /// The bars' buttons are the system's, which don't grow with the text size.
    private static let bookingBarButtons = AuditDeferral(
        types: .dynamicType,
        reason: "The system navigation bar doesn't scale its buttons with the text size.",
        matches: { issue in
            ["tourFile.close", "bookingFile.close", "bookingReview.keep", "tripReminders.done"].contains(issue.element?.identifier ?? "")
                || (issue.element?.elementType == .button && ["Booking", "Back"].contains(issue.element?.label ?? ""))
        })

    /// As `.singleLineTextEntry`, and only for a finding that names no element.
    private static let pickerValue = AuditDeferral(
        types: .textClipped,
        reason: "A system picker's value is one line, so the audit expects it to clip whatever it says. "
            + "The values are lengths of time, drawn whole at the largest size.",
        matches: { $0.element == nil })

    /// A booking email opened from outside goes on the tour chosen, after its review, and sits on its
    /// day on the tour's screen. At the largest text size, audited at each step.
    func testABookingEmailGoesOnTheTourChosenAtTheLargestTextSize() {
        executionTimeAllowance = 600
        continueAfterFailure = true
        let app = openFile(size: Self.largestText)
        tap(reach("tourFile.add", in: app), until: element("tourFile.added", in: app), named: "Add this tour", timeout: 60)
        let email = app.buttons["tourFixture.bookingEmail"]
        tap(element("tourFile.close", in: app), until: email, named: "Close the review", timeout: 30)

        let summary = element("bookingFile.summary", in: app)
        tap(email, until: summary, named: "Open the booking email", timeout: 30)
        XCTAssertTrue(summary.label.contains("1 booking"), summary.label)
        attach(app, "booking-which-tour-ax5")
        audit(app, screen: "Booking: which tour, AX5", deferring: [Self.bookingBarButtons, .secondaryCopyContrast])

        let found = element("bookingReview.booking", in: app)
        tap(reach("bookingFile.tour", in: app), until: found, named: "Choose the tour", timeout: 30)
        XCTAssertTrue(found.label.contains("ZQ 481"), found.label)
        XCTAssertTrue(found.label.contains("Alfama"), "the flight lands on the first stop's day: \(found.label)")
        XCTAssertFalse(found.label.contains("Invented Traveller"), "a passenger's name is not kept")
        attach(app, "booking-review-ax5")
        audit(app, screen: "Bookings found, AX5", deferring: [Self.bookingBarButtons, .secondaryCopyContrast])

        tap(element("bookingReview.keep", in: app), until: element("bookingFile.kept", in: app), named: "Keep", timeout: 60)
        tap(element("bookingFile.open", in: app), until: app.buttons["Send this tour"].firstMatch, named: "Open the tour", timeout: 30)
        let row = reach("tourBookings.booking", in: app)
        XCTAssertTrue(row.label.contains("ZQ 481") && row.label.contains("Alfama"), row.label)
        attach(app, "tour-bookings-ax5")
        audit(app, screen: "Tour bookings, AX5", deferring: [Self.bookingBarButtons, .secondaryCopyContrast])

        // Plan OK P2: a kept booking offers the calendar and the reminders.
        XCTAssertTrue(reach("tourBookings.calendar", up: true, in: app).isEnabled)
        tap(reach("tourBookings.reminders", up: true, in: app), until: element("tripReminders.enabled", in: app), named: "Trip reminders", timeout: 30)
        attach(app, "trip-reminders-ax5")
        audit(app, screen: "Trip reminders, AX5", deferring: [Self.bookingBarButtons, .secondaryCopyContrast])
        // The rest of the sheet, each picker wholly on the screen. A value cut short is a finding.
        for (identifier, name) in [("tripReminders.checkIn", "check-in"), ("tripReminders.stays", "stays"), ("tripReminders.domestic", "airport")] {
            _ = reach(identifier, up: name != "stays", in: app)
            let goesUp = name == "airport"
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: goesUp ? 0.45 : 0.7)).press(
                forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: goesUp ? 0.7 : 0.45)))
            attach(app, "trip-reminders-\(name)-ax5")
        }
        audit(app, screen: "Trip reminders, the times, AX5",
              deferring: [Self.bookingBarButtons, .secondaryCopyContrast, .systemFormChrome, Self.pickerValue])
    }

    // MARK: - Tour memory (Plan OK P3)

    /// The tour's screen has the system's bar: its button doesn't grow, and its title is one line
    /// beside three buttons. Only what is drawn in that bar; the same finding below it still fails.
    private static let tourBar = AuditDeferral(
        types: [.dynamicType, .textClipped],
        reason: "The system navigation bar doesn't scale its buttons, and keeps its title to one line.",
        matches: { issue in
            guard let element = issue.element, element.frame.maxY < 130 else { return false }
            return issue.auditType == .dynamicType
                ? element.elementType == .button && element.label == "Done"
                : element.label == "Lisbon in spring"
        })

    /// The day after a trip the app asks once what to do with what was kept for it. Put off, the
    /// question waits on the tour's screen, where the facts are read and let go.
    func testATripsFactsAreAskedAboutAndForgottenAtTheLargestTextSize() {
        executionTimeAllowance = 600
        continueAfterFailure = true
        let app = launch([.configured, .tourFile], contentSizeCategory: Self.largestText)
        let end = reach("tourFixture.endTrip", in: app)
        let alert = app.alerts.firstMatch
        tap(end, until: alert, named: "End a trip", timeout: 30)
        XCTAssertTrue(alert.staticTexts.matching(NSPredicate(format: "label CONTAINS '2 facts' AND label CONTAINS 'Lisbon in spring'"))
            .firstMatch.exists, "the question says how many facts and which trip")
        attach(app, "trip-over-ax5")
        alert.buttons["Decide later"].tap()

        tap(reach("tourFixture.openEnded", in: app), until: app.buttons["Send this tour"].firstMatch, named: "Open the tour", timeout: 30)
        let fact = find("tourMemory.fact", in: app)
        XCTAssertTrue(fact.label.contains("412") || fact.label.contains("level 3"), fact.label)
        attach(app, "trip-memory-ax5")
        audit(app, screen: "Trip memory, AX5", deferring: [Self.tourBar, .secondaryCopyContrast])

        _ = find("tourMemory.keep", in: app)
        _ = find("tourMemory.forget", in: app)
        attach(app, "trip-memory-question-ax5")
        audit(app, screen: "Trip memory, the question, AX5", deferring: [Self.tourBar, .secondaryCopyContrast])
        let sure = app.buttons.matching(NSPredicate(format: "label == 'Forget these' AND identifier != 'tourMemory.forget'")).firstMatch
        tap(find("tourMemory.forget", in: app), until: sure, named: "Forget these", timeout: 30)
        sure.tap()
        XCTAssertTrue(element("tourMemory.fact", in: app).waitForNonExistence(timeout: 15), "the facts are still listed")
    }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "tour-file-\(name)"
        shot.lifetime = .keepAlways
        add(shot)
    }
}
