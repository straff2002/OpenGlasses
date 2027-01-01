import Foundation

/// What a notification Avenkin has just read aloud said, for when the wearer asks about it.
///
/// Offered only while there is one to ask about, so the definition itself is what tells the model
/// that something was read out. The words go to the model when it calls this, and not before. Other
/// people wrote them: `PromptInjectionPolicy` frames the result as untrusted.
@MainActor
final class SpokenNotificationTool: NativeTool, ConditionallyOfferedTool {
    nonisolated static let toolName = "spoken_notification"

    let name = "spoken_notification"
    let description = """
    In the last few minutes a notification from another app was read aloud to the user, and you have \
    not seen its words. Call this first when what the user says may be about it, such as 'what did \
    she say?', 'who was that?', 'say that again', 'reply to that' or 'remind me about that'. Returns \
    what was read aloud, newest first, with how long ago. Don't call it or mention the notification \
    when they ask about something else.
    """
    let parametersSchema: [String: Any] = [
        "type": "object",
        "properties": [String: Any](),
        "required": [] as [String],
    ]

    static let nothingRecent = "No notification has been read aloud in the last five minutes, and older ones "
        + "are not kept. The user can find it in Notification Center."

    private let notifications: SpokenNotifications
    private let clock: () -> Date

    init(notifications: SpokenNotifications? = nil, clock: @escaping () -> Date = Date.init) {
        self.notifications = notifications ?? .shared
        self.clock = clock
    }

    var isOfferedNow: Bool { !notifications.recent.isEmpty }

    func execute(args: [String: Any]) async throws -> String {
        let recent = notifications.recent
        guard !recent.isEmpty else { return Self.nothingRecent }
        let now = clock()
        let lines = recent.map { "- \(Self.age(now.timeIntervalSince($0.at))): \($0.words)" }
        return "Read aloud to the user, newest first. Each is cut at \(NotificationReadout.maxCharacters) characters.\n"
            + lines.joined(separator: "\n")
    }

    nonisolated static func age(_ seconds: TimeInterval) -> String {
        let minutes = Int(seconds / 60)
        switch minutes {
        case ..<1: return "Just now"
        case 1: return "1 minute ago"
        default: return "\(minutes) minutes ago"
        }
    }
}
