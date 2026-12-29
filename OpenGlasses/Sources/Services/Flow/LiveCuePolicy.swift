import Foundation

/// Who tells the wearer that a live conversation started, failed to start or ended (Plan OU §6).
///
/// Every ending is told once: by this app's own tone and line, by something that already has a sound
/// for it, or by VoiceOver when the wearer did it on the screen. The same for a start. Pure.
enum LiveCuePolicy {

    /// Why a conversation that was up came to an end.
    enum Ending: Equatable {
        /// The wearer stopped it, with this control.
        case wearer(LiveActivationSource)
        case goodbye
        /// Told to go to sleep. `yawns` is false where there can be no sleep (push to talk, or
        /// listening off), where the request is only a goodbye.
        case sleep(yawns: Bool)
        case idle
        /// Today's allowance ran out, or the connection was lost for good. Each says so itself, and so
        /// does the hand-over to the phone's own model.
        case saidAlready
        /// The glasses' audio went. The glasses' own cue covers it unless their link is still up.
        case glasses(linkUp: Bool)
        /// Stopped only to start again. The start that follows is what the wearer is told about.
        case restart
        /// Another mode was chosen, on the screen or by something that carries on with its own sound.
        case modeSwitch
        /// It never got as far as being usable. `spoken` when the reason is said (`speaksFailure`).
        case startFailed(spoken: Bool)
    }

    enum Teller: Equatable {
        /// The falling tone and "Conversation ended."
        case app
        /// Something else has its own sound for it.
        case other
        /// VoiceOver, when it is on. The wearer is looking at the screen they used.
        case screenReader
    }

    static func tellsEnd(_ ending: Ending) -> Teller {
        switch ending {
        case .wearer(let source): return isScreen(source) ? .screenReader : .app
        case .goodbye, .idle: return .app
        case .sleep(let yawns): return yawns ? .other : .app
        case .saidAlready, .restart: return .other
        case .startFailed(let spoken): return spoken ? .other : .screenReader
        case .glasses(let linkUp): return linkUp ? .app : .other
        case .modeSwitch: return .screenReader
        }
    }

    /// - Parameters:
    ///   - source: what asked for the start, or nil for one the app made while changing something else.
    ///   - blindAssistantCues: the audible lifecycle is on, and has "Ready. I'm listening."
    ///   - interpreting: the interpreter introduces itself aloud.
    static func tellsStart(source: LiveActivationSource?, blindAssistantCues: Bool, interpreting: Bool) -> Teller {
        if blindAssistantCues || interpreting { return .other }
        guard let source else { return .screenReader }
        return isScreen(source) ? .screenReader : .app
    }

    /// Whether a start that failed is spoken, as well as shown.
    /// - Parameter saidAlready: the session said the reason aloud as it refused.
    static func speaksFailure(source: LiveActivationSource?, saidAlready: Bool) -> Bool {
        guard let source, !saidAlready else { return false }
        return !isScreen(source)
    }

    static func isScreen(_ source: LiveActivationSource) -> Bool {
        switch source {
        case .appUI: return true
        case .launch, .foreground, .actionButton, .siriShortcut, .wakeWord, .templeTap, .voiceInvocation,
             .voice, .offlineReturn: return false
        }
    }

    /// The reason only where it reads as a sentence: a socket's own error is not something to say.
    static func startFailureLine(reason: String?) -> String {
        let failed = String(localized: "The live conversation didn't start.")
        guard let reason, !reason.isEmpty, SpokenErrorPolicy.looksHuman(reason) else { return failed }
        return "\(failed) \(reason)"
    }

    /// Whether the ending's words go with its tone. Someone who chose tones alone gets the tone, unless
    /// they also turned that sound off, which would leave nothing.
    static func speaksEndLine(tonesOnly: Bool, toneSeconds: TimeInterval) -> Bool {
        !tonesOnly || toneSeconds == 0
    }
}
