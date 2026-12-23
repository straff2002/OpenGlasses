import Foundation

/// A sound ready for a player.
struct SoundClip: Equatable, Sendable {
    let data: Data
    let volume: Float
    let seconds: TimeInterval
}

/// Decides what each moment of a conversation plays, and has it ready (Plan OO §10).
/// `TextToSpeechService` is the one place that asks, and plays the answer.
@MainActor
final class ConversationSoundPlayer {

    enum Playback: Equatable {
        case silent
        /// The sound the app has always made, played by the code that always played it.
        case standard
        case clip(SoundClip)
    }

    private let store: SoundStore
    private let callLink: @MainActor () -> Bool
    private let thinkingSoundOn: @MainActor () -> Bool
    private var built: [String: SoundClip] = [:]
    /// The wearer's sounds, as last read. Dropped when the sound they were read for is replaced.
    private var own: [ConversationSound: (id: UUID, clip: SoundClip)] = [:]

    init(store: SoundStore? = nil,
         callLink: @escaping @MainActor () -> Bool = { ThinkingSoundVoicing.current == .callLink },
         thinkingSoundOn: @escaping @MainActor () -> Bool = { Config.thinkingSoundEnabled }) {
        self.store = store ?? .shared
        self.callLink = callLink
        self.thinkingSoundOn = thinkingSoundOn
    }

    /// What `moment` plays now. The route is read each time: it can change between turns.
    func playback(for moment: ConversationSound) -> Playback {
        store.loadIfNeeded()
        if store.profile.ownSound(for: moment) == nil { own[moment] = nil }
        let pick = ConversationSoundResolver.pick(
            for: moment, profile: store.profile, thinkingSoundOn: thinkingSoundOn(), callLink: callLink(),
            readable: { self.clip(of: $0, for: moment) != nil })
        switch pick {
        case .silent: return .silent
        case .builtIn(let set): return playback(of: set, for: moment)
        case .own(let sound): return clip(of: sound, for: moment).map(Playback.clip) ?? substitute(for: moment)
        }
    }

    /// The set's sound, for when the wearer's own can't be played.
    func substitute(for moment: ConversationSound) -> Playback { playback(of: store.profile.soundSet, for: moment) }

    /// A set's sound for a moment, whatever is chosen: what its play button plays.
    func playback(of set: SoundSet, for moment: ConversationSound) -> Playback {
        let key = "\(set.rawValue)-\(moment.rawValue)"
        if let ready = built[key] { return .clip(ready) }
        guard let samples = SoundSetCatalog.samples(moment, in: set) else { return .standard }
        let clip = SoundClip(data: ThinkingSoundVoicing.wav(samples, sampleRate: SoundSetCatalog.sampleRate),
                             volume: moment == .working ? ThinkingSoundVoicing.playerVolume : 0.7,
                             seconds: Double(samples.count) / SoundSetCatalog.sampleRate)
        built[key] = clip
        return .clip(clip)
    }

    /// A sound just prepared, before it is saved.
    static func clip(of prepared: SoundPreparation.Prepared, for moment: ConversationSound) -> SoundClip {
        SoundClip(data: prepared.wav, volume: SoundPreparation.playerVolume(for: moment), seconds: prepared.seconds)
    }

    /// The wearer's sound, or nil when its file has gone or isn't one of ours.
    func clip(of sound: OwnSound, for moment: ConversationSound) -> SoundClip? {
        if let kept = own[moment], kept.id == sound.id { return kept.clip }
        own[moment] = nil
        guard let data = store.data(for: sound), data.count > 44, data.starts(with: Array("RIFF".utf8)) else { return nil }
        let clip = SoundClip(data: data, volume: SoundPreparation.playerVolume(for: moment), seconds: sound.seconds)
        own[moment] = (sound.id, clip)
        return clip
    }
}
