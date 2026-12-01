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
        XCTAssertEqual(check("I've noted that.", turn: "The filter is dirty", job: job()).text,
                       AppleReplyCheck.nothingSaved)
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
}
