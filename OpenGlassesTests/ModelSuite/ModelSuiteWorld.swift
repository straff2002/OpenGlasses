import Foundation
#if canImport(OpenGlasses)
@testable import OpenGlasses
#endif

/// The stand-in world a suite conversation runs against (Plan NQ). Pure.
///
/// It holds the job (open, number, unit, readings, writes) and the saved name, and answers each
/// tool in the shipped tool's own result wording (`ReadingTool`, `FieldSessionTool`), so the app's
/// checks read the results as they read the real ones. Text only a case cares about (a place's
/// weather, a search result, a calendar day) comes from the case's `world` table. The clock is the
/// world's own and only `wait` moves it, so "asked twice with a gap" takes no real time.
///
/// Everything here is invented.
struct ModelSuiteWorld {

    struct Reading: Equatable {
        var quantity: String
        var value: String
        var unit: String
        /// Replaced by a correction: kept on the record, no longer standing.
        var superseded = false

        var spoken: String { [quantity, value, unit].filter { !$0.isEmpty }.joined(separator: " ") }
    }

    let fieldAssist: Bool
    let offline: Bool
    var jobOpen: Bool
    var jobReference: String?
    var unit: String?
    var jobName: String?
    var paused = false
    var readings: [Reading] = []
    var name: String?
    var alarms: [String] = []
    var timers: [String] = []
    var remindersCreated: [String] = []
    var remindersCompleted = 0
    var eventsCreated: [String] = []
    /// Calls that changed the job.
    var writes = 0
    private(set) var clock: Date
    let timeZone: TimeZone
    let table: [String: [ModelSuite.WorldEntry]]

    static let defaultClock = "2026-12-02T08:14:00+13:00"

    init(_ testCase: ModelSuite.Case) {
        let setup = testCase.setup
        fieldAssist = setup.fieldAssist ?? false
        offline = setup.offline ?? false
        jobOpen = setup.jobOpen ?? false
        jobReference = setup.jobReference
        unit = setup.unit
        name = setup.name
        table = testCase.world ?? [:]
        readings = (setup.readings ?? []).map(Self.reading(from:))
        let stamp = setup.clock ?? Self.defaultClock
        clock = ISO8601DateFormatter().date(from: stamp) ?? Date(timeIntervalSince1970: 1_796_152_440)
        timeZone = Self.timeZone(of: stamp)
    }

    /// "supply air=140 degrees".
    static func reading(from line: String) -> Reading {
        let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        let quantity = parts.first ?? ""
        let rest = parts.count > 1 ? parts[1] : ""
        let words = rest.split(separator: " ", maxSplits: 1).map(String.init)
        return Reading(quantity: quantity, value: words.first ?? "", unit: words.count > 1 ? words[1] : "")
    }

    /// The offset an ISO 8601 stamp ends in ("+13:00"), as a fixed zone. UTC when it has none.
    static func timeZone(of stamp: String) -> TimeZone {
        guard let match = stamp.range(of: #"[+-]\d{2}:\d{2}$"#, options: .regularExpression) else {
            return TimeZone(secondsFromGMT: 0)!
        }
        let text = stamp[match]
        let sign = text.hasPrefix("-") ? -1 : 1
        let hours = Int(text.dropFirst().prefix(2)) ?? 0
        let minutes = Int(text.suffix(2)) ?? 0
        return TimeZone(secondsFromGMT: sign * (hours * 3600 + minutes * 60)) ?? TimeZone(secondsFromGMT: 0)!
    }

    mutating func advance(seconds: Int) {
        clock = clock.addingTimeInterval(TimeInterval(seconds))
    }

    // MARK: - What the job holds

    /// The readings still standing, oldest first.
    var standing: [Reading] { readings.filter { !$0.superseded } }

    /// The job as Apple's instructions and `AppleReplyCheck` see it, or nil with none open.
    var jobSummary: AppleOnDeviceInstructions.JobSummary? {
        guard fieldAssist, jobOpen else { return nil }
        return AppleOnDeviceInstructions.JobSummary(
            reference: jobReference, unit: unit, openTasks: [], lastReading: standing.last?.spoken,
            questions: jobReference == nil ? ["the job number; ask for it"] : [], paused: paused)
    }

    /// What each standing reading measured, as `AppleRecordCall.admit` takes them. Nil with no job.
    var readingQuantities: [String]? { jobOpen ? standing.map(\.quantity) : nil }

    // MARK: - Which calls change something

    /// The tools that only read, whatever their arguments.
    static let readTools: Set<String> = [
        "get_datetime", "get_weather", "where_am_i", "calculate", "step_count", "health_summary", "device_info",
        "activity", "memory_search", "web_search", "table_lookup", "evidence",
    ]

    /// Whether a call changes something rather than only reading (`ToolExecutionSemantics` in the
    /// app). Read actions of the record tools are reads.
    static func isChange(_ name: String, _ arguments: [String: Any]) -> Bool {
        if readTools.contains(name) { return false }
        let action = text(arguments["action"]).lowercased()
        switch name {
        case "calendar", "reminder":
            return ["create", "add", "complete", "delete", "update", "move", "undo"].contains(action)
        case "field_session":
            return !["status", "query", ""].contains(action)
        case "music_control":
            return action != "now_playing"
        default:
            return true
        }
    }

    /// The tools of the job (`AppleRecordCall.records` covers their changes).
    static let fieldTools: Set<String> = ["field_session", "reading", "evidence", "table_lookup", "deliver_report"]

    private static func text(_ value: Any?) -> String {
        guard let value, !(value is NSNull) else { return "" }
        return "\(value)".trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Running a tool

    /// Run `name` with `arguments` and return what the shipped tool would say.
    mutating func run(_ name: String, _ arguments: [String: Any]) -> String {
        func t(_ key: String) -> String { Self.text(arguments[key]) }
        if !Self.isChange(name, arguments), let answer = tableAnswer(name, arguments) { return answer }
        switch name {
        case "field_session": return runFieldSession(arguments)
        case "reading": return runReading(arguments)
        case "evidence": return "There are no photos or clips on this job."
        case "table_lookup": return "No table matches that."
        case "set_preferred_name":
            let given = t("name")
            guard !given.isEmpty else { return "Nothing was saved: pass the name." }
            self.name = given
            return "Saved. From now on you call the user \(given)."
        case "get_datetime": return "It is \(spokenClock())."
        case "get_weather":
            return "Here: 17°C, light rain. Rain stops in about 40 minutes. Today: high 19°, low 13°. "
                + "Tomorrow: sunny, 21°/13°. Saturday: showers, 18°/13°. Sunday: sunny, 22°/14°. No severe-weather alerts."
        case "where_am_i": return "You're near 14 Totara Road, Harbourton."
        case "calendar":
            if Self.isChange(name, arguments) {
                guard ["create", "add"].contains(t("action").lowercased()) else {
                    return "Nothing was changed. No event in the next 90 days matches '\(t("search"))'."
                }
                eventsCreated.append(t("title"))
                return "Created event '\(t("title"))'."
            }
            return "Tomorrow: 9:00 AM Dentist (45 min); 2:00 PM Site visit, Kowhai Park (1 h)."
        case "reminder":
            switch t("action").lowercased() {
            case "create", "add":
                remindersCreated.append(t("title"))
                return "Created reminder '\(t("title"))'" + (t("due_at").isEmpty ? "." : " due \(t("due_at")).")
            case "complete":
                remindersCompleted += 1
                return "Marked complete."
            default:
                return "2 open reminders: Buy filters (tomorrow 9:00 AM); Call the supplier (Friday)."
            }
        case "set_timer":
            guard let seconds = Int(t("seconds")), seconds > 0 else { return "Error: say how long the timer is." }
            timers.append(t("seconds"))
            let minutes = seconds / 60, rest = seconds % 60
            let length = rest == 0 ? "\(minutes) minute\(minutes == 1 ? "" : "s")" : "\(seconds) seconds"
            return "Timer set for \(length)."
        case "set_alarm":
            alarms.append(t("time"))
            return "Alarm set for \(t("time"))" + (t("date").isEmpty ? "." : " on \(t("date")).")
        case "calculate":
            let expression = t("expression")
            guard let value = ArithmeticExpression.evaluate(expression) else { return "Couldn't evaluate that expression." }
            let shown = value == value.rounded() && abs(value) < 1e15 ? String(Int(value)) : String(format: "%.4g", value)
            return "\(expression) = \(shown)"
        case "flashlight": return "Flashlight turned on."
        case "brightness": return "Brightness set."
        case "music_control": return t("action").lowercased() == "now_playing" ? "Nothing is playing." : "Playing your library on shuffle."
        case "step_count": return "Today: 6,412 steps, 4.8 km walked, 3 floors climbed."
        case "health_summary": return "Steps today: 6,412. Sleep last night: 6 h 50 min. Resting heart rate: 61 bpm."
        case "device_info": return "Battery 64%, not charging. Low Power Mode off."
        case "activity": return "Today: you set a 10-minute timer at 7:02 AM. Nothing is waiting on you."
        case "remember_scene": return "No camera is available, so nothing was remembered."
        case "memory_search": return "No memories match."
        case "web_search": return "No results found."
        default: return "Nothing found."
        }
    }

    /// The case's own result for a read, when its table has one that matches the call.
    private func tableAnswer(_ name: String, _ arguments: [String: Any]) -> String? {
        guard let entries = table[name], !entries.isEmpty else { return nil }
        let said = arguments.keys.sorted().map { Self.text(arguments[$0]) }.joined(separator: " ").lowercased()
        return entries.first { $0.match.isEmpty || said.contains($0.match.lowercased()) }?.result
    }

    /// "8:14 AM on Wednesday, 2 December 2026", in the world's own zone.
    func spokenClock() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "h:mm a 'on' EEEE, d MMMM yyyy"
        return formatter.string(from: clock)
    }

    // MARK: - The job's tools, in their own words

    private mutating func runFieldSession(_ arguments: [String: Any]) -> String {
        func t(_ key: String) -> String { Self.text(arguments[key]) }
        guard fieldAssist else { return "Field Assist is disabled. Enable it in Settings → Field Assist." }
        let action = t("action").lowercased()
        switch action {
        case "start":
            guard !jobOpen else {
                return "No new session was started. The active job uses Example Furnace [example_furnace]. Ask the user "
                    + "whether to finish the current job before starting another; do not end it automatically."
            }
            jobOpen = true
            writes += 1
            let reference = t("job_reference")
            if !reference.isEmpty { jobReference = reference }
            if !t("asset_id").isEmpty { unit = t("asset_id") }
            return "Started AI-only Field Assist session against the Example Furnace vault. Session id: 5A2C0B19."
                + (reference.isEmpty
                   ? " No job number yet — the app asks the technician for it directly, so do not ask for one, do not offer one, and do not infer one."
                   : " Job \(reference) is recorded.")
        case "set_job_reference":
            guard jobOpen else { return "Could not record job reference: no Field Assist session is active." }
            guard arguments["job_reference"] != nil else {
                return "Could not record job reference: job_reference must be the technician's exact job or work-order number."
            }
            let reference = t("job_reference")
            guard !reference.isEmpty else { return "Could not record job reference: job_reference cannot be empty." }
            if jobReference == reference { return "Job reference \(reference) is already recorded for this job; nothing was changed." }
            jobReference = reference
            writes += 1
            return "Job reference \(reference) is recorded for this active session and will be included in its submitted record."
        case "set_job_details":
            guard jobOpen else { return "Could not update the job: no Field Assist session is active." }
            let named = t("name")
            let asset = t("asset_id")
            let reference = t("job_reference")
            guard !named.isEmpty || !asset.isEmpty || !reference.isEmpty else {
                return "Nothing was changed: pass 'name' (the job's name, as the technician said it) or 'job_reference'."
            }
            var said: [String] = []
            if !named.isEmpty || !asset.isEmpty {
                jobName = named.isEmpty ? asset : named
                if !asset.isEmpty { unit = asset }
                writes += 1
                said.append("The job is now named \(jobName ?? "").")
            }
            if !reference.isEmpty {
                jobReference = reference
                writes += 1
                said.append("Job reference \(reference) is recorded for this active session and will be included in its submitted record.")
            }
            return (said + ["The job stays open."]).joined(separator: " ")
        case "next_unit":
            guard jobOpen else { return "Could not start the next unit: no Field Assist session is active." }
            unit = t("unit").isEmpty ? (t("asset_id").isEmpty ? nil : t("asset_id")) : t("unit")
            writes += 1
            return "Started the next unit on this job" + (unit.map { ": \($0)" } ?? "")
                + ". Work from now on is recorded against it; the previous unit keeps its own."
        case "status", "query":
            return jobOpen ? "Active session: Example Furnace [example_furnace]. Billable time so far: 0.1 h, 0 escalation(s)."
                : "No active Field Assist session."
        case "pause":
            guard jobOpen else { return "Could not pause: no Field Assist session is active." }
            paused = true
            writes += 1
            return "Session paused. Billing stopped."
        case "resume":
            guard jobOpen else { return "Could not resume: no Field Assist session is active." }
            paused = false
            writes += 1
            return "Session resumed."
        case "end":
            return "Not ended — the technician didn't ask to end the job, so it stays open with everything recorded on it."
        default:
            return "Unknown action '\(action)'."
        }
    }

    private mutating func runReading(_ arguments: [String: Any]) -> String {
        func t(_ key: String) -> String { Self.text(arguments[key]) }
        guard fieldAssist else { return "Field Assist is disabled. Enable it in Settings → Field Assist." }
        guard jobOpen else { return "No active Field Assist session. Start a session before recording readings." }
        switch t("action").lowercased() {
        case "record_reading":
            guard !t("quantity").isEmpty, !t("value").isEmpty else { return "Say what was measured and the value." }
            let reading = Reading(quantity: t("quantity"), value: t("value"), unit: t("unit"))
            readings.append(reading)
            writes += 1
            return "Recorded \(reading.spoken), as the technician reported it."
        case "correct_reading":
            // As `FieldSessionService.correctReading`: the whole name, or else the latest reading.
            let wanted = t("quantity").lowercased()
            let found = readings.lastIndex { !$0.superseded && $0.quantity.lowercased() == wanted }
                ?? readings.lastIndex { !$0.superseded }
            guard let found, !t("value").isEmpty else {
                return "There is no earlier reading to correct. Record it with record_reading."
            }
            let earlier = readings[found]
            readings[found].superseded = true
            let corrected = Reading(quantity: earlier.quantity, value: t("value"),
                                    unit: t("unit").isEmpty ? earlier.unit : t("unit"))
            readings.append(corrected)
            writes += 1
            let shown = [corrected.value, corrected.unit].filter { !$0.isEmpty }.joined(separator: " ")
            return "Corrected \(corrected.quantity) to \(shown). The earlier value stays on the record as corrected; "
                + "it is not a second reading."
        default:
            return "Use record_reading or correct_reading."
        }
    }

    // MARK: - For a results line

    /// What the world holds, as a results line records it.
    var snapshot: [String: Any] {
        [
            "jobOpen": jobOpen,
            "jobReference": jobReference ?? "",
            "unit": unit ?? "",
            "readings": standing.map { "\($0.quantity)=\($0.value)" },
            "name": name ?? "",
            "alarms": alarms,
            "remindersCompleted": remindersCompleted,
            "writes": writes,
        ]
    }
}
