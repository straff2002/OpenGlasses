import Foundation

// Plan OI P0 — the one list of unfinished features. The Experimental section of each settings area,
// Advanced & Support › Advanced › Experimental Features and Settings search all draw from it, so a
// feature cannot be in one and missing from another.

/// The settings area a feature belongs to, and whose Experimental section holds it.
enum ExperimentalArea: String, CaseIterable, Identifiable, Sendable {
    case glasses, voice, myManuals, lookAndFeel, models, agentMode

    var id: String { rawValue }

    /// The area's own name, as its screen says it.
    var title: String {
        switch self {
        case .glasses: return String(localized: "Glasses")
        case .voice: return String(localized: "Voice & Triggers")
        case .myManuals: return String(localized: "My Manuals")
        case .lookAndFeel: return String(localized: "Look & Feel")
        case .models: return String(localized: "AI Models")
        case .agentMode: return String(localized: "Automation & Agents")
        }
    }
}

/// Every unfinished feature: ours, and Meta's (which keep `DATExperimentalPolicy`, stricter).
/// `startsOn` says which are on until somebody turns them off; Meta's say so in `DATExperimentalPolicy`.
enum ExperimentalFeature: String, CaseIterable, Identifiable, Sendable {
    // Glasses
    case templeTaps, templePauseAfterTap
    case heyMeta, lensPageSwipes, lensTwistZoom, lensArmPan, captureButtonTalk, fullSizePhotos
    // Voice & Triggers
    case wakeSpeechGate, acousticEndOfTurn, dictationVoiceProcessing, talkOverLoudspeaker, geminiLessSensitiveStart
    // My Manuals
    case manualQueryVariants, manualQueryRewrite
    // Look & Feel
    case ownCharacter
    // AI Models
    case openAIGPTLive, localNetworkScan, unaskedOnOpenAIRealtime, unaskedOnGeminiLive
    // Automation & Agents
    case ownAgents

    var id: String { rawValue }

    var area: ExperimentalArea {
        switch self {
        case .templeTaps, .templePauseAfterTap, .heyMeta, .lensPageSwipes, .lensTwistZoom, .lensArmPan,
             .captureButtonTalk, .fullSizePhotos:
            return .glasses
        case .wakeSpeechGate, .acousticEndOfTurn, .dictationVoiceProcessing, .talkOverLoudspeaker,
             .geminiLessSensitiveStart:
            return .voice
        case .manualQueryVariants, .manualQueryRewrite:
            return .myManuals
        case .ownCharacter:
            return .lookAndFeel
        case .openAIGPTLive, .localNetworkScan, .unaskedOnOpenAIRealtime, .unaskedOnGeminiLive:
            return .models
        case .ownAgents:
            return .agentMode
        }
    }

    /// Meta's feature behind this one, where it is Meta's and not ours.
    var metaFeature: DATExperimentalPolicy.Feature? {
        switch self {
        case .heyMeta: return .voiceInvocation
        case .lensPageSwipes: return .lensPageSwipes
        case .lensTwistZoom: return .lensTwistZoom
        case .lensArmPan: return .lensArmPan
        case .captureButtonTalk: return .captureButtonTalk
        case .fullSizePhotos: return .fullSizePhotos
        default: return nil
        }
    }

    /// How one of our switches is saved. The keys are older than this list and never change, so a
    /// choice made in an earlier build is still there.
    enum Storage: Equatable, Sendable {
        case flag(key: String)
        /// A named choice: `on` is the experiment, `off` is how the app behaves without it.
        case choice(key: String, on: String, off: String)

        var key: String {
            switch self {
            case .flag(let key), .choice(let key, _, _): return key
            }
        }
    }

    /// Nil for Meta's features, and for one that is a button rather than a switch.
    var storage: Storage? {
        switch self {
        case .templeTaps: return .flag(key: "mediaTriggerEnabled")
        case .templePauseAfterTap: return .choice(key: "standbyClaimMode", on: "pauseThenResume", off: "keepPlaying")
        case .wakeSpeechGate: return .flag(key: "wakeSpeechGateEnabled")
        case .acousticEndOfTurn: return .flag(key: "acousticEndOfTurnEnabled")
        case .dictationVoiceProcessing: return .flag(key: "dictationVoiceProcessingEnabled")
        case .talkOverLoudspeaker: return .flag(key: "talkOverLoudspeakerEnabled")
        case .geminiLessSensitiveStart: return .choice(key: "geminiLiveStartSensitivity", on: "low", off: "high")
        case .manualQueryVariants: return .flag(key: "manualQueryVariantsEnabled")
        case .manualQueryRewrite: return .flag(key: "manualQueryRewriteEnabled")
        case .ownCharacter: return .flag(key: "ownCharacterEnabled")
        case .openAIGPTLive: return .flag(key: "openAIGPTLiveEnabled")
        case .unaskedOnOpenAIRealtime: return .flag(key: "unaskedOnOpenAIRealtimeEnabled")
        case .unaskedOnGeminiLive: return .flag(key: "unaskedOnGeminiLiveEnabled")
        case .ownAgents: return .flag(key: "agentAddressesEnabled")
        case .heyMeta, .lensPageSwipes, .lensTwistZoom, .lensArmPan, .captureButtonTalk, .fullSizePhotos,
             .localNetworkScan:
            return nil
        }
    }

    /// Whether one of our switches is on before anyone touches it (owner, 2026-12-27). A choice
    /// already saved on the phone wins either way. Meta's features have `defaultOn` of their own.
    var startsOn: Bool {
        switch self {
        case .manualQueryVariants, .manualQueryRewrite, .ownCharacter, .openAIGPTLive,
             .unaskedOnOpenAIRealtime, .unaskedOnGeminiLive, .ownAgents:
            return true
        case .templeTaps, .templePauseAfterTap, .wakeSpeechGate, .acousticEndOfTurn, .dictationVoiceProcessing,
             .talkOverLoudspeaker, .geminiLessSensitiveStart, .localNetworkScan, .heyMeta, .lensPageSwipes, .lensTwistZoom,
             .lensArmPan, .captureButtonTalk, .fullSizePhotos:
            return false
        }
    }

    /// Its name on the screens. The word "experimental" is in the section's header, never here.
    var title: String {
        switch self {
        case .templeTaps: return String(localized: "Temple Taps")
        case .templePauseAfterTap: return String(localized: "Pause after a tap")
        case .heyMeta: return String(localized: "Hey Meta, open Avenkin")
        case .lensPageSwipes: return String(localized: "Swipe through manual pages")
        case .lensTwistZoom: return String(localized: "Twist to zoom manual pages")
        case .lensArmPan: return String(localized: "Pinch and move your arm to pan")
        case .captureButtonTalk: return String(localized: "Capture button to talk")
        case .fullSizePhotos: return String(localized: "Full-size photos")
        case .wakeSpeechGate: return String(localized: "Speech gate")
        case .acousticEndOfTurn: return String(localized: "Hear when I stop")
        case .dictationVoiceProcessing: return String(localized: "Voice processing on the phone mic (dictation)")
        case .talkOverLoudspeaker: return String(localized: "Talk over the iPhone speaker")
        case .geminiLessSensitiveStart: return String(localized: "Less sensitive turn starts")
        case .manualQueryVariants: return String(localized: "Try other wordings")
        case .manualQueryRewrite: return String(localized: "Reword spoken questions")
        case .ownCharacter: return String(localized: "Character")
        case .openAIGPTLive: return String(localized: "OpenAI GPT-Live models")
        case .localNetworkScan: return String(localized: "Scan local network")
        case .unaskedOnOpenAIRealtime: return String(localized: "Unasked descriptions on OpenAI Realtime")
        case .unaskedOnGeminiLive: return String(localized: "Unasked descriptions on Gemini Live")
        case .ownAgents: return BetaMark.name(String(localized: "Connect your own agents"))
        }
    }

    /// What one of our switches does. Empty for the features drawn by rows of their own.
    var info: String {
        switch self {
        case .templePauseAfterTap:
            return String(localized: "For glasses that hear only the first tap: after a tap, the silent player that keeps the taps coming pauses, then resumes after three seconds or at the next tap. Off keeps it playing. Test Taps, in Temple Taps, says every tap heard.")
        case .wakeSpeechGate:
            return String(localized: "Runs full speech recognition only while someone is talking, after a cheap loudness check. Saves battery, and can miss a very quiet wake phrase. Applies the next time listening starts.")
        case .acousticEndOfTurn:
            return String(localized: "Listens on the phone for the moment you stop talking, so a question is sent sooner instead of after a fixed pause. A long pause mid-sentence can end your question early. Applies from the next question.")
        case .dictationVoiceProcessing:
            return String(localized: "Asks the iPhone's own mic for noise suppression while you dictate. Only on the iPhone mic, and only when dictation runs its own audio engine. It changes the input format and may add delay. Applies from the next turn.")
        case .talkOverLoudspeaker:
            return String(localized: "Lets you cut in by speaking while a reply plays through the iPhone's own speaker. iOS takes the reply out of what the microphone hears. Only with the iPhone's mic chosen for conversations, and only on iPhones that can do it. Applies from the next conversation.")
        case .geminiLessSensitiveStart:
            return String(localized: "How readily Gemini Live decides you have started talking. Less sensitive may start fewer turns on background noise, and may miss a quiet start. Applies from the next session.")
        case .manualQueryVariants:
            return String(localized: "When a search of the manuals finds little, also searches shorter ways of asking the same question, made from your own words. What they find is still checked against what you asked, so a question the manuals can't answer is still turned down.")
        case .manualQueryRewrite:
            return String(localized: "With a cloud model, asks it for a short manual-style wording of each question before the manuals are searched, and searches that instead. Adds a model call to every question about the manuals.")
        case .ownCharacter:
            return String(localized: "Your own sticker, such as a Memoji, in the session card, with one for each mood if you like.")
        case .openAIGPTLive:
            let what = String(localized: "Lets you choose OpenAI's GPT-Live models for live conversations. The glasses camera is sent as video while the camera is on.")
            return [what, GPTLiveCost.priceLine, GPTLiveCost.extrasLine].joined(separator: " ")
        case .unaskedOnOpenAIRealtime:
            return String(localized: "Adds Observation, Audio Description and Find Something to the live modes on OpenAI Realtime. While one runs and the view changes, the phone asks the model about it without a sound, and the model speaks only when it has something to tell you. Each question is another model call on your OpenAI key, over the whole conversation so far. Applies from the next live session.")
        case .unaskedOnGeminiLive:
            return String(localized: "Adds Observation, Audio Description and Find Something to the live modes on the Gemini Live models that can speak about what they see without being asked: Gemini Live 1 and Gemini 4 Live, saved as a live model of your own. A session in one of those modes asks Gemini for proactive video. Applies from the next live session.")
        case .ownAgents:
            return String(localized: "Lets your own AI agents reach you. You sign each one in with a one-time code from this phone. An agent can then say something through your glasses, add a note or set a reminder, and you choose what each one may do. Off, nothing from them is fetched or said, and the agents you added are kept.")
        case .templeTaps, .heyMeta, .lensPageSwipes, .lensTwistZoom, .lensArmPan, .captureButtonTalk,
             .fullSizePhotos, .localNetworkScan:
            return ""
        }
    }

    /// Its Settings search id. Pins store these, so **never change one**.
    var indexID: String {
        switch self {
        case .templeTaps: return "temple-taps"
        case .templePauseAfterTap: return "pause-after-a-tap"
        case .heyMeta: return "hey-meta-open-avenkin"
        case .lensPageSwipes: return "swipe-manual-pages"
        case .lensTwistZoom: return "twist-to-zoom"
        case .lensArmPan: return "move-arm-to-pan"
        case .captureButtonTalk: return "capture-button-to-talk"
        case .fullSizePhotos: return "full-size-photos"
        case .wakeSpeechGate: return "speech-gate"
        case .acousticEndOfTurn: return "hear-when-i-stop"
        case .dictationVoiceProcessing: return "dictation-voice-processing"
        case .talkOverLoudspeaker: return "talk-over-iphone-speaker"
        case .geminiLessSensitiveStart: return "less-sensitive-turn-starts"
        case .manualQueryVariants: return "try-other-wordings"
        case .manualQueryRewrite: return "reword-spoken-questions"
        case .ownCharacter: return "character"
        case .openAIGPTLive: return "openai-gpt-live-models"
        case .localNetworkScan: return "scan-local-network"
        case .unaskedOnOpenAIRealtime: return "unasked-on-openai-realtime"
        case .unaskedOnGeminiLive: return "unasked-on-gemini-live"
        case .ownAgents: return "connect-your-own-agents"
        }
    }

    static func features(in area: ExperimentalArea) -> [ExperimentalFeature] {
        allCases.filter { $0.area == area }
    }
}
