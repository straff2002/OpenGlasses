import Foundation

/// What a live preset asks GPT-Live to watch for and when to speak (Plan OQ, "The five modes").
///
/// The blocks are instructions to the model, so they are not localized. None of them identifies a
/// person: Meta's Acceptable Use Policy forbids it, and two of them say so to the model.
enum LiveWatchPolicy {
    // The watch modes' ids (`WatchMode`). Which live model is offered them is `LiveModeOffer`'s.
    static let observation = WatchMode.observation.id
    static let audioDescription = WatchMode.audioDescription.id
    static let findSomething = WatchMode.findSomething.id
    static let silent = WatchMode.silent.id

    /// Presets that are nothing without a live view.
    static let watchPresets = Set(WatchMode.allCases.map(\.id))

    /// The presets besides Blind Assistant that are written for a wearer who cannot see, and so carry
    /// `BlindAssistanceContract` and the reply check's phrase tables as it does.
    static func carriesBlindAssistance(_ presetID: String) -> Bool { watchPresets.contains(presetID) }

    static func wantsCamera(_ presetID: String) -> Bool {
        watchPresets.contains(presetID) || ["accessibility", "reading", "museum"].contains(presetID)
    }

    /// Low where the wearer pauses mid-request or asked for quiet.
    static func eagerness(_ presetID: String) -> GPTLiveEagerness {
        presetID == "reading" || presetID == silent ? .low : .medium
    }

    /// GPT-Live's own lead-in for each watch mode, in place of the mode's prefix.
    ///
    /// The modes themselves are `LiveAIMode.watchModes` (Plan OR), one list for every engine. On
    /// GPT-Live what each watches for, and when it speaks, is `watchBlock`'s, and the
    /// blind-assistance contract is laid over the instruction whole (`GPTLivePromptComposer`), so a
    /// lead-in only has to be safe by itself. The mode's own prefix says all of that again for the
    /// engines that have no watch block.
    static let leadIns: [String: String] = [
        observation: "The wearer cannot see. Tell them about what is around them, and never guess at what "
            + "you can't make out.\n\n",
        audioDescription: "Describe what is happening for someone who cannot see it. Never name or identify "
            + "anyone.\n\n",
        findSomething: "Help the wearer find a thing they name. You can't identify people, so never look for "
            + "a particular person.\n\n",
        silent: "Stay silent until the wearer speaks to you.\n\n",
    ]

    /// What a session's instruction starts with for `mode`.
    static func prefix(of mode: LiveAIMode, onLiveEngine: Bool) -> String {
        guard onLiveEngine, let leadIn = leadIns[mode.id] else { return mode.promptPrefix }
        return leadIn
    }

    /// Whether the presets that watch can run: a GPT-Live model that takes video, switched on.
    static func takesVideo(_ model: RealtimeModelConfig?, isOffered: Bool = GPTLiveConnection.isOffered) -> Bool {
        guard isOffered, let model, model.profile == .openAILiveV1 else { return false }
        return GPTLiveModel.takesVideo(model.model)
    }

    /// Quiet is what the watch presets are for, so on GPT-Live they get an hour, with the warning a
    /// minute before. A wearer who turned the limit off, or set a longer one, keeps that.
    static func idlePolicy(presetID: String, onLiveEngine: Bool, configured: LiveIdlePolicy?) -> LiveIdlePolicy? {
        guard onLiveEngine, watchPresets.contains(presetID), let configured else { return configured }
        return LiveIdlePolicy(idleLimit: max(3600, configured.idleLimit), warningLead: 60)
    }

    /// The rest of the prompt tells every preset to speak only when spoken to.
    static let reportsAreNotReplies = "What you say under this watch policy is a report from the view, not a reply: "
        + "the instruction to reply only when the user is speaking to you is about other people's speech and the "
        + "room's noise, and does not stop these reports."

    /// `BlindAssistanceContract` asks for an observation by default, and outranks what follows it.
    static let quietIsChosen = "The blind-assistance guidance to offer an observation by default does not apply in "
        + "this preset: staying quiet is what the wearer chose. Its other rules still govern everything you do say."

    static func watchBlock(_ presetID: String) -> String {
        switch presetID {
        case observation:
            return "Watch policy: You are the wearer's eyes. They cannot see. Without being asked, say in one short "
                + "sentence when something they need to know comes into view or changes: an obstacle or step in their "
                + "path, a door, stairs or a kerb, a vehicle or person moving toward them, a change of room or "
                + "surroundings, a sign that matters for where they are going. Say where it is (left, right, ahead, "
                + "or a clock direction) and roughly how far. Do not describe what has not changed. Do not repeat "
                + "yourself. If nothing has changed, stay silent. Stop at once when the wearer speaks. "
                + reportsAreNotReplies
        case audioDescription:
            return "Watch policy: Describe what is happening for someone who cannot see it: what people are doing, how "
                + "they move, their gestures, and events as they unfold. Use short present-tense sentences, in the "
                + "gaps, as an audio describer would. Describe people only by what is visible and by what they do. "
                + "Never name anyone, never say who someone is or might be, and never guess a person's age, identity "
                + "or feelings. If you can't tell what is happening, say so. Stay silent while nothing happens. Stop "
                + "when the wearer speaks. " + reportsAreNotReplies
        case findSomething:
            return "Watch policy: The wearer will name a thing to look for. Until they do, wait. Once they have, stay "
                + "silent while it is not in view. The moment it is in view, say so and say where it is: left, right "
                + "or ahead, near what, and how far. If they ask, say you are still looking. Keep looking until they "
                + "say they have it or ask you to stop. If you are not sure it is the same thing, say what you see "
                + "and that you are not sure. If asked to find a particular person, say you can't identify people. "
                + quietIsChosen
        case silent:
            return "Watch policy: Watch and listen, and stay completely silent until the wearer speaks to you. A quiet "
                + "line is not a reason to speak. Do not greet, comment, check in or acknowledge silence. When they "
                + "ask, answer briefly from what you see now, then be silent again. " + quietIsChosen
        case "reading":
            return "Watch policy: When text is in view and the wearer asks, read it exactly. For small or dense print, "
                + "or when you are not certain of a word or a number, delegate to the backend to read it. Never guess "
                + "a number, a dose, a price or a date."
        default:
            return "Watch policy: Speak when spoken to. Answer questions about the view from what you see now."
        }
    }
}
