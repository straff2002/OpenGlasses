import AVFoundation
import Foundation
import UserNotifications

/// Whether an agent, or a calendar, place or trip reminder, may be heard now, given where the sound would come out.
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
}

/// An agent's message as a notification, when it would otherwise be said through the phone's speaker.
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
