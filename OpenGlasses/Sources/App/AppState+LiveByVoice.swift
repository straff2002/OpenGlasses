import Foundation

/// Starting a live conversation by voice, telling the wearer how one started and ended, and handing
/// the microphone between it and the wake listener (Plan OU P1). What to do is decided in
/// `LiveControl`, `LiveCuePolicy` and `LiveListenerPolicy`; this reads the app and carries it out.

/// What has to be remembered between those moments.
@MainActor
final class LiveByVoiceState {
    /// Starts asked for in an ordinary turn, from the moment its microphone has to stay shut until
    /// the start is over.
    var startsPending = 0
    /// The start the assistant's tool asked for, waiting for the reply it was asked in.
    var afterTheTurn: Task<Void, Never>?
    /// The turn is being closed for that start.
    var turnClosing = false
    var modeSwitches = 0
    /// The glasses' hardware is being let go of, which is why the session is ending.
    var releasingGlasses = false
    /// The assistant is being put to sleep from the phone or by Siri, which is why.
    var fallingAsleep = false

    /// Who tells the wearer about the start under way and the ending under way.
    var startSource: LiveActivationSource?
    var startTeller = LiveCuePolicy.Teller.screenReader
    var ending: LiveCuePolicy.Ending?
    var endTeller = LiveCuePolicy.Teller.screenReader

    /// The app's own sound and line for an ending or a failed start, while they play.
    var cue: Task<Void, Never>?
    var restore: Task<Void, Never>?
}

extension AppState {

    // MARK: - Who has the microphone

    private var liveSessions: [RealtimeSessionManager] { [geminiLiveSession, openAIRealtimeSession] }

    private var liveNow: LiveListenerPolicy.Live {
        .init(sessionActive: liveSessions.contains { $0.isActive },
              startInFlight: liveSessions.contains { $0.isStarting } || liveByVoice.startsPending > 0
                || liveByVoice.turnClosing || liveActivator.startSource != nil)
    }

    /// A line about the conversation that ended, or didn't start, is due or being said.
    var liveLineIsBeingSaid: Bool { liveByVoice.cue != nil || liveSessions.contains { $0.isSayingLocalCue } }

    var liveHoldsMicrophone: Bool { LiveListenerPolicy.liveHoldsMicrophone(liveNow) }

    func configureLiveHandover() {
        wakeWordService.liveHoldsMicrophone = { [weak self] in self?.liveHoldsMicrophone ?? false }
        for session in liveSessions {
            session.onWillStart = { [weak self] in await self?.liveWillStart() }
            session.onStartEndedWithoutSession = { [weak self, weak session] saidAlready in
                self?.liveStartEnded(reason: session?.errorMessage, saidAlready: saidAlready)
            }
            session.onWillEnd = { [weak self] reason in self?.liveWillEnd(reason) }
            session.onDidEnd = { [weak self] in self?.liveDidEnd() }
        }
    }

    private func liveWillStart() async {
        liveByVoice.restore?.cancel()
        // A line about the last conversation is not said over this one.
        if let cue = liveByVoice.cue {
            cue.cancel()
            liveByVoice.cue = nil
            speechService.stopSpeaking()
        }
        liveByVoice.startSource = liveActivator.startSource
        liveByVoice.startTeller = LiveCuePolicy.tellsStart(
            source: liveActivator.startSource, blindAssistantCues: Self.blindAssistantCuesActive,
            interpreting: geminiLiveSession.interpreterRequest != nil
                || Config.activeLiveAIModeId == LiveAIMode.interpreterID)
        guard wakeWordService.handOverToLive() else { return }
        // The recognizer and its engine have been told to stop; the hardware takes a moment.
        try? await Task.sleep(nanoseconds: UInt64(ModeSwitchPolicy.settleDelay * 1_000_000_000))
        await AudioSessionCoordinator.shared.activationSettled()
    }

    /// Bring the wake listener back once a conversation has ended or failed to start, through the same
    /// gate as every other automatic start: the master switch, push to talk, the glasses put down, the
    /// mute. Asleep it runs too, listening for "wake up", as in ordinary voice.
    func restoreListenerAfterLive() {
        liveByVoice.restore?.cancel()
        liveByVoice.restore = Task { @MainActor [weak self] in
            await self?.liveByVoice.cue?.value
            // Not under a line still being said, which it would hear. Bounded: a voice that never
            // reports its end must not leave the wearer with nothing listening.
            var waited: TimeInterval = 0
            while waited < 10, let self, !Task.isCancelled,
                  self.speechService.isSpeaking || self.liveSessions.contains(where: { $0.isSayingLocalCue }) {
                try? await Task.sleep(nanoseconds: 200_000_000)
                waited += 0.2
            }
            await AudioSessionCoordinator.shared.activationSettled()
            guard let self, !Task.isCancelled else { return }
            let mayListen = WakeAutoRestartPolicy.shouldRestart(
                listeningEnabled: self.listeningEnabled, silentMode: Config.silentMode,
                voiceInputAvailable: self.voiceInputAvailable(), micMuted: self.micMuted,
                alreadyListening: self.isListening || self.wakeWordService.isListening)
            switch LiveListenerPolicy.restore(live: self.liveNow,
                                              turnOpen: self.inConversation || self.isProcessing,
                                              switching: self.liveByVoice.modeSwitches > 0,
                                              mayListen: mayListen) {
            case .start: await self.armWakeWord()
            case .leaveToLive, .leaveToTurn, .leaveToSwitch, .nothingToDo: break
            }
        }
    }

    // MARK: - What the wearer hears

    private func liveWillEnd(_ reason: LiveSessionEndReason) {
        let ending = liveEnding(for: reason)
        liveByVoice.ending = ending
        liveByVoice.endTeller = LiveCuePolicy.tellsEnd(ending)
    }

    private func liveEnding(for reason: LiveSessionEndReason) -> LiveCuePolicy.Ending {
        switch reason {
        case .saidGoodbye: return .goodbye
        case .askedToSleep: return .sleep(yawns: assistantCanSleep)
        case .idleEnded: return .idle
        case .allowanceUsed, .connectionLost: return .saidAlready
        case .startFailed:
            return .startFailed(spoken: LiveCuePolicy.speaksFailure(source: liveByVoice.startSource,
                                                                    saidAlready: false))
        case .stopped:
            if liveByVoice.fallingAsleep { return .sleep(yawns: true) }
            if liveByVoice.releasingGlasses { return .glasses(linkUp: isConnected) }
            switch liveActivator.stopping {
            case .wearer(let source): return .wearer(source)
            case .restart: return .restart
            case nil: return .modeSwitch
            }
        }
    }

    private func liveDidEnd() {
        if liveByVoice.endTeller == .app {
            playLiveCue { app in
                let seconds = app.speechService.playConversationSound(.ended)
                let tonesOnly = Self.blindAssistantCuesActive && Config.blindAssistantCueStyle == .tonesOnly
                let speaks = LiveCuePolicy.speaksEndLine(tonesOnly: tonesOnly, toneSeconds: seconds)
                let hold = speaks ? ConversationSoundTiming.endedHold(seconds: seconds) : seconds
                try? await Task.sleep(nanoseconds: UInt64(hold * 1_000_000_000))
                guard speaks, !Task.isCancelled else { return }
                await app.speechService.speak(String(localized: "Conversation ended."), source: .lifecycle,
                                              urgency: .high)
            }
        }
        // The yawn, and how to wake it, come first (`putAssistantToSleep`): they say the wake phrase.
        if case .sleep(yawns: true) = liveByVoice.ending { return }
        restoreListenerAfterLive()
    }

    private func liveStartEnded(reason: String?, saidAlready: Bool) {
        // No reason: the wearer stopped it on the way up, and the ending told them.
        if let reason, LiveCuePolicy.speaksFailure(source: liveByVoice.startSource, saidAlready: saidAlready) {
            playLiveCue { app in
                await app.speechService.speak(LiveCuePolicy.startFailureLine(reason: reason),
                                              source: .lifecycle, urgency: .high)
            }
        }
        restoreListenerAfterLive()
    }

    /// Once the conversation has let go of the audio session, and not if another has begun by then.
    private func playLiveCue(_ body: @escaping @MainActor (AppState) async -> Void) {
        liveByVoice.cue?.cancel()
        liveByVoice.cue = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            await AudioSessionCoordinator.shared.activationSettled()
            guard let self, !Task.isCancelled else { return }
            if !self.liveSessions.contains(where: { $0.isActive }) { await body(self) }
            if !Task.isCancelled { self.liveByVoice.cue = nil }
        }
    }

    /// A conversation is up and hearing the wearer. `claimed`: the audible lifecycle said so.
    func tellLiveStarted(claimed: Bool) {
        guard !claimed, liveByVoice.startTeller == .app else { return }
        speechService.playConversationSound(.listening)
        Task { @MainActor [weak self] in
            await self?.speechService.speak(String(localized: "Ready. I'm listening."), source: .lifecycle)
        }
    }

    // MARK: - Asking for one

    /// The live engine a start from here uses, and how things stand for it.
    private func liveControlState() -> (target: AppMode?, state: LiveControl.State) {
        let target = LiveEngineChoice.target(current: currentMode, isSetUp: { Self.liveEngineIsSetUp($0) })
        var state = LiveControl.State()
        state.liveSelected = currentMode.isRealtime
        let live = liveNow
        state.phase = live.sessionActive ? .running : live.startInFlight ? .starting : .none
        state.asleep = assistantAsleep
        state.liveModeID = Config.activeLiveAIMode.id
        if let target {
            let engine = LiveModeOffer.Engine(model: Config.realtimeModel(for: target))
            state.session = .init(modelSees: engine.sees, cameraAvailable: cameraService.hasPhotoLink,
                                  drive: engine.drive)
            if !Self.liveEngineIsSetUp(target) { state.engineRefusal = Self.liveEngineRefusal(target) }
        } else {
            state.engineRefusal = LiveControl.Line.noEngine
        }
        return (target, state)
    }

    private static func liveEngineIsSetUp(_ mode: AppMode) -> Bool {
        switch mode {
        case .direct: return false
        case .geminiLive: return Config.isGeminiLiveConfigured
        case .openaiRealtime, .openaiCompatibleRealtime: return Config.realtimeModel(for: mode)?.isConfigured ?? false
        }
    }

    private static func liveEngineRefusal(_ mode: AppMode) -> String {
        let provider: BlindAssistantLaunchPolicy.Provider = mode == .openaiCompatibleRealtime
            ? .openAICompatibleRealtime : (mode.usesOpenAIRealtimeTransport ? .openAIRealtime : .gemini)
        return BlindAssistantLaunchPolicy.SkipReason.providerNotConfigured(provider).summary
    }

    /// The wake phrase, heard with a live mode selected and no conversation running.
    func startLiveByWakePhrase() async {
        let (target, state) = liveControlState()
        let answer = LiveControl.resolve(.start, state: state, source: .wakePhrase)
        if answer.isRefusal, let line = answer.line {
            // The listener is up and would hear it.
            wakeWordService.stopListening()
            await speechService.speak(line, source: .lifecycle, urgency: .high)
            restoreListenerAfterLive()
            return
        }
        guard case .start = answer.effect, let target else { return }
        await runLiveStart(target, source: .wakeWord)
    }

    /// "Start a live conversation", "start <live mode>". False when nothing starts: the reason has been
    /// said, and the ordinary conversation carries on.
    func startLiveByPhrase(_ command: LiveStartVoiceCommand) async -> Bool {
        let request: LiveControl.Request
        switch command {
        case .start: request = .start
        case .startMode(let id): request = .startMode(id)
        }
        let (target, state) = liveControlState()
        let answer = LiveControl.resolve(request, state: state, source: .voice)
        // From here nothing may open the microphone for a follow-up, or for the wake phrase.
        let starts = Self.startedModeID(answer.effect) != nil && target != nil
        if starts { liveByVoice.startsPending += 1 }
        if let line = answer.line {
            await speechService.speak(line, source: answer.isRefusal ? .errorLine : .acknowledgement)
        }
        guard let target, let modeID = Self.startedModeID(answer.effect) else { return false }
        if let modeID = modeID.id { Config.setActiveLiveAIModeId(modeID) }
        await closeTurnForLive()
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.runLiveStart(target, source: .voice, restart: modeID.restarts)
            self.liveByVoice.startsPending -= 1
            self.restoreListenerAfterLive()
        }
        return true
    }

    /// The assistant's `live_conversation` tool. What it returns is all the model knows: the start comes
    /// after its reply, so the app and not the model says how that went.
    func startLiveByTool(modeID: String?) -> String {
        let (target, state) = liveControlState()
        guard liveByVoice.afterTheTurn == nil, state.phase == .none else {
            return "A live conversation is already running or starting. Nothing changed."
        }
        let answer = LiveControl.resolve(modeID.map(LiveControl.Request.startMode) ?? .start,
                                         state: state, source: .assistant)
        guard let started = Self.startedModeID(answer.effect), let target else {
            return "Not started. Tell the wearer: \(answer.line ?? LiveControl.Line.noEngine)"
        }
        liveByVoice.afterTheTurn = Task { @MainActor [weak self] in
            await self?.startLiveAfterTheTurn(target, modeID: started.id)
        }
        return "Asked for. It starts once this reply has been said, and it has not started yet. Say only that "
            + "it is starting. If it can't start, the app tells the wearer why."
    }

    /// The longest a start waits for the turn it was asked for in.
    private static let turnWaitLimit: TimeInterval = 60

    private func startLiveAfterTheTurn(_ target: AppMode, modeID: String?) async {
        let deadline = Date().addingTimeInterval(Self.turnWaitLimit)
        repeat {
            try? await Task.sleep(nanoseconds: 300_000_000)
        } while !Task.isCancelled && Date() < deadline
            && (isProcessing || speechService.isSpeaking || inConversation || liveByVoice.turnClosing)
        guard !Task.isCancelled else { return }
        liveByVoice.afterTheTurn = nil
        liveByVoice.startsPending += 1
        if isProcessing || inConversation {
            // Never cut the wearer off. The reply said it was starting, so it has to be said.
            await speechService.speak(LiveCuePolicy.startFailureLine(reason: nil), source: .lifecycle)
        } else {
            if let modeID { Config.setActiveLiveAIModeId(modeID) }
            await runLiveStart(target, source: .voice)
        }
        liveByVoice.startsPending -= 1
        restoreListenerAfterLive()
    }

    /// Whether the turn that just finished ends here, because a live conversation is waiting for it.
    var liveStartAwaitsTurnEnd: Bool { liveByVoice.afterTheTurn != nil }

    /// The wearer called the turn off, and what it asked for with it.
    func cancelLiveStartAfterTurn() {
        liveByVoice.afterTheTurn?.cancel()
        liveByVoice.afterTheTurn = nil
    }

    /// End the ordinary conversation, without the sound for its end: the live one is the answer.
    func closeTurnForLive() async {
        liveByVoice.turnClosing = true
        skipNextDisconnectTone = true
        await returnToWakeWord()
        liveByVoice.turnClosing = false
    }

    private func runLiveStart(_ target: AppMode, source: LiveActivationSource, restart: Bool = false) async {
        let before = currentMode
        let outcome = await requestLiveSession(target, source: source, restartIfActive: restart)
        // Asked for in ordinary voice, and it didn't come up: back to what answers. Left in a live mode
        // with no signal, the wake phrase would only fail again.
        if outcome == .failed, before == .direct, currentMode == target {
            await performModeSwitch(to: .direct)
        }
    }

    /// The live mode a start names, when the effect is one.
    private static func startedModeID(_ effect: LiveControl.Effect) -> (id: String?, restarts: Bool)? {
        switch effect {
        case .start(let modeID): return (modeID, false)
        case .restart(let modeID): return (modeID, true)
        case .none, .startCamera, .askForCamera, .stopCamera, .end, .switchToOrdinaryVoice: return nil
        }
    }
}
