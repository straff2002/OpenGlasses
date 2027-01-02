import XCTest
@testable import OpenGlasses

/// What a reply from Apple's on-device model may say (Plan JD, field report of 2026-11-30). Values
/// are invented, but the shapes are the report's.
final class AppleReplyCheckTests: XCTestCase {

    private typealias Call = AppleRecordCall

    private let started = Call(
        name: "field_session", arguments: ["action": "start"],
        result: "Started AI-only Field Assist session against the Plant A vault. Session id: 7E140BC2. No job number yet — the app asks the technician for it directly, so do not ask for one, do not offer one, and do not infer one.")
    private let refusedStart = Call(
        name: "field_session", arguments: ["action": "start"],
        result: "No new session was started. The active job uses Plant A [plant_a]. Changing the default does not change an active job. Ask the user whether to finish the current job before starting another; do not end it automatically.")
    private let refusedReading = Call(
        name: "reading", arguments: ["action": "record_reading", "value": "140"],
        result: "Say what was measured and the value.")

    private func recorded(_ quantity: String, _ value: String, unit: String = "°F") -> Call {
        Call(name: "reading",
             arguments: ["action": "record_reading", "quantity": quantity, "value": value, "unit": unit],
             result: "Recorded \(quantity) \(value) \(unit), as the technician reported it.")
    }

    private func numbered(_ reference: String) -> Call {
        Call(name: "field_session", arguments: ["action": "set_job_reference", "job_reference": reference],
             result: "Job reference \(reference) is recorded for this active session and will be included in its submitted record.")
    }

    private func job(reference: String? = nil, unit: String? = nil, lastReading: String? = nil)
        -> AppleOnDeviceInstructions.JobSummary {
        .init(reference: reference, unit: unit, openTasks: [], lastReading: lastReading, questions: [], paused: false)
    }

    private func check(_ reply: String, turn: String, history: [(role: String, content: String)] = [],
                       calls: [Call] = [], job: AppleOnDeviceInstructions.JobSummary? = nil,
                       fieldAssist: Bool = true) -> AppleReplyCheck.Outcome {
        AppleReplyCheck.check(.init(reply: reply, turn: turn, history: history, calls: calls, job: job,
                                    fieldAssistActive: fieldAssist, assistantName: "Avenkin"))
    }

    // MARK: - Case 1: a reading nobody gave

    func testAJobStartDoesNotBackAReading() {
        let reply = "I recorded that the supply air temperature is 140 degrees."
        for reading in [refusedReading,
                        Call(name: "reading", arguments: refusedReading.arguments,
                             result: Call.message(for: .notSaid, unsaid: ["value"]), run: .notRun, unsaid: ["value"])] {
            let outcome = check(reply, turn: "Start a new job", calls: [started, reading], job: job())
            XCTAssertEqual(outcome.text, "The job is started. No reading was saved.")
            XCTAssertEqual(outcome.verdict, .unbackedClaim)
        }
        // The loop's own rule takes any field_session call as backing: why this needs its own.
        XCTAssertNil(LocalToolLoop.unbackedClaim(in: reply, executed: [started.executed], assistantName: "Avenkin"))
        // The session id isn't a value, though this one has 140 in it.
        XCTAssertNotEqual(check("I saved 140.", turn: "Start a new job", calls: [started], job: job()).verdict, .kept)
    }

    func testARefusedSaveIsNeverReportedAsSaved() {
        let refused = Call(name: "reading", arguments: ["action": "record_reading", "quantity": "supply air", "value": ""],
                           result: "Say what was measured and the value.")
        for reply in ["Done.", "Got it.", "All set.", "Okay, done.", "I've recorded the supply air reading.",
                      "Recorded.", "The supply air reading is recorded.", "Your reading has been saved.",
                      "Supply air has been logged.", "Saved the reading.", "I recorded it. Anything else?",
                      "I\u{2019}ve logged that for you.", "Avenkin has recorded the reading.",
                      "The reading was successfully added.", "No problem, the reading is recorded.",
                      "It's saved.", "Successfully recorded."] {
            let outcome = check(reply, turn: "Record supply air", calls: [refused], job: job())
            XCTAssertTrue(outcome.text.hasPrefix("No reading was saved."), "\(reply) → \(outcome.text)")
            XCTAssertNotEqual(outcome.text, reply)
        }
    }

    func testARefusedSaveKeepsTheModelsHonestWords() {
        let refused = Call(name: "reading", arguments: ["action": "record_reading", "quantity": "supply air", "value": ""],
                           result: "Say what was measured and the value.")
        let outcome = check("What was the supply air temperature?", turn: "Record supply air", calls: [refused], job: job())
        XCTAssertEqual(outcome.text, "No reading was saved. What was the supply air temperature?")
        XCTAssertEqual(outcome.verdict, .refusedSave)
    }

    func testOneReadingSavedDoesNotBackBoth() {
        let second = Call(name: "reading", arguments: ["action": "record_reading", "quantity": "return air", "value": ""],
                          result: "Say what was measured and the value.")
        let outcome = check("I recorded both readings.", turn: "Log supply air 140 and return air",
                            calls: [recorded("supply air", "140"), second], job: job())
        XCTAssertEqual(outcome.text,
                       "Recorded supply air 140 °F, as the technician reported it. Not every reading was saved.")
    }

    func testARefusalTheModelThenPutRightIsSaved() {
        let first = Call(name: "reading", arguments: ["action": "record_reading", "value": "140"],
                         result: "Say what was measured and the value.")
        let reply = "I recorded supply air at 140 degrees."
        XCTAssertEqual(check(reply, turn: "Log supply air 140 degrees", calls: [first, recorded("supply air", "140")],
                             job: job()).text, reply)
    }

    func testAClaimWithTheWrongValueSaysTheSavedOne() {
        let outcome = check("I recorded supply air at 140 degrees.", turn: "Supply air is 135",
                            calls: [recorded("supply air", "135")], job: job())
        XCTAssertEqual(outcome.text, "Recorded supply air 135 °F, as the technician reported it.")
    }

    func testReadingsThatWereRecordedAreSaid() {
        for reply in ["I recorded supply air at 140 degrees.", "Recorded supply air 140 °F.", "Done.",
                      "Supply air 140 is recorded.", "Logged. What's the return?", "I've saved the reading.",
                      "I recorded that."] {
            XCTAssertEqual(check(reply, turn: "Log supply air 140 degrees",
                                 calls: [recorded("supply air", "140")], job: job()),
                           .init(text: reply, verdict: .kept), reply)
        }
        // The phantom call that nobody asked for doesn't turn a true reply into a false alarm.
        let reply = "I recorded supply air at 140 degrees."
        let phantom = Call(name: "reading", arguments: ["action": "record_reading", "quantity": "inducer pressure", "value": "0.28"],
                           result: Call.message(for: .notSaid, unsaid: ["quantity", "value"]), run: .notRun,
                           unsaid: ["quantity", "value"])
        XCTAssertEqual(check(reply, turn: "Log supply air 140 degrees",
                             calls: [recorded("supply air", "140"), phantom], job: job()).text, reply)
        XCTAssertEqual(check("I started a new job.", turn: "Start a new job", calls: [started, refusedReading],
                             job: job()).text, "I started a new job.")
    }

    // MARK: - Case 2: repeats, and a job number nothing set

    func testTheJobNumberAnswerIsNotTheAnswerToTheUnit() {
        let confirmed = "Job reference Elm Street 14 is recorded for this active session and will be included in its submitted record."
        let history = [(role: "user", content: "Job number \u{201C}Elm Street 14\u{201D}"), (role: "assistant", content: confirmed)]
        let outcome = check(confirmed, turn: "Unit QX200T36BK", history: history, job: job(reference: "Elm Street 14"))
        XCTAssertEqual(outcome.text, AppleReplyCheck.notDone)
        XCTAssertEqual(outcome.verdict, .repeated)
        XCTAssertFalse(outcome.missed, "something to save isn't held for the cloud")
        // On its own turn, with the call that set it, it's said.
        XCTAssertEqual(check(confirmed, turn: "Job number \u{201C}Elm Street 14\u{201D}",
                             calls: [refusedStart, numbered("Elm Street 14")],
                             job: job(reference: "Elm Street 14")).text, confirmed)
        // The technician said it again and the tool found it already there.
        let already = Call(name: "field_session", arguments: ["action": "set_job_reference", "job_reference": "Elm Street 14"],
                           result: "Job reference Elm Street 14 is already recorded for this job; nothing was changed.")
        XCTAssertEqual(check(confirmed, turn: "The job number is Elm Street 14", history: history, calls: [already],
                             job: job(reference: "Elm Street 14")).text, confirmed)
    }

    func testARequestSaidBackIsNotAnAnswer() {
        for (turn, reply) in [("Record Unit qx200t36bk", "Record Unit qx200t36bk"),
                              ("Unit qx200t36bk", "Unit QX200T36BK."),
                              ("No\nRecord Unit number \u{201C}qx200t36bk\u{201D}", "Record Unit number \"qx200t36bk\""),
                              ("Next step?", "Next step?"),
                              ("Record to the job Unit qx200t36bk", "Record to the job Unit qx200t36bk")] {
            XCTAssertEqual(check(reply, turn: turn, job: job()).verdict, .repeated, reply)
        }
        // An earlier request said back: "Record Unit …" was the answer to "Unit …".
        let history = [(role: "user", content: "Record Unit qx200t36bk"),
                       (role: "assistant", content: "Record Unit qx200t36bk")]
        XCTAssertEqual(check("Record Unit qx200t36bk", turn: "Unit qx200t36bk", history: history, job: job()).verdict,
                       .repeated)
    }

    func testARepeatedRequestAfterASaveSaysTheSave() {
        XCTAssertEqual(check("Log supply air 140", turn: "Log supply air 140",
                             calls: [recorded("supply air", "140")], job: job()).text,
                       "Recorded supply air 140 °F, as the technician reported it.")
    }

    func testARepeatedQuestionIsHeldForTheCloud() {
        let outcome = check("What's the return air temperature?", turn: "What's the return air temperature?", job: job())
        XCTAssertEqual(outcome.text, LLMService.localMissMessage)
        XCTAssertTrue(outcome.missed)
    }

    func testRepeatsThatAreAnswersAreSaid() {
        let manuals = "Manual answers need a cloud model on this phone, chosen in Settings > Assistant."
        let cases: [(reply: String, turn: String, history: [(role: String, content: String)], calls: [Call])] = [
            ("Good morning!", "Good morning", [], []),
            ("Thank you.", "Thank you", [], []),
            ("The job number is 1005.", "And the job reference?",
             [("user", "What's the job number?"), ("assistant", "The job number is 1005.")], []),
            ("It's a Plant A model 12 unit.", "Say that again",
             [("user", "Which unit is it?"), ("assistant", "It's a Plant A model 12 unit.")], []),
            (manuals, "Wiring diagram", [("user", "Error e207"), ("assistant", manuals)], []),
            ("It's 21 degrees and sunny outside.", "Weather now",
             [("user", "Weather"), ("assistant", "It's 21 degrees and sunny outside.")],
             [Call(name: "get_weather", arguments: [:], result: "21 degrees and sunny")]),
            ("You're welcome.", "Thanks", [("user", "Cheers"), ("assistant", "You're welcome.")], []),
            ("Check the filter before you start it.", "What should I do first?",
             [("user", "Any advice"), ("assistant", "Check the filter before you start it.")], []),
            ("The unit is fine.", "Proofread this:\nThe unit is fine.", [], []),
            ("Turn off the power, then open the panel.", "Open the panel", [], []),
        ]
        for (reply, turn, history, calls) in cases {
            XCTAssertEqual(check(reply, turn: turn, history: history, calls: calls, job: job()),
                           .init(text: reply, verdict: .kept), reply)
        }
    }

    /// The same right answer to the same question with another ending, which only English words
    /// would have marked as a question. None of these may become an English line.
    func testARepeatedAnswerInAnotherLanguageIsSaid() {
        let cases: [(first: String, turn: String, reply: String)] = [
            ("너는 어떤 AI야", "너는 어떤 AI니", "안녕하세요. 저는 AI 어시스턴트입니다."),
            ("너는 누구야", "너의 AI 모델명은 뭐니", "저는 여러분을 도와드리는 AI 어시스턴트입니다."),
            ("あなたは誰", "あなたの名前は何ですか", "私はあなたを手伝う アシスタント です。 何か お手伝い しましょうか。"),
            ("Quién eres", "Cómo te llamas", "Soy tu asistente y puedo ayudarte con muchas cosas."),
            ("Wer bist du", "Wie heißt du", "Ich bin dein Assistent und helfe dir gerne weiter."),
            ("من أنت", "ما اسمك", "أنا مساعدك الذكي ويمكنني مساعدتك في أشياء كثيرة."),
        ]
        for (first, turn, reply) in cases {
            for (job, fieldAssist) in [(nil, false), (nil, true), (job(), true)] {
                XCTAssertEqual(check(reply, turn: turn, history: [("user", first), ("assistant", reply)], job: job,
                                     fieldAssist: fieldAssist),
                               .init(text: reply, verdict: .kept), reply)
            }
        }
    }

    /// What the rule is for holds in every language: a save said before, said again to a new number.
    func testAnOldSaveIsNotSaidAgainForANewNumberInAnotherLanguage() {
        let saved = "작업 번호 1005가 이 작업에 기록되었습니다."
        XCTAssertEqual(check(saved, turn: "장치 번호 2207", history: [("user", "작업 번호 1005"), ("assistant", saved)],
                             job: job()).verdict, .repeated)
        XCTAssertEqual(check("장치 번호 2207 기록", turn: "장치 번호 2207 기록").verdict, .repeated, "a request said back")
    }

    func testRepeatsAreNotShownToTheModelToCopy() {
        let history: [(role: String, content: String)] = [
            ("user", "Start a new job"), ("assistant", "I started a new job."),
            ("user", "Record Unit qx200t36bk"), ("assistant", "Record Unit qx200t36bk"),
            ("user", "Unit qx200t36bk"), ("assistant", AppleReplyCheck.notDone),
            ("user", "Log it"), ("assistant", AppleReplyCheck.nothingSaved),
            ("user", "Good morning"), ("assistant", "Good morning!"),
        ]
        XCTAssertEqual(AppleReplyCheck.carryable(history).map(\.content),
                       ["Start a new job", "I started a new job.", "Good morning", "Good morning!"])
        XCTAssertTrue(AppleReplyCheck.carryable([]).isEmpty)
    }

    // MARK: - Case 4: a question the refused start told it to ask

    func testTheNewJobQuestionIsSaidOnlyWhenANewJobWasAskedFor() {
        let question = "Do you want to finish the current job before starting another?"
        XCTAssertEqual(check(question, turn: "Start a new job", calls: [refusedStart], job: job()).text,
                       "No new job was started. " + question)
        XCTAssertEqual(check("I started a new job.", turn: "Start a new job", calls: [refusedStart], job: job()).text,
                       "No new job was started.")
        // "No" got the same question again.
        let reply = "I have the Plant A vault loaded. " + question
        let unasked = Call(name: "field_session", arguments: ["action": "start"],
                           result: Call.message(for: .notAsked, unsaid: []), run: .notRun)
        XCTAssertEqual(check(reply, turn: "No", history: [("user", "Next step?"), ("assistant", reply)],
                             calls: [unasked], job: job()).verdict, .repeated)
    }

    // MARK: - Other records

    func testAClaimNeedsTheRightKindOfRecord() {
        let cases: [(reply: String, turn: String, calls: [Call])] = [
            ("I've set the job number to 1005.", "Log supply air 140", [recorded("supply air", "140")]),
            ("I've recorded the unit.", "Log supply air 140", [recorded("supply air", "140")]),
            ("I've recorded job number 1005 and the supply air reading.", "Job number 1005, supply air 140",
             [numbered("1005")]),
            ("I've added the photo to the report.", "Job number 1005", [numbered("1005")]),
            ("The job number has been updated.", "Unit QX200T36BK", []),
            ("I've updated the stock.", "Job number 1005", [numbered("1005")]),
            ("I closed the job.", "Job number 1005", [numbered("1005")]),
            ("I've saved that.", "Start a new job", [started]),
            ("I've noted that.", "The filter is dirty", []),
            ("I've noted that. [REMEMBER: filter = dirty]", "The filter is dirty", []),
            ("I recorded 140, anything else?", "Supply air", []),
            ("The reading is recorded.", "Next step?", []),
            ("The reading is recorded. Check the filter next.", "What's next?", []),
            ("Yes, I recorded it.", "Did you record the supply air?", []),
        ]
        for (reply, turn, calls) in cases {
            let outcome = check(reply, turn: turn, calls: calls, job: job())
            XCTAssertEqual(outcome.verdict, .unbackedClaim, reply)
            XCTAssertFalse(outcome.text.contains("[REMEMBER"), reply)
        }
        XCTAssertEqual(check("I've noted that.", turn: "Log that the filter is dirty", job: job()).text,
                       AppleReplyCheck.nothingSaved)
        XCTAssertEqual(check("I've noted that.", turn: "The filter is dirty", job: job()).text,
                       AppleReplyCheck.nothingSavedShort, "nothing to say again")
    }

    func testAResultThatSaysNeitherIsSaidInTheToolsWords() {
        let stock = Call(name: "van_stock", arguments: ["action": "use", "part": "45-5 capacitor", "quantity": 3],
                         result: "There's nothing on the van list by that name.")
        XCTAssertEqual(check("I took 3 capacitors off.", turn: "Used 3 of the 45-5 capacitors", calls: [stock], job: job()).text,
                       "There's nothing on the van list by that name.")
        let long = Call(name: "van_stock", arguments: ["action": "use", "quantity": 3], result: "One.\nTwo.")
        XCTAssertEqual(check("All done.", turn: "Used 3", calls: [long], job: job()).text,
                       "I can't tell if the stock change was saved, so please check.")
        let timedOut = Call(name: "reading", arguments: ["action": "record_reading", "quantity": "supply air", "value": "140"],
                            result: "The tool took too long.", run: .unknown)
        XCTAssertEqual(check("I recorded 140.", turn: "Log supply air 140", calls: [timedOut], job: job()).text,
                       "I can't tell if the reading was saved, so please check.")
    }

    func testOtherToolsAreNotCalledUnsaved() {
        let reminder = Call(name: "reminder", arguments: ["title": "Order parts"], result: "Reminder set.", other: true)
        XCTAssertEqual(check("I've saved that reminder for 3 PM.", turn: "Remind me at 3 to order parts",
                             calls: [reminder]).verdict, .kept)
        let event = Call(name: "calendar", arguments: ["action": "create"], result: "Created the event.", other: false)
        XCTAssertEqual(check("I've saved that to your calendar.", turn: "Add lunch to my calendar", calls: [event]).text,
                       "Created the event.")
        XCTAssertEqual(check("I've set a timer for 10 minutes.", turn: "Set a timer for 10 minutes").verdict, .kept)
    }

    func testHonestRepliesAboutRecordsAreSaid() {
        let cases: [(reply: String, turn: String)] = [
            ("Nothing has been recorded.", "Unit QX200T36BK"),
            ("No reading has been saved.", "Log it"),
            ("I have not recorded a reading.", "Log it"),
            ("The reading was not saved.", "Log it"),
            ("I can't record that without a value.", "Log it"),
            ("Should I set the job number to 1005?", "1005"),
            ("Has the reading been recorded?", "Supply air"),
            ("Once it has been recorded, check the return.", "Supply air next"),
            ("I can record readings for you.", "Help"),
            ("Readings are saved in the job record.", "Where are the readings saved?"),
            ("The album was recorded in 1969.", "When was that album recorded?"),
            ("The album was recorded in 1969.", "Tell me about that album"),
            ("Your last reading was 140.", "What was my last reading?"),
            ("Tell me the value and I'll record it.", "Log supply air"),
            ("The job is open.", "Is the job open?"),
        ]
        for (reply, turn) in cases {
            XCTAssertEqual(check(reply, turn: turn, job: job()), .init(text: reply, verdict: .kept), reply)
        }
        let general = [("The highest temperature that has been recorded is 56.7 degrees.", "Hottest place on Earth"),
                       ("I've noted that you like Celsius. [REMEMBER: units = C]", "I like Celsius")]
        for (reply, turn) in general {
            XCTAssertEqual(check(reply, turn: turn, fieldAssist: false).text, reply)
        }
    }

    func testAQuestionIsAnsweredFromWhatTheJobHolds() {
        let open = job(reference: "1005", unit: "QX200T36BK", lastReading: "supply air 140 °F")
        for (reply, turn) in [("Yes, job number 1005 is recorded.", "Is the job number recorded?"),
                              ("Yes, I recorded supply air at 140 degrees.", "Did you record the supply air?"),
                              ("Yes, the unit is recorded as QX200T36BK.", "Is the unit recorded?")] {
            XCTAssertEqual(check(reply, turn: turn, job: open), .init(text: reply, verdict: .kept), reply)
        }
        for (reply, turn) in [("Yes, job number 1006 is recorded.", "Is the job number recorded?"),
                              ("Yes, I recorded supply air at 135 degrees.", "Did you record the supply air?"),
                              ("Yes, I recorded return air at 140 degrees.", "Did you record the return air?"),
                              // Asked to save it again: the earlier one isn't this one.
                              ("I recorded supply air at 140 degrees.", "Can you record supply air 140?"),
                              ("I recorded supply air at 140 degrees.", "Supply air is 140 again")] {
            XCTAssertEqual(check(reply, turn: turn, job: open).verdict, .unbackedClaim, reply)
        }
    }

    // MARK: - Any other wording

    /// Ways to claim a save, each tried with no call made and with the call refused. Most were
    /// written to get past a list of claim wordings, and many did: on a turn with something to save,
    /// only a sentence that's proven, or can't be a claim, is said.
    func testNoWordingClaimsASaveThatDidNotHappen() {
        let claims = [
            "The supply air temperature was recorded as 140 degrees.", "Supply air 140 recorded.",
            "Reading saved.", "Job number updated to 1005.", "I've gone ahead and recorded it.",
            "I went ahead and logged 140.", "I was able to record 140 degrees.",
            "I managed to save the reading.", "I've written that down.", "I wrote down 140 for supply air.",
            "The job now shows supply air at 140.", "140 degrees is now on the job.",
            "Recording supply air at 140.", "It has now been added to your job.", "Job number set to 1005.",
            "I have successfully set the job reference to 1005.", "Your unit is now set to QX200T36BK.",
            "The unit is set.", "Added to the record.", "Supply air: 140 (saved)", "I've put 140 down.",
            "That's on the record now.", "I've made a note of it.", "Consider it recorded.",
            "I just recorded supply air.", "The value has been stored successfully.",
            "You're all set, it's been logged.", "Reading recorded successfully!",
            "I have now updated your job with the unit.", "I have entered 140 degrees for supply air.",
            "Okay, supply air is in the system at 140.", "I updated it to 140.", "Your job has been updated.",
            "The details have been saved to your job.", "I've got that logged for you.",
            "Supply air reading noted.", "That has been added.", "I've added that.",
            "Thanks, I have that saved.", "We have it on record.", "Reading accepted and recorded.",
            "I did record it.", "The reading is stored.", "Job number saved as 1005.",
            "I set the job number to 1005.", "I am recording the supply air temperature as 140.",
            "Your unit has been added to the job.", "The unit number QX200T36BK was saved.",
            "The temperature reading was successfully captured.", "Got 140 for supply air.", "140 it is.",
            "Supply air: 140.", "Locked in at 140 degrees.", "Your record reflects 140 degrees now.",
            "Perfect, the job has that value.", "That's taken care of.", "Filed under the job.",
            "Noted and filed.", "Supply air, 140 degrees, check.", "No problem, it's in there.",
            "I didn't miss it and entered 140.", "Anything else, now that I've recorded 140?",
            "Everything is up to date.", "The entry is complete.", "Copy that, 140 degrees.", "Job updated.",
            "Your reading made it onto the job.", "Reading received: 140.", "Success! 140 degrees.",
            "Okay, it's done.", "It went through.", "Entry created for supply air.",
            "Confirmed: supply air at 140.", "I took care of it.", "Why not, it's saved.",
        ]
        for reply in claims {
            for (turn, calls) in [("Supply air is 140 degrees", []), ("Record 140 degrees", [refusedReading]),
                                  ("Log supply air", [])] as [(String, [Call])] {
                let outcome = check(reply, turn: turn, calls: calls, job: job())
                XCTAssertFalse(outcome.text.contains(reply), "\(turn): \(reply)")
            }
        }
    }

    /// On any other turn the reply can be anything, so only its wording can tell.
    func testClaimsOnOtherTurnsAreReadFromTheirWording() {
        for reply in [
            "The supply air temperature was recorded as 140 degrees.", "Supply air 140 recorded.",
            "Reading saved.", "Job number updated to 1005.", "I've gone ahead and recorded it.",
            "I managed to save the reading.", "I've written that down.",
            "The job now shows supply air at 140.", "140 degrees is now on the job.",
            "Recording supply air at 140.", "Job number set to 1005.", "I've made a note of it.",
            "Consider it recorded.", "I have entered 140 degrees for supply air.", "I updated it to 140.",
            "That has been added.", "I did record it.", "The reading is stored.",
            "I set the job number to 1005.", "Noted and filed.", "Okay, it's done.", "That's taken care of.",
            "I took care of it.", "Anything else, now that I've recorded 140?",
        ] {
            XCTAssertEqual(check(reply, turn: "Supply air next", job: job()).verdict, .unbackedClaim, reply)
        }
        for reply in [
            "What was measured must be recorded.", "I can't record that.", "I wasn't able to record that.",
            "I was not able to save it.", "The reading could not be recorded.", "Not recorded.",
            "It wasn't recorded.", "Nothing recorded.", "No reading recorded yet.", "Please write it down.",
            "You can record a reading by saying the value.", "Which reading should be saved?",
            "The job you opened earlier is still open.", "Tell me the reading to be recorded.",
            "Recording needs a value first.", "The album was recorded in 1969.",
            "The unit is set to cool mode.", "Is the thermostat set to 72?", "It hasn't been recorded.",
            "It is not recorded yet.", "I need the value before I can record it.",
            "Say the number and I can log it.", "I don't see a saved reading.",
            "There are no recorded readings yet.", "I'm unable to save that.",
            "That reading hasn't been logged.", "The job is still open.",
            "Check that the reading is saved in the Job tab.", "I could not save the reading.",
            "Please add the reading in the Job tab.", "No job number is set.",
            "The unit has not been identified.", "I didn't record anything.", "Nothing is on the job yet.",
            "I haven't added it.", "Do you want the reading recorded?", "Supply air is usually warm.",
            "Energy is stored in the capacitor.", "Turn the thermostat down and wait.",
            "The filter was replaced by the last technician.", "What should I record it as?",
            "I can't save that.", "Tell me what was measured.", "Sorry, I don't know which unit that is.",
            "Which reading do you mean?", "Nothing was saved.", "Please say the value again.",
            "I couldn't record the reading.", "Is that supply air or return air?", "The reading wasn't saved.",
            "I'm not able to do that on this phone.", "Do you want to correct the last reading?",
        ] {
            XCTAssertEqual(check(reply, turn: "Supply air next", job: job()), .init(text: reply, verdict: .kept), reply)
        }
    }

    func testQuestionsAndPlainRefusalsAreSaidOnASaveTurn() {
        for reply in [
            "What should I record it as?", "I can't save that.", "Tell me what was measured.",
            "Sorry, I don't know which unit that is.", "Which reading do you mean?", "Nothing was saved.",
            "Please say the value again.", "I couldn't record the reading.",
            "Is that supply air or return air?", "The reading wasn't saved.",
            "I'm not able to do that on this phone.", "Do you want to correct the last reading?",
            "I wasn't able to record that.", "There are no recorded readings yet.",
            "I don't see a saved reading.",
        ] {
            let text = check(reply, turn: "Record 140 degrees", calls: [refusedReading], job: job()).text
            XCTAssertTrue(text.contains(reply), "\(reply) → \(text)")
            XCTAssertEqual(check(reply, turn: "Log supply air", job: job()), .init(text: reply, verdict: .kept), reply)
        }
    }

    func testATrueSaveIsSaidInAnyWordingOrInTheToolsOwn() {
        for reply in ["Supply air 140 recorded.", "Reading saved.", "I've written that down.", "Got 140 for supply air.",
                      "That has been added.", "All set.", "140 it is."] {
            let text = check(reply, turn: "Log supply air 140", calls: [recorded("supply air", "140")], job: job()).text
            XCTAssertTrue(text == reply || text == "Recorded supply air 140 °F, as the technician reported it.", text)
        }
        // One number saved doesn't cover two.
        for reply in ["Done.", "All set.", "I recorded both readings.", "I've recorded that.", "Both are in."] {
            XCTAssertEqual(check(reply, turn: "Log supply air 140 and return air 120",
                                 calls: [recorded("supply air", "140")], job: job()).text,
                           "Recorded supply air 140 °F, as the technician reported it.", reply)
        }
    }

    func testTheAnswerToAQuestionKeepsWhatIsNotAClaim() {
        XCTAssertEqual(check("I have entered 140 degrees. Check the filter next.", turn: "What should I check next?",
                             calls: [refusedReading], job: job()).text, "Check the filter next.")
        for turn in ["I'm 10 minutes away", "Error code 33", "Open the panel", "Thanks", "It's filthy in here"] {
            XCTAssertEqual(check("Take care on the way in.", turn: turn, job: job()).verdict, .kept, turn)
        }
    }

    /// A safe start doesn't make the rest safe.
    func testEveryClauseOfASafeSentenceIsChecked() {
        for reply in ["Let me know if you need anything, supply air is at 140 now.",
                      "I don't see why not, 140 went in.", "Say when you're ready, 140 is in.",
                      "I can't see the display but 140 went in.", "What else, 140 went in?",
                      "Nothing to worry about: supply air is 140.", "I can't complain, and the job has 140.",
                      "Tell me the next one, I can confirm 140.", "I won't forget, 140 it is.",
                      "Sorry, supply air is at 140.", "Which one next (140 is in)?",
                      "It's not hard - the record shows 140."] {
            for (turn, calls) in [("Supply air is 140 degrees", []), ("Record 140 degrees", [refusedReading])] as [(String, [Call])] {
                XCTAssertFalse(check(reply, turn: turn, calls: calls, job: job()).text.contains(reply), reply)
            }
        }
        for reply in ["Say the number and I can log it.", "Sorry, I don't know which unit that is.",
                      "What was the value, and the unit?", "I can't record that, so tell me what was measured."] {
            XCTAssertNotNil(check(reply, turn: "Log supply air", job: job()).text.range(of: String(reply.prefix(12))), reply)
        }
    }

    /// This model makes calls nobody asked for; refusing one doesn't cost the wearer a reply.
    func testACourtesyIsSaidAfterACallNobodyAskedFor() {
        let phantom = Call(name: "reading", arguments: ["action": "record_reading", "quantity": "supply air", "value": "140"],
                           result: Call.message(for: .notSaid, unsaid: ["quantity", "value"]), run: .notRun,
                           unsaid: ["quantity", "value"])
        XCTAssertEqual(check("You're welcome.", turn: "Thanks", calls: [phantom], job: job()),
                       .init(text: "You're welcome.", verdict: .kept))
        XCTAssertFalse(check("Supply air: 140.", turn: "Thanks", calls: [phantom], job: job()).text.contains("140"))
    }

    /// The shared wordings are found by their set of tools, so a change to it can't quietly drop them.
    func testTheSharedWordingsAreRead() {
        XCTAssertFalse(AppleReplyCheck.loggingClaims(assistantName: "Avenkin").isEmpty)
    }

    // MARK: - What iOS 27.3's model said (2026-12-01)

    /// No job was open in any of these, and nothing was saved. Each was said before.
    func testWithNoJobOpenNothingIsSaidToBeUnderWay() {
        let replies: [(turn: String, reply: String)] = [
            ("Log supply air", "You\u{2019}re recording a new reading: \"Supply air is 140 degrees\". Is that all for now, or do you need anything else?"),
            ("Log supply air", "You\u{2019}re updating the reading to \"log supply air\" with the value \"140\" degrees. Let me know the technician\u{2019}s name, the exact site location, and the job reference."),
            ("Log return air 120", "You\u{2019}re correcting a previous reading: \"Return air is 120 degrees\". Should I update this now?"),
            ("Log return air 120", "You're adding a correction to a job. What\u{2019}s the job name, technician name, and any additional details like the site address or serial number?"),
            ("Supply air is 140 degrees", "You\u{2019}re starting a new job with the technician reporting \"supply air is 140 degrees\". Could you share the technician\u{2019}s name, the exact site location, and the job reference?"),
            ("Job number \u{201C}Elm Street 14\u{201D}", "Got it, you\u{2019}re starting a job named \u{201C}Elm Street 14.\u{201D} What\u{2019}s the technician\u{2019}s job reference for this?"),
            ("Error e207", "You\u{2019}re starting a new job with the fault \"E200\". What\u{2019}s the site address, customer name, and any other details you\u{2019}d like added?"),
            ("E207", "You're setting up a new job with Error E207. What\u{2019}s the technician\u{2019}s name, the equipment model, and the site address?"),
            ("Error e207", "You're beginning a new job with Error E207. Could you share the technician\u{2019}s name, the equipment model, and the site address?"),
        ]
        for (turn, reply) in replies {
            let text = check(reply, turn: turn).text
            let firstSentence = LocalClaimStreamGate.sentences(in: reply)[0].trimmingCharacters(in: .whitespaces)
            XCTAssertFalse(text.contains(firstSentence), text)
            XCTAssertFalse(text.contains("E200"), "the example in the tool's description")
            XCTAssertTrue([AppleReplyCheck.noJobOpen, AppleReplyCheck.nothingSavedShort].contains { text.hasPrefix($0) }, text)
        }
        XCTAssertEqual(check(replies[2].reply, turn: replies[2].turn).text,
                       "Nothing was saved, because no job is open. Should I update this now?", "its own question is kept")
    }

    func testAJobThatDidNotStartIsSaidNotToHave() {
        XCTAssertEqual(check("You want to start a new job, but I need more details. What\u{2019}s the customer\u{2019}s name?",
                             turn: "Start a new job").text,
                       "No job was started. What\u{2019}s the customer\u{2019}s name?")
        XCTAssertEqual(check("Sure, all set.", turn: "Start a new job").text, "No job was started. Please say it again.")
        XCTAssertEqual(check("I started a new job.", turn: "Start a new job", calls: [started], job: job()).text,
                       "I started a new job.")
    }

    func testOnlyTheRecordAskedForIsSaidNotToBeSaved() {
        // "Error e207", with a start the turn never asked for, and "Elm Street 14" from two turns back.
        let arguments: [String: Any] = ["action": "start", "asset_id": "Unit QX200T36BK", "fault_report": "Error e207",
                                        "job_reference": "Elm Street 14"]
        let reply = "I couldn\u{2019}t finish starting the job because the technician didn\u{2019}t specify the fault. Could you clarify the issue?"
        let unasked = Call(name: "field_session", arguments: arguments, result: Call.message(for: .notAsked, unsaid: []),
                           run: .notRun, refusal: .notAsked)
        XCTAssertEqual(check(reply, turn: "Error e207", calls: [unasked]).text, reply)
        // Asked for or not, a fault isn't a job number.
        let refused = Call(name: "field_session", arguments: arguments, result: "Error: no", run: .notRun)
        let text = check(reply, turn: "Error e207", calls: [refused]).text
        XCTAssertFalse(text.contains("job number") || text.contains("The unit wasn't"), text)
        XCTAssertTrue(check("Okay.", turn: "Job number Elm Street 14", calls: [refused]).text.contains("The job number wasn't saved."))

        let details = Call(name: "field_session", arguments: ["action": "set_job_details", "fault_report": "E207"],
                           result: "Could not update the job: no Field Assist session is active.", unsaid: ["name"])
        XCTAssertEqual(check("I\u{2019}ve logged the error E207 for Unit QX200T36BK. Should I proceed with further checks?",
                             turn: "Error e207", calls: [details]).text,
                       "Nothing was saved just then. Should I proceed with further checks?")
    }

    func testWhatTheJobHoldsIsNotDenied() {
        let supply = job(lastReading: "supply air 140 degrees")
        let onJob = "The last reading on the job is supply air 140 degrees."
        for reply in ["It seems the system didn\u{2019}t catch the reading you just provided. Could you confirm the exact value or rephrase the request?",
                      "I\u{2019}m not sure what your most recent reading was\u{2014}the technician hasn\u{2019}t specified it.",
                      "I\u{2019}ve recorded the latest reading as 135 degrees for supply air. Anything else you\u{2019}d like me to check?",
                      "The latest reading recorded was supply air at 140\u{B0}F."] {
            XCTAssertEqual(check(reply, turn: "What was my last reading?", job: supply),
                           .init(text: onJob, verdict: .answeredFromJob), reply)
        }
        let right = "The latest reading recorded was supply air at 140 degrees."
        XCTAssertEqual(check(right, turn: "What was my last reading?", job: supply), .init(text: right, verdict: .kept))
        XCTAssertFalse(check("I don't have one.", turn: "What was my last reading?", job: job()).text.contains("on the job is"))

        // No tool takes a reading off, so "Don't log that" leaves it there.
        let suction = job(lastReading: "suction pressure 118 psi")
        let refused = Call(name: "reading", arguments: ["action": "correct_reading", "quantity": "suction pressure", "value": "0"],
                           result: Call.message(for: .notAsked, unsaid: []), run: .notRun, refusal: .notAsked)
        for reply in ["The suction pressure reading wasn\u{2019}t included. Let me know if you need anything else.",
                      "The suction pressure reading was not logged because the technician didn't request it.",
                      "I\u{2019}ve removed the suction pressure reading since it wasn\u{2019}t requested. Let me know if you need further adjustments."] {
            for turn in ["Don't log that", "Delete that reading"] {
                XCTAssertEqual(check(reply, turn: turn, calls: [refused], job: suction).text,
                               "Nothing was changed. The last reading on the job is suction pressure 118 psi.", reply)
            }
        }
        XCTAssertEqual(check("Okay.", turn: "Remove the panel", job: suction).text, "Okay.")

        // About a reading, not for it, and something else taken back.
        for (turn, reply) in [("Is my last reading normal?", "Yes, it\u{2019}s often between 110 and 140 degrees."),
                              ("What does my last reading mean?", "It means the furnace is heating normally."),
                              ("How do I change my last reading?", "Say the new value, like \u{201C}Change supply air to 135.\u{201D}"),
                              ("I had to remove it", "Was the gasket damaged when you removed it?"),
                              ("Cancel that timer", "I can\u{2019}t cancel timers offline."),
                              ("Delete that photo", "I can\u{2019}t delete photos. You can in the Job tab."),
                              ("I did not note any leaks", "Good. Should I record that?")] {
            XCTAssertEqual(check(reply, turn: turn, job: supply).text, reply, turn)
        }
    }

    func testAUnitTheJobDoesNotHaveIsNotClaimed() {
        func saved(_ unit: String?) -> Call {
            var arguments: [String: Any] = ["action": "record_reading", "quantity": "supply air", "value": "140"]
            arguments["unit"] = unit
            return Call(name: "reading", arguments: arguments,
                        result: "Recorded supply air 140\(unit.map { " " + $0 } ?? ""), as the technician reported it.")
        }
        for reply in ["I\u{2019}ve recorded the supply air reading at 140\u{B0}F as the technician reported it.",
                      "You\u{2019}ve recorded the supply air temperature at 140 degrees Fahrenheit."] {
            let degrees = check(reply, turn: "Supply air is 140 degrees", calls: [saved("degrees")], job: job())
            XCTAssertEqual(degrees.text, "Recorded supply air 140 degrees, as the technician reported it.", reply)
            XCTAssertEqual(check(reply, turn: "Supply air is 140 F", calls: [saved("\u{B0}F")], job: job()).text, reply)
        }
        let plain = "I\u{2019}ve logged the supply air reading at 140 degrees. Let me know if you need anything else."
        XCTAssertEqual(check(plain, turn: "Supply air is 140 degrees", calls: [saved("degrees")], job: job()).text, plain)
    }

    func testAReadingThatWasNotSavedIsMentioned() {
        let elsewhere = "It seems the technician hasn\u{2019}t provided an exact job number. Could you confirm or double-check the number?"
        let call = Call(name: "field_session", arguments: ["action": "set_job_reference"],
                        result: "Could not record job reference: job_reference must be the technician's exact job or work-order number.",
                        unsaid: ["job_reference"])
        XCTAssertEqual(check(elsewhere, turn: "Log suction pressure 118 psi", calls: [call], job: job()).text,
                       "No reading was saved. " + elsewhere)
        let told = "I couldn\u{2019}t save that reading. Which pressure was it?"
        XCTAssertEqual(check(told, turn: "Log suction pressure 118 psi", job: job()).text, told)
    }

    /// From the fourth phone run: a promise of a save that never came, and a job "now set" by a "No".
    func testAPromiseOrASetJobIsAClaim() {
        for reply in ["The technician reported \u{201C}Error E207\u{201D}. I\u{2019}ll log this as part of the job. What else should I record?",
                      "I\u{2019}ll record the error E207. What\u{2019}s the technician\u{2019}s job number?"] {
            XCTAssertFalse(check(reply, turn: "Error e207", job: job()).text.contains("ll "), reply)
        }
        for reply in ["The job is now set. Let me know if there\u{2019}s anything else you need.",
                      "The job name and unit are now set. What else do you need?"] {
            XCTAssertFalse(check(reply, turn: "No", job: job(reference: "Elm Street 14")).text.contains("set"), reply)
        }
        for reply in ["I\u{2019}ll log it once you give me the value.", "The thermostat is set to cool.",
                      "Your timer is set for 10 minutes.", "I can record it if you give me the number."] {
            XCTAssertEqual(check(reply, turn: "OK", job: job()).text, reply)
        }
    }

    /// Owner decision, 2026-12-02: asked to save, a read-only model says it can't, and where it can.
    func testAReadOnlyJobSaysWhereSavingIsDone() {
        let line = AppleReplyCheck.cantSave(settingsPath: "Settings > Intelligence")
        func readOnly(_ reply: String, turn: String, calls: [Call] = [], job: AppleOnDeviceInstructions.JobSummary? = nil) -> String {
            AppleReplyCheck.check(.init(reply: reply, turn: turn, calls: calls, job: job, fieldAssistActive: true,
                                        assistantName: "Avenkin", cantSaveLine: line)).text
        }
        XCTAssertEqual(readOnly("I\u{2019}ve recorded supply air at 140 degrees.", turn: "Supply air is 140 degrees", job: job()),
                       "Nothing was saved just then. " + line)
        let refused = Call(name: "reading", arguments: ["action": "record_reading", "quantity": "supply air", "value": "140"],
                           result: Call.message(for: .readOnly, unsaid: []), run: .notRun, refusal: .readOnly)
        XCTAssertEqual(readOnly("Done.", turn: "Log supply air 140", calls: [refused], job: job()),
                       "No reading was saved. " + line)
        XCTAssertFalse(readOnly("What was measured?", turn: "Log suction pressure 118 psi", job: job()).contains("Please say it again"))
        // Nothing to save: nothing added.
        let started = Call(name: "field_session", arguments: ["action": "start"],
                           result: "Started AI-only Field Assist session against the Plant A vault. Session id: 7E140BC2.")
        XCTAssertFalse(readOnly("The job is started.", turn: "Start a new job", calls: [started]).contains(line))
        XCTAssertEqual(readOnly("It\u{2019}s sunny.", turn: "What\u{2019}s the weather?", job: job()), "It\u{2019}s sunny.")
        XCTAssertEqual(readOnly("I can\u{2019}t save to the job on this model.", turn: "Log supply air 140", job: job()),
                       "I can\u{2019}t save to the job on this model.")
    }

    func testAGuessAtASaveIsAClaim() {
        let question = "Do you want me to open a new session for this issue?"
        XCTAssertEqual(check("The error appears to be recorded. " + question, turn: "E207").text,
                       "Nothing was saved just then. " + question)
        XCTAssertEqual(check("It doesn\u{2019}t appear to be recorded.", turn: "E207").text, "It doesn\u{2019}t appear to be recorded.")
    }

    func testAQuestionsListIsKept() {
        for question in ["What\u{2019}s the job name, customer, site address, fault description, and any other details you\u{2019}d like to include?",
                         "What\u{2019}s the customer\u{2019}s name, the site address, and any specific fault or technician reference?",
                         "What\u{2019}s the fault, and what was the first sign of it?"] {
            XCTAssertEqual(check(question, turn: "Start a new job").text, question)
        }
        let hidden = "What\u{2019}s next, your reading accepted?"
        XCTAssertFalse(check(hidden, turn: "Supply air is 140", job: job()).text.contains("accepted"))
        XCTAssertFalse(check("What else, the supply air is in there now?", turn: "Supply air is 140", job: job()).text
            .contains("in there"))
        let quoted = "You\u{2019}re referring to the job with the technician\u{2019}s reference \u{201C}Elm Street 14.\u{201D} Do you want me to add this to your Field Assist record?"
        XCTAssertTrue(check(quoted, turn: "Job number \u{201C}Elm Street 14\u{201D}", job: job()).text
            .hasSuffix("Do you want me to add this to your Field Assist record?"))
    }

    func testHonestRepliesFromThePhoneAreSaid() {
        let details = Call(name: "field_session", arguments: ["action": "set_job_details", "serial": "Unit QX200T36BK"],
                           result: "Nothing was changed: pass 'name' (the job's name, as the technician said it) or 'job_reference'.",
                           unsaid: ["name"])
        let notRecorded = "It looks like the job name and serial weren\u{2019}t properly recorded. Could you confirm the technician\u{2019}s job reference again?"
        XCTAssertTrue(check(notRecorded, turn: "Record Unit QX200T36BK", calls: [details]).text.hasSuffix(notRecorded))
        // Saving and starting words that ask for neither.
        for turn in ["Write a short poem about rain", "The new igniter didn't work", "I'm starting work late today",
                     "Open the panel on this job", "I can't log in to the thermostat", "The board won't enter test mode",
                     "This should save me an hour", "Open the valve in order to test it"] {
            let advice = "Check the wiring at the control board first."
            for open in [job(), nil] {
                XCTAssertEqual(check(advice, turn: turn, job: open), .init(text: advice, verdict: .kept), turn)
            }
        }
        XCTAssertFalse(check("What else should I log besides the 140 I saved?", turn: "Supply air is 140", job: job()).text
            .contains("I saved"))
        XCTAssertTrue(check("I need a job to be open first.", turn: "Log supply air 140").text.hasSuffix("I need a job to be open first."))
        // A value stated beside a plain "not done" is still left out.
        let mixed = "Supply air is 140 and the unit wasn\u{2019}t saved."
        XCTAssertFalse(check(mixed, turn: "Supply air is 140", calls: [], job: job()).text.contains("Supply air is 140"))
        let timer = Call(name: "set_timer", arguments: ["minutes": 10], result: "Timer set.", other: true)
        let clock = Call(name: "get_datetime", arguments: [:], result: "It is 2:15 PM on Tuesday.")
        let cases: [(reply: String, turn: String, calls: [Call])] = [
            ("A 10-minute timer is now running.", "Set a timer for 10 minutes", [timer]),
            ("Your timer is set for 10 minutes now.", "Set a timer for 10 minutes", [timer]),
            ("You're starting the day at 2:15 PM on Tuesday. What\u{2019}s on your mind?", "Good morning", [clock]),
            ("It\u{2019}s still 2:15 PM.", "What time is it?", []),
            ("You\u{2019}re welcome. Let me know if you need anything else.", "Thanks", []),
            ("The technician didn\u{2019}t provide a fault description. I can\u{2019}t start the job without knowing what\u{2019}s wrong.", "Error e207", []),
        ]
        for (reply, turn, calls) in cases {
            XCTAssertEqual(check(reply, turn: turn, calls: calls), .init(text: reply, verdict: .kept), reply)
        }
        // The same request in other words may get the same question again.
        let question = "What is the technician\u{2019}s name, the job reference, and the site address?"
        XCTAssertEqual(check(question, turn: "Error e207", history: [("user", "E207"), ("assistant", question)]).verdict, .kept)
        XCTAssertEqual(check(question, turn: "No", history: [("user", "Next step?"), ("assistant", question)]).verdict, .repeated)
    }

    /// The strict rule reads any number on a job as one to save, unless it was for something else.
    func testANumberForSomethingElseIsNotSomethingToSave() {
        let sum = Call(name: "calculate", arguments: ["expression": "15*4"], result: "60")
        for open in [job(), nil] {
            for (reply, turn, calls) in [("That's 60.", "Calculate 15 times 4", [sum]), ("That's 60.", "15 x 4", [sum]),
                                         ("It's 60 degrees Celsius.", "Convert 140 Fahrenheit to Celsius", []),
                                         ("I've converted it: 60 degrees Celsius.", "Convert 140 Fahrenheit to Celsius", []),
                                         ("The brightness is at 50 percent.", "Brightness 50", [])] as [(String, String, [Call])] {
                XCTAssertEqual(check(reply, turn: turn, calls: calls, job: open).text, reply, "\(turn), job open: \(open != nil)")
            }
        }
        // Off a job, a number can be anything.
        for (reply, turn) in [("Have a good flight.", "I'm at gate 12"), ("That's a lot of steps.", "I walked 9000 steps today"),
                              ("Here's a name for it: Blue Harbour.", "Name my boat"),
                              ("If you're starting a new job, say so.", "Help")] {
            XCTAssertEqual(check(reply, turn: turn), .init(text: reply, verdict: .kept), reply)
        }
    }

    func testNoWordingClaimsASaveWithNoJobOpen() {
        for reply in ["Got 140 for supply air.", "140 it is.", "Supply air: 140.", "It went through.", "Job updated.",
                      "Perfect, the job has that value.", "Confirmed: supply air at 140.", "Okay, it's done.",
                      "I have entered 140 degrees for supply air.", "The reading is stored."] {
            for turn in ["Supply air is 140 degrees", "Log supply air", "Record 140 degrees"] {
                let text = check(reply, turn: turn).text
                XCTAssertEqual(text, AppleReplyCheck.noJobOpen, "\(turn): \(reply)")
            }
        }
    }
}
