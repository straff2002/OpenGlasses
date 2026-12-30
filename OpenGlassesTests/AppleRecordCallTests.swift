import XCTest
@testable import OpenGlasses

/// Which of Apple's on-device model's record calls may run, and with what values.
final class AppleRecordCallTests: XCTestCase {

    /// The arguments a call runs with, as text, or nil when it isn't run.
    private func admitted(_ name: String, _ arguments: [String: Any], turn: String, before: String? = nil,
                          offered: Bool = false, readings: [String]? = nil) -> [String: String]? {
        guard case .run(let run, _) = AppleRecordCall.admit(name: name, arguments: arguments, turn: turn, before: before,
                                                            offered: offered, readings: readings) else {
            return nil
        }
        return run.mapValues { "\($0)" }
    }

    private func refusal(_ name: String, _ arguments: [String: Any], turn: String, before: String? = nil,
                         readings: [String]? = nil) -> AppleRecordCall.Refusal? {
        guard case .refuse(let refusal, _) = AppleRecordCall.admit(name: name, arguments: arguments, turn: turn,
                                                                   before: before, readings: readings) else { return nil }
        return refusal
    }

    func testTheReadingDescriptionsExamplesAreNotReadings() {
        XCTAssertEqual(refusal("reading", ["action": "record_reading", "quantity": "supply air", "value": "140", "unit": "°F"],
                               turn: "Start a new job"), .notSaid)
        XCTAssertEqual(refusal("reading", ["action": "correct_reading", "value": "135"], turn: "That's wrong"), .notSaid)
        // The value was said, but not against this.
        XCTAssertEqual(refusal("reading", ["action": "record_reading", "quantity": "supply air", "value": "140"],
                               turn: "It's 140 degrees"), .notSaid)
        XCTAssertEqual(refusal("reading", ["action": "record_reading", "quantity": "supply air", "value": "140"],
                               turn: "Return air is 140 degrees"), .notSaid)
        XCTAssertEqual(refusal("reading", ["action": "record_reading", "quantity": "supply air", "value": 140],
                               turn: "Log supply air 135"), .notSaid)
        XCTAssertEqual(refusal("reading", ["action": "record_reading", "quantity": "supply air", "value": "outside"],
                               turn: "Supply air outside"), .notAsked)
        XCTAssertEqual(refusal("reading", ["action": "record_reading", "quantity": "suction", "value": "118"],
                               turn: "The suction was 118, so that's fine, right?"), .notAsked)
        // A digit inside another number isn't the number.
        XCTAssertEqual(refusal("reading", ["action": "record_reading", "quantity": "supply air", "value": "140"],
                               turn: "Supply air is 1405"), .notSaid)
    }

    func testReadingsTheTechnicianGaveRun() {
        let said: [(quantity: String, value: Any, turn: String, before: String?)] = [
            ("supply air", "140", "Supply air is 140 degrees", nil),
            ("supply air temperature", "140", "The supply is at 140", nil),
            ("supply air", 140, "Log it", "Supply air is 140"),
            ("supply air", "140", "140", "Log supply air"),
            ("voltage", "120", "120 volts", nil),
            ("temperature", "72", "It's 72 degrees", nil),
            ("inducer pressure", "0.28", "Inducer pressure's .28", nil),
            ("suction pressure", "118", "Suction's one hundred and eighteen", nil),
            ("capacitors", "45", "Capacitor reads 45", nil),
        ]
        for (quantity, value, turn, before) in said {
            let arguments = admitted("reading", ["action": "record_reading", "quantity": quantity, "value": value],
                                     turn: turn, before: before)
            XCTAssertEqual(arguments?["quantity"], quantity, turn)
            XCTAssertEqual(arguments?["value"], "\(value)", turn)
        }
        XCTAssertNotNil(admitted("reading", ["action": "correct_reading", "value": "135"], turn: "No, 135, not 140"))
    }

    /// The calls the model made on iOS 27.3, with the turn before them. On a job each would have
    /// changed the record. The correction the technician did ask for still runs.
    func testAskingAboutAReadingDoesNotChangeOne() {
        let before = "Supply air is 135, not 140"
        let calls: [[String: Any]] = [
            ["action": "correct_reading", "quantity": "supply air", "reading_id": "latest", "value": "135"],
            ["action": "correct_reading", "quantity": "supply air", "reading_id": "140", "value": "135"],
            ["action": "record_reading", "quantity": "supply air", "value": "135"],
        ]
        for call in calls {
            for turn in ["What was my last reading?", "What was my last reading", "Did you record it?", "Is it 135?",
                         "How do I check the supply air?"] {
                XCTAssertEqual(refusal("reading", call, turn: turn, before: before), .notAsked, turn)
            }
            for turn in ["Can you tell me my last reading?", "Please read me the record", "Thanks", "Next step",
                         "Show me my last log", "Put the panel back on"] {
                XCTAssertEqual(refusal("reading", call, turn: turn, before: before), .notSaid, turn)
            }
            for turn in ["Don't log that, 135 is wrong", "Do not record supply air 135"] {
                XCTAssertEqual(refusal("reading", call, turn: turn, before: before), .notAsked, turn)
            }
        }
        XCTAssertNotNil(admitted("reading", ["action": "correct_reading", "quantity": "supply air", "value": "135"],
                                 turn: before, before: "Log supply air"))
    }

    func testAValueIsNotSavedAgainstAnotherReading() {
        func reading(_ quantity: String, _ value: String, turn: String, before: String?) -> [String: String]? {
            admitted("reading", ["action": "record_reading", "quantity": quantity, "value": value], turn: turn, before: before)
        }
        XCTAssertNil(reading("return air", "135", turn: "Log return air", before: "Supply air is 135"))
        XCTAssertNil(reading("supply air", "120", turn: "120", before: "Supply air is 135"))
        XCTAssertNil(reading("supply air", "135", turn: "The return is next", before: "Supply air is 135"))
        XCTAssertNotNil(reading("supply air", "135", turn: "Log it", before: "Supply air is 135"))
        XCTAssertNotNil(reading("supply air", "140", turn: "140", before: "Log supply air"))
        XCTAssertNotNil(reading("supply air", "140", turn: "Log it as supply air", before: "It's 140 degrees"))
        XCTAssertNotNil(reading("supply air", "140", turn: "Is that right? Log supply air 140.", before: nil))
        XCTAssertNotNil(admitted("reading", ["action": "correct_reading", "quantity": "supply air", "value": "135"],
                                 turn: "No, 135", before: "Supply air is 140"))
        XCTAssertNotNil(admitted("reading", ["action": "record_reading", "quantity": "supply air", "value": "135"],
                                 turn: "Yes", before: "Supply air is 135", offered: true))
        // Nothing to save yet, so the tool asks for the number.
        XCTAssertNotNil(admitted("reading", ["action": "record_reading", "quantity": "supply air"], turn: "Record supply air"))
    }

    /// This matcher is looser than `ReadingCorrection`, and hands the tool the exact name of the
    /// reading it picked, which the tool takes as it is. With the job's readings, both have to agree.
    func testANamedCorrectionAlsoPassesTheRulesEveryModelsCorrectionPasses() {
        func outcome(_ quantity: String, turn: String, on job: [SpokenReading], scope: String = "initial") -> String? {
            let names = job.filter { $0.unitScope == scope }.map(\.quantity)
            switch AppleRecordCall.admit(name: "reading",
                                         arguments: ["action": "correct_reading", "quantity": quantity, "value": "120"],
                                         turn: turn, before: nil, readings: names, job: (readings: job, scope: scope)) {
            case .run(let run, _): return run["quantity"] as? String
            case .refuse(let refusal, _): return "refused: \(refusal.rawValue)"
            }
        }
        func reading(_ quantity: String, _ value: String, _ unit: String?, scope: String = "initial") -> SpokenReading {
            SpokenReading(quantity: quantity, value: value, unit: unit, unitScope: scope)
        }
        // A reading in amps is not the pressure that was asked for. Alone, this matcher takes it.
        let inducer = [reading("inducer", "2", "amps")]
        XCTAssertEqual(outcome("inducer pressure", turn: "Correct inducer pressure to 120", on: inducer), "refused: noReading")
        XCTAssertEqual(outcome("inducer pressure", turn: "Correct inducer pressure to 120", on: []), "refused: noReading")
        XCTAssertNotNil(admitted("reading", ["action": "correct_reading", "quantity": "inducer pressure", "value": "120"],
                                 turn: "Correct inducer pressure to 120", readings: ["inducer"]))
        // The words in another order are another name.
        XCTAssertEqual(outcome("supply air", turn: "Correct supply air to 120", on: [reading("air supply", "118", "psi")]),
                       "refused: noReading")
        // What both agree on still runs, under the name it has on the job.
        let air = [reading("Supply air", "140", "°F"), reading("return air", "70", "°F")]
        XCTAssertEqual(outcome("supply air temperature", turn: "The supply air temperature is 120, not 140", on: air),
                       "Supply air")
        XCTAssertEqual(outcome("last reading", turn: "Change the last reading to 120", on: air), "return air")
    }

    /// Nothing in these calls would have to be said, so the turn itself has to ask.
    func testACorrectionNeedsThatReadingOnTheJob() {
        func correct(_ quantity: String?, _ value: String) -> [String: Any] {
            var arguments: [String: Any] = ["action": "correct_reading", "value": value, "reading_id": "140"]
            arguments["quantity"] = quantity
            return arguments
        }
        // On the phone: the tool would have put 120 on supply air, the only reading there was.
        XCTAssertEqual(refusal("reading", correct("return air", "120"), turn: "120", before: "Log return air",
                               readings: ["supply air"]), .noReading)
        XCTAssertEqual(refusal("reading", correct(nil, "120"), turn: "Return air should be 120",
                               readings: ["return air", "supply air"]), .noReading)
        XCTAssertEqual(refusal("reading", correct("suction pressure", "118"), turn: "Suction pressure is 118, not 120",
                               readings: ["suction temperature"]), .noReading)
        XCTAssertEqual(refusal("reading", correct("temperature", "72"), turn: "The temperature is 72, not 70",
                               readings: ["supply air", "return air"]), .noReading)
        XCTAssertEqual(refusal("reading", correct(nil, "120"), turn: "No, 120", readings: []), .noReading)
        // Either could be meant, whichever is the latest.
        for quantity in ["suction", nil] {
            for readings in [["suction pressure", "suction temperature"], ["suction temperature", "suction pressure"]] {
                XCTAssertEqual(refusal("reading", correct(quantity, "120"), turn: "Correct suction to 120", readings: readings),
                               .noReading)
            }
        }
        XCTAssertEqual(admitted("reading", correct("suction pressure", "120"), turn: "Correct suction pressure to 120",
                                readings: ["suction pressure", "suction temperature"])?["quantity"], "suction pressure")
        XCTAssertNotNil(admitted("reading", correct(nil, "120"), turn: "No, 120", readings: ["suction pressure", "supply air"]))

        // The name it has on the job, and no id: the model is never shown one.
        let named = admitted("reading", correct("supply air temperature", "135"),
                             turn: "The supply air temperature is 135, not 140", readings: ["Supply air", "return air"])
        XCTAssertEqual(named?["quantity"], "Supply air")
        XCTAssertNil(named?["reading_id"])
        let latest = admitted("reading", correct(nil, "135"), turn: "No, 135, not 140", readings: ["return air", "supply air"])
        XCTAssertEqual(latest?["value"], "135")
        XCTAssertNil(latest?["quantity"])
        XCTAssertEqual(admitted("reading", correct("last reading", "130"), turn: "Change the last reading to 130",
                                readings: ["supply air", "return air"])?["quantity"], "return air")
        // With no job open, the tool says so.
        XCTAssertNotNil(admitted("reading", correct("supply air", "135"), turn: "Supply air is 135, not 140"))
    }

    func testAUnitIsNotAJobNumber() {
        func number(_ value: String, _ turn: String) -> String? {
            admitted("field_session", ["action": "set_job_reference", "job_reference": value], turn: turn)?["job_reference"]
        }
        for (value, turn) in [("Unit QX200T36BK", "Unit QX200T36BK"), ("QX200T36BK", "Unit QX200T36BK"),
                              ("Unit QX200T36BK", "Record Unit QX200T36BK"), ("E207", "Error E 207"),
                              ("4471", "The serial number is 4471"), ("QX200T36BK", "On this job the unit is QX200T36BK")] {
            XCTAssertNil(number(value, turn), turn)
        }
        for (value, turn) in [("Elm Street 14", "Job number \u{201C}Elm Street 14\u{201D}"), ("1005", "1005"),
                              ("1005", "The job number is 1005"), ("1005", "It's the Elm Street unit, job 1005"),
                              ("Unit 4", "Job number Unit 4"), ("W-1005", "Work order W 1005")] {
            XCTAssertEqual(number(value, turn), value, turn)
        }
    }

    func testAChangeWithNoValuesNeedsAskingFor() {
        let cases: [(name: String, arguments: [String: Any], asks: String)] = [
            ("field_session", ["action": "pause"], "Pause the job, I'm going for lunch"),
            ("field_session", ["action": "resume"], "I'm back"),
            ("field_session", ["action": "next_unit"], "Next unit"),
            ("field_session", ["action": "separate_earlier_work"], "That was a different machine"),
            ("field_session", ["action": "escalate"], "Can I talk to someone?"),
            ("van_stock", ["action": "undo"], "Undo that"),
            ("evidence", ["action": "exclude_all"], "Leave the photos out"),
            ("remember_scene", [:], "Remember this"),
        ]
        for (name, arguments, asks) in cases {
            XCTAssertNotNil(admitted(name, arguments, turn: asks), asks)
            XCTAssertNotNil(admitted(name, arguments, turn: "Yes", offered: true), name)
            for turn in ["Thanks", "It's filthy in here", "What was my last reading?", "Yes"] {
                XCTAssertEqual(refusal(name, arguments, turn: turn), .notAsked, "\(arguments) on \(turn)")
            }
        }
    }

    /// The example in the tool's description, in the call the model made.
    func testTheExampleFaultIsNotStartedAsAJob() {
        let start: [String: Any] = ["action": "start", "address": "Unit QX200T36BK", "customer": "Elm Street 14",
                                    "fault_report": "no heat, showing E200", "mode": "ai_only", "name": "Elm Street 14"]
        XCTAssertEqual(refusal("field_session", start, turn: "Unit QX200T36BK", before: "Job number Elm Street 14"), .notAsked)
        XCTAssertNil(admitted("field_session", start, turn: "Start a new job", before: "Job number Elm Street 14")?["fault_report"])
    }

    func testAUnitNobodySaidIsLeftOff() {
        func unit(_ unit: String, turn: String) -> String? {
            admitted("reading", ["action": "record_reading", "quantity": "supply", "value": "140", "unit": unit], turn: turn)?["unit"]
        }
        XCTAssertNil(unit("inWC", turn: "Supply is 140"))
        XCTAssertNil(unit("volts", turn: "Supply is 140 amps"))
        XCTAssertNil(unit("amps", turn: "Supply is at a steady 140"))
        XCTAssertEqual(unit("°F", turn: "Supply is 140 degrees"), "degrees", "which scale is a guess")
        XCTAssertEqual(unit("°F", turn: "Supply is 140 Fahrenheit"), "°F")
        XCTAssertEqual(unit("°F", turn: "Supply is 140 degrees F"), "°F")
        XCTAssertEqual(unit("°F", turn: "Supply is 140°F"), "°F")
        XCTAssertEqual(unit("volts", turn: "Supply is 140V"), "volts")
        XCTAssertEqual(unit("inWC", turn: "Supply is 140 in. w.c."), "inWC")
    }

    func testANewJobNeedsToBeAskedFor() {
        for turn in ["Next step?", "No", "Error e207", "Job number Elm Street 14", "Unit QX200T36BK", "Open the panel",
                     "Open the panel on this job", "The new igniter didn't work", "This job has a new furnace"] {
            XCTAssertEqual(refusal("field_session", ["action": "start"], turn: turn), .notAsked, turn)
        }
        for turn in ["Start a new job", "Open a job", "New job", "Begin work on the boiler", "Can you start a job?",
                     "Let's open a new work order"] {
            XCTAssertNotNil(admitted("field_session", ["action": "start"], turn: turn), turn)
        }
        // A yes starts one only when the last reply asked.
        for turn in ["Yes", "OK, go ahead"] {
            XCTAssertNotNil(admitted("field_session", ["action": "start"], turn: turn, offered: true), turn)
            XCTAssertEqual(refusal("field_session", ["action": "start"], turn: turn), .notAsked, turn)
        }
    }

    /// On iOS 27.3 the model asked for details after "Start a new job" and called `start` on the
    /// answer, 9 times in two runs.
    func testANewJobCanBeAskedForTheTurnBefore() {
        for turn in ["Supply air is 140 degrees", "Job number \u{201C}Elm Street 14\u{201D}", "Unit QX200T36BK",
                     "Error e207", "It's the Elm Street furnace, no heat", "No heat, E200"] {
            // Whatever the reply said: this check often replaces it with "No job was started."
            XCTAssertNotNil(admitted("field_session", ["action": "start"], turn: turn, before: "Start a new job"), turn)
            XCTAssertNotNil(admitted("field_session", ["action": "start"], turn: turn, before: "Start a new job", offered: true), turn)
            // Not when the request was something else.
            XCTAssertNil(admitted("field_session", ["action": "start"], turn: turn, before: "Next step?", offered: true), turn)
            XCTAssertNil(admitted("field_session", ["action": "start"], turn: turn, before: "The new igniter didn't work"), turn)
        }
        for turn in ["No", "No thanks", "Never mind", "Not now", "Don't start it yet", "Cancel that", "What do you need?",
                     "Can you tell me the weather?"] {
            XCTAssertNil(admitted("field_session", ["action": "start"], turn: turn, before: "Start a new job", offered: true), turn)
        }
        let start: [String: Any] = ["action": "start", "job_reference": "Elm Street 14", "customer": "Smith Heating"]
        XCTAssertEqual(admitted("field_session", start, turn: "Job number \u{201C}Elm Street 14\u{201D}",
                                before: "Start a new job", offered: true),
                       ["action": "start", "job_reference": "Elm Street 14"], "only what was said")
    }

    /// On iOS 27.3 (fourth run), "E207" after "Error e207" became the job number, and "Record Unit
    /// QX200T36BK" the job's name.
    func testWhatWasSaidAsSomethingElseNamesNoJob() {
        let number: [String: Any] = ["action": "set_job_reference", "job_reference": "E207"]
        XCTAssertNil(admitted("field_session", number, turn: "E207", before: "Error e207")?["job_reference"])
        XCTAssertEqual(admitted("field_session", number, turn: "E207", before: "Job number E207")?["job_reference"], "E207")
        XCTAssertEqual(admitted("field_session", number, turn: "E207", before: "Supply air is 140")?["job_reference"], "E207")
        for key in ["name", "asset_id"] {
            let details: [String: Any] = ["action": "set_job_details", key: "Unit QX200T36BK"]
            XCTAssertNil(admitted("field_session", details, turn: "Record Unit QX200T36BK")?[key], key)
        }
        XCTAssertEqual(admitted("field_session", ["action": "set_job_details", "name": "Elm Street furnace"],
                                turn: "Call the job Elm Street furnace")?["name"], "Elm Street furnace")
        XCTAssertEqual(admitted("field_session", ["action": "set_job_details", "name": "Unit 4 rooftop"],
                                turn: "Name the job unit 4 rooftop")?["name"], "Unit 4 rooftop")
        // Starting a job, `asset_id` is the unit.
        XCTAssertEqual(admitted("field_session", ["action": "start", "asset_id": "Unit QX200T36BK"],
                                turn: "Start a new job on unit QX200T36BK")?["asset_id"], "Unit QX200T36BK")
    }

    /// Owner decision, 2026-12-02: nothing goes on the job record from this model.
    func testAJobIsReadOnly() {
        func outcome(_ name: String, _ arguments: [String: Any], turn: String) -> String {
            switch AppleRecordCall.admit(name: name, arguments: arguments, turn: turn, before: nil, readOnly: true) {
            case .run(let run, _): return "run " + run.keys.sorted().joined(separator: ",")
            case .refuse(let refusal, _): return refusal.rawValue
            }
        }
        XCTAssertEqual(outcome("reading", ["action": "record_reading", "quantity": "supply air", "value": "140"],
                               turn: "Supply air is 140"), "readOnly")
        XCTAssertEqual(outcome("field_session", ["action": "set_job_reference", "job_reference": "1005"],
                               turn: "The job number is 1005"), "readOnly")
        XCTAssertEqual(outcome("field_session", ["action": "set_job_details", "name": "Elm Street"],
                               turn: "Call the job Elm Street"), "readOnly")
        XCTAssertEqual(outcome("field_session", ["action": "next_unit", "unit": "SLP99"], turn: "Next unit, SLP99"), "readOnly")
        XCTAssertEqual(outcome("evidence", ["action": "include_all"], turn: "Send all the photos"), "readOnly")
        XCTAssertEqual(outcome("van_stock", ["action": "use", "item": "filter"], turn: "I used a filter"), "readOnly")
        // The job itself still starts, pauses, resumes and ends, and nothing said about it is kept.
        XCTAssertEqual(outcome("field_session", ["action": "start", "job_reference": "1005", "asset_id": "SLP99",
                                                 "fault_report": "no heat", "vault": "default"],
                               turn: "Start job 1005 on the SLP99, no heat"), "run action,vault")
        XCTAssertEqual(outcome("field_session", ["action": "pause"], turn: "Pause the job"), "run action")
        XCTAssertEqual(outcome("field_session", ["action": "end"], turn: "End the job"), "run action")
        XCTAssertEqual(outcome("get_weather", [:], turn: "What's the weather?"), "run ")
        XCTAssertEqual(outcome("reading", ["action": "record_reading", "quantity": "supply air", "value": "140"],
                               turn: "What was my last reading?"), "readOnly", "refused either way")
    }

    func testAJobsDetailsAreTheTechniciansWords() {
        let start: [String: Any] = ["action": "start", "job_reference": "1005", "asset_id": "Unit 47B"]
        XCTAssertEqual(admitted("field_session", start, turn: "Start a new job"), ["action": "start"],
                       "a made-up number or unit is left off, and the job still starts")
        XCTAssertEqual(admitted("field_session", start, turn: "Start job 1005"), ["action": "start", "job_reference": "1005"])
        let number: [String: Any] = ["action": "set_job_reference", "job_reference": "Elm Street 14"]
        XCTAssertEqual(admitted("field_session", number, turn: "Job number \u{201C}Elm Street 14\u{201D}")?["job_reference"],
                       "Elm Street 14")
        XCTAssertNil(admitted("field_session", number, turn: "Unit QX200T36BK")?["job_reference"])
        XCTAssertEqual(admitted("field_session", ["action": "set_job_reference", "job_reference": "JB-1005"],
                                turn: "It's J B 1005")?["job_reference"], "JB-1005")
        XCTAssertNil(admitted("field_session", ["action": "next_unit", "unit": "Carrier 30RB"], turn: "Next unit")?["unit"])
        XCTAssertEqual(admitted("field_session", ["action": "next_unit", "unit": "QX200T36BK"],
                                turn: "Next unit is a QX200 T36BK")?["unit"], "QX200T36BK")
        let ahead: [String: Any] = ["action": "add_upcoming_job", "job_reference": "1007", "address": "Smith Street",
                                    "fault_report": "no heat, showing E200"]
        XCTAssertEqual(admitted("field_session", ahead, turn: "Next job is 1012, no cooling at Elm Road"),
                       ["action": "add_upcoming_job"])
        XCTAssertEqual(admitted("field_session", ahead, turn: "Next job: 1007, no heat, showing E 200, Smith Street")?.count, 4)
        // The example of a passed test would put one on the record.
        let end: [String: Any] = ["action": "end", "test_result": "test run fine, furnace is working"]
        XCTAssertNil(admitted("field_session", end, turn: "Close the job")?["test_result"])
        XCTAssertNotNil(admitted("field_session", end, turn: "Close the job, test run fine, the furnace is working")?["test_result"])
    }

    func testPartsAndStockAreTheTechniciansWords() {
        XCTAssertEqual(refusal("parts_request", ["part": "16W14"], turn: "I need a part"), .notSaid)
        XCTAssertEqual(refusal("parts_request", ["part": "16W14", "quantity": 4], turn: "Request part 16W14"), .notSaid)
        XCTAssertNotNil(admitted("parts_request", ["part": "16W14", "quantity": 1], turn: "Request part 16W14"))
        let used: [String: Any] = ["action": "use", "items": [["part": "16W14", "quantity": 2], ["part": "30Q11", "quantity": 1]]]
        XCTAssertNotNil(admitted("van_stock", used, turn: "Used two 16W14 and a 30Q11"))
        XCTAssertEqual(refusal("van_stock", used, turn: "Used two 16W14"), .notSaid)
        XCTAssertEqual(refusal("van_stock", ["action": "count", "part": "16W14", "quantity": 1], turn: "Count 16W14"), .notSaid)
    }

    /// A switch can say what the technician told it, and change a record on that.
    func testASwitchThatChangesARecordNeedsTheTechniciansWords() {
        let load: [String: Any] = ["action": "load", "to_standard": true]
        XCTAssertEqual(refusal("van_stock", load, turn: "Loaded the van"), .notSaid)
        XCTAssertNotNil(admitted("van_stock", load, turn: "I topped everything up"))
        func count(_ isNew: Any) -> [String: Any] {
            ["action": "count", "items": [["part": "16W14", "quantity": 3, "new_line": isNew]]]
        }
        for on in [true, "true"] as [Any] {
            XCTAssertEqual(refusal("van_stock", count(on), turn: "Count 3 of the 16W14"), .notSaid)
            XCTAssertNotNil(admitted("van_stock", count(on), turn: "Count 3 of the 16W14, it's a different part"))
        }
        XCTAssertNotNil(admitted("van_stock", count(false), turn: "Count 3 of the 16W14"))
        let request: [String: Any] = ["part": "16W14", "on_van": true, "for_van_stock": true]
        XCTAssertEqual(admitted("parts_request", request, turn: "Request part 16W14"), ["part": "16W14"],
                       "left off, and the part is still requested")
        XCTAssertEqual(admitted("parts_request", request, turn: "Request part 16W14 to restock the van")?.count, 3)
    }

    func testCallsThatOnlyReadRunAsMade() {
        for (name, arguments) in [("field_session", ["action": "recall", "query": "anything 999"]),
                                  ("van_stock", ["action": "check", "part": "never said"]),
                                  ("set_timer", ["minutes": "999"]), ("get_datetime", [:])] as [(String, [String: String])] {
            XCTAssertEqual(admitted(name, arguments, turn: "Hello"), arguments, name)
        }
    }

    /// A call left over from a turn that has ended has no words to have come from.
    func testNoWordsWriteNothing() {
        XCTAssertNotNil(refusal("reading", ["action": "record_reading", "quantity": "supply air", "value": "140"], turn: ""))
        XCTAssertNotNil(refusal("field_session", ["action": "start"], turn: ""))
    }

    func testTheWordsTheModelReadsNameOnlyTheArgument() {
        for message in [AppleRecordCall.message(for: .notSaid, unsaid: ["value"]), AppleRecordCall.note(unsaid: ["value"])] {
            XCTAssertTrue(message.contains("value"))
            XCTAssertFalse(message.contains("140"))
        }
        let call = AppleRecordCall(name: "reading", arguments: ["action": "record_reading"],
                                   result: AppleRecordCall.message(for: .notAsked, unsaid: []), run: .notRun)
        XCTAssertEqual(call.effects, [.reading: .notSaved])
    }

    func testACompletedCallSavesOnlyWhatItsResultSays() {
        func effects(_ action: String, _ extra: [String: Any], _ result: String) -> [AppleRecordCall.Record: AppleRecordCall.State] {
            AppleRecordCall(name: "field_session", arguments: extra.merging(["action": action]) { $1 }, result: result).effects
        }
        // The name went in and the number didn't.
        XCTAssertEqual(effects("set_job_details", ["name": "Boiler", "job_reference": "1005"],
                               "The job is now named Boiler. Could not record job reference. The job stays open."),
                       [.jobDetails: .saved, .jobNumber: .notSaved])
        // Another job's number isn't this one's.
        XCTAssertEqual(effects("set_job_reference", ["job_reference": "1005"],
                               "Job reference 1006 is recorded for this active session"), [.jobNumber: .unclear])
        // A close held for a question has ended nothing, whatever the question says.
        XCTAssertEqual(effects("end", [:], "Two photos were saved. Should they go with the report?"), [.job: .notSaved])
        XCTAssertEqual(effects("status", [:], "Active session: Plant A"), [:])
        XCTAssertEqual(effects("pause", [:], "Something new."), [.job: .unclear])
    }
}

/// The wording those rules read, from the tools themselves: rewording a result fails here rather
/// than turning a save into "not saved", or the other way round.
@MainActor
final class AppleRecordToolWordingTests: XCTestCase {

    private var root: URL!
    private var previousEntitlement: FieldAssistEntitlementProvider!

    override func setUp() {
        super.setUp()
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("AppleRecordToolWordingTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        UserDefaults.standard.set(true, forKey: "fieldAssistEnabled")
        previousEntitlement = EntitlementTestScope.grant()
        VaultRegistry.shared.resetCache()
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        UserDefaults.standard.removeObject(forKey: "fieldAssistEnabled")
        EntitlementTestScope.restore(previousEntitlement)
        super.tearDown()
    }

    private func service() -> FieldSessionService {
        FieldSessionService(sessionsRoot: root.appendingPathComponent(UUID().uuidString))
    }

    private func call(_ tool: any NativeTool, _ arguments: [String: Any]) async throws -> AppleRecordCall {
        AppleRecordCall(name: tool.name, arguments: arguments, result: try await tool.execute(args: arguments))
    }

    func testReadings() async throws {
        let service = service()
        let tool = ReadingTool(sessionService: service)
        let record: [String: Any] = ["action": "record_reading", "quantity": "supply air", "value": "135"]
        let noJob = try await call(tool, record)
        XCTAssertEqual(noJob.effects, [.reading: .notSaved], noJob.result)
        _ = try service.startSession(vaultId: "refrigeration", assetId: nil)
        for arguments in [["action": "record_reading", "value": "140"], ["action": "correct_reading", "value": "140"],
                          ["action": "other", "value": "140"],
                          ["action": "record_reading", "quantity": "supply air", "value": ""]] {
            let refused = try await call(tool, arguments)
            XCTAssertEqual(refused.effects, [.reading: .notSaved], refused.result)
        }
        XCTAssertEqual(service.activeSession?.spokenReadings.count, 0)
        for arguments in [record, ["action": "correct_reading", "value": "136"]] {
            let saved = try await call(tool, arguments)
            XCTAssertEqual(saved.effects, [.reading: .saved], saved.result)
        }
        XCTAssertEqual(service.activeSession?.spokenReadings.map(\.value), ["135", "136"])
    }

    func testJobs() async throws {
        let service = service()
        let tool = FieldSessionTool(service: service, currentUtterance: { "close the job" }, previousReply: { nil })
        func expect(_ arguments: [String: Any], _ effects: [AppleRecordCall.Record: AppleRecordCall.State],
                    line: UInt = #line) async throws {
            let made = try await call(tool, arguments)
            XCTAssertEqual(made.effects, effects, made.result, line: line)
        }
        try await expect(["action": "set_job_reference", "job_reference": "1005"], [.jobNumber: .notSaved])
        try await expect(["action": "set_job_details", "name": "Boiler"], [.jobDetails: .notSaved])
        try await expect(["action": "next_unit"], [.unit: .notSaved])
        try await expect(["action": "separate_earlier_work"], [.unit: .notSaved])
        try await expect(["action": "pause"], [.job: .notSaved])
        try await expect(["action": "resume"], [.job: .notSaved])
        try await expect(["action": "end"], [.job: .notSaved])
        try await expect(["action": "escalate"], [.escalation: .notSaved])
        try await expect(["action": "add_upcoming_job", "job_reference": "1007"], [.upcomingJob: .notSaved])
        try await expect(["action": "start", "vault": "no such vault"], [.job: .notSaved])

        try await expect(["action": "start", "vault": "refrigeration", "job_reference": "1005"],
                         [.job: .saved, .jobNumber: .saved])
        try await expect(["action": "start", "vault": "refrigeration"], [.job: .notSaved])
        try await expect(["action": "set_job_reference"], [.jobNumber: .notSaved])
        try await expect(["action": "set_job_reference", "job_reference": "1006"], [.jobNumber: .saved])
        try await expect(["action": "set_job_reference", "job_reference": "1006"], [.jobNumber: .saved])
        try await expect(["action": "set_job_details", "name": "Boiler", "job_reference": "1007"],
                         [.jobDetails: .saved, .jobNumber: .saved])
        try await expect(["action": "set_job_details"], [.jobDetails: .notSaved])
        try await expect(["action": "separate_earlier_work"], [.unit: .notSaved])
        try await expect(["action": "next_unit", "unit": "QX200T36BK"], [.unit: .saved])
        try await expect(["action": "pause"], [.job: .saved])
        try await expect(["action": "resume"], [.job: .saved])
        try await expect(["action": "end"], [.job: .saved])
    }

    func testPartsAndEvidence() async throws {
        let service = service()
        let parts = PartsRequestTool(sessionService: service)
        let noJob = try await call(parts, ["part": "16W14"])
        XCTAssertEqual(noJob.effects, [.part: .notSaved], noJob.result)
        _ = try service.startSession(vaultId: "refrigeration", assetId: nil)
        for arguments in [[:], ["part": "16W14", "quantity": 1.5], ["part": "16W14", "task_id": "none"],
                          ["answer": "in stock"]] as [[String: Any]] {
            let refused = try await call(parts, arguments)
            XCTAssertEqual(refused.effects, [.part: .notSaved], refused.result)
        }
        let saved = try await call(parts, ["part": "16W14"])
        XCTAssertEqual(saved.effects, [.part: .saved], saved.result)
        let evidence = try await call(EvidenceTool(sessionService: service), ["action": "exclude_all"])
        XCTAssertEqual(evidence.effects, [.evidence: .notSaved], evidence.result)
    }

    /// A size is said as "900 wide" and saved as a width, so the side has its own rule (Plan PD P2).
    func testASizeIsHeldToWhatWasSaid() {
        func outcome(_ arguments: [String: Any], turn: String, before: String? = nil,
                     readings: [String]? = nil) -> (kept: [String: Any]?, unsaid: [String]) {
            let call = ["action": "record_reading"].merging(arguments) { _, new in new }
            switch AppleRecordCall.admit(name: "reading", arguments: call, turn: turn, before: before, readings: readings) {
            case .run(let kept, let unsaid): return (kept, unsaid)
            case .refuse(_, let unsaid): return (nil, unsaid)
            }
        }
        let alcove: [String: Any] = ["quantity": "alcove width", "subject": "alcove", "side": "width", "value": "900"]
        let whole = outcome(alcove, turn: "The alcove is 900 wide")
        XCTAssertEqual(whole.kept?["side"] as? String, "width")
        XCTAssertEqual(whole.kept?["subject"] as? String, "alcove")
        XCTAssertEqual(whole.unsaid, [])
        XCTAssertNil(outcome(alcove, turn: "The alcove is 900 high").kept, "another side")
        XCTAssertNil(outcome(alcove, turn: "The cupboard is 900 wide").kept, "another thing")

        // Without a name, the thing and the number still have to be said together.
        let unnamed: [String: Any] = ["subject": "alcove", "side": "width", "value": "900"]
        XCTAssertEqual(outcome(unnamed, turn: "The alcove is 900 wide").kept?["quantity"] as? String, "alcove width")
        XCTAssertNil(outcome(unnamed, turn: "The cupboard is 900 wide", before: "The alcove is 600 wide").kept)

        // A side nobody said is left off, and the tool asks for it.
        let guessed = outcome(["quantity": "alcove", "subject": "alcove", "side": "width", "value": "900"],
                              turn: "The alcove is 900")
        XCTAssertNil(guessed.kept?["side"])
        XCTAssertEqual(guessed.unsaid, ["side"])

        // Units, in either spelling. One nobody said is left off.
        func unit(_ unit: String, turn: String) -> String? {
            outcome(alcove.merging(["unit": unit]) { _, new in new }, turn: turn).kept?["unit"] as? String
        }
        XCTAssertEqual(unit("mm", turn: "The alcove is 900 millimetres wide"), "mm")
        XCTAssertEqual(unit("inches", turn: "The alcove is 900\" wide"), "inches")
        XCTAssertEqual(unit("in", turn: "The alcove is 900 inches wide"), "in")
        XCTAssertNil(unit("mm", turn: "The alcove is 900 wide"))
        XCTAssertNil(unit("in", turn: "The alcove is 900 wide in the kitchen"))
        XCTAssertNil(unit("in", turn: "Wide, the alcove is 900 in the kitchen"))

        // A correction names the size, not whichever reading came last.
        let fix: [String: Any] = ["action": "correct_reading", "subject": "alcove", "side": "width", "value": "895"]
        let names = ["alcove width", "supply air"]
        XCTAssertEqual(outcome(fix, turn: "The alcove is 895 wide, not 900", readings: names).kept?["quantity"] as? String,
                       "alcove width")
        XCTAssertNil(outcome(fix, turn: "The alcove is 895 wide, not 900", readings: ["supply air"]).kept)
    }

    /// A value with no rule of its own has to be the technician's words, so a new choice or id
    /// added to one of these tools has to be listed, or its calls would stop working.
    func testEveryArgumentOfARecordToolHasARule() throws {
        let fromWords: Set<String> = [
            "quantity", "value", "unit", "job_reference", "asset_id", "name", "customer", "address", "contact",
            "fault_report", "model", "serial", "test_result", "part", "answer", "lot", "staff_code", "items",
            "cartons", "doses_per_carton", "subject", "side",
        ]
        let known = fromWords.union(AppleRecordCall.Said.choiceKeys).union(AppleRecordCall.Said.rewordedKeys)
            .union(AppleRecordCall.Said.switchWords.keys)
        // A switch picks nothing: each one listed as a choice has to change no record.
        let switches: Set<String> = ["answered"]
        let tools: [any NativeTool] = [ReadingTool(), FieldSessionTool(), EvidenceTool(), PartsRequestTool()]
        var schemas = tools.map { ($0.name, $0.parametersSchema) }
        schemas.append(("van_stock", VanStockTool.parametersSchema(for: .van)))
        schemas.append(("van_stock, clinic", VanStockTool.parametersSchema(for: .van, clinical: true)))
        schemas.append(("van_stock, system", VanStockTool.parametersSchema(for: .van, system: "Plant A")))
        for (name, schema) in schemas {
            let properties = try XCTUnwrap(schema["properties"] as? [String: Any])
            let items = (properties["items"] as? [String: Any])?["items"] as? [String: Any]
            let all = properties.merging(items?["properties"] as? [String: Any] ?? [:]) { first, _ in first }
            XCTAssertEqual(Set(all.keys).subtracting(known), [], name)
            for (key, value) in all where (value as? [String: Any])?["type"] as? String == "boolean" {
                XCTAssertTrue(AppleRecordCall.Said.switchWords[key] != nil || switches.contains(key), "\(name): \(key)")
            }
        }
    }
}
