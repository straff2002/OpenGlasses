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

    func testAnUnreadEmailIsReadByTheModelAfterSayingWhatIsSentAtTheLargestTextSize() {
        executionTimeAllowance = 600
        continueAfterFailure = true
        let app = launch([.configured, .tourFile], contentSizeCategory: Self.largestText)
        tap(reach("tourFixture.unreadBooking", in: app), until: element("bookingFile.summary", in: app), named: "Open the email", timeout: 30)
        XCTAssertTrue(element("bookingFile.summary", in: app).label.contains("No booking"))

        let none = element("bookingReview.none", in: app)
        tap(reach("bookingFile.tour", in: app), until: none, named: "Choose the tour", timeout: 30)
        let unread = reach("bookingReview.unread", in: app)
        XCTAssertTrue(unread.label.contains("Casa da Gaivota"), unread.label)
        attach(app, "unread-ax5")
        audit(app, screen: "Booking review with an unread email, AX5", deferring: [Self.bars, .secondaryCopyContrast])

        let disclosure = element("bookingModel.disclosure", in: app)
        tap(reach("bookingReview.unread", in: app), until: disclosure, named: "The unread email", timeout: 30)
        XCTAssertTrue(disclosure.label.contains("Invented AI") && disclosure.label.contains("characters"), disclosure.label)
        attach(app, "ask-ax5")
        audit(app, screen: "Ask the model about an email, AX5", deferring: [Self.bars, .secondaryCopyContrast])

        let found = app.descendants(matching: .any).matching(identifier: "bookingReview.booking")
        tap(reach("bookingModel.ask", in: app), until: found.firstMatch, named: "Work it out", timeout: 30)
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Casa da Gaivota' AND identifier == 'bookingReview.booking'"))
            .firstMatch.waitForExistence(timeout: 10))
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
