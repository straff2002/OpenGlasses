import Foundation

/// The sounds that never change, as the Sounds screen lists and plays them (Plan OO §3). A wearer
/// who finds their way by sound has learned these, so no choice reaches them: they are played by
/// their own calls in `TextToSpeechService`, none of which reads `SoundStore`.
enum FixedSound: String, CaseIterable, Identifiable, Sendable {
    case photo, agentMessage, done, glassesConnected, glassesLost, connectionBack, failed

    var id: String { rawValue }

    /// Only heard with glasses, so left out where this copy of the app has none.
    var needsGlasses: Bool { self == .glassesConnected || self == .glassesLost }

    var title: String {
        switch self {
        case .photo: return String(localized: "Taking a Photo")
        case .agentMessage: return String(localized: "Message from an Agent")
        case .done: return String(localized: "Done")
        case .glassesConnected: return String(localized: "Glasses Connected")
        case .glassesLost: return String(localized: "Glasses Disconnected")
        case .connectionBack: return String(localized: "Connection Back")
        case .failed: return String(localized: "Something Failed")
        }
    }
}
