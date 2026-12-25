import Foundation

/// The tools a watch mode adds to its own session (Plan OR P1), so quiet, carry on and naming a
/// thing work in any language and in a sentence, where `WatchQuietCommand` reads only a bare
/// English command.
///
/// Declared per session beside the tool list, never a `NativeTool`: they mean nothing outside a
/// watch mode and must not reach Direct mode's prompt or its tool list.
enum WatchSessionTool {
    static let quiet = "watch_quiet"
    static let resume = "watch_resume"
    static let find = "find_something"
    static let stopLooking = "stop_looking"

    /// The argument of `find`.
    static let thingKey = "thing"

    enum Call: Equatable {
        case quiet
        case resume
        case find(String)
        case stopLooking
    }

    /// Silent has none: it says nothing unasked, so there is nothing to quieten.
    static func names(for mode: WatchMode) -> [String] {
        switch mode {
        case .silent: return []
        case .observation, .audioDescription: return [quiet, resume]
        case .findSomething: return [quiet, resume, find, stopLooking]
        }
    }

    static func declarations(for mode: WatchMode) -> [[String: Any]] {
        names(for: mode).map(declaration(named:))
    }

    /// The call a tool name and its arguments make in this mode, or nil when the mode has no such
    /// tool. A name the model invents is never run.
    static func call(name: String, args: [String: Any], mode: WatchMode) -> Call? {
        guard names(for: mode).contains(name) else { return nil }
        switch name {
        case quiet: return .quiet
        case resume: return .resume
        case stopLooking: return .stopLooking
        case find: return .find(args[thingKey] as? String ?? "")
        default: return nil
        }
    }

    /// What the model is told came of a call. Instructions to a model, so not localized.
    enum Result {
        static let quiet = "You will not be asked to speak until the wearer asks again. Say nothing more now."
        static let resumed = "You may speak again as this mode describes. Say nothing about this now."
        static let askWhat = "No thing was named. Ask the wearer what to look for."
        static let noPeople = "This app never looks for people. Tell the wearer that in one short sentence."
        static let stopped = "The search has stopped. Tell the wearer in a few words that you have stopped looking."

        static func looking(_ target: String) -> String {
            "Looking for: \(target). Tell the wearer in a few words that you are looking, and nothing else."
        }
    }

    // MARK: - Declarations

    /// Gemini refuses an object with no properties, and the OpenAI mapping needs a `parameters`
    /// value, so a tool with nothing to say keeps one optional property. Nothing reads it.
    private static func declaration(named name: String) -> [String: Any] {
        let reason: [String: Any] = ["type": "string", "description": "A few words on why. Optional."]
        var properties: [String: Any] = ["reason": reason]
        var parameters: [String: Any] = ["type": "object"]
        let description: String
        switch name {
        case quiet:
            description = "The wearer asked you to be quiet or to stop describing. Stops everything "
                + "that is said without being asked, until they ask for it again."
        case resume:
            description = "The wearer asked you to carry on or to start describing again."
        case stopLooking:
            description = "The wearer asked you to stop looking for the thing they named."
        default:
            description = "The wearer named a thing to look for through the camera. Never call it for "
                + "a person: this app does not look for people."
            let thing: [String: Any] = ["type": "string",
                                        "description": "The thing, in the wearer's words, such as \"my keys\"."]
            properties = [thingKey: thing]
            parameters["required"] = [thingKey]
        }
        parameters["properties"] = properties
        return ["name": name, "description": description, "parameters": parameters]
    }
}
