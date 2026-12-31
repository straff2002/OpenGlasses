import AVFoundation

/// The audio session for a line the wearer didn't ask for: a notification, a reminder, an agent's
/// message. Pure; `WakeWordService` applies it.
///
/// Such a line needs no conversation microphone. Taking one moved the glasses to call quality, and
/// from the background, where iOS allows only a mixable session, the podcast then played on under the
/// voice. So the session keeps the idle listener's own microphone and Bluetooth mode, and asks for a
/// podcast to be paused instead.
struct SpokenLineSession: Equatable {
    let category: AVAudioSession.Category
    let mode: AVAudioSession.Mode
    let options: AVAudioSession.CategoryOptions

    var holdsMicrophone: Bool { category == .playAndRecord }

    /// What iOS allows from the background: podcasts and audiobooks are paused, anything else is lowered.
    static let pausingSpokenAudio: AVAudioSession.CategoryOptions =
        [.duckOthers, .interruptSpokenAudioAndMixWithOthers]

    /// - Parameter idle: where the listener waits now. With no listener, no microphone is held.
    static func session(idle: IdleAudioPlan, appInForeground: Bool) -> SpokenLineSession {
        guard idle.holdsSession else {
            return .init(category: .playback, mode: .voicePrompt,
                         options: appInForeground ? [] : pausingSpokenAudio)
        }
        // In front, everything else is paused, as it is for a conversation.
        let options = appInForeground
            ? idle.categoryOptions.subtracting([.mixWithOthers, .duckOthers])
            : idle.categoryOptions.union(pausingSpokenAudio)
        return .init(category: .playAndRecord, mode: idle.mode, options: options)
    }
}

extension SpeechSource {
    /// Said on the app's or someone else's initiative, with no turn to answer (`SpokenLineSession`).
    var isUnprompted: Bool { self == .alert || self == .agent }
}
