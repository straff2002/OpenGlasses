import XCTest
@testable import OpenGlasses

/// The NeuTTS on-device voice (Plan PP).
@MainActor
final class NeuTTSVoiceTests: XCTestCase {

    private var folder: URL!
    private var savedVoices: Any?
    private var savedProvider: FieldAssistEntitlementProvider!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("neutts-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        savedVoices = UserDefaults.standard.object(forKey: "neuTTSVoices")
        UserDefaults.standard.removeObject(forKey: "neuTTSVoices")
        savedProvider = FieldAssistEntitlement.shared.provider
        FieldAssistEntitlement.shared.provider = StubEntitlementProvider(.init())
        PolicyEnvelope.clear()
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
        UserDefaults.standard.set(savedVoices, forKey: "neuTTSVoices")
        FieldAssistEntitlement.shared.provider = savedProvider
        PolicyEnvelope.clear()
    }

    // MARK: - The voices

    func testEveryVoiceShipsItsFileAndTranscript() {
        XCTAssertEqual(NeuTTSVoiceCatalog.all.count, 18)
        for voice in NeuTTSVoiceCatalog.all {
            XCTAssertNotNil(NeuTTSVoiceCatalog.file(for: voice), voice.id)
            XCTAssertFalse(voice.transcript.isEmpty, voice.id)
        }
        XCTAssertEqual(NeuTTSVoiceCatalog.languages, ["en", "de", "es", "fr", "it", "ko", "pt", "zh"])
    }

    func testAChosenVoiceIsUsedOnlyForItsOwnLanguage() {
        XCTAssertEqual(NeuTTSVoiceCatalog.voice(for: "en", chosen: [:])?.id, "arthur")
        XCTAssertEqual(NeuTTSVoiceCatalog.voice(for: "en", chosen: ["en": "nora"])?.id, "nora")
        XCTAssertEqual(NeuTTSVoiceCatalog.voice(for: "fr", chosen: ["en": "nora"])?.id, "camille")
        XCTAssertEqual(NeuTTSVoiceCatalog.voice(for: "en", chosen: ["en": "gone"])?.id, "arthur")
        XCTAssertNil(NeuTTSVoiceCatalog.voice(for: "ja", chosen: [:]))
        Config.setNeuTTSVoice("nora", for: "en")
        Config.setNeuTTSVoice("elise", for: "fr")
        XCTAssertEqual(Config.neuTTSVoices, ["en": "nora", "fr": "elise"])
    }

    // MARK: - The language

    private func language(_ text: String, detected: String? = nil, app: String = "en") -> String? {
        NeuTTSText.language(of: text, detected: detected, appLanguage: app)
    }

    func testAKnownLanguageDecides() {
        XCTAssertEqual(language("Il fait beau aujourd'hui.", detected: "fr"), "fr")
        XCTAssertEqual(language("今天天气很好。", detected: "zh-Hans"), "zh")
        XCTAssertNil(language("Dzisiaj jest ładna pogoda.", detected: "pl"), "the next voice says it")
        XCTAssertNil(language("今日はいい天気です。", detected: "ja"))
    }

    func testAShortTextUsesTheAppsLanguageUnlessItsScriptSaysOtherwise() {
        XCTAssertEqual(language("OK"), "en")
        XCTAssertEqual(language("Oui", app: "fr"), "fr")
        XCTAssertNil(language("Tak", app: "pl"))
        XCTAssertEqual(language("42", app: "de"), "de")
        XCTAssertEqual(language("OK", app: "zh"), "en")
        XCTAssertEqual(language("你好"), "zh")
        XCTAssertEqual(language("네"), "ko")
        for text in ["Да", "שלום", "مرحبا", "नमस्ते", "はい", "東京へ"] { XCTAssertNil(language(text), text) }
    }

    func testEnglishNumbersAreReadTheAmericanWayOnlyInTheUnitedStates() {
        XCTAssertEqual(NeuTTSText.readingCode(for: "en", region: "US"), "en")
        XCTAssertEqual(NeuTTSText.readingCode(for: "en", region: "NZ"), "en-GB")
        XCTAssertEqual(NeuTTSText.readingCode(for: "en", region: nil), "en-GB")
        XCTAssertEqual(NeuTTSText.readingCode(for: "fr", region: "US"), "fr")
    }

    func testALongTextIsCutWithoutLosingAWord() {
        let text = Array(repeating: "The bus leaves from stop 4 at ten past nine.", count: 40).joined(separator: " ")
        let pieces = NeuTTSText.pieces(of: text, language: "en")
        XCTAssertEqual(pieces.joined(separator: " "), text)
        XCTAssertTrue(pieces.allSatisfy { $0.utf16.count <= NeuTTSText.pieceLimit })
        let chinese = String(repeating: "今天天气很好。", count: 30)
        let cut = NeuTTSText.pieces(of: chinese, language: "zh")
        XCTAssertEqual(cut.joined(), chinese)
        XCTAssertTrue(cut.allSatisfy { $0.utf16.count <= NeuTTSText.unspacedPieceLimit })
    }

    // MARK: - The order

    func testItComesAfterTheCloudVoicesAndBeforeKokoro() {
        func chain(_ preference: TTSEnginePreference, kokoro: Bool = true, neuTTS: Bool = true,
                   _ urgency: TextToSpeechService.SpeechUrgency = .low) -> [TTSEngine] {
            TTSEngineSelector.chain(preference: preference,
                                    availability: .init(elevenLabsReady: true, kokoroReady: kokoro, neuTTSReady: neuTTS),
                                    urgency: urgency)
        }
        XCTAssertEqual(chain(.auto), [.elevenLabs, .neutts, .kokoro, .system])
        XCTAssertEqual(chain(.elevenLabs), [.elevenLabs, .neutts, .kokoro, .system])
        XCTAssertEqual(chain(.neutts), [.neutts, .kokoro, .system], "never a paid voice")
        XCTAssertEqual(chain(.neutts, neuTTS: false), [.kokoro, .system])
        XCTAssertEqual(chain(.kokoro), [.kokoro, .system], "the voice that was chosen")
        XCTAssertEqual(chain(.auto, .high), [.neutts, .kokoro, .elevenLabs, .system], "an alert doesn't wait for the network")
        XCTAssertEqual(chain(.auto, kokoro: false, .high), [.neutts, .elevenLabs, .system])
        XCTAssertEqual(ReplyLanguagePolicy.expectedEngine(preference: .neutts, configuredCloudVoices: [],
                                                          kokoroReady: false, neuTTSReady: true), .neutts)
        XCTAssertEqual(ReplyLanguagePolicy.expectedEngine(preference: .auto, configuredCloudVoices: [],
                                                          kokoroReady: true, neuTTSReady: true), .neutts)
        XCTAssertFalse(TTSEngine.neutts.isCloud)
        XCTAssertNil(TTSEngine.neutts.speechRoute)
    }

    // MARK: - The organisation's switch

    private func manage(_ settings: [String: RawSetting]) {
        let profile = ConfigProfile(keyId: "k", profileId: "p", organizationName: "Fixture Ltd",
                                    issued: Date(), leaseDays: 30, settings: settings)
        PolicyEnvelope.install(ProfileApplier.apply(profile: profile, resolvableVaultIds: []),
                               organizationName: "Fixture Ltd")
    }

    func testAPersonalPhoneMayAlwaysUseIt() {
        XCTAssertTrue(Config.neuTTSAllowed)
    }

    func testACompanyPhoneMayOnlyWhenItsProfileSaysSo() {
        manage([:])
        XCTAssertFalse(Config.neuTTSAllowed, "off until the company switches it on")
        manage(["organizationAllowsNeuTTS": RawSetting(.bool(false), .default)])
        XCTAssertFalse(Config.neuTTSAllowed)
        manage(["organizationAllowsNeuTTS": RawSetting(.bool(true), .default)])
        XCTAssertTrue(Config.neuTTSAllowed)
    }

    func testAnOrganisationsLicenceWithNoProfileLeavesItOff() {
        FieldAssistEntitlement.shared.provider = StubEntitlementProvider(.init(evidence: [
            .verifiedOrganizationLicense(licenseIDHash: "fixture", expiration: .distantPast)]))
        XCTAssertFalse(Config.neuTTSAllowed)
    }

    func testTheSettingIsTheCompanysOwn() {
        XCTAssertEqual(SettingKey.organizationAllowsNeuTTS.kind, .profileOwned(.bool))
        XCTAssertEqual(ProfileContract.allowList["organizationAllowsNeuTTS"], "owned:bool")
        XCTAssertTrue(ProfileContract.administratorEditableSettings.contains("organizationAllowsNeuTTS"))
    }

    func testAPhoneThatMayNotUseItIsNotOfferedIt() {
        let hidden = ModelRoleInputs(savedModels: [], neuTTSOffered: false)
        let state = ModelRoleState(assistantId: "", voice: .neutts)
        XCTAssertFalse(ModelRoleCatalog.options(for: .voice, inputs: hidden).contains { $0.choice == .voice(.neutts) })
        XCTAssertEqual(ModelRoleCatalog.effectiveSelection(.voice, state: state, inputs: hidden), .voice(.auto))
        let offered = ModelRoleInputs(savedModels: [])
        XCTAssertTrue(ModelRoleCatalog.options(for: .voice, inputs: offered).contains { $0.choice == .voice(.neutts) })
        XCTAssertEqual(ModelRoleCatalog.effectiveSelection(.voice, state: state, inputs: offered), .voice(.neutts))
    }

    // MARK: - The download

    private var bundle: NeuTTSModelBundle {
        // The digest of "hello".
        NeuTTSModelBundle(id: "t", displayName: "t", directoryName: "NeuTTS",
                          releaseURL: URL(string: "https://example.com/r/")!,
                          files: [.init(name: "a.gguf", bytes: 5,
                                        sha256: "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824")])
    }

    private func download(_ contents: String) async -> NeuTTSModelDownloader {
        let downloader = NeuTTSModelDownloader(
            bundle: bundle, modelDirectory: folder.appendingPathComponent("NeuTTS"),
            installer: NeuTTSModelBundle.installer { url, destination, _ in
                XCTAssertEqual(url.absoluteString, "https://example.com/r/a.gguf")
                try Data(contents.utf8).write(to: destination)
                return Int64(contents.utf8.count)
            })
        await downloader.download()
        return downloader
    }

    func testTheRightFileIsInstalled() async {
        let downloader = await download("hello")
        XCTAssertEqual(downloader.state, .ready)
    }

    func testAChangedFileIsRefused() async {
        let downloader = await download("hellp")
        guard case .failed = downloader.state else { return XCTFail("\(downloader.state)") }
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("NeuTTS").path))
    }

    func testTheModelComesFromThisAppsOwnReleaseWithItsLicence() {
        let bundle = NeuTTSModelBundle.active
        XCTAssertEqual(bundle.url(for: bundle.files[0]).absoluteString,
                       "https://github.com/straff2002/OpenGlasses/releases/download/neutts-mini-1/neutts-backbone-q8_0.gguf")
        XCTAssertEqual(bundle.requiredFiles, [NeuTTSModelBundle.backboneFile, NeuTTSModelBundle.decoderFile, "LICENSE"])
        XCTAssertTrue(bundle.files.allSatisfy { $0.sha256.count == 64 && $0.bytes > 0 })
    }

    // MARK: - The library

    func testTheLibraryCannotReportUsageAndHasItsData() throws {
        #if NEUTTS_ENABLED
        XCTAssertFalse(NeuTTSSynthesizer.canReportUsage)
        let data = try XCTUnwrap(NeuTTSSynthesizer.frontEndData)
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: data.path).isEmpty)
        #endif
    }

    func testNotReadyWithoutItsModel() async {
        let engine = NeuTTSEngine(modelStore: NeuTTSModelStore(directory: folder))
        XCTAssertFalse(engine.isReady)
        do {
            _ = try await engine.synthesize("Hello")
            XCTFail("nothing to speak with")
        } catch {
            XCTAssertEqual(error as? NeuTTSError, NeuTTSEngine.isCompiledIn ? .modelUnavailable : .notCompiledIn)
        }
    }
}
