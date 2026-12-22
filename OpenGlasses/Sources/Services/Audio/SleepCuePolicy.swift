import Foundation

/// The sound of the assistant going to sleep (Plan ON): a yawn made of tones, a slow fall that
/// gets longer and lower as it goes. `TextToSpeechService.playSleepCue()` is the one place that
/// plays it, so a recorded yawn can take over there.
///
/// Told apart from every other falling sound the app makes by its length: they are two or three
/// quick notes, this is four that run into each other for over a second. Every pitch stays
/// inside the 300–3400 Hz a Bluetooth call carries.
enum SleepCuePolicy {

    typealias Note = GlassesLinkCuePolicy.Note

    /// G♯5, D♯5, B4 less a quarter tone, F4.
    static let notes: [Note] = [
        Note(start: 0.00, frequency: 831, duration: 0.22),
        Note(start: 0.21, frequency: 622, duration: 0.27),
        Note(start: 0.47, frequency: 480, duration: 0.33),
        Note(start: 0.79, frequency: 349, duration: 0.46),
    ]

    /// Softer than the other earcons' 0.7: it is the last thing heard at night.
    static let volume: Float = 0.5

    static var seconds: TimeInterval { notes.map(\.end).max() ?? 0 }
}
