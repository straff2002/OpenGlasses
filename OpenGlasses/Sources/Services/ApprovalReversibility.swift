import Foundation

/// Whether what an approval allows can be called back once it is done (Plan NC §1).
///
/// A pinch on the focused button is the cheapest press on the glasses, and a stray one is easy to
/// make. For an ask the app cannot undo, the approval card therefore opens on **Deny**; for one it
/// can, on **Approve**.
///
/// An ask is irreversible when what it does leaves the phone, or changes the physical world, and
/// the app cannot take it back: a message sent, a call placed, data shared, a lock opened, a
/// command or Shortcut run, something deleted or signed off. **Whatever the table does not name is
/// irreversible**, so a new tool, or a call with arguments nobody expected, starts on Deny.
enum ApprovalReversibility: Equatable, Sendable {
    case reversible
    case irreversible

    /// Tools whose every call can be undone.
    private static let reversibleTools: Set<String> = ["save_note"]

    /// The reversible calls of the other tools, by the `action` they carry.
    private static let reversibleActions: [String: Set<String>] = [
        "project_note": ["save", "add", "note"],
        "contextual_note": ["save", "note", "remember"],
        "reminder": ["create", "add", "set"],
        "keep_asking": ["add", "create", "set"],
        "watch": ["add", "create", "set", "pause", "resume"],
        // A changed day is put back with "usual"; a new pattern or none loses the old one.
        "shifts": ["change", "swap"],
        // Only a new event: moving or deleting one that has other people on it tells them.
        "calendar": ["create", "add"],
        "music_control": ["play", "resume", "pause", "stop", "toggle", "play_pause", "next", "skip",
                          "previous", "prev", "back", "shuffle", "volume_up", "volume_down", "volume_set"],
        // HomeKit's on/off reaches lights, switches, fans and outlets only; a scene can do anything.
        "smart_home": ["on", "off", "toggle", "set", "brightness", "temperature"],
        "home_assistant": ["toggle", "call_service"],
    ]

    /// Home Assistant domains whose services can be put back: lights, media, the thermostat.
    private static let reversibleHomeDomains: Set<String> = ["light", "media_player", "climate"]

    /// Words in a HomeKit device's name that make switching it a security matter ("Garage switch").
    private static let securityWords = ["garage", "gate", "door", "lock", "alarm", "security"]

    static func classify(toolName: String, args: [String: Any] = [:]) -> ApprovalReversibility {
        if reversibleTools.contains(toolName) { return .reversible }
        guard let action = (args["action"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
            reversibleActions[toolName]?.contains(action) == true else { return .irreversible }
        // The safety floor's own list (locks, covers, garages, alarms) is never reversible.
        if case .requiresConfirmation = HighImpactToolPolicy.evaluate(tool: toolName, args: args) {
            return .irreversible
        }
        switch toolName {
        case "smart_home":
            let device = (args["device"] as? String ?? "").lowercased()
            return securityWords.contains(where: device.contains) ? .irreversible : .reversible
        case "home_assistant":
            let parts = (args["entity_id"] as? String ?? "").lowercased().split(separator: ".")
            guard parts.count == 2, reversibleHomeDomains.contains(String(parts[0])) else { return .irreversible }
            return .reversible
        default:
            return .reversible
        }
    }
}
