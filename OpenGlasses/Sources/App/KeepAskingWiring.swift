import Foundation
import UserNotifications

/// Keep asking until it's done (Plan LG), once the app is up: saying an ask aloud, and "done" said
/// right after one. The buttons on a notification and the background refill need none of this;
/// `OpenGlassesAppDelegate` sets those up.
extension AppState {

    func wireKeepAsking() {
        let service = KeepAskingService.shared
        service.start(
            canSay: { [weak self] in self?.mayInterruptWithSpeech ?? false },
            say: { [weak self] line, otherwise in
                guard let self else { return AgentMessageNotification.postToCenter(otherwise) }
                await AgentSpeechRoute.say(orPost: otherwise) {
                    switch await self.speechService.speakReporting(line, source: .alert) {
                    case .completed, .interrupted(by: .bargeIn), .interrupted(by: .stop): break
                    // Not heard, and its scheduled notification has been taken away.
                    case .interrupted, .suppressed, .failed: AgentMessageNotification.postToCenter(otherwise)
                    }
                }
            })
    }

    /// The conditions a price drop is said under: someone is there, it is not quiet hours, and
    /// nothing else is being said or heard.
    private var mayInterruptWithSpeech: Bool {
        let quiet = MyDayDeliveryPolicy.isQuiet(at: Date(), calendar: .current, settings: .current)
        let busy = isProcessing || isListening || speechService.isSpeaking
        return presenceMonitor.mode != .away && !quiet && !busy && !assistantAsleep
    }

    /// Whether something else is waiting on the wearer's answer, so that "done" or "not today" is for
    /// it and not for a reminder. Confirmations, procedures and the job's own questions are taken
    /// before this is asked.
    private var anotherQuestionIsOpen: Bool {
        if inConversation && assistantAskedLast { return true }
        if preparedCardSpeech.isAwaitingAnswer || toolConfirmationCoordinator.pending != nil { return true }
        if AgentSessionService.shared.pendingQuestion != nil { return true }
        return eveningCheckIn.pendingOffer?.isLive(at: Date()) ?? false
    }

    /// "Done" or "not today" in the ten minutes after an ask. False leaves the words to the assistant.
    func handleKeepAskingVoice(_ text: String) async -> Bool {
        let service = KeepAskingService.shared
        let line: String
        switch KeepAskingReply.decide(text, reminders: service.store.reminders, now: service.now(),
                                      calendar: service.calendar(),
                                      jobOpen: FieldSessionService.shared.activeSession != nil,
                                      questionOpen: anotherQuestionIsOpen) {
        case .none:
            return false
        case .settle(let id, let day, let answer):
            guard let title = service.store.reminders.first(where: { $0.id == id })?.title else { return false }
            line = service.settle(id, day: day, as: answer == .done ? .done : .stopped)
                ? KeepAskingReply.acknowledgement(answer, title: title) : KeepAskingReply.notSaved
        case .askWhich(_, let titles):
            line = KeepAskingReply.which(titles)
        }
        // So that "the tablets", said next, means something to the assistant.
        llmService.recordExternalExchange(user: text, assistant: line)
        await speechService.speak(line, source: .acknowledgement)
        return true
    }
}
