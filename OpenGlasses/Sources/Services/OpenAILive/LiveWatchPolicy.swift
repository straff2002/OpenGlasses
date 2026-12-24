import Foundation

/// What a live preset asks GPT-Live to watch for and when to speak (Plan OQ, "The five modes").
///
/// The blocks are instructions to the model, so they are not localized. None of them identifies a
/// person: Meta's Acceptable Use Policy forbids it, and two of them say so to the model.
enum LiveWatchPolicy {
    // The new presets exist only as ids here until Plan OQ P3 adds them to `LiveAIMode`.
    static let observation = "observation"
    static let audioDescription = "audioDescription"
    static let findSomething = "findSomething"
    static let silent = "silent"

    /// Presets that are nothing without a live view.
    static let watchPresets: Set<String> = [observation, audioDescription, findSomething, silent]

    static func wantsCamera(_ presetID: String) -> Bool {
        watchPresets.contains(presetID) || ["accessibility", "reading", "museum"].contains(presetID)
    }

    /// Low where the wearer pauses mid-request or asked for quiet.
    static func eagerness(_ presetID: String) -> GPTLiveEagerness {
        presetID == "reading" || presetID == silent ? .low : .medium
    }

    /// The watch presets are offered only with a model that takes video.
    static func offered(presetID: String, modelTakesVideo: Bool) -> Bool {
        modelTakesVideo || !watchPresets.contains(presetID)
    }

    static func watchBlock(_ presetID: String) -> String {
        switch presetID {
        case observation:
            return "Watch policy: You are the wearer's eyes. They cannot see. Without being asked, say in one short "
                + "sentence when something they need to know comes into view or changes: an obstacle or step in their "
                + "path, a door, stairs or a kerb, a vehicle or person moving toward them, a change of room or "
                + "surroundings, a sign that matters for where they are going. Say where it is (left, right, ahead, "
                + "or a clock direction) and roughly how far. Do not describe what has not changed. Do not repeat "
                + "yourself. If nothing has changed, stay silent. Stop at once when the wearer speaks."
        case audioDescription:
            return "Watch policy: Describe what is happening for someone who cannot see it: what people are doing, how "
                + "they move, their gestures, and events as they unfold. Use short present-tense sentences, in the "
                + "gaps, as an audio describer would. Describe people only by what is visible and by what they do. "
                + "Never name anyone, never say who someone is or might be, and never guess a person's age, identity "
                + "or feelings. If you can't tell what is happening, say so. Stay silent while nothing happens. Stop "
                + "when the wearer speaks."
        case findSomething:
            return "Watch policy: The wearer will name a thing to look for. Until they do, wait. Once they have, stay "
                + "silent while it is not in view. The moment it is in view, say so and say where it is: left, right "
                + "or ahead, near what, and how far. If they ask, say you are still looking. Keep looking until they "
                + "say they have it or ask you to stop. If you are not sure it is the same thing, say what you see "
                + "and that you are not sure. If asked to find a particular person, say you can't identify people."
        case silent:
            return "Watch policy: Watch and listen, and stay completely silent until the wearer speaks to you. A quiet "
                + "line is not a reason to speak. Do not greet, comment, check in or acknowledge silence. When they "
                + "ask, answer briefly from what you see now, then be silent again."
        case "reading":
            return "Watch policy: When text is in view and the wearer asks, read it exactly. For small or dense print, "
                + "or when you are not certain of a word or a number, delegate to the backend to read it. Never guess "
                + "a number, a dose, a price or a date."
        default:
            return "Watch policy: Speak when spoken to. Answer questions about the view from what you see now."
        }
    }
}
