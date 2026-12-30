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
        choose(id, repository: repository)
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

    /// The saved configurations, each local one marked with whether the model it runs sees photos.
    /// `only` limits that to the configurations naming one model. Pure.
    static func configurations(_ saved: [ModelConfig], only: LocalModelID? = nil,
                               seesPhotos: (String) -> Bool) -> [ModelConfig] {
        saved.map { config in
            guard config.llmProvider == .local, only == nil || only?.rawValue == config.model else { return config }
            let sees = seesPhotos(config.model)
            guard config.supportsVision != sees else { return config }
            var config = config
            config.supportsVision = sees
            return config
        }
    }

    /// Make `id` the model Local uses, and mark which configurations now see photos.
    ///
    /// Every local configuration runs a chosen GGUF model (`LocalModelSelection.modelForTurn`), so all
    /// of them change when one is chosen, and all change back when it is left for an MLX model.
    /// Between MLX models only the configuration naming the new one does.
    @MainActor
    static func choose(_ id: LocalModelID, repository: LocalModelRepository = LocalModelRepository()) {
        let store = LocalModelSelection.store(repository: repository)
        func isGGUF(_ id: LocalModelID) -> Bool {
            LocalModelSelection.runtime(for: id, repository: repository) == .llamaCpp
        }
        let leavesGGUF = store.selectedID().map(isGGUF) ?? false
        store.select(id)
        markPhotos(only: leavesGGUF || isGGUF(id) ? nil : id, repository: repository)
    }

    /// Bring the saved configurations in step with the files on the phone. Does nothing when an MLX
    /// model is chosen: what it can do never changes under it.
    @MainActor
    static func refreshPhotos(repository: LocalModelRepository) {
        guard let selected = LocalModelSelection.store(repository: repository).selectedID(),
              repository.installation(for: selected)?.runtime == .llamaCpp else { return }
        markPhotos(repository: repository)
    }

    /// Mark the saved configurations by the model each one runs now. Also for after a chosen GGUF
    /// model is deleted, when each is back to its own.
    @MainActor
    static func markPhotos(only: LocalModelID? = nil, repository: LocalModelRepository) {
        let selected = LocalModelSelection.store(repository: repository).selectedID()
        let onPhone = LocalModelSelection.onPhone(repository: repository)
        let saved = Config.savedModels
        let updated = configurations(saved, only: only) { model in
            let own = LocalModelID(model)
            let runs = LocalModelSelection.modelForTurn(configured: own, selected: selected, onPhone: onPhone) ?? own
            return seesPhotos(LocalModelSelection.installation(for: runs, repository: repository))
        }
        if updated != saved { Config.setSavedModels(updated) }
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
