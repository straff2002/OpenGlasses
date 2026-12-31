import Foundation

/// What an error is allowed to sound like (pure).
///
/// Live-traced failure: a model-load `DecodingError` reached TTS verbatim and the glasses
/// read out "keyNotFound(path: [language_model, model, layers, 15…" to the user. Spoken
/// errors must be human sentences; internals belong in the log.
enum SpokenErrorPolicy {
    /// A short, speakable reason. Uses the error's `localizedDescription` only when it
    /// looks like prose; otherwise a generic line.
    static func spokenReason(for error: Error) -> String {
        let description = error.localizedDescription
        return looksHuman(description) ? description : String(localized: "Something went wrong on the device — check the debug log for details.")
    }

    /// What a failed photo turn says, or nil when the wearer cancelled it (a barge-in is not a
    /// failure to announce). Which half failed decides the line: a camera that would not take the
    /// picture, or a picture no model could answer about. With model-switch narration on, the
    /// second names the cascade's real reason, as a spoken turn does.
    ///
    /// `gap` is the credential gap behind `error`, when known (Plan KL P0): "…couldn't get an
    /// answer about it — you're not signed in to ChatGPT."
    /// `perMinute` is what the turn knows about a refusal over the account's per-minute
    /// allowance (Plan KL P1), passed on to `exhaustionReason`.
    /// `photoSaved` is whether Photos has the picture. It is said only where nothing else is left to
    /// do for the wearer: no model of theirs can look at pictures.
    static func photoFailureLine(for error: Error, photoCaptured: Bool, narrateModelFailures: Bool,
                                 gap: CredentialGap? = nil, perMinute: PerMinuteNotice? = nil,
                                 photoSaved: Bool = false) -> String? {
        if isCancellation(error) { return nil }
        // Plan PF: the photo was taken and no model was asked; the reason is the whole sentence.
        if let problem = error as? PictureProblem { return problem.localizedDescription }
        guard photoCaptured else { return String(localized: "Sorry, I couldn't take a photo. \(spokenReason(for: error))") }
        if case LLMError.noVisionModel = error {
            return photoSaved
                ? String(localized: "The photo is saved, but none of your AI models can look at pictures. You can add one that can in Settings, under Assistant.")
                : String(localized: "I took the photo, but none of your AI models can look at pictures. You can add one that can in Settings, under Assistant.")
        }
        guard narrateModelFailures else {
            return String(localized: "I took the photo, but couldn't get an answer about it. \(spokenReason(for: error))")
        }
        return String(localized: "I took the photo, but couldn't get an answer about it — \(ModelSwitchNarrator.exhaustionReason(lastError: error, gap: gap, perMinute: perMinute)).")
    }

    static func isCancellation(_ error: Error) -> Bool {
        error is CancellationError || (error as? URLError)?.code == .cancelled
    }

    /// Prose heuristic: short, no code-ish brackets/underscores/paths, has spaces.
    static func looksHuman(_ text: String) -> Bool {
        guard !text.isEmpty, text.count <= 200, text.contains(" ") else { return false }
        let codey: [Character] = ["[", "]", "{", "}", "_", "(", ")"]
        let codeyCount = text.filter { codey.contains($0) }.count
        return codeyCount < 3 && !text.contains("keyNotFound") && !text.contains("Error Domain")
    }
}
