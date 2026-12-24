import XCTest
@testable import OpenGlasses

/// What VoiceOver is told when the wearer picks a mode, a model or a persona on screen.
final class SelectionAnnouncementTests: XCTestCase {

    func testEveryRealtimeEngineIsCalledWhatThePickerCallsIt() {
        for mode in AppMode.allCases {
            XCTAssertEqual(SelectionAnnouncement.pickerName(of: mode),
                           SelectionAnnouncement.pickerName(of: mode.isRealtime ? .openaiCompatibleRealtime : .direct))
        }
        XCTAssertNotEqual(SelectionAnnouncement.pickerName(of: .direct),
                          SelectionAnnouncement.pickerName(of: .geminiLive))
    }

    func testTheModeSentencesNameWhatWasPicked() {
        XCTAssertTrue(SelectionAnnouncement.conversationMode(.direct)
            .contains(SelectionAnnouncement.pickerName(of: .direct)))
        XCTAssertTrue(SelectionAnnouncement.liveMode(named: "Blind Assistant").contains("Blind Assistant"))
    }

    func testAModelIsAnnouncedOnlyWhenItChanged() {
        XCTAssertNil(SelectionAnnouncement.model(named: "Claude", id: "a", previously: "a"))
        XCTAssertEqual(SelectionAnnouncement.model(named: "Claude", id: "a", previously: "b")?.contains("Claude"), true)
        XCTAssertNotNil(SelectionAnnouncement.model(named: "Claude", id: "a", previously: nil))
    }

    func testAnActiveModeIsAnnouncedOnlyWhenItChanged() {
        XCTAssertNil(SelectionAnnouncement.activeMode(named: "Museum Guide", id: "m", previously: "m"))
        XCTAssertEqual(SelectionAnnouncement.activeMode(named: "Museum Guide", id: "m", previously: "x")?
            .contains("Museum Guide"), true)
        XCTAssertNotNil(SelectionAnnouncement.activeMode(named: "Museum Guide", id: "m", previously: nil))
    }
}
