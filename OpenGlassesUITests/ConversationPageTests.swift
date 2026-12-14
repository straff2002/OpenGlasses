import XCTest

/// The dock's conversation page, driven the way a wearer drives it.
///
/// This exists because of a device report the unit suite could not have caught: picking an earlier
/// conversation from the switcher left the page reading "Nothing said yet." The store had been
/// resumed and the model had its history — the page simply never rendered a stored message, only
/// the live turn's two cards. Everything about that is invisible to a headless test, because both
/// halves were individually correct.
final class ConversationPageTests: AccessibilityAuditCase {

    /// The newest exchange of the older seeded conversation (see `UITestSupport.longExchange`).
    ///
    /// The newest, deliberately. The page lands a picked thread on its latest message — that is
    /// the product rule (`ConversationThreadTranscript` scrolls to the bottom on appear and on a
    /// thread switch), and the long seed is long precisely so the page has to scroll. Its bubbles
    /// sit in a lazy stack, so the thread's *first* exchange is above the fold and never reaches
    /// the accessibility tree at all: asserting on it failed with the conversation fully rendered
    /// on screen. The question is also not the thread's first user message, so it cannot be
    /// satisfied by the header, which names the thread after that message.
    ///
    /// None of this loosens what the file is for. Before the fix the page rendered no stored
    /// message whatsoever — only the live turn's cards over "Nothing said yet." — so any line from
    /// the picked thread, from either side, is proof it is being drawn.
    private let seededReply = "the black rubbery kind"
    private let seededQuestion = "Remind me what tape you said."

    func testPickingAConversationShowsWhatWasSaidInIt() {
        let app = launch([.configured, .seedConversations])
        awaitScreen(app.tabBars.buttons["Avenkin"], named: "The tab bar")

        openConversationPage(app)
        let header = conversationHeader(app)
        XCTAssertTrue(header.waitForExistence(timeout: 10),
                      "The conversation page has no header naming the conversation")
        header.tap()

        let row = app.buttons.containing(
            NSPredicate(format: "label CONTAINS[c] %@", "flashing")
        ).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10),
                      "The switcher does not list the seeded conversation")
        row.tap()

        // The whole point: after picking it, the page shows what is *in* it.
        XCTAssertTrue(
            waitForText(app, containing: seededReply, timeout: 15),
            "Picking a conversation left the page showing none of its messages — the resumed "
            + "thread is active invisibly, which is exactly the reported defect."
        )
        XCTAssertTrue(
            waitForText(app, containing: seededQuestion, timeout: 5),
            "The wearer's own side of the resumed conversation is missing"
        )
        XCTAssertFalse(app.staticTexts["Nothing said yet."].exists,
                       "A conversation with messages in it is still drawing the empty state")
    }

    /// The other half of the same mechanism: a finished voice turn ends its thread, so the page
    /// offers to carry on with it. Taking the offer has to render the conversation too.
    func testCarryingOnWithTheLastConversationShowsIt() {
        let app = launch([.configured, .seedConversations])
        awaitScreen(app.tabBars.buttons["Avenkin"], named: "The tab bar")

        openConversationPage(app)
        let carryOn = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH[c] %@", "Carry on with")
        ).firstMatch
        XCTAssertTrue(carryOn.waitForExistence(timeout: 10),
                      "With conversations stored and none active, the page offers no way back "
                      + "into the last one")
        carryOn.tap()

        // An assistant line, deliberately: a thread's *title* is generated from its first user
        // message, so asserting on the question would pass on the header alone and prove nothing
        // about the transcript.
        XCTAssertTrue(waitForText(app, containing: "It closes at 5:30", timeout: 15),
                      "Carrying on with the last conversation showed none of it")
    }

    // MARK: - Driving the pager

    /// The conversation is the Voice tab's first page (Plan KX, 2026-11-10); the grid of actions
    /// is the other one, and the strip's buttons button moves between them.
    ///
    /// This used to wait for the dock panel and swipe it, from when the grid was the home page.
    /// The panel is only on screen while the grid is up now, so on a launch that opens on the
    /// conversation the wait failed before the page was looked at. The button says which page is
    /// up: "Show actions" on the conversation, "Show conversation" on the grid.
    private func openConversationPage(_ app: XCUIApplication) {
        let showActions = app.buttons["Show actions"]
        let showConversation = app.buttons["Show conversation"]
        let either = app.buttons.matching(
            NSPredicate(format: "label IN %@", ["Show actions", "Show conversation"])).firstMatch
        XCTAssertTrue(either.waitForExistence(timeout: 60),
                      "The Voice tab's page button never appeared")
        guard showConversation.exists else { return }
        tap(showConversation, until: showActions, named: "The conversation page")
    }

    private func conversationHeader(_ app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH[c] %@", "Conversation:")
        ).firstMatch
    }

    /// Text on this surface is drawn as static text and, inside a bubble, reaches the tree as the
    /// bubble's own combined label — so both are worth asking.
    private func waitForText(_ app: XCUIApplication, containing needle: String,
                             timeout: TimeInterval) -> Bool {
        let predicate = NSPredicate(format: "label CONTAINS[c] %@", needle)
        let text = app.staticTexts.matching(predicate).firstMatch
        if text.waitForExistence(timeout: timeout) { return true }
        return app.descendants(matching: .any).matching(predicate).firstMatch.exists
    }
}
