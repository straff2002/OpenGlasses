import Foundation

/// The mode that spoke a result, on loan while the wearer answers it.
///
/// A result spoken under a mode opens the microphone, and the reply is for the mode that spoke.
/// The queue used to get there by making that mode the wearer's own: it stored the mode's model
/// and prompt, and nothing put the old ones back. A daily task under a mode on the on-phone model
/// made the on-phone model the wearer's saved model every day.
///
/// Here the mode, its model and its prompt are on loan. The loan starts when the reply opens and
/// ends with the conversation the reply belongs to, however that ends. Then the wearer's own mode
/// is back, and their model and prompt are in use again because they were never replaced. It also
/// ends when the wearer switches to another mode, and then the switch stands. Nothing here is
/// stored, so an app that dies with a loan out starts again on the wearer's own.
///
/// Pure. `NoticeModeKeeper` applies it to the app.
struct NoticeMode {

    /// A loan that is out.
    struct Loan: Equatable {
        /// The mode that spoke.
        let modeId: String
        /// The id of the mode the wearer had when the reply opened. Nil for none. An id and not a
        /// copy: a tour's current stop can move during the reply, and the saved mode is the one
        /// to put back.
        let modeBefore: String?
        let model: BorrowedModels.Token?
        let prompt: BorrowedPrompt?
    }

    /// A loan that ended: what to hand back.
    struct Ended: Equatable {
        let model: BorrowedModels.Token?
        let prompt: BorrowedPrompt?
        /// Whether `modeBefore` goes back in use. False when the wearer switched mode, or a newer
        /// result took the loan over.
        let restoresMode: Bool
        let modeBefore: String?
    }

    private(set) var loan: Loan?

    /// The wearer's mode from before a loan, kept while its conversation is put away. The end of
    /// every conversation clears the mode in use, and can run a while after the conversation
    /// ended (after a spoken goodbye). Those places read `modeAfterConversation`, so they clear a
    /// conversation's mode without also clearing the one the wearer had before the result spoke.
    private(set) var owed: String?

    /// A reply opens for `modeId`. `modeBefore` is the wearer's mode now. `model` and `prompt` are
    /// the borrows made for the reply.
    ///
    /// With a loan already out (two results one after the other), the newer mode takes over and
    /// the older loan's borrows come back to be returned. The mode to put back is still the one
    /// from before the first loan: the mode in use now is the first loan's, not the wearer's.
    mutating func begin(modeId: String, modeBefore: String?, model: BorrowedModels.Token?,
                        prompt: BorrowedPrompt?) -> Ended? {
        owed = nil
        guard let replaced = loan else {
            loan = Loan(modeId: modeId, modeBefore: modeBefore, model: model, prompt: prompt)
            return nil
        }
        loan = Loan(modeId: modeId, modeBefore: replaced.modeBefore, model: model, prompt: prompt)
        return Ended(model: replaced.model, prompt: replaced.prompt, restoresMode: false, modeBefore: nil)
    }

    /// The conversation ended, by any route: silence, goodbye, cancel, sleep, listening turned
    /// off, the glasses released. The loan is over and the wearer's mode goes back.
    mutating func conversationEnded() -> Ended? {
        guard let ended = loan else { return nil }
        loan = nil
        owed = ended.modeBefore
        return Ended(model: ended.model, prompt: ended.prompt, restoresMode: true,
                     modeBefore: ended.modeBefore)
    }

    /// A conversation began. Whatever mode it runs under ends with it, as always.
    mutating func conversationBegan() {
        owed = nil
    }

    /// The mode in use changed to `id` (nil for none).
    ///
    /// Another mode while a loan is out is the wearer switching: the loan ends and their switch
    /// stands. The loan's own mode, set as the reply opens, changes nothing. No mode at all is the
    /// end of a conversation clearing it, and the loan ends with `conversationEnded`.
    ///
    /// Outside a loan, any change other than back to the owed mode is the wearer's (another mode,
    /// a tour removed), and the owed mode is forgotten so nothing brings it back.
    mutating func modeChanged(to id: String?) -> Ended? {
        if let owed, owed != id { self.owed = nil }
        guard let out = loan, let id, id != out.modeId else { return nil }
        loan = nil
        return Ended(model: out.model, prompt: out.prompt, restoresMode: false, modeBefore: nil)
    }

    /// The mode in use once a conversation has been put away: none, or the one the wearer had
    /// before a result's reply borrowed the conversation.
    var modeAfterConversation: String? { owed }
}

/// Applies `NoticeMode` to the app. The queue owns the one in use; `AppState` tells it when a
/// conversation begins or ends and when the mode in use changes.
///
/// Everything it touches comes through `Hands`, so a test can run a reply from start to end with
/// no settings store and no Keychain.
@MainActor
final class NoticeModeKeeper {

    struct Hands {
        var modeInUse: @MainActor () -> Persona?
        /// The saved mode with this id, as it is now. Nil once it has been removed or turned off.
        var savedMode: @MainActor (String) -> Persona?
        var inConversation: @MainActor () -> Bool
        var setMode: @MainActor (Persona?) -> Void
        /// Nil when the mode names no model this phone has: the reply stays on the model in use.
        var borrowModel: @MainActor (String) -> BorrowedModels.Token?
        var returnModel: @MainActor (BorrowedModels.Token?) -> Void
        var borrowPrompt: @MainActor (String) -> BorrowedPrompt
        var returnPrompt: @MainActor (BorrowedPrompt?) -> Void
        /// The model in use may have changed: whatever shows its name reads it again.
        var modelInUseChanged: @MainActor () -> Void
    }

    var hands: Hands?
    private var state = NoticeMode()

    /// Whether a mode is on loan. For tests and the support trace.
    var isOnLoan: Bool { state.loan != nil }

    /// The microphone is about to open for a reply to a result `persona` spoke. Call it before
    /// the conversation is marked as begun.
    func replyOpens(for persona: Persona) {
        guard let hands else { return }
        // A conversation already running has its own mode, which ends with it.
        let before = hands.inConversation() ? nil : hands.modeInUse()?.id
        let replaced = state.begin(modeId: persona.id, modeBefore: before,
                                   model: hands.borrowModel(persona.modelId),
                                   prompt: hands.borrowPrompt(persona.presetId))
        if let replaced {
            hands.returnModel(replaced.model)
            hands.returnPrompt(replaced.prompt)
        }
        hands.setMode(persona)
        hands.modelInUseChanged()
    }

    func conversationBegan() {
        state.conversationBegan()
    }

    func conversationEnded() {
        handBack(state.conversationEnded())
    }

    func modeChanged(to id: String?) {
        handBack(state.modeChanged(to: id))
    }

    /// What the end of a conversation sets the mode in use to: none, or the wearer's mode from
    /// before a reply, if they still have it. See `NoticeMode.owed`.
    var modeAfterConversation: Persona? {
        guard let id = state.modeAfterConversation else { return nil }
        return hands?.savedMode(id)
    }

    private func handBack(_ ended: NoticeMode.Ended?) {
        guard let ended, let hands else { return }
        hands.returnModel(ended.model)
        hands.returnPrompt(ended.prompt)
        if ended.restoresMode { hands.setMode(ended.modeBefore.flatMap { hands.savedMode($0) }) }
        hands.modelInUseChanged()
    }
}
