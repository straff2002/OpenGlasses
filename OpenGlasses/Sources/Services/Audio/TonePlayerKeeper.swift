import AVFoundation

/// One short tone, as `TonePlayerKeeper` drives it: `TonePlayer` in the app, a fake in tests.
protocol ToneSound: AnyObject, Sendable {
    /// Seconds of sound.
    var duration: TimeInterval { get }
    /// Called on the main actor when the player reports that the sound is over.
    @MainActor var onEnd: (@MainActor (TonePlayerKeeper.End) -> Void)? { get set }
    /// Start the sound. Called off the main thread; false when it did not start.
    func start() -> Bool
    /// Silence the sound and end its use of the audio system. Called off the main thread.
    func stop()
}

/// Plays the app's short tones and decides when each tone's player can be released.
///
/// Releasing an `AVAudioPlayer` that is still running is unsafe, on any thread. Its audio callback
/// asks the main thread to handle the finish without first keeping the player alive (seen in the
/// macOS build of AVFAudio), so a player being freed at that moment is called after it has gone.
/// Every tone therefore ends the same way, however it ended: stop it, which closes its audio
/// queue; hold it for `settle`, so a callback already on its way finds it alive; then release it
/// on the main thread.
///
/// - Starts and stops run one at a time, off the main thread (a start activates the audio
///   session). A tone's stop always follows its start.
/// - That work holds a `ToneSlot`, never the player, so it can't be the last thing holding one.
/// - A new tone cuts off the one before it. If that one hasn't begun to start, it never does, and
///   has nothing to stop. So even a start that never returns holds up only itself and the newest
///   tone.
/// - A tone that never reports an end is stopped `overdueGrace` after it should have finished. An
///   interruption ends this way too: iOS pauses the player, which still owns its audio queue, so
///   the interruption itself releases nothing.
@MainActor
final class TonePlayerKeeper {

    enum End: String {
        case finished, decodeFailed, notStarted, replaced, overdue
    }

    /// How long past its own length a started tone may go without reporting an end.
    nonisolated static let overdueGrace: TimeInterval = 5
    /// How long a stopped tone is held before it is released.
    nonisolated static let settle: TimeInterval = 1

    /// Runs `work` off the main thread, one piece at a time and in order, then `done` with its
    /// result on the main actor.
    typealias Worker = @MainActor (_ work: @escaping @Sendable () -> Bool,
                                   _ done: @escaping @MainActor @Sendable (Bool) -> Void) -> Void
    /// Runs an action on the main actor after a delay.
    typealias Timer = @MainActor (TimeInterval, _ action: @escaping @MainActor @Sendable () -> Void) -> Void

    private struct Tone {
        let slot: ToneSlot
        var ended = false
    }

    private let worker: Worker
    private let timer: Timer
    private var tones: [Int: Tone] = [:]
    private var lastID = 0
    /// What went wrong with the last tone to end, so a run of failures is logged once.
    private var loggedFailure: End?

    /// How many players are held.
    var heldCount: Int { tones.count }

    init(worker: @escaping Worker = TonePlayerKeeper.serialWorker(),
         timer: @escaping Timer = TonePlayerKeeper.mainTimer) {
        self.worker = worker
        self.timer = timer
    }

    /// Cut off the tone before this one and start `sound`.
    func play(_ sound: any ToneSound) {
        end(lastID, .replaced)

        lastID += 1
        let id = lastID
        let duration = sound.duration
        let slot = ToneSlot(sound)
        tones[id] = Tone(slot: slot)
        sound.onEnd = { [weak self] in self?.end(id, $0) }

        // `self` is held strongly here and below: every tone in `tones` has a callback or timer
        // pending, so the keeper can't go, and take a live player with it, until `tones` is empty.
        worker({ slot.start() }, { [self] started in
            guard started else { return end(id, .notStarted) }
            guard tones[id]?.ended == false else { return }
            timer(duration + Self.overdueGrace) { [self] in end(id, .overdue) }
        })
    }

    /// The tone is over. Only the first end counts: a stopped tone can still report a finish that
    /// was already on its way.
    private func end(_ id: Int, _ reason: End) {
        guard let tone = tones[id], !tone.ended else { return }
        tones[id]?.ended = true
        log(reason)

        let slot = tone.slot
        guard !slot.cancelStart() else { return release(id) }
        worker({ slot.stop(); return true }, { [self] _ in
            timer(Self.settle) { [self] in release(id) }
        })
    }

    private func release(_ id: Int) {
        tones.removeValue(forKey: id)?.slot.empty()
    }

    private func log(_ reason: End) {
        switch reason {
        case .finished:
            loggedFailure = nil
        case .replaced:
            break
        case .decodeFailed, .notStarted, .overdue:
            guard loggedFailure != reason else { return }
            loggedFailure = reason
            PrivacyLog.tts(.toneFailed, detail: PrivacyToken(reason.rawValue))
        }
    }

    nonisolated static func serialWorker() -> Worker {
        let queue = DispatchQueue(label: "com.openglasses.tones", qos: .userInitiated)
        return { work, done in
            queue.async {
                let result = work()
                DispatchQueue.main.async { MainActor.assumeIsolated { done(result) } }
            }
        }
    }

    nonisolated static let mainTimer: Timer = { delay, action in
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            MainActor.assumeIsolated { action() }
        }
    }
}

/// Holds one tone's player for the keeper and its worker. The worker's blocks capture this rather
/// than the player and drop their own reference before they report back, so emptying the slot on
/// the main actor is what releases the player.
private final class ToneSlot: @unchecked Sendable {
    private let lock = NSLock()
    private var sound: (any ToneSound)?
    private var startClaimed = false

    init(_ sound: any ToneSound) { self.sound = sound }

    /// Worker: start the tone, unless its start was cancelled first.
    func start() -> Bool {
        guard claimStart() else { return false }
        return withSound { $0.start() } ?? false
    }

    func stop() { withSound { $0.stop() } }

    /// Stop the tone from ever starting. False when its start has already begun.
    @MainActor func cancelStart() -> Bool { claimStart() }

    @MainActor func empty() { lock.withLock { sound = nil } }

    private func claimStart() -> Bool {
        lock.withLock {
            guard !startClaimed else { return false }
            startClaimed = true
            return true
        }
    }

    /// Not inlined, and inside its own pool, so no reference to the player outlives the call.
    @inline(never)
    @discardableResult
    private func withSound<Result>(_ body: (any ToneSound) -> Result) -> Result? {
        autoreleasepool {
            guard let sound = lock.withLock({ sound }) else { return nil }
            return body(sound)
        }
    }
}

/// A tone played by `AVAudioPlayer`. It is its own player's delegate, so a tone's callbacks never
/// reach the spoken reply's, which end the utterance and let the reply go on.
final class TonePlayer: NSObject, ToneSound, AVAudioPlayerDelegate, @unchecked Sendable {
    private let player: AVAudioPlayer
    @MainActor var onEnd: (@MainActor (TonePlayerKeeper.End) -> Void)?

    init(data: Data, volume: Float) throws {
        player = try AVAudioPlayer(data: data)
        super.init()
        player.volume = volume
        player.delegate = self
    }

    var duration: TimeInterval { player.duration }

    func start() -> Bool {
        player.prepareToPlay()
        return player.play()
    }

    func stop() { player.stop() }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        report(.finished)
    }

    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        report(.decodeFailed)
    }

    private func report(_ end: TonePlayerKeeper.End) {
        Task { @MainActor [weak self] in self?.onEnd?(end) }
    }
}
