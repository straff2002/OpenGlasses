import XCTest
@testable import OpenGlasses

/// Every built-in mode answers with its own prompt, in every app language.
///
/// A mode carries no prompt of its own: it points at a shipped preset by id
/// (`Persona.presetId`). When that id is missing from the stored presets, `activePreset` is nil and
/// the mode answers as the default assistant. The Chinese list shipped six prompts and none of the
/// fourteen the modes point at, so on a phone first opened in Chinese only the default answered.
final class BuiltInModePromptTests: XCTestCase {

    private let presetKey = "activePromptPresetId"
    private let presetsKey = "savedPromptPresets"
    private let legacyPromptKey = "customSystemPrompt"
    private let nameKey = "assistantDisplayName"
    private let personaKey = "activePersonaId"

    private var saved: [String: Any?] = [:]
    private var allKeys: [String] { [presetKey, presetsKey, legacyPromptKey, nameKey, personaKey] }

    override func setUp() {
        super.setUp()
        for key in allKeys {
            saved[key] = UserDefaults.standard.object(forKey: key)
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    override func tearDown() {
        for key in allKeys {
            if let value = saved[key] ?? nil { UserDefaults.standard.set(value, forKey: key) }
            else { UserDefaults.standard.removeObject(forKey: key) }
        }
        saved = [:]
        super.tearDown()
    }

    /// The app's languages as `preferredLanguageCode` reports them ("zh" for both Chinese scripts),
    /// plus English and Chinese whatever the test host bundles.
    private var appLanguageCodes: [String] {
        let codes = Bundle.main.localizations.map { Locale(identifier: $0).language.languageCode?.identifier ?? $0 }
        return Array(Set(codes + ["en", "zh"])).sorted()
    }

    /// Every preset id something shipped points at: each built-in mode, and a new tour.
    private var referencedPresetIds: [String] {
        let modes = Config.builtInPersonaTemplates().map(\.presetId).filter { !$0.isEmpty }
        let tour = Persona.makeTour(named: "Test", modelId: "", id: "t1").presetId
        return Array(Set(modes + [tour])).sorted()
    }

    // MARK: - Every language ships every prompt a mode points at

    func testEveryBuiltInModePointsAtAPromptShippedInEveryLanguage() {
        XCTAssertTrue(referencedPresetIds.contains("preset-museum-guide"))
        XCTAssertTrue(referencedPresetIds.contains("preset-travel-guide"))
        for language in appLanguageCodes {
            for device in AssistantIdentity.Device.allCases {
                let shipped = Set(Config.builtInPresets(device: device, languageCode: language).map(\.id))
                for id in referencedPresetIds {
                    XCTAssertTrue(shipped.contains(id), "\(language) \(device): no shipped prompt \(id)")
                }
            }
        }
    }

    /// Every language ships the same ids, so no preset exists in one language only.
    func testEveryLanguageShipsTheSamePresetIds() {
        let english = Config.builtInPresets(device: .phone, languageCode: "en").map(\.id)
        XCTAssertTrue(english.contains("preset-ultra-concise"))
        for language in appLanguageCodes {
            XCTAssertEqual(Config.builtInPresets(device: .phone, languageCode: language).map(\.id), english,
                           "\(language) ships a different set of presets")
        }
    }

    /// Chinese keeps the prompts it has; a preset with no Chinese version yet uses the English one.
    func testChineseKeepsItsOwnPromptsAndUsesEnglishForTheRest() throws {
        for device in AssistantIdentity.Device.allCases {
            let chinese = Config.chineseBuiltInPresets(device: device)
            let english = Config.builtInPresets(device: device, languageCode: "en")
            let shipped = Config.builtInPresets(device: device, languageCode: "zh")
            for preset in chinese {
                XCTAssertEqual(shipped.first { $0.id == preset.id }, preset)
            }
            for id in ["preset-ultra-concise", "preset-museum-guide", "preset-travel-guide"] {
                let fallback = try XCTUnwrap(english.first { $0.id == id })
                XCTAssertEqual(shipped.first { $0.id == id }, fallback)
            }
        }
    }

    // MARK: - An existing install gains the missing prompts, on read only

    /// A phone first opened in Chinese stored the six Chinese presets. A mode pointing at one it
    /// never stored now answers with that mode's own prompt, and storage is not rewritten.
    func testAnInstallSeededWithoutAModesPromptAnswersWithItOnRead() throws {
        Config.setSavedPresets(Config.chineseBuiltInPresets())
        let stored = UserDefaults.standard.data(forKey: presetsKey)

        for id in ["preset-museum-guide", "preset-ultra-concise", "preset-travel-guide"] {
            Config.setActivePresetId(id)
            for device in AssistantIdentity.Device.allCases {
                let shipped = try XCTUnwrap(Config.builtInPresets(device: device).first { $0.id == id })
                XCTAssertEqual(Config.activePreset(device: device), shipped, "\(id) \(device)")
                XCTAssertEqual(Config.systemPrompt(device: device), shipped.prompt, "\(id) \(device)")
            }
        }
        let ids = Config.savedPresets.map(\.id)
        XCTAssertEqual(ids.count, Set(ids).count, "no preset is listed twice")
        XCTAssertEqual(Set(ids), Set(Config.builtInPresets().map(\.id)))
        XCTAssertEqual(UserDefaults.standard.data(forKey: presetsKey), stored,
                       "reading must not rewrite stored presets")
    }

    /// A prompt the wearer edited keeps its words and its place, and is not listed twice.
    func testAnEditedModePromptStaysTheWearers() {
        let edited = PromptPreset(id: "preset-museum-guide", name: "我的博物馆",
                                  prompt: "你是我的博物馆导游。只说一句话。", isBuiltIn: false)
        Config.setSavedPresets(Config.chineseBuiltInPresets() + [edited])
        Config.setActivePresetId(edited.id)

        for device in AssistantIdentity.Device.allCases {
            XCTAssertEqual(Array(Config.systemPrompt(device: device).utf8), Array(edited.prompt.utf8))
            XCTAssertEqual(Config.savedPresets(device: device).filter { $0.id == edited.id }, [edited])
        }
    }

    /// A list holding none of the shipped presets is not one the app seeded: it is left as stored.
    func testAListWithNoShippedPresetsIsLeftAsStored() {
        let mine = PromptPreset(id: "user-1", name: "Mine", prompt: "Be brief.", isBuiltIn: false)
        Config.setSavedPresets([mine])
        XCTAssertEqual(Config.savedPresets, [mine])
    }
}
