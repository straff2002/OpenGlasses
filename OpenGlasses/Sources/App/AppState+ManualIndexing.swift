import Foundation

extension AppState {

    /// Whether a turn is under way, which re-indexing the manuals gives way to
    /// (`VaultEmbeddingUpgrade`). Every signal ends with the turn. The wake-word listener, an open
    /// conversation and an open live session are not among them, because each can last for hours,
    /// and neither is `isListening`, which stays set when the recorder fails to start.
    var isTurnLiveForIndexing: Bool {
        // A turn being routed, answered or replaced by a barge-in.
        !acceptsTypedTurn
            // The model's own work, which can outlive a cancelled turn, and a scheduled run's.
            || llmService.isProcessing || llmService.isTurnInFlight
            // The wearer's words being recorded: 10 s at most when nothing is said.
            || transcriptionService.isRecording
            || speechService.isSpeaking
            || geminiLiveSession.isExchangeUnderWay || openAIRealtimeSession.isExchangeUnderWay
    }
}
