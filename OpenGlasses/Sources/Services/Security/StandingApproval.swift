import Foundation

/// One thing the wearer can say "always" to, as the approval card offers it.
struct StandingApprovalOption: Equatable, Identifiable, Sendable {
    /// What a later call has to match. Never shown.
    let key: String
    /// What the wearer is agreeing to, in words: "messages to Mom".
    let title: String
    /// The definition agreed to, for a tool written outside the app. It asks again when that changes.
    var definitionDigest: String? = nil
    /// Everything in the home at once. Never what a plain "always" means.
    var isWholeHome = false

    var id: String { key }
}

/// What the standing-yes rule needs to know about one call that is about to ask.
struct StandingApprovalCall {
    let tool: String
    let args: [String: Any]
    let seam: ToolDispatchSeam
    let definitionDigest: String
    /// The server's name, for one of its tools.
    var serverLabel: String? = nil
    /// The ready-made Shortcut, for one of those.
    var shortcutEntry: ShortcutEntry? = nil
    /// What a ready-made Shortcut will be handed, with the person in it settled.
    var settledInput: String? = nil
    /// What a HomeKit scene would change, where the home could be read: true when that includes a
    /// lock, a door or an alarm, nil when it could not be told.
    var sceneTouchesSecurity: Bool? = nil
    /// What the home calls the Home Assistant device this would reach, where that is known: its id
    /// can be "switch.shelly_1" and its name "Garage Door".
    var homeDeviceName: String? = nil
}

/// Which approvals can be answered "always", and what each answer covers.
///
/// Everything that asks can be, except locks, doors, garages and alarms, which ask every time
/// (owner, 2026-12-29), and overriding a procedure's rule, where each yes is part of the job's
/// record. The same function offers an answer and recognises it later, so a call is let through only
/// on an option its own card would have shown.
///
/// Each option is narrow: one person, one Shortcut, one device. The home also has one wide option.
enum StandingApprovalPolicy {

    static let wholeHomeKey = "home|*"

    /// Narrowest first. Empty when this call always asks.
    static func options(for call: StandingApprovalCall) -> [StandingApprovalOption] {
        if case .requiresConfirmation = HighImpactToolPolicy.evaluate(tool: call.tool, args: call.args) { return [] }
        if case .native = call.seam { return native(call) }
        return external(call)
    }

    /// Whether a yes given before covers this call.
    static func match(_ options: [StandingApprovalOption], in rules: [StandingApprovalRule]) -> StandingApprovalRule? {
        for option in options {
            if let rule = rules.first(where: { $0.key == option.key && $0.definitionDigest == option.definitionDigest }) {
                return rule
            }
        }
        return nil
    }

    // MARK: - Ours

    private static func native(_ call: StandingApprovalCall) -> [StandingApprovalOption] {
        func text(_ key: String) -> String? {
            guard let value = call.args[key] as? String else { return nil }
            let trimmed = CanonicalArgumentDigest.canonicalText(value)
            return trimmed.isEmpty ? nil : trimmed
        }
        let action = text("action")?.lowercased()

        if let entry = call.shortcutEntry { return shortcutEntry(entry, call) }

        switch call.tool {
        case "smart_home": return homeKit(call, action: action, device: text("device"), value: text("value"))
        case "home_assistant":
            return homeAssistant(call, action: action, entity: text("entity_id"), command: text("text"))

        case "send_message":
            guard let to = text("to") else { return [] }
            return [option(call, [to], String(localized: "messages to \(to)", comment: "Follows “Always allow:”. The value is a person or number."))]
        case "send_via":
            let channel = text("channel")?.lowercased() ?? ""
            guard let to = text("to"), !channel.isEmpty else { return [] }
            return [option(call, [channel, to], String(localized: "\(channel) messages to \(to)", comment: "Follows “Always allow:”. The values are an app, such as WhatsApp, and a person."))]
        case "phone_call":
            guard let number = text("number") else { return [] }
            return [option(call, [number], String(localized: "calls to \(number)", comment: "Follows “Always allow:”. The value is a person or number."))]
        case "send_picture":
            guard let to = text("to") else {
                return [option(call, [""], String(localized: "pictures, when you don't say where to", comment: "Follows “Always allow:”."))]
            }
            return [option(call, [to], String(localized: "pictures to \(to)", comment: "Follows “Always allow:”. The value is an agent or a computer."))]

        case "run_shortcut":
            guard let name = text("shortcut_name") ?? text("name"), !HomeSecurityWords.names(name),
                  !HomeSecurityWords.names(text("input") ?? "") else { return [] }
            return [option(call, [name], String(localized: "the Shortcut “\(name)”", comment: "Follows “Always allow:”."))]

        case "code_agent":
            let project = text("project")
            let computer = text("computer")
            // Going on with a past conversation is its own yes, one conversation at a time.
            let conversation = text("conversation")
            let title: String
            if let conversation {
                title = String(localized: "asking your computer in the conversation about “\(conversation)”", comment: "Follows “Always allow:”. The value is what a past conversation was about.")
            } else if computer != nil {
                title = project.map { String(localized: "asking your computer, in \($0)", comment: "Follows “Always allow:”. The value is a project.") }
                    ?? String(localized: "asking your computer, with no project named", comment: "Follows “Always allow:”.")
            } else {
                title = project.map { String(localized: "coding tasks on \($0)", comment: "Follows “Always allow:”. The value is a project.") }
                    ?? String(localized: "coding tasks with no project named", comment: "Follows “Always allow:”.")
            }
            return [option(call, ["start", project ?? "", computer ?? "", text("harness") ?? "", conversation ?? ""], title)]

        case "medical_export":
            guard let action else { return [] }
            return [option(call, [action, text("format") ?? ""],
                           String(localized: "sharing clinical data this way", comment: "Follows “Always allow:”."))]

        // The tool asks for itself once it has found the event, and offers `calendar(_:)` there.
        case "calendar" where action != "create" && action != "add": return []

        // The reason and the route are part of the job's record, so the person gives each one.
        case "procedure_runner": return []

        default:
            // The rest are told apart by what they do and who it goes to.
            let who = text("to") ?? text("expert_name")
            let how = text("channel") ?? text("app") ?? text("via")
            let label = ToolPlainName.label(for: call.tool)
            let detail = [how, who].compactMap { $0 }.joined(separator: ", ")
            return [option(call, [action ?? "", how ?? "", who ?? ""], detail.isEmpty ? label : "\(label) (\(detail))")]
        }
    }

    private static func shortcutEntry(_ entry: ShortcutEntry, _ call: StandingApprovalCall) -> [StandingApprovalOption] {
        let tool = call.tool
        guard !HomeSecurityWords.names(entry.shortcutName) else { return [] }
        guard entry.effect == .sends else {
            return [StandingApprovalOption(key: key(["native", tool]),
                                           title: String(localized: "the Shortcut “\(entry.title)”", comment: "Follows “Always allow:”."))]
        }
        // One that sends is agreed to person by person, as a message is. The key is who that came to
        // rather than what was said, so a name that comes to mean someone else asks again.
        guard let input = entry.inputs.first(where: { $0.kind == .person }),
              let person = (call.args[input.name] as? String).map(CanonicalArgumentDigest.canonicalText),
              !person.isEmpty,
              let data = call.settledInput?.data(using: .utf8),
              let settled = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let who = settled[input.name] else { return [] }
        return [StandingApprovalOption(key: key(["native", tool, CanonicalArgumentDigest.digest([input.name: who])]),
                                       title: String(localized: "the Shortcut “\(entry.title)” for \(person)", comment: "Follows “Always allow:”. The last value is a person."))]
    }

    // MARK: - The home

    private static var wholeHome: StandingApprovalOption {
        StandingApprovalOption(key: wholeHomeKey,
                               title: String(localized: "the whole home, except locks, doors, garages and alarms", comment: "Follows “Always allow:”."),
                               isWholeHome: true)
    }

    /// The scene a `smart_home` call would set, as the tool reads it.
    static func sceneName(in args: [String: Any]) -> String? {
        guard (args["action"] as? String)?.lowercased() == "scene" else { return nil }
        let device = (args["device"] as? String) ?? ""
        let name = device.isEmpty ? (args["value"] as? String) ?? "" : device
        return name.isEmpty ? nil : name
    }

    private static func homeKit(_ call: StandingApprovalCall, action: String?, device: String?,
                                value: String?) -> [StandingApprovalOption] {
        guard let action, !HomeSecurityWords.names(device ?? ""), !HomeSecurityWords.names(value ?? "") else { return [] }
        switch action {
        case "scene":
            // A scene can lock or open anything, and its name need not say so.
            guard let name = sceneName(in: call.args), call.sceneTouchesSecurity == false else { return [] }
            return [StandingApprovalOption(key: key(["home", "scene", name]),
                                           title: String(localized: "the scene “\(name)”", comment: "Follows “Always allow:”. A smart home scene.")),
                    wholeHome]
        case "on", "off", "toggle", "set", "brightness", "temperature":
            guard let device else { return [wholeHome] }
            return [StandingApprovalOption(key: key(["home", "device", device]), title: device), wholeHome]
        default:
            return []
        }
    }

    /// What a Home Assistant id can be for a standing yes. A lock, a cover, an alarm, a group (which
    /// can hold any of them) and anything not named here asks every time.
    private static let homeDomains: Set<String> = [
        "light", "switch", "fan", "climate", "media_player", "input_boolean", "humidifier", "vacuum",
        "scene", "script", "automation", "water_heater", "remote", "number", "select", "button",
    ]

    /// Whether a standing yes can cover this device: by what it is, by its id, and by the name the
    /// home gives it. One whose name isn't known asks.
    static func coversHomeAssistant(entityID: String, name: String?) -> Bool {
        guard let name, !HomeSecurityWords.names(name) else { return false }
        let parts = entityID.lowercased().split(separator: ".")
        return parts.count == 2 && homeDomains.contains(String(parts[0])) && !HomeSecurityWords.names(entityID)
    }

    private static func homeAssistant(_ call: StandingApprovalCall, action: String?, entity: String?,
                                      command: String?) -> [StandingApprovalOption] {
        guard !HomeSecurityWords.names(in: call.args) else { return [] }
        switch action {
        case "toggle", "call_service", "run_automation":
            guard let entity, coversHomeAssistant(entityID: entity, name: call.homeDeviceName) else { return [] }
            let name = entity.split(separator: ".").last.map { $0.replacingOccurrences(of: "_", with: " ") } ?? entity
            return [StandingApprovalOption(key: key(["home", "entity", entity]), title: name), wholeHome]
        case "converse":
            guard let command else { return [] }
            return [StandingApprovalOption(key: key(["home", "command", command]),
                                           title: String(localized: "the home command “\(command)”", comment: "Follows “Always allow:”. The value is what was said to the smart home.")),
                    wholeHome]
        default:
            return []
        }
    }

    // MARK: - The calendar

    /// What "always" covers on one of the calendar's own questions. By what is done rather than by
    /// event: which event it is comes from its words, and the next one is always another.
    static func calendar(_ kind: CalendarQuestion.Kind) -> StandingApprovalOption {
        let title: String
        switch kind {
        case .changeWithGuests:
            title = String(localized: "changing calendar events that other people are on", comment: "Follows “Always allow:”.")
        case .deleteWithGuests:
            title = String(localized: "deleting calendar events that other people are on", comment: "Follows “Always allow:”.")
        case .deleteLater:
            title = String(localized: "deleting a repeating event and every later one", comment: "Follows “Always allow:”.")
        case .deleteLaterWithGuests:
            title = String(localized: "deleting a repeating event that other people are on, and every later one", comment: "Follows “Always allow:”.")
        }
        return StandingApprovalOption(key: key(["native", "calendar", kind.rawValue]), title: title)
    }

    // MARK: - Written elsewhere

    private static func external(_ call: StandingApprovalCall) -> [StandingApprovalOption] {
        // "server__tool": only the tool's half says what it does.
        let toolName = call.tool.range(of: "__").map { String(call.tool[$0.upperBound...]) } ?? call.tool
        guard !HomeSecurityWords.names(toolName), !HomeSecurityWords.names(in: call.args) else { return [] }
        let title: String
        switch call.seam {
        case .gateway:
            title = String(localized: "anything handed to the OpenClaw gateway", comment: "Follows “Always allow:”.")
        case .mcpServer:
            title = call.serverLabel.map { String(localized: "“\(toolName)” on \($0)", comment: "Follows “Always allow:”. A tool and the server it is on.") }
                ?? "“\(toolName)”"
        case .custom, .addOn, .native:
            title = "“\(ToolPlainName.label(for: call.tool))”"
        }
        // The gateway has one definition for everything, and what it is asked is in the arguments.
        let digest = call.seam == .gateway ? nil : call.definitionDigest
        let name = call.seam == .gateway ? "" : call.tool
        return [StandingApprovalOption(key: key([call.seam.identity, name]), title: title, definitionDigest: digest)]
    }

    // MARK: - Keys

    private static func option(_ call: StandingApprovalCall, _ parts: [String], _ title: String) -> StandingApprovalOption {
        StandingApprovalOption(key: key([call.seam.identity, call.tool] + parts), title: title)
    }

    /// Case and spacing don't make a different person or device. Each part is escaped, so no name
    /// can spell another key.
    static func key(_ parts: [String]) -> String {
        parts.map {
            CanonicalArgumentDigest.canonicalText($0).lowercased()
                .replacingOccurrences(of: "%", with: "%25").replacingOccurrences(of: "|", with: "%7C")
                .replacingOccurrences(of: "*", with: "%2A")
        }.joined(separator: "|")
    }
}

/// Whether the call now running was let through by a standing yes, rather than asked about.
///
/// The home tools match a spoken name to a device after the approval. Where that lands on a lock or
/// a door, a tool running under a standing yes stops and names the device, and the next call asks.
enum StandingApprovalScope {
    @TaskLocal static var isActive = false

    static func refusal(device: String) -> String {
        "Nothing was changed: that matched '\(device)', which may be a lock, a door, a garage or an alarm, and those "
            + "are always asked about. If that is the one the user meant, call this again with exactly '\(device)'; the user will be asked."
    }
}
