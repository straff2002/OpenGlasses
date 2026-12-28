import Foundation

/// "When I get out of the car, remind me to take the parcel in" (Plan PC). `CarReminderService` hears
/// about the car and says what is due; this sets, lists and removes.
struct CarReminderTool: NativeTool {
    let name = "car_reminder"
    let description = "Remind the user of something when they get in or out of their car, once or every time. For 'when I get out of the car, remind me to…', 'next time I'm in the car' and 'every time I leave the car'. For arriving at or leaving a place use geofence; for a time of day use reminder."
    let parametersSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "action": ["type": "string", "enum": ["create", "list", "delete", "clear"],
                       "description": "What to do: 'create' (default), 'list', 'delete' one by its words, or 'clear' all"],
            "message": ["type": "string",
                        "description": "What to say, worded to the user, such as 'Take the parcel in'. For delete: words from the reminder"],
            "when": ["type": "string", "enum": ["getting_in", "getting_out"],
                     "description": "Which moment. Required for create"],
            "repeats": ["type": "boolean", "description": "True only when the user wants it every time. Default false: said once"],
        ],
        "required": [] as [String],
    ]

    var service: CarReminderService = .shared

    /// Added to a new reminder until this phone has been told about that moment.
    static func setUp(for event: CarEvent) -> String {
        let link = event == .gettingIn ? "connects" : "disconnects"
        let choice = event == .gettingIn ? "Getting In" : "Getting Out"
        return "Avenkin has never been told about this moment on this phone, so tell the user it may not come up until "
            + "they set this up once, in the Shortcuts app: a new automation for CarPlay, or for the car's Bluetooth, "
            + "when it \(link), set to run immediately, with the Avenkin action \"Tell Avenkin About the Car\" set to "
            + "\(choice)."
    }

    func execute(args: [String: Any]) async throws -> String {
        ActivityToolReporting.title("Didn't change your car reminders")
        let message = (args["message"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var book = service.book
        switch (args["action"] as? String ?? "create").lowercased() {
        case "list":
            ActivityToolReporting.noRow()
            guard !book.reminders.isEmpty else { return "No car reminders are set." }
            return book.reminders.map {
                "When you \($0.event.phrase)\($0.repeats ? ", every time" : ""): \($0.message)"
            }.joined(separator: "\n")

        case "delete":
            guard !message.isEmpty else { return "Which car reminder should be removed?" }
            let gone = book.remove(matching: message)
            guard !gone.isEmpty else { return "No car reminder has those words. Use action 'list' to see them." }
            service.book = book
            ActivityToolReporting.title("Removed a car reminder")
            return "Removed: \(gone.map(\.message).joined(separator: "; "))."

        case "clear":
            let count = book.removeAll()
            guard count > 0 else { return "No car reminders are set." }
            service.book = book
            ActivityToolReporting.title("Removed your car reminders")
            return "Removed all \(count) car reminders."

        case "create":
            guard !message.isEmpty else { return "What should the reminder say?" }
            guard let event = (args["when"] as? String).flatMap({ CarEvent(rawValue: $0.lowercased()) }) else {
                return "Should that be when they get in the car, or when they get out?"
            }
            let repeats = args["repeats"] as? Bool ?? false
            switch book.add(message: message, event: event, repeats: repeats) {
            case .alreadyThere: return "That car reminder is already set."
            case .full: return "There are already \(CarReminderBook.mostKept) car reminders. Remove one first."
            case .added: break
            }
            service.book = book
            ActivityToolReporting.title("Set a car reminder for you")
            let set = "Set for \(repeats ? "every time" : "the next time") you \(event.phrase): \(message)."
            return book.heard.contains(event) ? set : set + " " + Self.setUp(for: event)

        default:
            return "Unknown action. Use create, list, delete or clear."
        }
    }
}
