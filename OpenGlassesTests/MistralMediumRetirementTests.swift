import XCTest
@testable import OpenGlasses

/// Saved Mistral Medium models move to Mistral 5 Flash once, on update, and nothing else does.
final class MistralMediumRetirementTests: XCTestCase {

    private func medium(_ id: String = "mine", model: String = "mistral-medium-latest") -> ModelConfig {
        var config = ModelConfig.defaultConfig(for: .mistral)
        config.id = id
        config.apiKey = "fixture-key"
        config.model = model
        return config
    }

    private func moved(_ config: ModelConfig, company: String? = nil) -> ModelConfig {
        var models = [config]
        _ = MistralMediumRetirement.move(&models, companyModelID: company)
        return models[0]
    }

    // MARK: - What moves

    func testEveryMediumMovesAndKeepsWhatIsTheWearers() {
        for id in MistralMediumRetirement.retiredIDs.union([" Mistral-Medium-Latest "]) {
            var config = medium(model: id)
            config.smallContext = true
            config.reasoningEffort = ReasoningEffort.high.rawValue
            var expected = config
            expected.model = "mistral-5-flash"
            XCTAssertEqual(moved(config), expected, id)
        }
    }

    func testTheReplacementIsTheDefaultAndIsNotItselfRetired() {
        XCTAssertEqual(MistralMediumRetirement.replacement, LLMProvider.mistral.defaultModel)
        XCTAssertFalse(MistralMediumRetirement.retiredIDs.contains(MistralMediumRetirement.replacement))
    }

    func testOtherModelsStay() {
        for id in ["mistral-5-flash", "mistral-large-latest", "mistral-small-latest", "magistral-medium-latest",
                   "devstral-medium-latest", "mistral-medium-4", ""] {
            XCTAssertEqual(moved(medium(model: id)), medium(model: id), id)
        }
        var openRouter = medium()
        openRouter.provider = LLMProvider.openrouter.rawValue
        XCTAssertEqual(moved(openRouter), openRouter, "another provider keeps its own names")
    }

    func testAnotherServerBehindTheMistralProviderStays() {
        for address in ["https://models.example.com/v1/chat/completions", "https://mistral.ai.example.com/v1", ""] {
            var config = medium()
            config.baseURL = address
            XCTAssertEqual(moved(config), config, address)
        }
    }

    func testTheCompanysModelStays() {
        XCTAssertEqual(moved(medium("firm"), company: "firm").model, "mistral-medium-latest")
        XCTAssertEqual(moved(medium("mine"), company: "firm").model, "mistral-5-flash")
    }

    // MARK: - Labels and vision

    func testALabelThatNamesMediumIsCorrectedAndOthersStay() {
        let labels = [
            "Mistral Medium": "Mistral 5 Flash",
            "Mistral Medium 3.5": "Mistral 5 Flash",
            "Mistral AI — mistral-medium-latest": "Mistral AI — Mistral 5 Flash",
            "Mistral AI — mistral-medium-2508": "Mistral AI — Mistral 5 Flash",
            "mistral medium (work)": "Mistral 5 Flash (work)",
            "Mistral AI": "Mistral AI",
            "Magistral Medium": "Magistral Medium",
            "Work": "Work",
        ]
        for (old, new) in labels { XCTAssertEqual(MistralMediumRetirement.renamed(old), new) }
    }

    func testOnlyAVisionChoiceSurvives() {
        var blind = medium(model: "mistral-medium-2505")
        blind.supportsVision = false   // what the editor saved for a model it thought text-only
        XCTAssertTrue(moved(blind).visionEnabled)
        var switchedOff = medium()
        switchedOff.supportsVision = false
        XCTAssertFalse(moved(switchedOff).visionEnabled, "switched off on a model that sees is a choice")
        XCTAssertTrue(moved(medium()).visionEnabled)
    }

    // MARK: - Once, and only when it is stored

    /// Runs `body` with its own flag store and the saved models put back afterwards.
    private func withSavedModels(_ models: [ModelConfig], _ body: (UserDefaults) throws -> Void) throws {
        let original = Config.savedModels
        let suite = "MistralMediumRetirementTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer {
            Config.setSavedModels(original)
            defaults.removePersistentDomain(forName: suite)
        }
        XCTAssertTrue(Config.setSavedModels(models))
        try body(defaults)
    }

    private func savedModel(_ id: String) -> String? { Config.savedModels.first { $0.id == id }?.model }

    func testMediumPickedAgainAfterTheMoveIsKept() throws {
        try withSavedModels([medium(), Config.appleIntelligenceDefault]) { defaults in
            XCTAssertTrue(Config.moveMistralMediumToFlashIfNeeded(in: defaults, company: { nil }))
            XCTAssertEqual(savedModel("mine"), "mistral-5-flash")

            XCTAssertTrue(Config.setSavedModels([medium(), Config.appleIntelligenceDefault]))
            XCTAssertTrue(Config.moveMistralMediumToFlashIfNeeded(in: defaults, company: { nil }))
            XCTAssertEqual(savedModel("mine"), "mistral-medium-latest", "the wearer's own choice was moved")
        }
    }

    func testAPhoneWithNoMediumIsDoneToo() throws {
        try withSavedModels([Config.appleIntelligenceDefault]) { defaults in
            XCTAssertTrue(Config.moveMistralMediumToFlashIfNeeded(in: defaults, company: { nil }))
            XCTAssertFalse(MistralMediumRetirement.isDue(in: defaults))
        }
    }

    func testAnEnrolmentThatCannotBeReadHoldsTheMove() throws {
        try withSavedModels([medium(), Config.appleIntelligenceDefault]) { defaults in
            defaults.set(Data("not a record".utf8), forKey: OrgProfileManager.recordKey)
            XCTAssertFalse(Config.moveMistralMediumToFlashIfNeeded(in: defaults, company: { nil }))
            XCTAssertEqual(savedModel("mine"), "mistral-medium-latest")
            XCTAssertTrue(MistralMediumRetirement.isDue(in: defaults))
        }
    }
}
