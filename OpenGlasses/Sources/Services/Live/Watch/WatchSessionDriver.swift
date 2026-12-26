import Foundation

/// One watch mode running in one live session (Plan OR P1): the gate, the search and the commands
/// behind one set of events, answering each with what the session should do.
///
/// It decides and the session acts. It holds no engine, no clock and no image, so every decision
/// is tested with a scripted engine.
///
/// The three drives differ in who looks:
/// - `asked`: the phone puts `WatchCue`s to the model when the gate allows, and has a line said.
/// - `engine`: the model speaks by itself. The phone screens a search's target, passes quiet and
///   resume on as notes, and never asks. The model owns the search, so no reminder or time limit
///   runs here.
/// - `none`: Silent. Nothing is asked and nothing is said unasked.
struct WatchSessionDriver {

    enum Effect: Equatable {
        /// Put this question to the model without the wearer hearing it asked.
        case ask(WatchCue)
        /// The model's answer to a question: have it said.
        case speakLine(String)
        /// A short line of the app's own, such as "Still looking."
        case say(String)
        /// Stop whatever the assistant is saying.
        case cutSpeech
        case confirmSound
        case noteForModel(String)
    }

    /// What a session tool call did, and what the model is told.
    struct ToolOutcome: Equatable {
        var effects: [Effect]
        var result: String
    }

    /// A question the model has not answered after this long is given up, so one lost reply
    /// cannot stop every later question.
    static let askTimeout: TimeInterval = 15

    let mode: WatchMode
    let drive: WatchDrive
    private(set) var gate: UnaskedSpeechGate
    private(set) var search = ObjectSearch()

    private var askedAt: TimeInterval?
    private var cameraWasOn = false
    /// A line nobody asked for is being said now. The wearer speaking over it stops it.
    private(set) var unaskedLinePlaying = false

    init(mode: WatchMode, drive: WatchDrive, powerMultiplier: Double = 1) {
        self.mode = mode
        self.drive = drive
        gate = UnaskedSpeechGate(mode: mode)
        setPowerMultiplier(powerMultiplier)
    }

    /// Fewer questions under battery or heat pressure, by the multiplier the frames already use.
    mutating func setPowerMultiplier(_ multiplier: Double) {
        gate.rules = UnaskedSpeechRules.rules(for: mode).stretched(by: max(1, multiplier))
    }

    var isAwaitingAnswer: Bool { askedAt != nil }

    // MARK: - What the session reports

    mutating func frame(hash: UInt64, at now: TimeInterval) {
        gate.noteFrame(hash: hash, at: now)
    }

    /// The wearer began to speak, before any words of it exist.
    mutating func wearerBeganSpeaking(at now: TimeInterval) -> [Effect] {
        gate.noteWearerSpoke(at: now)
        return apply(WatchQuietCommand.wearerBeganSpeaking(unaskedLinePlaying: unaskedLinePlaying), at: now)
    }

    /// A finished line of the wearer's. Most are for the model and do nothing here.
    mutating func wearerSaid(_ text: String, names: [String] = [], assistantSpeaking: Bool,
                             at now: TimeInterval) -> [Effect] {
        gate.noteWearerSpoke(at: now)
        guard let command = WatchQuietCommand.read(text, names: names), listens(to: command) else { return [] }
        return apply(command.effects(assistantSpeaking: assistantSpeaking), at: now)
    }

    /// "Got it" and "never mind" are ordinary words outside a search, so only Find Something
    /// reads the search commands, and "I've got it" only while there is a search to end.
    private func listens(to command: WatchQuietCommand) -> Bool {
        switch command {
        case .quiet, .resume:
            return mode.speaksUnasked
        case .stopLooking, .keepLooking:
            return mode == .findSomething
        case .haveIt:
            return mode == .findSomething && search.state != .waiting
        }
    }

    /// The model produced speech.
    mutating func assistantSpoke(at now: TimeInterval) {
        gate.noteAssistantSpoke(at: now)
    }

    /// The model's turn ended.
    mutating func assistantFinished() {
        unaskedLinePlaying = false
    }

    /// The model answered a question from `ask`.
    ///
    /// - Parameters:
    ///   - wearerSpeaking: the wearer is speaking now. The line is dropped rather than said over
    ///     them, and the view it was about counts as told.
    ///   - assistantBusy: the model began an answer of its own, or a tool is running, since the
    ///     question went out. The line is dropped: the wearer's own request comes first.
    mutating func cueAnswered(_ reply: String, wearerSpeaking: Bool, assistantBusy: Bool = false,
                              at now: TimeInterval) -> [Effect] {
        guard askedAt != nil else { return [] }
        askedAt = nil
        guard case .line(let line) = WatchCueReply.read(reply) else { return [] }
        // Quiet was asked for while the question was out: the answer is dropped.
        guard !gate.isQuiet, !wearerSpeaking, !assistantBusy else { return [] }
        if mode == .findSomething, search.isLooking {
            _ = search.handle(.sighted, at: now)
        }
        gate.noteAssistantSpoke(at: now)
        unaskedLinePlaying = true
        return [.speakLine(line)]
    }

    /// A session tool the model called for the wearer.
    mutating func tool(_ call: WatchSessionTool.Call, at now: TimeInterval) -> ToolOutcome {
        switch call {
        case .quiet:
            gate.quiet()
            let ended = map(search.handle(.silenced, at: now), spoken: false)
            return ToolOutcome(effects: ended, result: WatchSessionTool.Result.quiet)
        case .resume:
            gate.resume()
            return ToolOutcome(effects: [], result: WatchSessionTool.Result.resumed)
        case .find(let raw):
            switch ObjectSearchTarget.screen(raw) {
            case .empty:
                return ToolOutcome(effects: [], result: WatchSessionTool.Result.askWhat)
            case .person:
                return ToolOutcome(effects: [], result: WatchSessionTool.Result.noPeople)
            case .thing(let target):
                // The model says it is looking, so the app's own line is left out.
                let started = map(search.handle(.named(raw), at: now), spoken: false)
                return ToolOutcome(effects: started, result: WatchSessionTool.Result.looking(target))
            }
        case .stopLooking:
            let stopped = map(search.handle(.stopAsked, at: now), spoken: false)
            return ToolOutcome(effects: stopped, result: WatchSessionTool.Result.stopped)
        }
    }

    /// Time passing. `session` is what the live session reports now. `searching` is filled in here.
    mutating func tick(at now: TimeInterval, session: UnaskedSpeechGate.Session) -> [Effect] {
        var effects: [Effect] = []
        if cameraWasOn, !session.cameraOn {
            gate.noteCameraLost()
            effects += map(search.handle(.cameraLost, at: now), spoken: true)
        }
        cameraWasOn = session.cameraOn
        guard drive == .asked else { return effects }

        let clear = !session.wearerSpeaking && !session.assistantSpeaking && !gate.isQuiet
        effects += map(search.handle(.tick(clearToSpeak: clear), at: now), spoken: true)
        // A line of the app's own is about to be said: the question waits for the next tick.
        guard effects.isEmpty else { return effects }

        if let askedAt, now - askedAt < Self.askTimeout { return [] }
        askedAt = nil
        guard let cue = WatchCue.cue(for: mode, target: search.target) else { return [] }
        var reported = session
        reported.searching = search.isLooking
        guard gate.decide(at: now, session: reported).isAsk else { return [] }
        gate.noteAsked(at: now)
        askedAt = now
        return [.ask(cue)]
    }

    // MARK: - Carrying out

    private mutating func apply(_ commandEffects: [WatchQuietCommand.Effect], at now: TimeInterval) -> [Effect] {
        var effects: [Effect] = []
        for effect in commandEffects {
            switch effect {
            case .cutSpeech:
                unaskedLinePlaying = false
                effects.append(.cutSpeech)
            case .holdUnasked:
                gate.quiet()
            case .releaseUnasked:
                gate.resume()
            case .confirmSound:
                effects.append(.confirmSound)
            case .noteForModel(let note):
                effects.append(.noteForModel(note))
            case .search(let event):
                effects += map(search.handle(event, at: now), spoken: true)
            }
        }
        return effects
    }

    /// - Parameter spoken: whether the app says the search's own lines. False when the model was
    ///   the one asked and will say them.
    private mutating func map(_ searchEffects: [ObjectSearch.Effect], spoken: Bool) -> [Effect] {
        var effects: [Effect] = []
        for effect in searchEffects {
            switch effect {
            case .say(let line):
                if spoken { effects.append(.say(line.text)) }
            case .startLooking(let target):
                // Naming a thing is asking to be told, so an earlier "quiet" ends here.
                gate.resume()
                if drive == .engine { effects.append(.noteForModel(WatchModeInstructions.searchNote(target))) }
            case .stopLooking:
                if drive == .engine { effects.append(.noteForModel(WatchModeInstructions.searchEndedNote)) }
            }
        }
        return effects
    }
}
