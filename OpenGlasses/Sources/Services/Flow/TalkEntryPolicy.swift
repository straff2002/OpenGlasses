import Foundation

/// What the big talk capsule says and does — and what `AppState.connectAndListen()` does for every
/// caller that shares it (widget, watch, Dynamic Island, `avenkin://connect`, Siri and Shortcuts).
///
/// Avenkin is phone-first: the phone's own microphone is always a good device, so wanting to talk
/// never waits on glasses and never ends in a glasses error. Glasses only shape the entry when they
/// are part of the moment:
/// - **Away or never added** — talk now, on the phone. No connect attempt, no wait, no error.
/// - **Connected** — talk now, through them.
/// - **Connecting** — a link already coming up is worth a short wait (`linkWaitSeconds`), then talk
///   on whatever is there. Never the registration error.
/// - **Stood down** (connected, but the wearer pressed Disconnect) — tapping talk is asking for the
///   assistant back, so the glasses are resumed first. Labelled so the tap says what it will do.
///
/// Connecting a pair of glasses that is not there is a different request, made from the glasses
/// controls (`AppState.connectGlasses()`), and that is the only place its failure is reported.
enum TalkEntryPolicy {

    enum Action: Equatable {
        /// Start the turn now on the current input.
        case talk
        /// Wait up to `linkWaitSeconds` for a link that is coming up, then talk regardless.
        case awaitLinkThenTalk
        /// Lift the wearer's Disconnect, then talk through the glasses.
        case resumeGlassesThenTalk
    }

    struct Decision: Equatable {
        let label: String
        let action: Action
    }

    static var tapAndTalk: String { String(localized: "Tap & Talk", comment: "The big button on Home: tap, then speak.") }
    static var resumeAndTalk: String { String(localized: "Resume & Talk", comment: "The big button on Home: brings the glasses back, then listens.") }

    /// The same bound `captureAndAnalyzePhoto` gives a link that is coming up.
    static let linkWaitSeconds: Double = 5

    static func decide(link: GlassesConnectionPhase, stoodDown: Bool) -> Decision {
        if stoodDown && link.isConnected {
            return Decision(label: resumeAndTalk, action: .resumeGlassesThenTalk)
        }
        if link.isConnecting {
            return Decision(label: tapAndTalk, action: .awaitLinkThenTalk)
        }
        return Decision(label: tapAndTalk, action: .talk)
    }
}

/// The session card's headline when the glasses, not the session, are the news.
///
/// Phone-first: with glasses away the phone carries the session, so the card reports the session
/// ("Ready", "Listening…") exactly as it does for someone who never added glasses. The glasses'
/// own state stays on the glasses pill. The headline gives way to the glasses only while the
/// wearer has asked to connect them and the attempt is under way — that is when "Approve in Meta
/// AI…" or "Waiting for device…" is the thing to read. Before, those registration lines stayed on
/// the card after the attempt, over a phone that was ready to talk.
enum SessionCardGlassesHeadline {
    static func headline(connectAttemptInFlight: Bool,
                         link: GlassesConnectionPhase,
                         connectionStatus: String) -> String? {
        guard GlassesSupportPolicy.isSupported, connectAttemptInFlight, !link.isConnected else { return nil }
        if link.isConnecting { return String(localized: "Connecting…") }
        return connectionStatus == GlassesConnectionService.restingStatus
            ? String(localized: "Glasses Not Connected") : connectionStatus
    }
}

// MARK: - Session card: wake word off

/// The line the session card adds when the master "Listen for Wake Phrase" switch is off.
///
/// That switch can be turned off from places that are nowhere near the card — the Lock Screen Live
/// Activity's button, Control Center, the widget, the Action Button, Siri — and the card went on
/// saying "Ready" over a wake phrase that would never be heard. So the card says it, and tapping
/// the line turns listening back on.
///
/// Only when the wake phrase is *expected*: push-to-talk (`Config.silentMode`, the "Push-Talk"
/// tile) is the wearer's own choice to talk by tapping, and the card says nothing extra then.
///
/// Drawn as a chip in the card's pill row rather than a full-width line of its own, so the card
/// stays short and the conversation under it keeps the room. The chip is a button: one tap turns
/// the wake phrase back on, as the line's did.
enum SessionCardWakeWordNotice {
    /// The chip's word — the state. It is tinted like the card's other tappable text, and the
    /// VoiceOver hint names what the tap does.
    static var text: String { String(localized: "Wake word off", comment: "A small label on the Home card: the app is not listening for its wake phrase.") }
    static var accessibilityLabel: String { text }
    static var accessibilityHint: String { String(localized: "Turns listening for the wake phrase back on.") }

    static func shows(listeningEnabled: Bool, pushToTalk: Bool) -> Bool {
        !listeningEnabled && !pushToTalk
    }
}

// MARK: - Mic: hold to mute

/// Muting the microphone by holding the mic button (`BottomControlBar`).
///
/// Mute switches the wake phrase off, and it used to take half a second: the system's own
/// long-press time, and about how long a thumb rests on a button it means to tap. A slow tap
/// muted the mic without the wearer knowing, and the wake phrase stopped answering; all the
/// screen said was a small badge on the mic. So the hold is longer, and the hold is the whole
/// gesture: the release that ends it does not also run the mic's tap.
enum MicMuteHold {
    /// How long the mic must be held before it mutes or unmutes.
    static let seconds: Double = 1.0

    /// How long after a hold fired its release still counts as part of the hold. The release
    /// normally comes a moment after the haptic; the window only bounds a release the button never
    /// saw (the finger slid off), so a later tap is not swallowed.
    static let releaseWindow: TimeInterval = 5

    /// Whether a tap on the mic runs its action: not when it is the release of a hold that just
    /// muted or unmuted, which was the gesture the wearer meant.
    static func tapRuns(holdFiredAt: Date?, now: Date) -> Bool {
        guard let holdFiredAt else { return true }
        return now.timeIntervalSince(holdFiredAt) > releaseWindow
    }
}

/// The session card's chip for a muted microphone: shown while the mic is muted outside a live
/// session, so the state is on the card in words and not only as a badge on the mic. One tap
/// unmutes. A live session has its own mic, which this mute does not reach, so the chip would
/// misdescribe it there.
enum SessionCardMicMutedNotice {
    static var text: String { String(localized: "Microphone muted") }
    static var accessibilityHint: String { String(localized: "Turns the microphone back on.") }

    static func shows(micMuted: Bool, liveSessionActive: Bool) -> Bool {
        micMuted && !liveSessionActive
    }
}

// MARK: - Session card: mode dot

/// The reduced shape of `GeminiConnectionState` / `OpenAIRealtimeConnectionState` the mode dot
/// needs. Both realtime services declare the same five cases; this drops the server-supplied
/// `.error` payload (user-content class, and the dot only needs to know a failure happened), so
/// `SessionCardModeDot` stays free of either module and is testable on its own.
enum SessionCardRealtimePhase: Equatable {
    case disconnected, connecting, settingUp, ready, error
}

/// A semantic colour tier for a session-card indicator — pure so the mapping is testable without
/// touching `OGTheme`. The view is the only place a tier becomes a `Color`.
enum SessionCardTint: Equatable {
    /// Green — the thing described is fine, live, or simply available.
    case ok
    /// Amber — in progress (a link coming up), or a quiet condition worth a glance.
    case warn
    /// Red — failed.
    case error
    /// Grey — not right now, and nothing is wrong.
    case quiet
}

/// The colour tier for the dot beside "Mode: <persona>", and (so the row stays internally
/// consistent — its own existing comment calls the dot and the name "the same state, two roles")
/// the "Mode:"/"Active mode:" prefix and the name's colour beside it.
///
/// Before this type the row read `AppState.isConnected` — whether the *glasses* are linked — so it
/// went grey and said "Mode: Avenkin" the instant the wearer took the glasses off mid-conversation,
/// and green and "Active mode:" the instant they put them back on: a sentence that never mentions
/// glasses, driven entirely by them.
///
/// The fixed mapping, independent of hardware:
/// - **`.active`** (green, "Active mode:") — Avenkin is available to talk to or is in the middle of
///   it: ready for the next turn, listening, thinking (processing a turn, or a realtime link
///   connecting/setting up), or speaking. This is the common case the row exists to report — "can I
///   talk to Avenkin right now", not "is a call in progress".
/// - **`.muted`** — the wearer muted the mic. The session is fine; the input is deliberately off.
/// - **`.error`** — a realtime session reported an error.
/// - **`.offline`** — a realtime session the wearer started has dropped the link and is not
///   retrying. Direct (on-device) voice has no such state: there is no persistent link to lose.
enum SessionCardModeDot: Equatable {
    case active, muted, error, offline

    var tint: SessionCardTint {
        switch self {
        case .active: return .ok
        case .muted: return .warn
        case .error: return .error
        case .offline: return .quiet
        }
    }

    /// Whether the row's prefix reads "Active mode:" rather than "Mode:".
    var readsAsActiveMode: Bool { self == .active }

    /// Gemini Live / OpenAI Realtime.
    ///
    /// - Parameter sessionActive: `session.isActive` — before a turn starts, or after a clean stop,
    ///   this is `false` and the card's own headline already reads "Ready", so the dot matches it.
    static func realtime(sessionActive: Bool, phase: SessionCardRealtimePhase, muted: Bool,
                         reconnecting: Bool) -> SessionCardModeDot {
        if muted { return .muted }
        guard sessionActive else { return .active }
        switch phase {
        case .ready, .connecting, .settingUp: return .active
        case .error: return .error
        // Reconnecting is still trying — the row already reads "Reconnecting…"; a second
        // grey/alarm signal beside it would only repeat the sentence it sits next to.
        case .disconnected: return reconnecting ? .active : .offline
        }
    }

    /// Direct (on-device) voice: no persistent link to go offline from or error out of, so a mute is
    /// the only thing that ever leaves `.active` — listening, speaking and thinking
    /// (`AppState.isProcessing`) all read the same as idle-ready.
    static func direct(muted: Bool) -> SessionCardModeDot {
        muted ? .muted : .active
    }
}

// MARK: - Session card: glasses pill

/// What the glasses pill shows and does — link phase × stand-down × ever-added — decoupled from
/// `AppState.connectGlasses()`, which exists for a different request (see its own doc comment):
/// registering a pair that has never linked.
///
/// The accidental-tap bug this replaces: tapping the pill while the glasses were simply away ran
/// `connectGlasses()`, which waits up to 15 s and then surfaces the SDK's own text ("Glasses
/// registered but no device appeared (state 3)…") as an *error* — alarming, for a tap that only
/// ever meant "where are my glasses?". The pill now says what is actually true (attached,
/// connecting, paused, away) and, away, offers a plain hint instead of a wait and an error.
enum SessionCardGlassesPill {

    /// What the pill does on a tap.
    enum Action: Equatable {
        /// Ask to disconnect — today's confirmation dialog.
        case disconnect
        /// Lift the wearer's own stand-down. The link is already up; nothing to wait for.
        case resume
        /// Away, not connecting: show a plain hint, never `connectGlasses()`'s 15 s wait.
        case hint
        /// Connecting: nothing to do but wait.
        case none
        /// Connect the chosen pair, once: HeyCyan glasses, which never reconnect by themselves and
        /// whose connect is a moment's Bluetooth link, not Meta's registration wait (Plan OC).
        case connect
    }

    struct Presentation: Equatable {
        /// The visible word (and, per the accessibility rule below, the label VoiceOver reads).
        let word: String
        let tint: SessionCardTint
        /// A second, filled dot beside the symbol — only while the glasses are in active use.
        let showsLiveDot: Bool
        let action: Action
        /// VoiceOver label matches the visible word exactly; the hint names the tap action.
        var accessibilityLabel: String { word }
        let accessibilityHint: String
        /// What a `.hint` says, when it is not Meta's away hint (Plan OC).
        var hint: String? = nil
    }

    /// Whether the card mentions glasses at all: only while this phone has a pair added — registered
    /// or listed by the SDK — and only on a copy that offers glasses.
    ///
    /// Read from the live phase, not from `Config.glassesAdded`. That flag stays set forever once
    /// any pair was registered, so a phone whose glasses had been removed went on saying "Glasses
    /// away" on the main screen, about glasses that were no longer part of it. A pair nobody has
    /// added (or that was removed) is not news.
    static func shows(link: GlassesConnectionPhase, glassesSupported: Bool) -> Bool {
        glassesSupported && link.glassesAdded
    }

    /// `nil` when `shows(link:glassesSupported:)` is false — the pill does not appear at all.
    static func presentation(link: GlassesConnectionPhase, stoodDown: Bool,
                             glassesSupported: Bool) -> Presentation? {
        guard shows(link: link, glassesSupported: glassesSupported) else { return nil }

        if link.isConnected {
            if stoodDown {
                return Presentation(word: String(localized: "Glasses paused"), tint: .quiet, showsLiveDot: false,
                                    action: .resume,
                                    accessibilityHint: String(localized: "Double-tap to resume the glasses."))
            }
            return Presentation(word: String(localized: "Glasses attached"), tint: .ok, showsLiveDot: true,
                                action: .disconnect,
                                accessibilityHint: String(localized: "Double-tap to disconnect the glasses."))
        }
        if link.isConnecting {
            return Presentation(word: String(localized: "Connecting…"), tint: .warn, showsLiveDot: false,
                                action: .none,
                                accessibilityHint: String(localized: "Glasses are linking up."))
        }
        // `.addedDisconnected`: added, just not reachable.
        return Presentation(word: String(localized: "Glasses away"), tint: .quiet, showsLiveDot: false,
                            action: .hint,
                            accessibilityHint: String(localized: "Double-tap for help reconnecting the glasses."))
    }

    /// The hint shown on a tap while the glasses are away — a plain, immediate notice (`NoticeCenter`,
    /// `.advisory`), never the 15 s `connectGlasses()` wait or its SDK-flavoured error text. It
    /// says why they are away, from the reachability diagnosis (Plan HX P3), and names where the
    /// row for it is (`GlassesConnectRow`): the tap itself stays a hint, so the hint has to say
    /// where the thing to press lives. Kept short — the notice card shows four lines, and the path
    /// is the part that must not be cut off at a large text size.
    static func awayHint(for diagnosis: GlassesReachabilityDiagnosis) -> String {
        #if AVENKIN_PHONE_ONLY
        return GlassesSupportPolicy.unavailableReason()
        #else
        switch diagnosis {
        case .notAdded:
            return String(localized: "Glasses aren't connected — connect them to Meta AI in Settings › Devices & Privacy › Glasses.")
        case .awaitingApproval:
            return String(localized: "Approve Avenkin in the Meta AI app, or connect again in Settings › Devices & Privacy › Glasses.")
        case .permissionNeeded:
            return String(localized: "Glasses need camera access in Meta AI — allow it in Settings › Devices & Privacy › Glasses.")
        case .noDeviceSeen:
            return String(localized: "Meta AI isn't showing Avenkin your glasses yet — see Settings › Devices & Privacy › Glasses.")
        case .linkDown, .linkComingUp, .connected:
            // A link coming up or up never reaches the hint (the pill says so itself); worded
            // as out of reach in case a caller asks a moment late.
            return String(localized: "Glasses are out of reach — put them on, or see Settings › Devices & Privacy › Glasses.")
        }
        #endif
    }
}

// MARK: - Session card: glasses pill for the chosen family (Plan OC)

extension SessionCardGlassesPill {

    /// The pill for whichever glasses family is chosen. Meta's is exactly
    /// `presentation(link:stoodDown:glassesSupported:)`, read from Meta's link; HeyCyan's is read from
    /// the HeyCyan session (`GlassesFamilyStatus`), and never from Meta's; Even's likewise; voice-only glasses' from the
    /// audio devices in view.
    ///
    /// One addition for Meta (Plan MF P0): where this app was never registered with Meta AI, the card
    /// said nothing while the wearer was talking through a pair of glasses. It now says "Voice-only
    /// glasses". `metaRegisteredBefore` keeps that off a phone whose Meta link simply hasn't been read
    /// yet, which is every launch; there the pill waits for Meta's own word.
    static func presentation(family: GlassesFamily, link: GlassesConnectionPhase, stoodDown: Bool,
                             glassesSupported: Bool, heyCyan: HeyCyanLinkReading,
                             audioGlasses: AudioGlassesPresence, metaRegisteredBefore: Bool,
                             even: EvenLinkReading = .nothingChosen,
                             eyevue: EyevueLinkReading = .nothingChosen) -> Presentation? {
        switch family {
        case .meta:
            if link == .noGlassesAdded, !metaRegisteredBefore {
                return GlassesFamilyStatus.voiceOnlyPill(audioGlasses, couldDoMore: true,
                                                         glassesSupported: glassesSupported)
                    .map(presentation(of:))
            }
            return presentation(link: link, stoodDown: stoodDown, glassesSupported: glassesSupported)
        case .heyCyan:
            return GlassesFamilyStatus.heyCyanPill(heyCyan, glassesSupported: glassesSupported)
                .map(presentation(of:))
        case .eyevue:
            return GlassesFamilyStatus.eyevuePill(eyevue, glassesSupported: glassesSupported)
                .map(presentation(of:))
        case .voiceOnly:
            return GlassesFamilyStatus.voiceOnlyPill(audioGlasses, couldDoMore: false,
                                                     glassesSupported: glassesSupported)
                .map(presentation(of:))
        case .even:
            return GlassesFamilyStatus.evenPill(even, glassesSupported: glassesSupported)
                .map(presentation(of:))
        case .rokid:
            // Hi Rokid reports its own connection in Settings. Ignore Meta's phase here.
            return nil
        }
    }

    private static func presentation(of pill: GlassesFamilyStatus.Pill) -> Presentation {
        let tint: SessionCardTint
        switch pill.tone {
        case .ok: tint = .ok
        case .warn: tint = .warn
        case .quiet: tint = .quiet
        }
        let action: Action
        switch pill.action {
        case .disconnect: action = .disconnect
        case .connect: action = .connect
        case .hint: action = .hint
        case .none: action = .none
        }
        return Presentation(word: pill.word, tint: tint, showsLiveDot: pill.showsLiveDot, action: action,
                            accessibilityHint: pill.accessibilityHint, hint: pill.hint)
    }
}

// MARK: - Session card: job pill

/// Whether a Field Assist job is open, said on the session card — "Job running" or "Job paused" —
/// and a tap that goes to it.
///
/// A job can be open without anybody having decided to open one on that screen: a procedure tap
/// opens one silently, and closing the app pauses it and the next launch restores it. On a real
/// phone exactly that left a paused job sitting unseen for hours while its owner talked about the
/// weather, until "you can end" closed it. The Job tab already had Resume and End; what was missing
/// was any sign on the home screen that there was something there to resume or end. So whenever a
/// job is open the card says so, and a tap takes the wearer to the job's own page in the Job tab.
///
/// `nil` with no job open — and so for everyone without Field Assist, who can never have one. The
/// Job tab is drawn whenever a job is open (`JobTabPresence` — an open job outranks a lapsed
/// licence), so the tap always has somewhere to land.
enum SessionCardJobPill {

    /// What the pill does on a tap.
    enum Action: Equatable {
        /// Show the open job's page in the Job tab (`AppState.openJobs(.currentJob)`), where its
        /// Pause/Resume and End controls are.
        case openJob
    }

    struct Presentation: Equatable {
        /// The visible word (and the label VoiceOver reads).
        let word: String
        /// The SF Symbol beside it. Different for the two states, so running and paused differ
        /// in shape as well as colour — at accessibility sizes the colour is not the only signal.
        let systemImage: String
        let tint: SessionCardTint
        let action: Action
        /// VoiceOver label matches the visible word exactly; the hint names the tap action.
        var accessibilityLabel: String { word }
        let accessibilityHint: String
    }

    /// - Parameters:
    ///   - jobOpen: a job that has not ended and was not cancelled — running *or* paused, the same
    ///     test the Job tab's presence uses.
    ///   - paused: whether that job is paused (`FieldSession.pausedAt`), deliberately or because
    ///     the app closed.
    static func presentation(jobOpen: Bool, paused: Bool) -> Presentation? {
        guard jobOpen else { return nil }
        if paused {
            // Amber, not grey: grey says "not right now, and nothing is wrong", which is how a
            // paused job went unnoticed. A paused job is a quiet condition worth a glance — the
            // tier `SessionCardTint.warn` already names — not a failure.
            return Presentation(word: String(localized: "Job paused"), systemImage: "pause.circle", tint: .warn,
                                action: .openJob,
                                accessibilityHint: String(localized: "Double-tap to open the job, where you can resume or end it."))
        }
        return Presentation(word: String(localized: "Job running"), systemImage: "checklist", tint: .ok,
                            action: .openJob,
                            accessibilityHint: String(localized: "Double-tap to open the job, where you can pause or end it."))
    }

    /// The same, read straight off the field service's open session.
    static func presentation(session: FieldSession?) -> Presentation? {
        guard let session else { return nil }
        return presentation(jobOpen: session.endedAt == nil && session.outcome != .cancelled,
                            paused: session.pausedAt != nil)
    }
}

/// Whether bringing the wake word up on launch or foreground has to wait for glasses registration.
///
/// The wait exists because Bluetooth route churn while a registration is negotiating has been seen
/// to destabilise it. That only matters to someone with glasses. Before, the launch path waited
/// and then *skipped* the wake word if registration never completed, and the foreground path
/// skipped outright below registered — so a phone-only user never had a wake word at all.
enum WakeLaunchPolicy {
    /// Launch: wait (bounded) for registration to settle only when glasses are part of the setup
    /// and not yet registered. Whatever the wait ends with, the wake word then starts on whatever
    /// microphone there is — the wait protects the registration, it does not gate voice.
    static func awaitsRegistrationOnLaunch(stateRaw: Int, glassesAdded: Bool) -> Bool {
        glassesAdded && GlassesRegistration(stateRaw: stateRaw) != .registered
    }

    /// Foreground: nothing to wait for, so hold off only while a registration is visibly in flight
    /// (raw 2, `.registering`). Every other state — none, available, registered — starts.
    static func defersForegroundRestart(stateRaw: Int) -> Bool {
        GlassesRegistration(stateRaw: stateRaw) == .registering
    }
}
