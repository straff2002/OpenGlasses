import Foundation

/// Use a downloaded model, in one step: choose it, and make it the assistant's model.
///
/// Choosing a model, loading it and making Local the assistant's model were three things in three
/// places, and nothing said so. On build 808 a technician downloaded and loaded a model and never
/// used it.
enum LocalModelUse {

    enum Outcome: Equatable {
        /// It is the assistant's model now.
        case inUse(configId: String)
        /// It is the model Local uses, but something else sets the assistant's model.
        case chosenOnly(organization: String?)
    }

    /// The saved configurations with one that runs `id`, and which it is. The active one when that
    /// is local, else the first local one, else a new one. Its name and other settings are kept.
    /// Pure.
    ///
    /// A GGUF model is named only by the selection, never here (`LocalModelSelection`), so a
    /// configuration made for one has no model of its own.
    static func configurations(using id: LocalModelID, runtime: LocalModelRuntime, supportsVision: Bool,
                               saved: [ModelConfig], activeId: String) -> (saved: [ModelConfig], configId: String) {
        var saved = saved
        let index: Int
        if let found = saved.firstIndex(where: { $0.id == activeId && $0.llmProvider == .local })
            ?? saved.firstIndex(where: { $0.llmProvider == .local }) {
            index = found
        } else {
            var made = ModelConfig.defaultConfig(for: .local)
            made.model = ""
            saved.append(made)
            index = saved.count - 1
        }
        if runtime == .mlx { saved[index].model = id.rawValue }
        saved[index].supportsVision = supportsVision
        return (saved, saved[index].id)
    }

    @MainActor
    static func use(_ id: LocalModelID, repository: LocalModelRepository = LocalModelRepository()) -> Outcome {
        let runtime = LocalModelSelection.runtime(for: id, repository: repository)
        LocalModelSelection.store(repository: repository).select(id)
        // Read after selecting, which may have changed the saved model id.
        let made = configurations(using: id, runtime: runtime,
                                  supportsVision: runtime == .mlx && LocalLLMService.isVisionCapable(modelId: id.rawValue),
                                  saved: Config.savedModels, activeId: Config.chosenModelId)
        if made.saved != Config.savedModels { Config.setSavedModels(made.saved) }
        if case .pinned(let organization) = ModelRoleCatalog.availability(of: .assistant, inputs: .live) {
            return .chosenOnly(organization: organization)
        }
        guard case .assistantChanged = ModelRoleWriter.apply(.model(configId: made.configId), role: .assistant) else {
            return .chosenOnly(organization: nil)
        }
        return .inUse(configId: made.configId)
    }

    /// The model the wearer chose to answer the assistant's turns, when it is a downloaded one.
    /// The choice, not a model one turn has borrowed: this marks the selected row in a picker.
    static func inUse() -> LocalModelID? {
        guard let active = Config.chosenModel, active.llmProvider == .local else { return nil }
        return LocalModelSelection.modelForTurn(configured: active.model)
    }

    /// What to call `id` in a list.
    static func name(of id: LocalModelID, repository: LocalModelRepository = LocalModelRepository()) -> String {
        LocalModelSelection.installation(for: id, repository: repository).descriptor.displayName
    }
}
