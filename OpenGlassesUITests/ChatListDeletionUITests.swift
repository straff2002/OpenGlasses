import XCTest

/// Deleting two conversations in a row from the History tab, the way a wearer does it.
///
/// The list drew its rows from the conversation store without observing it. A swipe took the row
/// off the screen, but nothing redrew the list, so the next swipe's position was looked up in the
/// rows from before the first delete: it deleted the conversation above the one swiped. Only a real
/// list shows this, because the position comes from the screen and the rows from the last draw.
final class ChatListDeletionUITests: AccessibilityAuditCase {

    func testASecondDeleteRemovesTheConversationThatWasSwiped() {
        var app = openSeededList()
        // The first launch after a simulator boots can reach the app without its arguments, so
        // nothing is seeded. Launch once more rather than read that as a missing list.
        if !row("Kettle", in: app).waitForExistence(timeout: 10) { app = openSeededList() }

        // Top to bottom: Kettle, Bicycle, Garden, Piano, Passport.
        XCTAssertTrue(row("Kettle", in: app).waitForExistence(timeout: 10), "The seeded list is not showing")
        delete("Kettle", in: app)
        delete("Piano", in: app)

        // Open a conversation and come back, which draws the list again from what is stored.
        row("Passport", in: app).tap()
        let back = app.navigationBars.buttons.element(boundBy: 0)
        XCTAssertTrue(back.waitForExistence(timeout: 10), "The conversation did not open")
        back.tap()
        XCTAssertTrue(row("Passport", in: app).waitForExistence(timeout: 10), "The list did not come back")

        XCTAssertFalse(row("Piano", in: app).exists, "The conversation that was swiped is still stored")
        XCTAssertTrue(row("Garden", in: app).exists, "A conversation nobody swiped was deleted")
        XCTAssertTrue(row("Bicycle", in: app).exists, "A conversation nobody swiped was deleted")
        XCTAssertFalse(row("Kettle", in: app).exists, "The first deleted conversation came back")
    }

    private func openSeededList() -> XCUIApplication {
        let app = launch([.configured, .seedConversationList])
        openTab("History", in: app)
        return app
    }

    private func row(_ title: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] %@", title)).firstMatch
    }

    private func delete(_ title: String, in app: XCUIApplication) {
        let target = row(title, in: app)
        XCTAssertTrue(target.waitForExistence(timeout: 5), "No row for \(title)")
        target.swipeLeft()
        let button = app.buttons["Delete"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5), "Swiping \(title) offered no Delete")
        button.tap()
        XCTAssertTrue(target.waitForNonExistence(timeout: 5), "\(title) stayed on screen after its delete")
    }
}
