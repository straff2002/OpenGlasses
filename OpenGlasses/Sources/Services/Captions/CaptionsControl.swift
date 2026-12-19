import Foundation

/// Why captions could not start. Each says what to do about it: a button that does nothing is the
/// one answer a person relying on captions cannot work around.
enum CaptionsRefusal: Equatable, Sendable {
    case switchedOff
    case liveSession
    case muted
    case microphoneDenied
    case speechDenied
    case unavailable

    var message: String {
        switch self {
        case .switchedOff:
            return String(localized: "Captions are switched off in this copy of the app.")
        case .liveSession:
            return String(localized: "Captions can't share the microphone with a live session. Stop the session, then try again.")
        case .muted:
            return String(localized: "Your microphone is muted. Unmute it to use captions.")
        case .microphoneDenied:
            return String(localized: "Captions need the microphone. Allow it for Avenkin in Settings.")
        case .speechDenied:
            return String(localized: "Captions need speech recognition. Allow it for Avenkin in Settings.")
        case .unavailable:
            return String(localized: "Captions couldn't start. Speech recognition isn't available right now.")
        }
    }
}

/// The lines the captions control shows or says.
enum CaptionsCopy {
    static var started: String { String(localized: "Captions on.") }
    static var stopped: String { String(localized: "Captions off.") }
    static var alreadyRunning: String { String(localized: "Captions are already on.") }
    static var heldBySession: String {
        String(localized: "Captions are part of the session that's running. Stop that session to turn them off.")
    }
    static var endedByLiveSession: String {
        String(localized: "Captions stopped because a live session is using the microphone.")
    }
}

/// The rules behind the Captions button, apart from the services it works. Pure.
enum CaptionsControlPolicy {
    enum Tap: Equatable { case start, stop, explainHeld }

    /// A live-hints or talk-through session reads the captions, so the button never takes them away
    /// from under one; it says which thing to stop instead.
    static func tap(running: Bool, heldBySession: Bool) -> Tap {
        guard running else { return .start }
        return heldBySession ? .explainHeld : .stop
    }

    /// What stops a start before any permission is asked for.
    static func refusal(featureOn: Bool, liveSessionOwnsMic: Bool, micMuted: Bool) -> CaptionsRefusal? {
        if !featureOn { return .switchedOff }
        if liveSessionOwnsMic { return .liveSession }
        if micMuted { return .muted }
        return nil
    }

    static func refusal(microphoneAllowed: Bool, speechAllowed: Bool) -> CaptionsRefusal? {
        if !microphoneAllowed { return .microphoneDenied }
        return speechAllowed ? nil : .speechDenied
    }

    /// Whether captions have to bring the shared microphone engine up themselves. With the wake
    /// listener wanted, the engine is the listener's to run and to rebuild; a second starter would
    /// race it. With it off (push-to-talk, listening switched off) nobody else opens the microphone.
    static func shouldRestartEngine(transcribing: Bool, engineRunning: Bool, listenerWanted: Bool,
                                    micMuted: Bool, liveSessionOwnsMic: Bool) -> Bool {
        transcribing && !engineRunning && !listenerWanted && !micMuted && !liveSessionOwnsMic
    }
}

/// The spoken phrases for captions. Whole utterances only, as live hints' are, so "how do I turn on
/// captions" is a question for the assistant.
enum CaptionsVoiceCommand: Equatable, Sendable {
    case start, stop

    static let startPhrases: Set<String> = [
        "start captions", "start the captions", "start live captions", "turn on captions",
        "turn captions on", "turn on the captions", "turn on live captions", "captions on", "show captions",
    ]
    static let stopPhrases: Set<String> = [
        "stop captions", "stop the captions", "stop live captions", "turn off captions",
        "turn captions off", "turn off the captions", "turn off live captions", "captions off", "hide captions",
    ]
    private static let fillers: Set<String> = ["ok", "okay", "hey", "please", "uh", "um", "yeah", "yep", "now", "so"]

    static func parse(_ text: String) -> CaptionsVoiceCommand? {
        var words = text.lowercased()
            .components(separatedBy: CharacterSet.letters.inverted)
            .filter { !$0.isEmpty }
        words = Array(words.drop { fillers.contains($0) })
        if words.last == "please" { words.removeLast() }
        let phrase = words.joined(separator: " ")
        if startPhrases.contains(phrase) { return .start }
        if stopPhrases.contains(phrase) { return .stop }
        return nil
    }
}

/// Captions as something the wearer turns on by themselves: the Home button and the spoken phrases.
///
/// `AmbientCaptionService` only listens to a microphone somebody else has opened. That was enough
/// while a session always started it, but with push-to-talk on, or listening off, nothing holds the
/// microphone between turns and captions would sit there hearing nothing. So this opens the shared
/// engine for them, puts it back if something closes it, and lets it go afterwards.
@MainActor
final class CaptionsController {
    struct Dependencies {
        var isRunning: () -> Bool
        var isTranscribing: () -> Bool
        var start: () -> Void
        var stop: () -> Void
        /// Live hints or talk-through is running on the captions.
        var heldBySession: () -> Bool
        var featureOn: () -> Bool
        var micMuted: () -> Bool
        /// A live AI session or an expert call holds the microphone.
        var liveSessionOwnsMic: () -> Bool
        var requestPermissions: () async -> (microphone: Bool, speech: Bool)
        var engineRunning: () -> Bool
        var listenerWanted: () -> Bool
        var ensureEngine: () async throws -> Void
        var releaseEngineIfUnneeded: () -> Void
        /// Hold the screen awake, or let it sleep again. A locked phone suspends captions.
        var keepScreenAwake: (Bool) -> Void
        var notify: (String) -> Void
    }

    static let checkInterval: TimeInterval = 1
    /// How many checks in a row must find a live session on the microphone before captions stop, so
    /// a hand-over that lasts a moment does not end them.
    static let liveSessionChecks = 2

    private let deps: Dependencies
    private var starting = false
    /// The wearer asked for these captions, rather than a session starting them for itself.
    private(set) var startedByWearer = false
    private var liveSessionSeen = 0
    private var keeper: Task<Void, Never>?

    init(_ deps: Dependencies) {
        self.deps = deps
    }

    /// What a press of the button did.
    enum Press: Equatable {
        case started, stopped
        /// Nothing changed, and this is why. The button shows it itself: the conversation, where
        /// notices go, is behind the buttons when one is pressed.
        case explained(String)
        /// A start was already under way.
        case ignored
    }

    /// The button.
    @discardableResult
    func toggle() async -> Press {
        switch CaptionsControlPolicy.tap(running: deps.isRunning(), heldBySession: deps.heldBySession()) {
        case .stop:
            deps.stop()
            return .stopped
        case .explainHeld:
            return .explained(CaptionsCopy.heldBySession)
        case .start:
            guard !starting else { return .ignored }
            if let refusal = await start() { return .explained(refusal.message) }
            return deps.isRunning() ? .started : .ignored
        }
    }

    /// Start captions, or say why not. Nothing is left running after a refusal.
    func start() async -> CaptionsRefusal? {
        guard !starting, !deps.isRunning() else { return nil }
        starting = true
        defer { starting = false }

        if let refusal = blocked() { return refusal }
        let allowed = await deps.requestPermissions()
        if let refusal = CaptionsControlPolicy.refusal(microphoneAllowed: allowed.microphone,
                                                       speechAllowed: allowed.speech) { return refusal }
        // The permission sheets can stand for a while; ask again what is true now.
        if let refusal = blocked() { return refusal }
        do {
            try await deps.ensureEngine()
        } catch {
            deps.releaseEngineIfUnneeded()
            return .unavailable
        }
        startedByWearer = true
        if !deps.isRunning() { deps.start() }
        guard deps.isRunning() else {
            startedByWearer = false
            deps.releaseEngineIfUnneeded()
            return .unavailable
        }
        return nil
    }

    private func blocked() -> CaptionsRefusal? {
        CaptionsControlPolicy.refusal(featureOn: deps.featureOn(), liveSessionOwnsMic: deps.liveSessionOwnsMic(),
                                      micMuted: deps.micMuted())
    }

    /// Captions started or stopped hearing, from whatever started or stopped them (the button, a
    /// session, the app leaving the screen). Every change of the engine's and the screen's hold
    /// happens here, so no path can leave either one held.
    func transcribingChanged(_ transcribing: Bool) {
        keeper?.cancel()
        keeper = nil
        liveSessionSeen = 0
        if !deps.isRunning() { startedByWearer = false }
        deps.keepScreenAwake(transcribing && startedByWearer)
        guard transcribing else {
            deps.releaseEngineIfUnneeded()
            return
        }
        keeper = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                await self?.check()
                try? await Task.sleep(nanoseconds: UInt64(Self.checkInterval * 1_000_000_000))
            }
        }
    }

    /// One look at the microphone while captions run: bring the engine back if something closed it
    /// (push-to-talk switched on, a phone call, an unmute), and end the wearer's own captions when
    /// a live session has taken the microphone, rather than showing them as on and hearing nothing.
    func check() async {
        guard deps.isTranscribing() else { return }
        if deps.liveSessionOwnsMic() {
            liveSessionSeen += 1
            if startedByWearer, !deps.heldBySession(), liveSessionSeen >= Self.liveSessionChecks {
                deps.stop()
                deps.notify(CaptionsCopy.endedByLiveSession)
            }
            return
        }
        liveSessionSeen = 0
        guard CaptionsControlPolicy.shouldRestartEngine(
            transcribing: true, engineRunning: deps.engineRunning(), listenerWanted: deps.listenerWanted(),
            micMuted: deps.micMuted(), liveSessionOwnsMic: false) else { return }
        try? await deps.ensureEngine()
        // Stopped while the engine was coming up: let it go again.
        if !deps.isTranscribing() { deps.releaseEngineIfUnneeded() }
    }
}
