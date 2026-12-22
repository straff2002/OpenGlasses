import Foundation
import UIKit

/// "Go to sleep" and "wake up" (Plan ON). What sleep is lives in `AssistantSleepPolicy`; this is
/// the state, the sound, the words and the hand-back to the listener.
///
/// Waking happens in two places only: `handleWakeWordDetected`, which every way of starting a
/// conversation goes through, and `requestLiveSession` for a start the wearer asked for.
/// `AssistantSleepEntryPointTests` holds both to it.
extension AppState {

    /// How the wearer asked for sleep.
    enum SleepSource: String {
        /// Said in a Direct conversation.
        case voice
        /// Said to a live session, which has just ended.
        case live
        case settings, siri
    }

    /// How to wake the assistant from here.
    enum WakingInstruction: Equatable {
        /// Say this.
        case say(String)
        /// Nothing listens for a wake phrase in a live mode, so only pressing something works.
        case press

        static func current(mode: AppMode) -> WakingInstruction {
            guard mode == .direct else { return .press }
            let phrase = Config.wakePhraseDisplayName
            guard let wakeUp = AssistantSleepPhrases.spokenWakePhrase(
                forLanguage: SpeechLocaleResolver.current.identifier) else { return .say(phrase) }
            return .say("\(phrase), \(wakeUp)")
        }

        /// The line on screen.
        var caption: String {
            switch self {
            case .say(let words): return String(localized: "Say “\(words)” or tap the mic.")
            case .press: return String(localized: "Tap the mic to wake it.")
            }
        }

        /// The line said aloud.
        var spoken: String {
            switch self {
            case .say(let words): return String(localized: "Say “\(words)” when you need me.")
            case .press: return String(localized: "Tap the mic when you need me.")
            }
        }
    }

    /// Said by VoiceOver, on the card and after the button. It leaves the wake phrase out: read
    /// aloud beside an open microphone, it would wake the assistant.
    static var asleepSpokenStatus: String { String(localized: "Asleep. Tap the mic to wake it.") }

    /// The state as saved and as the settings allow it, for launch and whenever they change.
    nonisolated static func savedAssistantAsleep() -> Bool {
        AssistantSleepPolicy.restored(since: AssistantSleepStore().since,
                                      listeningEnabled: Config.listeningEnabled,
                                      pushToTalk: Config.silentMode).isAsleep
    }

    var assistantCanSleep: Bool {
        AssistantSleepPolicy.canSleep(listeningEnabled: listeningEnabled, pushToTalk: Config.silentMode)
    }

    /// Awake again. A no-op when it already is, so every entry point can call it.
    func wakeAssistant(_ source: PrivacyToken) {
        AssistantSleepStore().since = nil
        guard assistantAsleep else { return }
        assistantAsleep = false
        PrivacyLog.app(.assistantAwake, detail: source)
        updateLiveActivity()
    }

    /// The widget can switch listening off and on, and so end the sleep, without this app seeing
    /// the change.
    func syncAssistantSleep() {
        if assistantAsleep, !Self.savedAssistantAsleep() { wakeAssistant(PrivacyToken("listeningOn")) }
    }

    /// Go to sleep, ending whatever conversation is open. Where there can be no sleep (Push-to-Talk,
    /// or listening switched off) a spoken "go to sleep" is a goodbye.
    func putAssistantToSleep(_ source: SleepSource) async {
        guard assistantCanSleep else {
            if source == .voice { await endConversationWithGoodbye() }
            return
        }
        AssistantSleepStore().since = Date()
        assistantAsleep = true
        PrivacyLog.app(.assistantAsleep, detail: PrivacyToken(source.rawValue))

        switch source {
        case .voice:
            speechService.stopSpeaking()
            inConversation = false
            lastResponse = String(localized: "Asleep")
            updateLiveActivity()
            await speechService.playSleepCue()
            await explainWakingIfDue()
            // The mic pressed during the yawn has already started a conversation.
            guard !inConversation else { return }
            // The yawn said the conversation is over; the usual falling pair would follow it.
            skipNextDisconnectTone = true
            await returnToWakeWord()
        case .live:
            updateLiveActivity()
            // The session is still handing the audio session back.
            try? await Task.sleep(nanoseconds: 300_000_000)
            await speechService.playSleepCue()
            await explainWakingIfDue()
        case .settings, .siri:
            if currentMode.isRealtime, isSessionActive(currentMode) {
                stopLiveSession(currentMode, source: source == .siri ? .siriShortcut : .appUI)
            }
            if inConversation || isProcessing || speechService.isSpeaking {
                skipNextDisconnectTone = true
                await hangUpConversation(source: .phoneButton)
                skipNextDisconnectTone = false
            }
            updateLiveActivity()
            // No spoken line: the listener is already open and would hear the wake phrase in it.
            // The screen or Siri has the words.
            await speechService.playSleepCue()
            if source == .settings {
                UIAccessibility.post(notification: .announcement, argument: Self.asleepSpokenStatus)
            }
        }
    }

    /// How to wake it, for the first few sleeps, and every time for a wearer who can't be expected
    /// to read the card. Said before the listener reopens, so it never hears itself.
    private func explainWakingIfDue() async {
        let store = AssistantSleepStore()
        let always = UIAccessibility.isVoiceOverRunning || Self.blindAssistantCuesActive
        guard assistantAsleep, !inConversation, !(currentMode.isRealtime && isSessionActive(currentMode)),
              AssistantSleepPolicy.explainsWaking(sleepsBefore: store.timesExplained, always: always)
        else { return }
        store.timesExplained += 1
        await speechService.speak(WakingInstruction.current(mode: currentMode).spoken, source: .acknowledgement)
    }
}
