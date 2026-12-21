import Foundation

/// "Talk about what I see" (Plan OD decision 4): a temple tap, a ring clench or the capture button
/// starts a conversation whose next question goes to the model with a still from the glasses.
///
/// The flag is armed when the action runs in Direct mode and taken by the turn whose question is
/// sent, whatever that turn turns out to be: one press, one picture, never a second turn's. It is
/// also cleared wherever the conversation ends (`returnToWakeWord`), as the agent-turn flag is.
struct TalkAboutViewFlag: Equatable {
    private(set) var isArmed = false

    mutating func arm() { isArmed = true }

    /// Whether this turn is the one the action asked for. Disarms it.
    mutating func take() -> Bool {
        defer { isArmed = false }
        return isArmed
    }

    mutating func clear() { isArmed = false }
}

/// What the turn asks and says (Plan OD decision 4). Pure.
enum TalkAboutViewTurn {
    /// The prompt when the wearer's words are empty after trimming: the photo-and-describe one.
    static let describePrompt = "Describe what you see in this image."

    /// The wearer's own words are the prompt that goes with the still.
    static func prompt(for utterance: String) -> String {
        let trimmed = utterance.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? describePrompt : trimmed
    }

    /// Said before an answer given without a picture, because the glasses could not take one:
    /// the wearer asked about what they see, and an answer that sounds like it looked would mislead.
    static var noPictureNotice: String {
        String(localized: "I couldn't get a picture from the glasses, so this answer is without one.",
               comment: "Spoken before an answer when the wearer asked about what they see and the glasses camera took no picture.")
    }

    /// The reply as spoken and saved: the model's words, after the notice when no still went.
    static func reply(_ response: String, stillTaken: Bool) -> String {
        stillTaken ? response : noPictureNotice + " " + response
    }
}
