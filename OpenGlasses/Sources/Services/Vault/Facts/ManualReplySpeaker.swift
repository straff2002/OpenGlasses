import AVFoundation

/// Says a reply and keeps what was heard of its safety notes (Plan MV P1). The player is handed in,
/// so a test can end it any way playback ends.
@MainActor
enum ManualReplySpeaker {

    /// - Parameters:
    ///   - showWhole: puts the whole reply on the glasses before a shorter one is said, since what
    ///     is said is otherwise what they show.
    ///   - play: says the text, and returns how playback ended once it has.
    static func say(_ written: String, reply: ManualReply?, isShown: Bool, session: FieldSessionService,
                    watch: () -> any PlaybackWatching, showWhole: () -> Void,
                    play: (String) async -> SpeechDeliveryOutcome) async -> SpeechDeliveryOutcome {
        let speech = session.speech(for: written, reply: reply, isShown: isShown)
        if speech.isShortened { showWhole() }
        guard speech.counts != nil else { return await play(speech.text) }
        let playback = watch()
        let outcome = await play(speech.text)
        session.finishedSaying(speech, outcome: outcome, wasUnbroken: playback.end(), isCancelled: Task.isCancelled)
        return outcome
    }
}

/// Watches one playback for what its outcome can't say.
protocol PlaybackWatching {
    /// Stops watching. True when nothing broke into it.
    func end() -> Bool
}

/// Whether anything came between the phone's output and the technician while a reading played: the
/// volume at nothing, a call or an alarm, or what it played through going away. The player can
/// finish all the same.
final class UnbrokenPlaybackWatch: PlaybackWatching {

    private let center: NotificationCenter
    private let volume: () -> Float
    private let lock = NSLock()
    private var isBroken: Bool
    private var observers: [NSObjectProtocol] = []

    init(center: NotificationCenter = .default,
         volume: @escaping () -> Float = { AVAudioSession.sharedInstance().outputVolume },
         outputs: @escaping () -> [String] = { AVAudioSession.sharedInstance().currentRoute.outputs.map(\.uid) }) {
        self.center = center
        self.volume = volume
        isBroken = volume() <= 0
        // Delivered on the thread that posts them, so none can arrive after `end()` has answered.
        for name in [AVAudioSession.interruptionNotification, AVAudioSession.mediaServicesWereLostNotification,
                     AVAudioSession.mediaServicesWereResetNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                self?.markBroken()
            })
        }
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil,
                                            queue: nil) { [weak self] note in
            let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt)
                .flatMap(AVAudioSession.RouteChangeReason.init(rawValue:))
            guard reason == .oldDeviceUnavailable || reason == .noSuitableRouteForCategory else { return }
            let previous = note.userInfo?[AVAudioSessionRouteChangePreviousRouteKey] as? AVAudioSessionRouteDescription
            if Self.hasMoved(from: previous?.outputs.map(\.uid) ?? [], to: outputs()) { self?.markBroken() }
        })
    }

    deinit { stopObserving() }

    func end() -> Bool {
        stopObserving()
        if volume() <= 0 { markBroken() }
        lock.lock()
        defer { lock.unlock() }
        return !isBroken
    }

    private func stopObserving() {
        for observer in observers { center.removeObserver(observer) }
        observers = []
    }

    private func markBroken() {
        lock.lock()
        isBroken = true
        lock.unlock()
    }

    /// Whether playback went to another device. One headset's call link and its music link have the
    /// same address, so a reply moving between the two hasn't moved. With nothing to compare, it has.
    static func hasMoved(from previous: [String], to current: [String]) -> Bool {
        func device(_ uid: String) -> String { uid.split(separator: "-").first.map(String.init) ?? uid }
        return Set(previous.map(device)).isDisjoint(with: current.map(device))
    }
}
