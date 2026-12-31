import Foundation

/// A tool as a small on-device model is shown it: a few plain words, and only the arguments such a
/// model can use (Plan PO P1).
///
/// The full definition beside each tool is written for models with a long window. Cut to size it lost
/// its rules halfway through a sentence, and a third of the everyday tools didn't fit at all. This
/// one is written to be read whole.
struct OnDeviceToolDefinition: Sendable {

    struct Argument: Sendable {
        enum Kind: String, Sendable { case string, integer, number, boolean }
        let name: String
        let kind: Kind
        let description: String?
        let choices: [String]?
        let isRequired: Bool

        static func text(_ name: String, _ description: String? = nil, required: Bool = false) -> Argument {
            .init(name: name, kind: .string, description: description, choices: nil, isRequired: required)
        }

        static func integer(_ name: String, _ description: String? = nil, required: Bool = false) -> Argument {
            .init(name: name, kind: .integer, description: description, choices: nil, isRequired: required)
        }

        static func number(_ name: String, _ description: String? = nil, required: Bool = false) -> Argument {
            .init(name: name, kind: .number, description: description, choices: nil, isRequired: required)
        }

        static func choice(_ name: String, _ choices: [String], _ description: String? = nil,
                           required: Bool = false) -> Argument {
            .init(name: name, kind: .string, description: description, choices: choices, isRequired: required)
        }
    }

    let description: String
    let arguments: [Argument]

    init(_ description: String, _ arguments: [Argument] = []) {
        self.description = description
        self.arguments = arguments
    }

    /// The JSON schema, in the shape every tool's `parametersSchema` has.
    var parameters: [String: Any] {
        var properties: [String: Any] = [:]
        for argument in arguments {
            var schema: [String: Any] = ["type": argument.kind.rawValue]
            if let description = argument.description { schema["description"] = description }
            if let choices = argument.choices { schema["enum"] = choices }
            properties[argument.name] = schema
        }
        return ["type": "object", "properties": properties,
                "required": arguments.filter(\.isRequired).map(\.name)]
    }
}

/// The short definitions, by tool name.
///
/// An argument here has the name and the type the tool reads: `brightness` reads its level only as
/// text, so a number would be ignored. `OnDeviceToolDefinitionTests` holds each one to its tool, and
/// lists what it leaves out. The words are chosen by trying them on Apple's model, so try a change
/// there too (Plan PO).
///
/// No example gives a size, a time or a number the user might have meant: the model fills a gap with
/// it. "e.g. 720 mm" came back as the width of a gap the user had said was 2 m.
enum OnDeviceToolDefinitions {

    /// What a small model is shown for a tool: its short definition, or the full one for a tool that
    /// has none, which is then cut to size as before.
    static func shown(name: String, description: String,
                      parameters: [String: Any]) -> (description: String, parameters: [String: Any]) {
        guard let short = all[name] else { return (description, parameters) }
        return (short.description, short.parameters)
    }

    static let all: [String: OnDeviceToolDefinition] = [
        // MARK: Everyday
        "get_datetime": .init("The date and time now.", [
            .text("timezone", "If elsewhere, e.g. Europe/London"),
        ]),
        "get_weather": .init("Weather, rain and forecast.", [
            .text("location", "Place, only if named"),
        ]),
        "where_am_i": .init("The user's street address or suburb."),
        "calendar": .init("Calendar events and appointments.", [
            .choice("action", ["today", "tomorrow", "next", "upcoming", "create", "move", "update", "delete", "undo"],
                    "upcoming: next 7 days", required: true),
            .text("title", "New event's title"),
            .text("search", "To change one: its title"),
            .text("current_date", "Day that one is on now"),
            .text("date", "New day: tomorrow, Friday or YYYY-MM-DD"),
            .text("start_time", "Clock time"),
            .integer("duration_minutes"),
        ]),
        "reminder": .init("Remind the user to do something. Their to-do list.", [
            .choice("action", ["create", "list", "complete"], required: true),
            .text("title", "What to remember"),
            .text("due_at", "ISO 8601, if said"),
        ]),
        "set_timer": .init("Count down a length of time.", [
            .integer("seconds", "10 minutes is 600", required: true),
        ]),
        "set_alarm": .init("Set or cancel an alarm, or wake the user.", [
            .choice("action", ["set", "list", "cancel", "cancel_all"]),
            .text("time", "Clock time, AM or PM"),
            .text("date", "tomorrow or YYYY-MM-DD"),
            .text("repeat", "weekdays, or day names"),
        ]),
        "calculate": .init("Work out a sum or percentage.", [
            .text("expression", "e.g. 240 * 0.18", required: true),
        ]),
        "flashlight": .init("Turn the phone's torch on or off.", [
            .choice("action", ["on", "off"], required: true),
        ]),
        "brightness": .init("Make the phone's screen brighter or dimmer.", [
            .text("level", "0 to 100, up or down", required: true),
        ]),
        "music_control": .init("Play, pause or skip music.", [
            .choice("action", ["play", "pause", "next", "previous", "now_playing", "volume_up", "volume_down"], "next: skip",
                    required: true),
            .text("query", "Song or artist, if named"),
        ]),
        "step_count": .init("Steps, distance walked and floors climbed today."),
        "health_summary": .init("The user's heart rate, or last night's sleep.", [
            .choice("metric", ["heart_rate", "sleep"], required: true),
        ]),
        "device_info": .init("The phone's battery level and storage."),
        "activity": .init("Jobs this assistant did, will do, or needs the user for.", [
            .choice("action", ["today", "next", "waiting"], required: true),
        ]),
        "remember_scene": .init("Save or remember what the user is looking at now.", [
            .text("note", "The user's own words for it"),
        ]),
        "memory_search": .init("Recall what the user told you on an earlier day.", [
            .text("query", required: true),
        ]),
        "size_check": .init("Work out if an item fits a gap or doorway. Only sizes the user said, with units.", [
            .text("space_width", "Number and unit"),
            .text("space_height"),
            .text("space_depth"),
            .text("item_width"),
            .text("item_height"),
            .text("item_depth"),
        ]),
        "keep_asking": .init("Nag or keep asking the user until something is done.", [
            .choice("action", ["add", "list", "done", "stop_today", "remove"], "add to start",
                    required: true),
            .text("title", "What to ask about"),
            .text("first_ask", "Start time, if said"),
            .integer("interval_minutes"),
        ]),
        "web_search": .init("Search the web for news, prices, scores, shop hours. Not for facts you know.", [
            .text("query", required: true),
        ]),

        // MARK: Field Assist
        "field_session": .init("Start, pause, resume or end a Field Assist job. End only when told to.", [
            .choice("action", ["start", "pause", "resume", "end", "status"], required: true),
            .choice("outcome", ["resolved", "unresolved", "deferred", "escalated", "cancelled"], "For end, as said"),
        ]),
        "deliver_report": .init("Send the job's report.", [
            .choice("channel", ["email", "messages", "whatsapp", "telegram", "share", "endpoint", "workiz"], "Only if named"),
            .text("to", "Name, email or phone number, if said"),
        ]),
        "table_lookup": .init("Read one value from a table in the manuals. Say it exactly as printed, with its page.", [
            .text("table", "Number or title", required: true),
            .text("row", "Row heading", required: true),
            .text("column", "Column heading"),
            .text("document", "Book, if named"),
        ]),

        // MARK: Manuals
        "manual_figure": .init("Open a figure, table or page of a manual by its number.", [
            .text("figure", "Its number, as said"),
            .text("printed_page", "Page number"),
            .text("document", "Manual, if named"),
        ]),
        "show_source": .init("Open the manual page your last answer came from.", [
            .text("which", "first, second, last, all or table"),
        ]),
    ]
}
