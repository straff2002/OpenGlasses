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
                                  supportsVision: seesPhotos(LocalModelSelection.installation(for: id, repository: repository)),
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

    /// Whether a photo turn can go to this model: an MLX model by its checkpoint, a GGUF model by its
    /// vision file being on the phone (Plan PG P3). Never from a name.
    static func seesPhotos(_ installation: InstalledLocalModel) -> Bool {
        switch installation.runtime {
        case .mlx: return LocalLLMService.isVisionCapable(modelId: installation.id.rawValue)
        case .llamaCpp: return installation.visionFile != nil
        }
    }

    /// The saved configurations once the chosen GGUF model's vision file has come or gone. Every local
    /// configuration runs the chosen GGUF model (`LocalModelSelection.modelForTurn`), so all follow it.
    /// Pure.
    static func configurations(_ saved: [ModelConfig], chosenGGUFSeesPhotos sees: Bool) -> [ModelConfig] {
        saved.map { config in
            guard config.llmProvider == .local, config.supportsVision != sees else { return config }
            var config = config
            config.supportsVision = sees
            return config
        }
    }

    /// Bring the saved configurations in step with the files on the phone. Does nothing when an MLX
    /// model is chosen: what it can do never changes under it.
    @MainActor
    static func refreshPhotos(repository: LocalModelRepository) {
        guard let selected = LocalModelSelection.store(repository: repository).selectedID(),
              let installation = repository.installation(for: selected), installation.runtime == .llamaCpp else { return }
        let saved = Config.savedModels
        let updated = configurations(saved, chosenGGUFSeesPhotos: seesPhotos(installation))
        if updated != saved { Config.setSavedModels(updated) }
    }

    /// The same once a chosen GGUF model is deleted: each local configuration is back to its own MLX
    /// model, whose eyes are its checkpoint's. Pure.
    static func configurationsAfterRemovingGGUF(_ saved: [ModelConfig]) -> [ModelConfig] {
        saved.map { config in
            guard config.llmProvider == .local, config.supportsVision == true,
                  !LocalLLMService.isVisionCapable(modelId: config.model) else { return config }
            var config = config
            config.supportsVision = false
            return config
        }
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
