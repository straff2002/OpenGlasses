import Foundation

/// The app side of the temple taps (Plan GJ P1): what the app is doing, as a `TempleContext`, and
/// the calls that carry out each `TempleEffect`. Every decision lives in `TempleActionResolver`;
/// this file only reads state and calls entry points that already exist.
extension AppState: TempleActionPerforming {

    func templeContext() -> TempleContext {
        TempleContext(
            activity: templeActivity,
            agentModeEnabled: Config.agentModeEnabled,
            agentAvailable: Config.isOpenClawAgentActive,
            micMuted: micMuted,
            liveMicMuted: activeLiveMicMuted,
            recording: videoRecorder.isRecording,
            glassesCameraReady: cameraService.activeCapabilities?.stillCapture == true,
            digestEnabled: Config.digestEnabled,
            quickActionIDs: Set(Config.quickActions.map(\.id)),
            // Plan KP §8: a card held while another app has the Display can't be seen, so a page
            // tap is refused (the soft tone) rather than turning a page nobody can read.
            answerCardShowing: hudAnswerCard.isShowing && glassesDisplay.displayAvailability != .inUse,
            replayRunning: instantReplay.isRunning,
            // Plan KT §6.2: cards to show, and a display (not one another app has) to show them on.
            cardsReady: hudRouter.hasCards && glassesDisplay.deviceSupportsDisplay() && Config.glassesDisplayEnabled
                && glassesDisplay.displayAvailability != .inUse)
    }

    private var templeActivity: TempleContext.Activity {
        if geminiLiveSession.isActive || openAIRealtimeSession.isActive { return .liveSession }
        if AssistiveModeService.shared.isActive { return .busy }
        if isProcessing { return .thinking }
        if speechService.isSpeaking { return .speaking }
        if inConversation { return .listening }
        return .standby
    }

    private var activeLiveMicMuted: Bool {
        if geminiLiveSession.isActive { return geminiLiveSession.micMuted }
        if openAIRealtimeSession.isActive { return openAIRealtimeSession.micMuted }
        return false
    }

    func performTempleEffect(_ effect: TempleEffect) async {
        switch effect {
        case .startListening:
            // The tap starts whatever "talk" means in the chosen mode — the same choice the
            // Action Button makes.
            if currentMode == .direct {
                await handleWakeWordDetected(manual: true)
            } else {
                await requestLiveSession(currentMode, source: .templeTap)
            }
        case .talkAboutView(let interrupting):
            // Plan OD decision 4: in Direct mode the next question goes with a glasses still
            // (`TalkAboutViewFlag`). A live session already sees, so it starts as Start talking.
            if currentMode == .direct {
                talkAboutView.arm()
                // P4: the camera starts with the press, not after the question.
                cameraService.prepareForGlassesPhoto()
                if interrupting {
                    await interruptSpeechAndListen()
                } else {
                    await handleWakeWordDetected(manual: true)
                }
            } else if interrupting {
                await interruptSpeechAndListen()
            } else {
                await requestLiveSession(currentMode, source: .templeTap)
            }
        case .interruptAndListen:
            await interruptSpeechAndListen()
        case .endConversation:
            await hangUpConversation(source: .templeTap)
        case .endLiveSession:
            stopLiveSession(geminiLiveSession.isActive ? .geminiLive : openAIRealtimeSession.sessionMode,
                            source: .templeTap)
        case .setMicMuted(let muted):
            micMuted = muted
        case .muteAndEndConversation:
            // Muted first, so the end of the conversation does not re-arm the wake word only for
            // the mute to take it straight down again.
            micMuted = true
            await hangUpConversation(source: .templeTap)
        case .setLiveMicMuted(let muted):
            if geminiLiveSession.isActive { geminiLiveSession.micMuted = muted }
            if openAIRealtimeSession.isActive { openAIRealtimeSession.micMuted = muted }
        case .photoDescribe:
            await captureAndAnalyzePhoto(glassesOnly: true)
        case .photoToCameraRoll:
            await capturePhotoFromGlasses(glassesOnly: true)
        case .readDigest:
            await notificationDigest.presentGlance(explicit: true)
        case .toggleRecording:
            await toggleRecording()
        case .askAgent:
            pendingAgentTurn = true
            await handleWakeWordDetected(manual: true)
        case .quickAction(let id):
            guard let action = Config.quickActions.first(where: { $0.id == id }) else { return }
            await executeQuickAction(action)
        case .answerPage(let forward):
            // The tap's earcon confirmed it; the page itself is the answer.
            hudAnswerCard.press(forward ? .next : .back)
        case .openCards:
            // The earcon confirmed the tap; the cards are the answer.
            hudRouter.openCards()
        case .saveReplay:
            // The earcon confirmed the tap; the line says how much was kept and where.
            let outcome = await saveInstantReplay(ReplaySaveRequest())
            await speechService.speak(outcome.spoken, source: .acknowledgement)
        case .musicPlayPause:
            // Same routing as "pause" by voice: the provider that is playing, else the default.
            // The earcon confirmed the tap; only an answer the wearer needs is spoken.
            let result = await MusicControlEnvironment.live().execute(
                MusicToolRequest.parse(action: "toggle", args: [:]))
            if result.outcome != .done {
                await speechService.speak(result.spoken, source: .acknowledgement)
            }
        }
    }

    func playTempleEarcon(_ earcon: TempleEarcon) {
        var offset: TimeInterval = 0
        for tone in earcon.tones {
            let delay = offset
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.speechService.playTone(frequency: tone.frequency, duration: tone.duration)
            }
            offset += tone.duration + 0.03
        }
    }

    func announceTempleLine(_ line: String) async {
        await speechService.speak(line, source: .acknowledgement)
    }
}
