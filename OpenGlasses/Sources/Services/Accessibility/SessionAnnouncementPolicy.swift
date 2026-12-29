import Foundation

/// A session transition a VoiceOver user might need told (pure).
///
/// The session surface renders every one of these — a blind user only *sees* the ones that
/// reach the accessibility tree as speech. Rendering a new label is not telling anyone: VoiceOver
/// re-reads an element when focus lands on it, and hands-free is precisely the case where focus
/// is nowhere near the status card.
enum SessionTransition: Equatable {
    /// A live duplex session came up or went down (Gemini Live / OpenAI Realtime).
    case liveSession(mode: String, active: Bool)
    /// A live session dropped and is retrying.
    case reconnecting(mode: String)
    /// The wake-word / push-to-talk listener opened or closed a turn.
    case listening(Bool)
    /// A turn was dispatched to the model and is in flight.
    case thinking(Bool)
    /// The assistant's voice started or stopped.
    case speaking(Bool)
    /// Glasses camera streaming to the model.
    case cameraStreaming(Bool)
    /// A live session is up and has no pictures, for the reason given.
    case noPictures(LiveCameraAbsence)
    /// The glasses link came up or went down.
    case glassesConnected(Bool)
    /// The microphone was muted or unmuted (the capsule's long-press).
    case micMuted(Bool)
    /// Something the user asked for did not happen.
    case error(String)
}

/// What the app is already making noise about, at the moment of the transition.
///
/// Every field is a *reason an announcement is withheld*, never a reason to make one — which
/// is why the default is the quiet case, so a caller that forgets to fill one in errs toward
/// saying too little rather than talking over the assistant.
struct AnnouncementContext: Equatable {
    /// Nothing is listening otherwise, and an unconditional post is a silent no-op that hides
    /// wiring mistakes: gating here means a test can state "VoiceOver off ⇒ nothing".
    var voiceOverRunning: Bool = false
    /// The assistant's voice is on the air right now (TTS, Kokoro, or a live model's audio).
    var assistantIsSpeaking: Bool = false
    /// The processing pad is looping — the app's own "I'm working on it" sound.
    var thinkingSoundPlaying: Bool = false
    /// `AudibleLifecycleCoordinator` is running (Blind Assistant is the selected live preset), so
    /// the session's start, loss and recovery now have earcons and spoken lines of their own.
    ///
    /// This is the one input that grew the subtraction rather than the announcement list. The
    /// lifecycle cues do not replace VoiceOver — they are heard with VoiceOver on *or* off — so the
    /// thing that has to change is what VoiceOver *also* reads, or the wearer gets the tone, the
    /// app's line and the screen reader's line for one event.
    var blindAssistantCuesActive: Bool = false
    /// The app took the cue for the glasses going out of use on itself (Plan HX P0,
    /// `GlassesLinkCuePolicy.Ledger.appOwnsLossCue`): the link-lost earcon and its own "Glasses
    /// disconnected" line, played or about to be. False for a loss that is silent by policy — the
    /// wearer pressed Disconnect, or took the glasses off — and that one is the screen reader's
    /// to report, because nothing else will.
    var glassesLossCuePlayed: Bool = false
    /// The live conversation's start, or its end, has a sound of its own whatever live mode is
    /// selected (Plan OU, `LiveCuePolicy`): the app's tone and line, a yawn, the reason it stopped.
    var liveStartCueOwned: Bool = false
    var liveEndCueOwned: Bool = false

    init(voiceOverRunning: Bool = false,
         assistantIsSpeaking: Bool = false,
         thinkingSoundPlaying: Bool = false,
         blindAssistantCuesActive: Bool = false,
         glassesLossCuePlayed: Bool = false,
         liveStartCueOwned: Bool = false,
         liveEndCueOwned: Bool = false) {
        self.voiceOverRunning = voiceOverRunning
        self.assistantIsSpeaking = assistantIsSpeaking
        self.thinkingSoundPlaying = thinkingSoundPlaying
        self.blindAssistantCuesActive = blindAssistantCuesActive
        self.glassesLossCuePlayed = glassesLossCuePlayed
        self.liveStartCueOwned = liveStartCueOwned
        self.liveEndCueOwned = liveEndCueOwned
    }
}

/// One spoken line, and how badly it wants the floor.
struct SessionAnnouncement: Equatable {
    let message: String
    /// `true` maps to `.announcement` posted at high priority — an interruption is warranted
    /// because the thing the user asked for failed.
    let interrupts: Bool
}

/// Which session transitions VoiceOver is told about, and which the app already says out loud.
///
/// The whole point is the *subtraction*. This app talks: it plays an ascending cue when the
/// glasses attach, a chime when a turn opens, a slow falling cue when the link drops unasked, an
/// ambient pad while a turn runs, and it speaks its answers. Announcing those again puts two
/// voices in one ear a half-second apart, which is worse for the user this phase exists for than
/// saying nothing at all. So a transition earns an announcement only when the app is otherwise
/// *silent* about it.
enum SessionAnnouncementPolicy {

    /// Transitions the app already makes its own sound for. Kept as one list, next to the
    /// wording, so removing a tone and adding its announcement is a single edit rather than a
    /// regression that nobody notices until a user reports a silent app.
    static func hasOwnAudioCue(_ transition: SessionTransition, context: AnnouncementContext) -> Bool {
        switch transition {
        // `playAcknowledgmentTone()` / `playEndListeningTone()` bracket every turn.
        case .listening:
            return true
        // Up: `playConnectTone()`, for every connection. Down: only a loss the wearer did not
        // cause makes a sound (`playLinkLostTone()`, by `GlassesLinkCuePolicy`), and that cue
        // brings its own line. A Disconnect or glasses taken off are silent, so they are
        // announced here instead. The descending `playDisconnectTone()` at the end of a turn is
        // not about the glasses at all.
        case .glassesConnected(let connected):
            return connected || context.glassesLossCuePlayed
        // The assistant's own voice IS the cue; this is the one that must never double up.
        case .speaking:
            return true
        // The ambient pad, while it is actually looping. When something stopped it — a silent
        // route, a failed player — the transition is genuinely silent and does earn a line.
        case .thinking(let active):
            return active && context.thinkingSoundPlaying
        // Plan FF P0/PR2: with the audible lifecycle running these three are exactly the events it
        // plays an earcon and speaks a line for — `sessionUsable`, `connectionLost` and the
        // recovery shapes. Without it, nothing else makes a sound for them and they stay announced.
        // The same goes for a session that starts without pictures. An ending is not one of them: it
        // was withheld here with nothing in its place, so with Blind Assistant selected a
        // conversation that ended was silent for everyone (Plan OU).
        case .liveSession(_, let active):
            return active ? context.blindAssistantCuesActive || context.liveStartCueOwned : context.liveEndCueOwned
        case .reconnecting, .noPictures:
            return context.blindAssistantCuesActive
        case .cameraStreaming, .micMuted, .error:
            return false
        }
    }

    /// The line to speak, or `nil` to stay quiet.
    static func announcement(for transition: SessionTransition,
                             context: AnnouncementContext) -> SessionAnnouncement? {
        guard context.voiceOverRunning else { return nil }
        guard !hasOwnAudioCue(transition, context: context) else { return nil }
        // Never land on top of the assistant. An error that arrives mid-sentence is no exception:
        // the app is already telling the user something, and the banner keeps the detail.
        guard !context.assistantIsSpeaking else { return nil }

        switch transition {
        case .liveSession(let mode, let active):
            return SessionAnnouncement(message: active ? String(localized: "\(mode) session started")
                                                       : String(localized: "\(mode) session ended"),
                                       interrupts: false)
        case .reconnecting(let mode):
            return SessionAnnouncement(message: String(localized: "\(mode) reconnecting"), interrupts: false)
        case .thinking(let active):
            return active ? SessionAnnouncement(message: String(localized: "Thinking"), interrupts: false) : nil
        case .cameraStreaming(let active):
            return SessionAnnouncement(message: active ? String(localized: "Camera started") : String(localized: "Camera stopped"),
                                       interrupts: false)
        case .noPictures(let absence):
            return SessionAnnouncement(message: absence.wearerLine, interrupts: false)
        case .micMuted(let muted):
            return SessionAnnouncement(message: muted ? String(localized: "Microphone muted") : String(localized: "Microphone on"),
                                       interrupts: false)
        case .error(let reason):
            let spoken = SpokenErrorPolicy.looksHuman(reason) ? reason : String(localized: "Something went wrong")
            return SessionAnnouncement(message: spoken, interrupts: true)
        // Only the way down gets here today (see `hasOwnAudioCue`). The way up is worded beside
        // it so that taking the connect tone away is one edit, not a silence.
        case .glassesConnected(let connected):
            return SessionAnnouncement(message: connected ? GlassesLinkCuePolicy.connectedLine
                                                          : GlassesLinkCuePolicy.disconnectedLine,
                                       interrupts: false)
        case .listening, .speaking:
            return nil   // unreachable: covered by `hasOwnAudioCue`
        }
    }

    // MARK: - A line that waits its turn

    /// What to do now with a line that is still worth saying once the assistant has finished.
    enum HeldDelivery: Equatable {
        case say(SessionAnnouncement)
        /// Something is being said. Look again shortly.
        case wait
        /// Untrue by now, or not this screen reader's to say.
        case drop
    }

    /// How often a held line looks again.
    static let heldPollSeconds: TimeInterval = 0.5

    /// `announcement(for:context:)` drops a line that meets the assistant's voice. This keeps it
    /// until the voice stops, for a fact the wearer has no other way to learn, and lets it go the
    /// moment it stops being so.
    static func heldDelivery(for transition: SessionTransition, stillTrue: Bool,
                             context: AnnouncementContext, voiceOverAnnouncing: Bool) -> HeldDelivery {
        guard stillTrue else { return .drop }
        var quiet = context
        quiet.assistantIsSpeaking = false
        guard let announcement = Self.announcement(for: transition, context: quiet) else { return .drop }
        return context.assistantIsSpeaking || voiceOverAnnouncing ? .wait : .say(announcement)
    }
}
