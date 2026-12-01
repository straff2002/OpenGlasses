import Foundation

/// Choosing the assistant's text model, wherever it is chosen from.
extension AppState {

    /// Use a downloaded model as the assistant's (`LocalModelUse`). The conversation starts again,
    /// as with any other model.
    @discardableResult
    func useLocalModel(_ id: LocalModelID) -> LocalModelUse.Outcome {
        let before = LocalModelUse.inUse()
        let outcome = LocalModelUse.use(id)
        guard case .inUse(let configId) = outcome,
              let model = Config.savedModels.first(where: { $0.id == configId }) else {
            llmService.refreshActiveModel()
            return outcome
        }
        if before != id { llmService.clearHistory() }
        llmService.refreshActiveModel()
        moveToMode(for: model)
        return outcome
    }

    /// Leave a live mode that can't run `model`.
    func moveToMode(for model: ModelConfig) {
        // Picking a text model must not replace the independently configured live server.
        guard currentMode != .openaiCompatibleRealtime else { return }
        let isRealtimeModel = model.llmProvider == .openai && model.model.lowercased().contains("realtime")
        if isRealtimeModel && currentMode != .openaiRealtime {
            switchMode(to: .openaiRealtime)
        } else if currentMode == .geminiLive && model.llmProvider != .gemini {
            switchMode(to: .direct)
        } else if currentMode == .openaiRealtime && !isRealtimeModel {
            switchMode(to: .direct)
        }
    }
}
