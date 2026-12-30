import XCTest
@testable import OpenGlasses

/// Using a downloaded model in one step: the saved configuration it ends up on.
final class LocalModelUseTests: XCTestCase {

    private let mlx = LocalModelID("mlx-community/a-4bit")
    private let gguf = LocalModelID("owner/repo#m.gguf")

    private func config(_ id: String, _ provider: LLMProvider, model: String = "m", name: String = "Mine") -> ModelConfig {
        ModelConfig(id: id, name: name, provider: provider.rawValue, apiKey: "", model: model, baseURL: "")
    }

    private func using(_ id: LocalModelID, _ runtime: LocalModelRuntime, vision: Bool = false, saved: [ModelConfig],
                       active: String) -> (saved: [ModelConfig], configId: String) {
        LocalModelUse.configurations(using: id, runtime: runtime, supportsVision: vision, saved: saved, activeId: active)
    }

    /// Build 808: with only a cloud model saved, a GGUF model could be downloaded and never used.
    func testAGGUFModelWithNoLocalConfigurationGetsOne() throws {
        let cloud = config("cloud", .openai)
        let made = using(gguf, .llamaCpp, saved: [cloud], active: "cloud")
        XCTAssertEqual(made.saved.count, 2)
        XCTAssertEqual(made.saved.first, cloud, "the cloud model is untouched")
        let local = try XCTUnwrap(made.saved.last)
        XCTAssertEqual(local.id, made.configId)
        XCTAssertEqual(local.llmProvider, .local)
        XCTAssertEqual(local.model, "", "never a GGUF id, and never a model that isn't on the phone")
    }

    /// Local runs MLX and GGUF models, so its name in the provider list says neither, and the
    /// messages that send someone to it use the name they will see there.
    func testLocalIsNamedForBothRuntimes() throws {
        let name = LLMProvider.local.displayName
        XCTAssertFalse(name.contains("MLX"), name)
        XCTAssertFalse(name.contains("GGUF"), name)
        let messages = [LocalLLMError.modelNotLoaded.errorDescription,
                        LocalInferenceError.notLoaded.errorDescription,
                        LlamaBackendError.notLoaded.errorDescription,
                        LlamaBackendError.runtimeDisabled.errorDescription]
        for message in messages {
            let message = try XCTUnwrap(message)
            XCTAssertTrue(message.contains(name), message)
        }
    }

    func testAnMLXModelIsNamedInTheConfigurationAndAGGUFModelNeverIs() {
        let saved = [config("local", .local, model: "mlx-community/old-4bit")]
        XCTAssertEqual(using(mlx, .mlx, saved: saved, active: "x").saved[0].model, mlx.rawValue)
        XCTAssertEqual(using(gguf, .llamaCpp, saved: saved, active: "x").saved[0].model, "mlx-community/old-4bit")
    }

    func testTheActiveLocalConfigurationIsKeptOverTheFirst() {
        let saved = [config("first", .local), config("second", .local)]
        XCTAssertEqual(using(mlx, .mlx, saved: saved, active: "second").configId, "second")
        XCTAssertEqual(using(mlx, .mlx, saved: saved, active: "second").saved[0], saved[0])
        XCTAssertEqual(using(mlx, .mlx, saved: saved, active: "cloud").configId, "first")
    }

    func testTheNameAndSettingsAreKeptAndVisionFollowsTheModel() {
        var local = config("local", .local, name: "Van model")
        local.smallContext = true
        local.supportsVision = true
        let used = using(gguf, .llamaCpp, saved: [local], active: "local").saved[0]
        XCTAssertEqual(used.name, "Van model")
        XCTAssertEqual(used.smallContext, true)
        XCTAssertEqual(used.supportsVision, false, "a text-only model isn't offered photos")
        XCTAssertEqual(using(mlx, .mlx, vision: true, saved: [local], active: "local").saved[0].supportsVision, true)
    }

    // MARK: - A GGUF model's vision file (Plan PG P3)

    private func ggufInstallation(withVisionFile: Bool) -> InstalledLocalModel {
        let files = [LocalModelFile(relativePath: "m.gguf", byteCount: 1, sha256: "a", role: .weights),
                     LocalModelFile(relativePath: "mmproj.gguf", byteCount: 1, sha256: "b", role: .projector)]
        return InstalledLocalModel(
            descriptor: LocalModelDescriptor(id: gguf, displayName: "M", runtime: .llamaCpp, repositoryID: "owner/repo",
                                             revision: "r", files: files, capabilities: [.text], contextLength: 4096,
                                             estimatedWeightsBytes: 1, estimatedWorkingBytes: 1, minimumHeadroomBytes: 0),
            storage: .managed(directoryName: "m"), installedAt: Date(),
            validatedFiles: withVisionFile ? files : [files[0]])
    }

    func testAGGUFModelSeesPhotosOnlyWithItsVisionFileOnThePhone() {
        XCTAssertTrue(LocalModelUse.seesPhotos(ggufInstallation(withVisionFile: true)))
        XCTAssertFalse(LocalModelUse.seesPhotos(ggufInstallation(withVisionFile: false)),
                       "the catalogue lists the file, but this phone hasn't got it")
    }

    func testEveryLocalConfigurationFollowsTheChosenGGUFModel() {
        var cloud = config("cloud", .openai)
        cloud.supportsVision = true
        let saved = [cloud, config("one", .local), config("two", .local)]
        let seeing = LocalModelUse.configurations(saved, seesPhotos: { _ in true })
        XCTAssertEqual(seeing.map(\.supportsVision), [true, true, true])
        let blind = LocalModelUse.configurations(seeing, seesPhotos: { _ in false })
        XCTAssertEqual(blind.map(\.supportsVision), [true, false, false], "a cloud model is left alone")
    }

    /// Whatever the GGUF model left behind. A text-only one used to leave a model that sees photos
    /// marked as unable to, and its photos went to a cloud model.
    func testLeavingTheGGUFModelGivesEachConfigurationItsOwnModelsEyes() {
        for left in [true, false] {
            var seeing = config("one", .local, model: "mlx-community/gemma-4-e2b-it-4bit")
            seeing.supportsVision = left
            var textOnly = config("two", .local, model: "mlx-community/Qwen2.5-0.5B-Instruct-4bit")
            textOnly.supportsVision = left
            let after = LocalModelUse.configurations([seeing, textOnly], seesPhotos: LocalLLMService.isVisionCapable(modelId:))
            XCTAssertEqual(after.map(\.supportsVision), [true, false], "left as \(left)")
        }
    }

    func testChoosingAnotherMLXModelLeavesTheOtherConfigurationsAlone() {
        var other = config("two", .local, model: "me/my-own-model")
        other.supportsVision = true
        let after = LocalModelUse.configurations([config("one", .local, model: mlx.rawValue), other], only: mlx,
                                                 seesPhotos: { _ in false })
        XCTAssertEqual(after.map(\.supportsVision), [false, true])
    }

    func testTheAssistantsChoicesNameTheModelThatWillAnswer() throws {
        let local = config("local", .local, model: "mlx-community/deleted-4bit")
        var inputs = ModelRoleInputs(savedModels: [local])
        inputs.localModelNames = ["local": "Gemma 4 E2B"]
        let option = try XCTUnwrap(ModelRoleCatalog.options(for: .assistant, inputs: inputs).first)
        XCTAssertTrue(try XCTUnwrap(option.subtitle).hasSuffix("Gemma 4 E2B"))
        XCTAssertFalse(try XCTUnwrap(option.subtitle).contains("deleted"))
    }

    func testAModelThatCannotBeTheAssistantsSaysWhoSetsIt() {
        XCTAssertTrue(LocalModelPresentation.chosenOnly(organization: "Example Co").hasPrefix("Example Co "))
        XCTAssertFalse(LocalModelPresentation.chosenOnly(organization: nil).isEmpty)
    }
}
