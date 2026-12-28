import AVFoundation
import Foundation
import UserNotifications

/// Whether something said unprompted may be heard now, given where the sound would come out: an agent,
/// a calendar, place or trip reminder, the My Day briefing, the digest, a memory suggestion, a price
/// drop or a stream's chat.
///
/// These speak unprompted, and the glasses being connected says nothing about the audio: with no
/// Bluetooth or wired output, their words come out of the phone, often in a pocket. There they are a
/// notification instead, unless the wearer has turned on Speaker Mode. The answer to something the
/// wearer asked is neither and is said wherever they are listening.
enum AgentSpeechRoute {
    static func maySpeak(outputs: [AVAudioSession.Port], speakerMode: Bool) -> Bool {
        speakerMode || !HintOutputRoute.isPhoneSpeaker(outputs: outputs)
    }

    /// Read each time something is about to be said, never kept.
    static var maySpeakNow: Bool {
        maySpeak(outputs: AVAudioSession.sharedInstance().currentRoute.outputs.map(\.portType),
                 speakerMode: Config.agentSpeakerModeEnabled)
    }

    /// Say it, or post it when saying it would come out of the phone. One or the other, never both.
    @MainActor
    static func say(orPost request: @autoclosure () -> UNNotificationRequest, maySpeak: Bool = maySpeakNow,
                    aloud: () async -> Void,
                    post: (UNNotificationRequest) -> Void = { AgentMessageNotification.postToCenter($0) }) async {
        guard maySpeak else { return post(request()) }
        await aloud()
    }
}

/// An agent's message, or something else said unprompted, as a notification when it would otherwise be
/// said through the phone's speaker.
enum AgentMessageNotification {
    static let identifierPrefix = "avenkin.agent-message."
    static let threadIdentifier = "avenkin.agent-message"
    static let logReason = PrivacyToken("agentMessage")

    /// - Parameter name: who it is from; nil for the app's own agent.
    static func request(id: String = UUID().uuidString, from name: String?, message: String,
                        sound: Bool = true) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = name ?? String(localized: "Agent")
        content.body = message
        content.sound = sound ? .default : nil
        content.threadIdentifier = threadIdentifier
        return UNNotificationRequest(identifier: identifierPrefix + id, content: content, trigger: nil)
    }

    static func postToCenter(_ request: UNNotificationRequest) {
        UNUserNotificationCenter.current().add(request) { error in
            if let error {
                PrivacyLog.agent(.notifications, .taskFailed, reason: logReason, error: SafeErrorSummary(error))
            }
        }
    }
}

/// A stream's chat while it can't be read aloud: one notification that holds the latest line. Each
/// line replaces the one before it without a sound or lighting the screen, so a busy chat is neither
/// a buzzing pocket nor a full list. Taken away when the stream ends.
enum StreamChatNotification {
    static let identifier = "avenkin.stream-chat"

    static func request(line: String) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Stream chat")
        content.body = line
        content.interruptionLevel = .passive
        content.threadIdentifier = identifier
        return UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
    }

    static func clear() {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [identifier])
        center.removeDeliveredNotifications(withIdentifiers: [identifier])
    }
}
