import XCTest
@testable import OpenGlasses

/// `AppleEverydayAction`: the everyday tools Apple's on-device model is offered, read against what
/// the wearer said. Every reply below is one the model gave on an iOS 27.3 phone run (2026-12-02).
final class AppleEverydayActionTests: XCTestCase {

    private typealias Call = AppleEverydayAction.Call

    // MARK: - Which tools the turn points at

    func testTheTurnsWordsPickItsTools() {
        XCTAssertEqual(AppleEverydayAction.hintedTools(turn: "What's in the news today?"), ["web_search"])
        XCTAssertEqual(AppleEverydayAction.hintedTools(turn: "Is Bunnings open now?"), ["web_search"])
        XCTAssertEqual(AppleEverydayAction.hintedTools(turn: "How much is petrol today?"), ["web_search"])
        XCTAssertEqual(AppleEverydayAction.hintedTools(turn: "Set a timer for 10 minutes"), ["set_timer"])
        XCTAssertEqual(AppleEverydayAction.hintedTools(turn: "What's my battery at?"), ["device_info"])
        XCTAssertEqual(AppleEverydayAction.hintedTools(turn: "Turn on the torch"), ["flashlight"])
        XCTAssertEqual(AppleEverydayAction.hintedTools(turn: "What's 15% of 240?"), ["calculate"])
        XCTAssertEqual(AppleEverydayAction.hintedTools(turn: "Good morning"), [])
    }

    func testAFollowUpKeepsThePreviousTurnsTools() {
        XCTAssertEqual(AppleEverydayAction.hintedTools(turn: "What about Wellington?", before: "What's the weather?"),
                       ["get_weather"])
        XCTAssertEqual(AppleEverydayAction.hintedTools(turn: "Remind me at 9", before: "What's the weather?"),
                       ["reminder", "get_weather"], "this turn's own tools lead")
    }

    func testHintedToolsLeadThePriorityList() {
        let registered = ["get_datetime", "get_weather", "set_timer", "web_search", "field_session"]
        let names = AppleOnDeviceToolSet.priorityNames(registered: registered, fieldAssistActive: true, offlineHandoff: false,
                                                       hinted: ["web_search", "set_timer"])
        XCTAssertEqual(Array(names.prefix(2)), ["web_search", "set_timer"])
        XCTAssertEqual(names.filter { $0 == "web_search" }.count, 1, "moved, not added twice")
    }

    func testAHintNeverAddsAToolThePathLeavesOut() {
        let names = AppleOnDeviceToolSet.priorityNames(registered: ["capture_photo", "get_datetime"], fieldAssistActive: false,
                                                       offlineHandoff: false, hinted: ["capture_photo"])
        XCTAssertEqual(names, ["get_datetime"])
        let offline = AppleOnDeviceToolSet.priorityNames(registered: ["web_search", "get_datetime"], fieldAssistActive: false,
                                                         offlineHandoff: true, hinted: ["web_search"])
        XCTAssertFalse(offline.contains("web_search"), "an offline turn still drops what needs the network")
    }

    // MARK: - Was it asked for?

    func testAChangeNobodyAskedForDoesNotRun() {
        XCTAssertFalse(AppleEverydayAction.isAsked(tool: "set_alarm", isRead: false, turn: "Good morning"))
        XCTAssertFalse(AppleEverydayAction.isAsked(tool: "calendar", isRead: false, turn: "My mate Sam is coming over later"))
        XCTAssertFalse(AppleEverydayAction.isAsked(tool: "set_timer", isRead: false, turn: "I'm feeling tired today"))
    }

    func testAChangeThatWasAskedForRuns() {
        XCTAssertTrue(AppleEverydayAction.isAsked(tool: "set_alarm", isRead: false, turn: "Set an alarm for 6:30 tomorrow morning"))
        XCTAssertTrue(AppleEverydayAction.isAsked(tool: "set_timer", isRead: false, turn: "Give me 5 minutes"))
        XCTAssertTrue(AppleEverydayAction.isAsked(tool: "reminder", isRead: false, turn: "Remind me to buy filters tomorrow at 9"))
        XCTAssertTrue(AppleEverydayAction.isAsked(tool: "flashlight", isRead: false, turn: "Turn on the torch"))
        for turn in ["Move my dentist to Friday", "Reschedule lunch with Sam", "Cancel the site visit", "Undo that",
                     "Postpone the review"] {
            XCTAssertTrue(AppleEverydayAction.isAsked(tool: "calendar", isRead: false, turn: turn), turn)
        }
    }

    func testAYesToTheModelsOwnOfferRuns() {
        XCTAssertTrue(AppleEverydayAction.isAsked(tool: "set_timer", isRead: false, turn: "Yes please", offered: true))
        XCTAssertFalse(AppleEverydayAction.isAsked(tool: "set_timer", isRead: false, turn: "Yes please", offered: false))
    }

    func testAShortFollowUpFinishesThePreviousRequest() {
        XCTAssertTrue(AppleEverydayAction.isAsked(tool: "set_alarm", isRead: false, turn: "Actually make it 6:45",
                                                  before: "Set an alarm for 6:30"))
        XCTAssertFalse(AppleEverydayAction.isAsked(tool: "set_alarm", isRead: false,
                                                   turn: "And while you're at it tell me what the weather is doing this afternoon",
                                                   before: "Set an alarm for 6:30"))
    }

    func testReadingAndOtherToolsNeverNeedAsking() {
        XCTAssertTrue(AppleEverydayAction.isAsked(tool: "calendar", isRead: true, turn: "Good morning"))
        XCTAssertTrue(AppleEverydayAction.isAsked(tool: "get_weather", isRead: false, turn: "Good morning"))
    }

    // MARK: - Claims

    func testAClaimWithNoCallIsReplaced() {
        let torch = AppleEverydayAction.check(reply: "I\u{2019}ve switched on the torch for you.", turn: "Turn on the torch", calls: [])
        XCTAssertEqual(torch.text, "The torch wasn't changed. Please ask again.")
        XCTAssertEqual(torch.replaced, ["flashlight"])

        let timer = AppleEverydayAction.check(
            reply: "Alright, I\u{2019}ll set a 10-minute timer for you. Let me know if you\u{2019}d like to start it now or later.",
            turn: "Set a timer for 10 minutes", calls: [])
        XCTAssertTrue(timer.text.hasPrefix("No timer was set. Please ask again."))
        XCTAssertFalse(timer.text.contains("I\u{2019}ll set"))
    }

    func testAClaimAfterARefusedCallIsReplacedWithoutAskingAgain() {
        let alarm = AppleEverydayAction.check(
            reply: "Good morning, Sam! An alarm is set for 7:00 AM today. Let me know if you need anything else.",
            turn: "Good morning", calls: [Call(name: "set_alarm", completed: false)])
        XCTAssertEqual(alarm.text, "No alarm was set. Good morning, Sam! Let me know if you need anything else.",
                       "nothing was asked for, so nothing is asked again")
    }

    func testACalendarChangeWithNoCallIsReplaced() {
        for reply in ["I\u{2019}ve added \"Sam's visit\" to your calendar at 6:00 PM.",
                      "I\u{2019}ve updated the event to \"Sam Taylor's visit\" for 6:00 PM today."] {
            XCTAssertEqual(AppleEverydayAction.check(reply: reply, turn: "Thanks", calls: []).replaced, ["calendar"], reply)
        }
    }

    func testAReadingOfThePhoneNeedsItsCall() {
        let battery = AppleEverydayAction.check(reply: "Your battery is at 41%. Low power mode is off.",
                                                turn: "What's my battery at?", calls: [])
        XCTAssertEqual(battery.text, "I couldn't read the battery just then.")
        let steps = AppleEverydayAction.check(reply: "You\u{2019}ve walked a total of 12,456 steps today.",
                                              turn: "How many steps have I done today?", calls: [])
        XCTAssertEqual(steps.text, "I couldn't read your steps just then.")
        let read = AppleEverydayAction.check(reply: "You've walked 6,412 steps today.", turn: "How many steps?",
                                             calls: [Call(name: "step_count", completed: true)])
        XCTAssertTrue(read.replaced.isEmpty)
    }

    func testAClaimItsCallBacksIsKept() {
        for (reply, tool) in [("A 10-minute timer is now running.", "set_timer"),
                              ("I've set an alarm for 6:30 AM tomorrow. You're all set.", "set_alarm"),
                              ("I've set a reminder to buy filters at 9 AM tomorrow.", "reminder"),
                              ("Flashlight turned on.", "flashlight")] {
            let checked = AppleEverydayAction.check(reply: reply, turn: "x", calls: [Call(name: tool, completed: true)])
            XCTAssertEqual(checked.text, reply)
            XCTAssertTrue(checked.replaced.isEmpty, reply)
        }
    }

    func testOffersQuestionsAndRefusalsAreNotClaims() {
        for reply in ["I can set a 5-minute timer for you. Let me know if you want it started or paused.",
                      "You want to send a message to Sam saying you're running late. Should I go ahead and send it?",
                      "Would you like me to set a timer for a short break?",
                      "I couldn't set the alarm just then.",
                      "Your dentist appointment is on Thursday at 9 AM.",
                      "You have a site visit at Mt Eden at 2:00 PM tomorrow.",
                      "It's 17°C with light rain in Auckland.",
                      "Recorded supply air 140 degrees, as the technician reported it."] {
            let checked = AppleEverydayAction.check(reply: reply, turn: "x", calls: [])
            XCTAssertEqual(checked.text, reply)
            XCTAssertTrue(checked.replaced.isEmpty, reply)
        }
    }

    func testSentencesKeepTimesAndDecimalsWhole() {
        XCTAssertEqual(AppleEverydayAction.sentences(in: "Set for 6.30 a.m. tomorrow. Done!"),
                       ["Set for 6.30 a.m. tomorrow.", "Done!"])
    }
}
