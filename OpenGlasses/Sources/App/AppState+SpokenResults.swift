import Foundation

extension AppState {
    /// Puts what Avenkin has just said unasked into the model's history, so "yes, do that" has
    /// something to refer to. Called once the turn's conversation is settled and before its question
    /// is sent: any earlier, and starting a new conversation would clear it again.
    func addSpokenResultsToConversation() {
        for result in spokenResults.take(at: Date()) { llmService.recordSpokenResult(result) }
    }
}
