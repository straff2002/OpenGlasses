import Foundation

/// Saying a reply the app wrote with safety notes in it (Plan MV P1; owner, 2026-12-01): in full
/// with a job's first value, then a reminder with the notes still in the chat. Any other reply is
/// said exactly as it was.
extension AppState {

    /// Say a reply, saved as `written` in the message `messageID`. `manual` is what the app wrote,
    /// in pieces, when it wrote one.
    @discardableResult
    func sayReply(_ written: String, manual: ManualReply?, messageID: String?, source: SpeechSource,
                  onDeviceOnly: Bool = false) async -> SpeechDeliveryOutcome {
        var openedCard = false
        let outcome = await ManualReplySpeaker.say(
            written, reply: manual, isShown: isInOpenChat(written, messageID: messageID),
            session: FieldSessionService.shared, watch: { UnbrokenPlaybackWatch() },
            showWhole: { openedCard = hudAnswerCard.showWhole(written, question: turnUtterance) },
            play: { await speechService.speakReporting($0, source: source, onDeviceOnly: onDeviceOnly) })
        if openedCard { hudAnswerCard.endTurn() }
        return outcome
    }

    /// Whether all of `written` is in the conversation open on the phone. Not for a private turn,
    /// one that wasn't saved, or one saved in a conversation the technician has left.
    private func isInOpenChat(_ written: String, messageID: String?) -> Bool {
        guard let messageID, persistsConversation,
              let open = conversationStore.threads.first(where: { $0.id == conversationStore.activeThreadId }) else {
            return false
        }
        return open.messages.contains { $0.id == messageID && $0.content == written }
    }

    /// Whether the turn asks for the job's safety notes and the app will read them, so it needs no
    /// picture, whatever "read the" would otherwise mean. Only with a downloaded model selected: a
    /// cloud model's turn is as it was.
    func readsSafetyNotes(for query: String) -> Bool {
        Config.manualFactsEnabled && Config.activeModel?.llmProvider == .local
            && FieldSessionService.shared.safetyNotesReply(to: query) != nil
    }
}
