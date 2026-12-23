import XCTest
@testable import OpenGlasses

/// A model picked as the assistant's is stored on the main assistant and on the mode in use, so a
/// wake phrase does not put an older model back. The first assistant is made at first launch with
/// the model in use then (Apple Intelligence on a phone that has it and no key yet); the picker
/// used to store only the model in use, and every wake phrase put Apple Intelligence back.
final class AssistantModelChoiceTests: XCTestCase {

    private func mode(_ id: String, phrase: String, alternatives: [String] = [], model: String) -> Persona {
        Persona(id: id, name: id, wakePhrase: phrase, alternativeWakePhrases: alternatives,
                modelId: model, presetId: "", enabled: true)
    }

    private var main: Persona { mode("main", phrase: "avenkin", alternatives: ["hey avenkin"], model: "apple-intelligence") }
    private var museum: Persona { mode("museum", phrase: "hey museum", model: "gem") }
    private var travel: Persona { mode("travel", phrase: "hey travel", model: "apple-intelligence") }

    // MARK: - Which modes follow

    func testTheOnlyModeFollowsWhateverItsPhrase() {
        let only = mode("only", phrase: "computer", model: "apple-intelligence")
        XCTAssertEqual(AssistantModelChoice.modesToFollow(activePersonaId: nil, personas: [only],
                                                          mainWakePhrase: "avenkin"), ["only"])
    }

    func testTheModeBehindTheMainWakePhraseFollowsWithNoneInUse() {
        XCTAssertEqual(AssistantModelChoice.modesToFollow(activePersonaId: nil, personas: [museum, main, travel],
                                                          mainWakePhrase: "avenkin"), ["main"])
    }

    func testAnAlternativeSpellingOfTheMainPhraseCounts() {
        XCTAssertEqual(AssistantModelChoice.modesToFollow(activePersonaId: nil, personas: [museum, main],
                                                          mainWakePhrase: "Hey Avenkin"), ["main"])
    }

    func testTheModeInUseFollowsBesideTheMainAssistant() {
        XCTAssertEqual(AssistantModelChoice.modesToFollow(activePersonaId: "museum", personas: [main, museum, travel],
                                                          mainWakePhrase: "avenkin"), ["main", "museum"])
    }

    func testSeveralModesAndNoneBehindTheMainPhraseFollowOnlyTheOneInUse() {
        XCTAssertEqual(AssistantModelChoice.modesToFollow(activePersonaId: nil, personas: [museum, travel],
                                                          mainWakePhrase: "avenkin"), [])
        XCTAssertEqual(AssistantModelChoice.modesToFollow(activePersonaId: "travel", personas: [museum, travel],
                                                          mainWakePhrase: "avenkin"), ["travel"])
    }

    func testAModeInUseThatIsNoLongerSavedFollowsNothingExtra() {
        XCTAssertEqual(AssistantModelChoice.modesToFollow(activePersonaId: "gone", personas: [main, museum],
                                                          mainWakePhrase: "avenkin"), ["main"])
    }

    // MARK: - What is stored

    func testAPickReplacesTheMainAssistantsOlderModelAndLeavesOtherModesAlone() throws {
        let updated = try XCTUnwrap(AssistantModelChoice.applying(modelId: "cgpt", activePersonaId: nil,
                                                                  to: [main, museum, travel],
                                                                  mainWakePhrase: "avenkin"))
        XCTAssertEqual(updated.map(\.modelId), ["cgpt", "gem", "apple-intelligence"],
                       "a model set on another mode in its own settings is not the picker's to change")
        XCTAssertEqual(updated.map(\.id), ["main", "museum", "travel"])
    }

    func testAPickKeepsEverythingElseAboutTheMode() throws {
        var kept = main
        kept.icon = "sparkles"
        kept.soulOverride = "Be brief."
        let updated = try XCTUnwrap(AssistantModelChoice.applying(modelId: "claude", activePersonaId: nil,
                                                                  to: [kept], mainWakePhrase: "avenkin"))
        var expected = kept
        expected.modelId = "claude"
        XCTAssertEqual(updated, [expected])
    }

    func testAPickThatChangesNothingStoresNothing() {
        XCTAssertNil(AssistantModelChoice.applying(modelId: "apple-intelligence", activePersonaId: nil,
                                                   to: [main, museum], mainWakePhrase: "avenkin"))
        XCTAssertNil(AssistantModelChoice.applying(modelId: "cgpt", activePersonaId: nil,
                                                   to: [museum, travel], mainWakePhrase: "avenkin"))
        XCTAssertNil(AssistantModelChoice.applying(modelId: "cgpt", activePersonaId: nil, to: [],
                                                   mainWakePhrase: "avenkin"))
    }

    // MARK: - Through the settings

    private let keys = ["savedPersonas", "activePersonaId", "wakePhrase", "activeModelId"]
    private var before: [String: Any] = [:]

    override func setUp() {
        super.setUp()
        for key in keys { before[key] = UserDefaults.standard.object(forKey: key) }
    }

    override func tearDown() {
        for key in keys {
            if let value = before[key] {
                UserDefaults.standard.set(value, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        before = [:]
        super.tearDown()
    }

    func testChoosingAModelStoresItAsInUseAndOnTheMainAssistant() {
        Config.setSavedPersonas([main, museum])
        Config.setWakePhrase("avenkin")
        Config.setActivePersonaId(nil)
        Config.setActiveModelId("apple-intelligence")

        Config.chooseAssistantModel("cgpt")

        XCTAssertEqual(UserDefaults.standard.string(forKey: "activeModelId"), "cgpt")
        XCTAssertEqual(Config.savedPersonas.map(\.modelId), ["cgpt", "gem"],
                       "the main wake phrase would otherwise put Apple Intelligence back")
    }

    func testChoosingAModelInAModeStoresItOnThatModeToo() {
        Config.setSavedPersonas([main, museum, travel])
        Config.setWakePhrase("avenkin")
        Config.setActivePersonaId("museum")

        Config.chooseAssistantModel("claude")

        XCTAssertEqual(Config.savedPersonas.map(\.modelId), ["claude", "claude", "apple-intelligence"])
    }

    func testStoringTheChoiceAloneLeavesEveryModeAsItWas() {
        Config.setSavedPersonas([main, museum])
        Config.setWakePhrase("avenkin")
        Config.setActivePersonaId(nil)

        Config.setActiveModelId("gem")

        XCTAssertEqual(Config.savedPersonas.map(\.modelId), ["apple-intelligence", "gem"],
                       "a mode the wearer switched to, or the fallback after a deleted model, picks nothing")
    }
}
