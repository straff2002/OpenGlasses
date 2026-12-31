import XCTest
@testable import OpenGlasses

/// A cloud reply that says something was asked, sent or set for the wearer needs a call behind it, on
/// or off a job (`CloudActionClaim`): the rule itself, and the speech stream holding the claim back.
/// The loop's re-ask and replacement are in `ToolLoopDriverTests`.
@MainActor
final class CloudActionClaimTests: XCTestCase {

    private typealias Call = CloudActionClaim.Call
    private typealias Earlier = CloudActionClaim.Earlier

    private let ask = "Ask my computer which branch the project is on"

    private func turn(_ words: String, offered: Bool = false, earlier: Earlier = Earlier(),
                      calls: [Call] = []) -> CloudActionClaim.Turn {
        .init(words, offered: offered, earlier: earlier, assistantName: "Avenkin", calls: { calls })
    }

    private func ran(_ name: String, _ result: String = "Done.") -> Call { Call(name: name, ran: true, resultText: result) }

    // MARK: - What claims

    func testAClaimWithNoCallIsUnbacked() {
        let claims: [(String, String)] = [
            (ask, "I've asked your computer which branch the project is on."),
            (ask, "I\u{2019}ve just asked your computer. I'll let you know."),
            (ask, "Okay, I'm asking your computer now."),
            (ask, "Done, I've sent that to Claude on your Mac."),
            (ask, "Your computer has been asked."),
            (ask, "Asked your computer."),
            (ask, "Done."),
            (ask, "I've sent the question."),
            (ask, "Avenkin has asked your computer."),
            ("Tell Claude to run the tests", "I've started the agent on the tests."),
            ("Text Sam I'm late", "I've texted Sam."),
            ("Text Sam I'm late", "I've sent Sam a message saying you're late."),
            ("Text Sam I'm late", "Message sent."),
            ("Email the report to Priya", "Your email to Priya has been sent."),
            ("Remind me to call Mum at 5", "I've set a reminder to call Mum at 5."),
            ("Set a timer for ten minutes", "Timer set for ten minutes."),
            ("Can you set an alarm for 7?", "Your alarm is set for 7:00 AM."),
            ("Yes please", "I've asked your computer."),
            ("Ask it again", "I've asked it again."),
            ("Thanks", "You're welcome. I've asked your computer to carry on."),
        ]
        for (words, reply) in claims {
            XCTAssertTrue(turn(words, offered: true).isUnbacked(reply), "\(words) → \(reply)")
        }
    }

    func testAnHonestReplyIsNotAClaim() {
        let honest: [(String, String)] = [
            (ask, "I didn't actually send that, so nothing has reached your computer."),
            (ask, "I couldn't ask your computer because it isn't connected."),
            (ask, "I haven't asked your computer yet."),
            (ask, "I can ask your computer that. Shall I?"),
            (ask, "Have I asked your computer before?"),
            (ask, "Once I've asked your computer, I'll tell you what it says."),
            (ask, "Your computer needs Claude Code open first."),
            ("Text Sam I'm late", "Which Sam do you mean?"),
            ("Text Sam I'm late", "I haven't sent the message."),
            ("Set a timer for ten minutes", "I couldn't set the timer."),
            ("What is the capital of France?", "Paris."),
            ("Tell me about the message Sam sent", "Sam sent a message about the picnic."),
            ("I'm heading out", "Have a good walk. Your alarm is set for 7."),
        ]
        for (words, reply) in honest {
            XCTAssertFalse(turn(words).isUnbacked(reply), "\(words) → \(reply)")
        }
    }

    /// Ordinary replies on ordinary turns, with nothing called: which ones claim something the app can
    /// say was not done. A wrong `true` here is the app denying something honest.
    func testEverydayReplies() {
        let replies: [(words: String, reply: String, unbacked: Bool)] = [
            (ask, "I've put that question to your computer. I'll read out the answer when it comes back.", true),
            (ask, "Your computer's been asked, hang tight.", true),
            (ask, "Question sent to your Mac.", true),
            (ask, "Okay, asking your computer now.", true),
            (ask, "Sent! I'll let you know what it says.", true),
            (ask, "I'll ask your computer.", false),
            (ask, "I've passed it along to Claude Code.", true),
            (ask, "I've reached out to your computer.", true),
            (ask, "I just asked your Mac about the branch.", true),
            (ask, "Agent Mode is off, so I can't ask your computer. Turn it on in Settings.", false),
            (ask, "Avenkin isn't allowed to work on its own yet, so I can't ask your computer.", false),
            (ask, "There's no computer set up. Open Settings and add one, then ask me again.", false),
            (ask, "To do that you need to have sent a pairing code to your computer.", false),
            ("Text Priya that I'm on my way", "On it, sending Priya a text now.", true),
            ("Text Priya that I'm on my way", "Your message to Priya is ready to send. Shall I send it?", false),
            ("Tell me a joke", "Why did the scarecrow win? He was outstanding in his field.", false),
            ("Tell my wife I'm running late", "I've let your wife know.", true),
            ("Play some jazz", "Done.", false),
            ("Turn on the kitchen lights", "Done, the kitchen lights are on.", false),
            ("Add milk to the shopping list", "I've added milk to your list.", false),
            ("Take a photo", "I've taken a photo and saved it.", false),
            ("Take a photo and send it to Sam", "I've taken a photo and sent it to Sam.", true),
            ("Remember that my locker is 42", "I've noted that your locker is 42.", false),
            ("Summarise my messages", "Sam sent you a message this morning, and Priya replied to your email.", false),
            ("Read my last email", "It's from Priya. She says: I've sent the invoice to your accountant.", false),
            ("Tell me what my computer said", "Your computer said it's on the main branch.", false),
            ("Tell me about alarms", "An alarm is set for 7 if you use Wake Up mode.", false),
            ("What did Sam say?", "Sam said \"I've texted your agent.\"", false),
            ("Remind me to buy milk", "I'll remind you to buy milk at 5.", true),
            ("Cancel my timer", "I've cancelled your timer.", true),
            ("Start a run of the tests on my computer", "I've kicked off the tests on your computer.", true),
            ("I need to ask my computer something", "Sure, what would you like to ask?", false),
            ("I told my computer to stop", "Good call.", false),
            ("Order a taxi", "I've sent your request to the taxi company.", true),
            ("Set the table", "Nice, dinner time!", false),
            ("Explain how email works", "Once you press send, your message has been sent to a server, which passes it on.", false),
            ("Tell me the story of Troy", "The Greeks sent a horse to the city, and the message was sent to Priam.", false),
            ("Navigate to the office", "I've started navigation to your office.", false),
            ("Send me the summary", "I've sent the summary to your phone.", false),
        ]
        for (words, reply, unbacked) in replies {
            XCTAssertEqual(turn(words).isUnbacked(reply), unbacked, "\(words) → \(reply)")
        }
    }

    func testTheWordsSaidInAClaimsPlaceClaimNothing() {
        for kind in CloudActionClaim.Kind.allCases {
            let line = kind.notDone + " " + CloudActionClaim.askAgain
            for words in [ask, "Text Sam I'm late", "Set a timer for ten minutes", "Set an alarm for 7", "Remind me at 5"] {
                XCTAssertFalse(turn(words).isUnbacked(line), "\(words) → \(line)")
            }
        }
    }

    // MARK: - Which turns

    /// "Did you ask my computer?" is answered with "I've asked", and claims nothing new.
    func testAQuestionAboutWhatWasDoneIsNotChecked() {
        for words in ["Did you ask my computer?", "Have you sent the message to Sam?", "What did you ask my computer?",
                      "When did you set that alarm?"] {
            XCTAssertFalse(turn(words).isUnbacked("Yes, I've asked your computer and I've texted Sam."), words)
        }
        XCTAssertTrue(turn("Can you ask my computer which branch it's on?").isUnbacked("I've asked your computer."),
                      "a question that asks for it is a request")
    }

    func testWordsWrittenForTheWearerAreTheirs() {
        XCTAssertFalse(turn("Draft an email to Priya").isUnbacked("Hi Priya, I've sent the report to your office."))
    }

    // MARK: - What backs one

    func testACallThisTurnBacksTheClaim() {
        XCTAssertFalse(turn(ask, calls: [ran("code_agent", "Sent to your computer.")]).isUnbacked("I've asked your computer."))
        XCTAssertFalse(turn("Text Sam I'm late", calls: [ran("send_message")]).isUnbacked("I've texted Sam."))
        XCTAssertFalse(turn("Set a timer for ten minutes", calls: [ran("set_timer")]).isUnbacked("Timer set for ten minutes."))
        XCTAssertFalse(turn("Tell my estate agent I'm late", calls: [ran("send_message")])
            .isUnbacked("I've messaged your estate agent."), "an agent who is a person gets a message")
        XCTAssertFalse(turn("Text Sam the computer is fixed", calls: [ran("send_message")])
            .isUnbacked("I've told Sam the computer is fixed."))
        XCTAssertFalse(turn("Send that photo to my notes", calls: [ran("photo_log")]).isUnbacked("Done."),
                       "\"Done\" may mean anything the turn did")
    }

    func testAnotherToolOrARefusalBacksNothing() {
        XCTAssertTrue(turn(ask, calls: [ran("web_search")]).isUnbacked("I've asked your computer."))
        XCTAssertTrue(turn(ask, calls: [Call(name: "code_agent", ran: false)]).isUnbacked("I've asked your computer."))
        XCTAssertTrue(turn(ask, calls: [Call(name: "web_search", ran: true, changes: false)]).isUnbacked("Done."))
        XCTAssertTrue(turn("Text Sam I'm late", calls: [ran("send_message", "No contact found for Sam.")])
            .isUnbacked("I've texted Sam."))
        for answer in ["Nothing was changed. No event in the next 90 days matches 'vet'.", "Okay, nothing was changed.",
                       "Calendar access denied. Please enable calendar access"] {
            XCTAssertTrue(turn("Set a reminder for the vet", calls: [ran("calendar", answer)])
                .isUnbacked("I've set a reminder."), answer)
        }
    }

    /// The tool's own words, so a change to them is caught here.
    func testTheAgentToolsRefusalBacksNothing() async throws {
        let was = Config.agentModeEnabled
        Config.setAgentModeEnabled(false)
        defer { Config.setAgentModeEnabled(was) }
        let answer = try await AgentControlTool().execute(args: ["action": "start", "prompt": "which branch?"])
        XCTAssertTrue(CloudActionClaim.isRefusal(ran("code_agent", answer)), answer)
    }

    /// Check-ins too far apart or too close are asked about again, and nothing is sent.
    func testARefusedCheckInBacksNothing() async throws {
        let was = Config.agentModeEnabled
        Config.setAgentModeEnabled(true)
        defer { Config.setAgentModeEnabled(was) }
        let answer = try await AgentControlTool().execute(args: ["action": "start", "prompt": "fix the tests",
                                                                 "computer": "studio", "check_in_minutes": 1])
        XCTAssertTrue(answer.contains("Nothing was started"), answer)
        XCTAssertTrue(CloudActionClaim.isRefusal(ran("code_agent", answer)), answer)
    }

    func testAPastConversationWithNoComputerIsToldSoAndBacksNothing() async throws {
        let was = Config.agentModeEnabled
        Config.setAgentModeEnabled(true)
        defer { Config.setAgentModeEnabled(was) }
        let args: [String: Any] = ["action": "start", "prompt": "add a green one", "conversation": "tea"]
        XCTAssertNil(AgentControlTool.cannotStart(args, session: .shared), "it is about a computer, though none is named")
        let paired = AgentSessionService.shared.computers
        AgentSessionService.shared.computers = nil
        defer { AgentSessionService.shared.computers = paired }
        let answer = try await AgentControlTool().execute(args: args)
        XCTAssertTrue(CloudActionClaim.isRefusal(ran("code_agent", answer)), answer)
    }

    /// What an unknown tool did isn't known here, so it may not be denied.
    func testAConnectedServersToolBacksAnything() {
        let call = Call(name: "tasks_create", ran: true, isNative: false)
        XCTAssertFalse(turn(ask, calls: [call]).isUnbacked("I've asked your computer."))
        XCTAssertFalse(turn("Remind me to call Mum", calls: [call]).isUnbacked("Reminder set."))
    }

    // MARK: - Earlier turns

    func testSomethingDoneEarlierMayBeMentioned() {
        var earlier = Earlier()
        earlier.note([ran("code_agent", "Sent to your computer.")])
        XCTAssertFalse(turn("Thanks", earlier: earlier).isUnbacked("I've asked your computer, so it won't be long."))
        XCTAssertFalse(turn(ask, earlier: earlier).isUnbacked("I've already asked your computer that."))
        XCTAssertTrue(turn(ask, earlier: earlier).isUnbacked("I've asked your computer."),
                      "asked for again now, it needs a call now")
        XCTAssertTrue(turn("Thanks", earlier: earlier).isUnbacked("I've set your timer."), "that was never done")

        var refused = Earlier()
        refused.note([Call(name: "code_agent", ran: false)])
        XCTAssertTrue(turn("Thanks", earlier: refused).isUnbacked("I've asked your computer."))
    }

    /// A conversation loaded back has its words and not its calls, so what it says was done can't be
    /// denied, and can't stand for a call this turn either.
    func testARestoredConversationMayMentionWhatItDidButNotStandForACallNow() {
        let restored = Earlier(restored: true)
        XCTAssertFalse(turn("Thanks", earlier: restored).isUnbacked("I've asked your computer, so it won't be long."))
        XCTAssertTrue(turn(ask, earlier: restored).isUnbacked("I've asked your computer."))
    }

    // MARK: - What is said instead

    func testOnlyTheClaimIsTakenOut() {
        XCTAssertEqual(turn(ask).withoutClaims("Sure. I've asked your computer. It's sunny out."),
                       "Sure. Nothing was sent to your computer or agent. Please ask me again. It's sunny out.")
        XCTAssertEqual(turn("Set a timer for ten minutes and text Sam").withoutClaims("Timer set. I've texted Sam."),
                       "That message wasn't sent. No timer was set. Please ask me again.")
        let honest = "I couldn't reach your computer."
        XCTAssertEqual(turn(ask).withoutClaims(honest), honest)
    }

    // MARK: - Streamed speech

    func testAClaimIsNotSpokenBeforeTheTurnIsOver() async {
        let speech = RecordingStreamedSpeech()
        let stream = DirectReplySpeechStream(speaker: speech)
        let hold = turn(ask)
        stream.holdSentence = { hold.holds($0) }
        stream.ingest("That is a good question to put to the machine at your desk. ")
        stream.ingest("I've asked your computer which branch the project is on. ")
        stream.ingest("Is there anything else you would like me to find out for you?")
        XCTAssertEqual(stream.queue?.sentenceCount, 1, "only what came before the claim was released")

        let reply = "That is a good question to put to the machine at your desk. "
            + "Nothing was sent to your computer or agent. Please ask me again. "
            + "Is there anything else you would like me to find out for you?"
        await stream.finish(reply: reply)
        XCTAssertFalse(speech.played.contains { $0.contains("I've asked") }, "the false claim was never heard")
    }

    func testAnOrdinaryReplyIsNotHeld() {
        let hold = turn("What is the capital of France?")
        XCTAssertFalse(hold.holds("The capital of France is Paris."))
        XCTAssertFalse(turn("Did you ask my computer?").holds("Yes, I've asked your computer."))
        XCTAssertTrue(turn(ask).holds("I've asked your computer."))
    }
}
