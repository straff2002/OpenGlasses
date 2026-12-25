import UserNotifications
import XCTest
@testable import OpenGlasses

@MainActor
final class AgentApprovalNoticeTests: XCTestCase {

    private func ask(_ tool: AgentTool) -> AgentRelayAsk {
        AgentRelayAsk(id: "0a1b2c", addressID: UUID(), addressName: "Claude", tool: tool, text: "the safe is open",
                      when: nil, receivedAt: Date(), stage: .onScreenOnly)
    }

    func testAllowOpensTheAppAndDontAllowDoesNot() {
        let actions = AgentApprovalNotice.category.actions
        XCTAssertEqual(actions.map(\.id), [AgentApprovalNotice.allowID, AgentApprovalNotice.refuseID])
        XCTAssertEqual(actions.map(\.opensApp), [true, false])
        XCTAssertTrue(NotificationActionCatalog.all.contains(AgentApprovalNotice.category))
    }

    /// The lock screen shows who and what kind of thing, never the agent's words.
    func testTheNotificationNeverCarriesTheMessage() {
        for tool in [AgentTool.tellWearer, .addNote, .addReminder] {
            let content = AgentApprovalNotice.content(for: ask(tool))
            XCTAssertTrue(content.body.contains("Claude"))
            XCTAssertFalse((content.title + content.body).contains("safe"))
            XCTAssertEqual(content.categoryIdentifier, AgentApprovalNotice.category.id)
            XCTAssertEqual(content.userInfo as? [String: String], [NotificationActionCatalog.subjectKey: "0a1b2c"])
        }
    }

    func testAPressBecomesAnAnswer() {
        func press(_ action: String, subject: String? = "0a1b2c", category: String = AgentApprovalNotice.category.id)
            -> NotificationActionPress {
            NotificationActionPress(categoryID: category, actionID: action, subject: subject)
        }
        XCTAssertEqual(AgentApprovalNotice.answer(from: press(AgentApprovalNotice.allowID))?.allow, true)
        XCTAssertEqual(AgentApprovalNotice.answer(from: press(AgentApprovalNotice.refuseID))?.allow, false)
        XCTAssertEqual(AgentApprovalNotice.answer(from: press(AgentApprovalNotice.refuseID))?.askID, "0a1b2c")
        XCTAssertNil(AgentApprovalNotice.answer(from: press("something-else")))
        XCTAssertNil(AgentApprovalNotice.answer(from: press(AgentApprovalNotice.allowID, subject: nil)))
        XCTAssertNil(AgentApprovalNotice.answer(from: press(AgentApprovalNotice.allowID, category: "other")))
    }

    /// The card shows all of the words; the spoken question stops at a length.
    func testTheCardShowsTheWholeMessageAndTheQuestionIsBounded() {
        let long = String(repeating: "word ", count: 200)
        let ask = AgentRelayAsk(id: "1", addressID: UUID(), addressName: "desk", tool: .addNote, text: long, when: nil,
                                receivedAt: Date(), stage: .askingByVoice)
        XCTAssertTrue(ask.summary.contains(long))
        XCTAssertLessThan(ask.question.count, AgentRelayAsk.maxSpokenText + 100)
        XCTAssertFalse(self.ask(.tellWearer).summary.contains("safe"), "asked whether, not told what")
    }
}
