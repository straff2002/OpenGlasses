import AVFoundation

/// When the phone's own microphone may be asked to leave out what the phone's own loudspeaker is
/// playing, and when that can be believed (Plan FE, "Talking over the phone's loudspeaker").
///
/// A reply on the loudspeaker is the loudest thing the phone's microphone hears, so `BargeInPolicy`
/// lets only "stop" and the wake phrase cut it off. iOS 18.2 added a session option for exactly this
/// pair, built-in mic and built-in speaker, on some iPhones from 2024 on. Apple documents it for
/// `.playAndRecord` in mode `.default`, the shape a conversation already uses. It is a preference:
/// iOS may accept it and not honour it, and may drop it when the route changes. So asking and
/// believing are two questions, and the second is answered from the session each time.
enum EchoCancelledInputPolicy {

    /// What came of asking, for the log and the Developer panel.
    enum Outcome: String, Equatable {
        case on
        /// This iPhone, or this shape of session, has no such option.
        case unavailable
        /// Asked for, and iOS did not turn it on for the current route.
        case notHonoured
    }

    /// Ask only for a conversation on the phone's mic. The Bluetooth routes cancel their own echo and
    /// must not have their session touched for this, and the idle listener waits with nothing playing.
    static func wanted(switchOn: Bool, route: MicRoute) -> Bool {
        switchOn && route == .phone
    }

    static func outcome(available: Bool, enabled: Bool) -> Outcome {
        if enabled { return .on }
        return available ? .notHonoured : .unavailable
    }

    /// Whether iOS is cancelling the echo on **this** route: it says so, and the route is the one pair
    /// the option is for. With any other output or input beside them the answer is no, whatever the
    /// session reports, because a wrong yes cuts every reply off on its own voice.
    static func covers(enabled: Bool, inputs: [AVAudioSession.Port], outputs: [AVAudioSession.Port]) -> Bool {
        enabled && inputs == [.builtInMic] && outputs == [.builtInSpeaker]
    }
}
