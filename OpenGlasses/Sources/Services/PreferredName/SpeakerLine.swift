import Foundation

/// The one line every prompt uses to say who is speaking to the assistant (Plan NP).
///
/// It used to say *Address them directly as "you"*, in three copies. Apple's on-device model read
/// the quoted word as a name ("Good morning, you"). The line without a name now asks for the second
/// person and never mentions the word "you" at all, not even to forbid it (decision 3, 2026-12-02):
/// a small model can drop the "never" and keep the word. With a name, it gives the name as a quoted
/// value and says to use it only now and then.
///
/// `SpeakerLineGuardTests` fails on any other speaker line in `OpenGlasses/Sources`.
enum SpeakerLine {

    /// Where the prompt is going, which decides whether the name may be in it (decision 2).
    enum Route: Equatable, Sendable {
        /// A model that runs on this phone: Apple's, or a local MLX/GGUF model.
        case onDevice
        /// A model at a provider: Direct-mode cloud prompts and the live sessions.
        case cloud
    }

    /// The speaker line for `name` (already validated, or `nil`) on `device`.
    static func text(name: String?, device: AssistantIdentity.Device, assistantName: String) -> String {
        let speaker = device == .glasses ? "the user wearing the glasses" : "the user"
        let own = "Never address \(assistantName) — that is your own name."
        guard let name, !name.isEmpty else {
            return "The person speaking to you is \(speaker). Speak to them in the second person. \(own)"
        }
        // "Only now and then" was not enough: on the phone (2026-12-02) Apple's model used the name in
        // almost every reply. Say how rarely, and that most replies have no name.
        return "The person speaking to you is \(speaker), whose name is \"\(name)\". "
            + "Speak to them in the second person. Use their name rarely: at most once in a conversation, "
            + "for example when greeting them. Most replies should not include it. \(own)"
    }

    /// The name a prompt on `route` may carry: none in Medical Compliance mode on a cloud route,
    /// where a name next to health talk is an identifier (decision 2). On-device routes keep it.
    static func name(stored: String?, route: Route, medicalCompliance: Bool) -> String? {
        if route == .cloud && medicalCompliance { return nil }
        return stored
    }

    /// The line for the current settings: the stored name, the Medical Compliance rule and the
    /// assistant's current name.
    static func current(device: AssistantIdentity.Device, route: Route) -> String {
        text(name: name(stored: Config.preferredName, route: route, medicalCompliance: Config.hipaaMode),
             device: device, assistantName: Config.assistantName)
    }
}
