import Foundation

/// The sound of the assistant going to sleep (Plan ON): a recorded yawn, with a yawn made of tones
/// behind it for when the file is missing or unreadable. `TextToSpeechService.playSleepCue()` is
/// the one place that plays either.
///
/// The tones are a slow fall that gets longer and lower as it goes, told apart from every other
/// falling sound the app makes by its length: they are two or three quick notes, this is four that
/// run into each other for over a second. Every pitch stays inside the 300–3400 Hz a Bluetooth
/// call carries.
enum SleepCuePolicy {

    typealias Note = GlassesLinkCuePolicy.Note

    /// "Yawn (Male)" by DrFortyseven, freesound.org sound 240139, Creative Commons 0 (public
    /// domain), trimmed to one yawn and levelled.
    static var recordingURL: URL? { Bundle.main.url(forResource: "sleep-yawn", withExtension: "wav") }

    /// How long the recording lasts. `SleepCuePolicyTests` checks it against the file.
    static let recordingSeconds: TimeInterval = 2.02

    /// G♯5, D♯5, B4 less a quarter tone, F4.
    static let notes: [Note] = [
        Note(start: 0.00, frequency: 831, duration: 0.22),
        Note(start: 0.21, frequency: 622, duration: 0.27),
        Note(start: 0.47, frequency: 480, duration: 0.33),
        Note(start: 0.79, frequency: 349, duration: 0.46),
    ]

    /// The other earcons' volume, for the yawn and the tones.
    static let volume: Float = 0.7

    static var seconds: TimeInterval { notes.map(\.end).max() ?? 0 }
}
