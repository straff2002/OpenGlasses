import Foundation

/// Which modes take the model the wearer picks as the assistant's.
///
/// Every mode names a model, and saying a mode's wake phrase puts that model in use
/// (`Config.adoptPersonaModel`). The first assistant is a mode too: it is made at first launch
/// with the model in use then, which on a phone with Apple Intelligence and no key yet is Apple
/// Intelligence. The model picker and the Assistant role stored only the model in use, so the next
/// wake phrase put the mode's older model back, every time.
///
/// A picked model is therefore also stored on the main assistant (the mode behind the main wake
/// phrase) and on the mode in use. A model set on any other mode in its own settings is left alone.
enum AssistantModelChoice {

    /// The ids of the modes that follow a pick, in the order they are saved.
    ///
    /// - Parameters:
    ///   - activePersonaId: the mode the app is routed to, if any.
    ///   - mainWakePhrase: the app's own wake phrase. The mode that answers to it is the main
    ///     assistant; with none answering and one mode saved, that one is.
    static func modesToFollow(activePersonaId: String?, personas: [Persona], mainWakePhrase: String) -> [String] {
        let phrase = mainWakePhrase.lowercased()
        var main = phrase.isEmpty ? nil : personas.first { $0.allPhrases.contains(phrase) }?.id
        if main == nil, personas.count == 1 { main = personas.first?.id }
        return personas.map(\.id).filter { $0 == main || $0 == activePersonaId }
    }

    /// `personas` with `modelId` stored on the modes that follow the pick, or nil when none changes.
    static func applying(modelId: String, activePersonaId: String?, to personas: [Persona],
                         mainWakePhrase: String) -> [Persona]? {
        let follow = Set(modesToFollow(activePersonaId: activePersonaId, personas: personas,
                                       mainWakePhrase: mainWakePhrase))
        var updated = personas
        var changed = false
        for index in updated.indices where follow.contains(updated[index].id) && updated[index].modelId != modelId {
            updated[index].modelId = modelId
            changed = true
        }
        return changed ? updated : nil
    }
}
