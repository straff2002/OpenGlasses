import Foundation
import UserNotifications

/// The notification that asks whether an agent may do something (Plan OB P2): Allow opens the app,
/// Don't allow answers without opening it.
///
/// It names the agent and what it wants to do, never the agent's words: those are read in the app,
/// behind the lock. `og_subject` is the ask's opaque id.
enum AgentApprovalNotice {

    static let allowID = "avenkin.agent-allow"
    static let refuseID = "avenkin.agent-refuse"

    static let category = NotificationCategorySpec(
        id: "avenkin.agent-approval",
        actions: [
            NotificationActionSpec(id: allowID, title: String(localized: "Allow"), opensApp: true, destructive: false),
            NotificationActionSpec(id: refuseID, title: String(localized: "Don't allow"), opensApp: false, destructive: false),
        ]
    )

    static func requestID(for askID: String) -> String { "avenkin.agent-approval." + askID }

    static func body(for ask: AgentRelayAsk) -> String {
        switch ask.tool {
        case .addReminder: return String(localized: "\(ask.addressName) wants to set a reminder.")
        case .addNote: return String(localized: "\(ask.addressName) wants to add a note.")
        case .tellWearer: return String(localized: "\(ask.addressName) wants to tell you something.")
        default: return String(localized: "\(ask.addressName) wants to use Avenkin.")
        }
    }

    static func content(for ask: AgentRelayAsk) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Allow this?", comment: "Notification title: an agent wants to do something.")
        content.body = body(for: ask)
        content.sound = .default
        content.categoryIdentifier = category.id
        content.userInfo = [NotificationActionCatalog.subjectKey: ask.id]
        return content
    }

    /// Asks iOS for permission to post these, for the screen where the wearer connects an agent.
    /// Without it an ask is answered on the screen only.
    @MainActor
    static func requestPermission(center: UNUserNotificationCenter = .current()) async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
    }

    /// What a press answers, or nil for a button or subject that isn't one of these.
    static func answer(from press: NotificationActionPress) -> (askID: String, allow: Bool)? {
        guard press.categoryID == category.id, let askID = press.subject, !askID.isEmpty else { return nil }
        switch press.actionID {
        case allowID: return (askID, true)
        case refuseID: return (askID, false)
        default: return nil
        }
    }
}
