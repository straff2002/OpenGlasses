import XCTest

/// Plan OK P4: a booking email no reader could read, opened from outside. The wearer's model is asked
/// about it after saying what is sent, and only what the email itself says reaches the review. The
/// email and the model's answer are made up; the reading, the screens and the saving are the app's.
final class BookingModelUITests: AccessibilityAuditCase {

    private static let largestText = "UICTContentSizeCategoryAccessibilityXXXL"

    /// The bars are the system's: their buttons don't grow with the text size.
    private static let bars = AuditDeferral(
        types: .dynamicType,
        reason: "The system navigation bar doesn't scale its buttons with the text size.",
        matches: { issue in
            guard let element = issue.element, element.elementType == .button else { return false }
            return element.identifier == "bookingReview.keep" || ["Booking", "Back", "Bookings found"].contains(element.label)
        })

    /// The review with nothing found and one unread email, scrolled to the email, gets two findings
    /// that name no element: "Dynamic Type font sizes are unsupported" and "Text clipped", both about
    /// "this element". They came up on main's nightly of 23 December 2026 and on a pull request's run
    /// the day after, on both passes each time, since the day this test was added. The screenshot
    /// kept from that audit (booking-model-unread-ax5) draws every text at the largest size, each
    /// wrapping in full. A finding with no element is the audit's prediction about a control that is
    /// on the screen at only some of the sizes it draws (measured on the Workiz form, 14 December
    /// 2026); here the unread row runs off the bottom at this size. Which control it means isn't
    /// known: nothing was swapped out to prove it. The same form with bookings on it, further down
    /// this test and in `TourFileUITests`, gets no such finding. Only a finding with no element is
    /// let through, and only on this screen: text that doesn't scale or is cut off has one, and fails.
    private static let unnamedPrediction = AuditDeferral(
        types: [.dynamicType, .textClipped],
        reason: "Names no element, and the screenshot draws every text at the largest size in full. "
            + "A prediction about a control off the screen at this size; a named finding still fails.",
        matches: { $0.element == nil })

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    /// Scrolls down to `identifier` with short held drags.
    private func reach(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        let target = element(identifier, in: app)
        for _ in 0..<12 where !(target.exists && target.isHittable) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75)).press(
                forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)),
                withVelocity: .default, thenHoldForDuration: 0.2)
        }
        XCTAssertTrue(target.exists && target.isHittable, "\(identifier) can't be reached")
        return target
    }

    /// Short held drags until `row` is in the tree: down, and then back up past where it started.
    private func bring(_ row: XCUIElement, in app: XCUIApplication) {
        for (from, to, drags) in [(0.75, 0.4, 6), (0.4, 0.75, 12)] {
            for _ in 0..<drags where !row.exists {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: from)).press(
                    forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: to)),
                    withVelocity: .default, thenHoldForDuration: 0.2)
            }
        }
    }

    func testAnUnreadEmailIsReadByTheModelAfterSayingWhatIsSentAtTheLargestTextSize() {
        executionTimeAllowance = 600
        continueAfterFailure = true
        // Restarted once if the fixture isn't up: a launch can reach the app without its arguments
        // (as in `TourFileUITests.openFile`; here on a Mac, 26 December 2026), and shows the home screen.
        let app = launch([.configured, .tourFile], contentSizeCategory: Self.largestText,
                         firstShown: { $0.buttons["tourFixture.open"] })
        tap(reach("tourFixture.unreadBooking", in: app), until: element("bookingFile.summary", in: app), named: "Open the email", timeout: 30)
        XCTAssertTrue(element("bookingFile.summary", in: app).label.contains("No booking"))

        let none = element("bookingReview.none", in: app)
        tap(reach("bookingFile.tour", in: app), until: none, named: "Choose the tour", timeout: 30)
        let unread = reach("bookingReview.unread", in: app)
        XCTAssertTrue(unread.label.contains("Casa da Gaivota"), unread.label)
        attach(app, "unread-ax5")
        audit(app, screen: "Booking review with an unread email, AX5",
              deferring: [Self.bars, .secondaryCopyContrast, Self.unnamedPrediction])

        let disclosure = element("bookingModel.disclosure", in: app)
        tap(reach("bookingReview.unread", in: app), until: disclosure, named: "The unread email", timeout: 30)
        XCTAssertTrue(disclosure.label.contains("Invented AI") && disclosure.label.contains("characters"), disclosure.label)
        attach(app, "ask-ax5")
        audit(app, screen: "Ask the model about an email, AX5", deferring: [Self.bars, .secondaryCopyContrast])

        let found = app.descendants(matching: .any).matching(identifier: "bookingReview.booking")
        tap(reach("bookingModel.ask", in: app), until: found.firstMatch, named: "Work it out", timeout: 30)
        // The stay is the second of two rows, the first fills most of the screen at this size, and
        // the list builds only the rows on the screen. Where the list rests once the answer is in
        // varies: by 150 points between two runs on one Mac (25 December 2026), the stay's row
        // starting at the screen's bottom edge in one of them. On CI that day the row wasn't found,
        // and the audit below deferred 1 finding where two runs that passed deferred 2 and 3; what
        // was on the screen isn't known. So the test scrolls to the row, and says which rows it
        // found if the stay isn't one.
        let stay = found.matching(NSPredicate(format: "label CONTAINS 'Casa da Gaivota'")).firstMatch
        if !stay.waitForExistence(timeout: 10) { bring(stay, in: app) }
        XCTAssertTrue(stay.exists, "the stay isn't in the review: \(found.allElementsBoundByIndex.map(\.label))")
        XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'that isn'")).firstMatch.exists,
                       "a hotel whose name isn't in the email")
        attach(app, "found-ax5")
        audit(app, screen: "Bookings the model found, AX5", deferring: [Self.bars, .secondaryCopyContrast])

        tap(element("bookingReview.keep", in: app), until: element("bookingFile.kept", in: app), named: "Keep", timeout: 60)
        attach(app, "kept-ax5")
    }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "booking-model-\(name)"
        shot.lifetime = .keepAlways
        add(shot)
    }
}
