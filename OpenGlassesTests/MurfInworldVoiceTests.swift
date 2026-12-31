import XCTest
@testable import OpenGlasses

/// Plan PN: the Murf and Inworld voices — each request's shape, how a refusal is read, the voice
/// lists, the languages Murf is asked for, and long text in pieces. Key values are invented
/// fixtures; nothing reaches a server (`CloudVoiceStubURLProtocol` answers locally).
@MainActor
final class MurfInworldVoiceTests: XCTestCase {

    private static let murfKey = "fixture-murf-key"
    private static let inworldKey = "fixture-inworld-key"
    private static let voiceDefaults = ["murfTTSVoice", "murfTTSVoiceLocale", "murfTTSVoiceLocales", "inworldTTSVoice"]
    private var storedVoices: [String: Any] = [:]

    override func setUp() {
        super.setUp()
        CloudConsentFixture.approveShared(["https://global.api.murf.ai", "https://api.inworld.ai"])
        MedicalEgressGuard.currentMode = { .off }
        for key in Self.voiceDefaults {
            storedVoices[key] = UserDefaults.standard.object(forKey: key)
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    override func tearDown() {
        CloudVoiceStubURLProtocol.end()
        MedicalEgressGuard.currentMode = {
            MedicalEgressGuard.Mode(hipaaMode: Config.hipaaMode, localOnly: Config.hipaaLocalOnly)
        }
        for key in Self.voiceDefaults { UserDefaults.standard.set(storedVoices[key], forKey: key) }
        CloudConsentFixture.restoreShared()
        super.tearDown()
    }

    private static func inworldAnswer(_ audio: Data) -> Data {
        Data(#"{"audioContent":"\#(audio.base64EncodedString())","usage":{}}"#.utf8)
    }

    // MARK: - Murf's request

    func testTheMurfRequestPostsTheReplyWithTheKeyInAHeader() async throws {
        let audio = Data([0x49, 0x44, 0x33, 0x04])
        CloudVoiceStubURLProtocol.begin(status: 200, body: audio)

        let answer = try await TextToSpeechService().fetchMurfAudio(text: "It is sunny in Wellington today.",
                                                                    apiKey: Self.murfKey)

        XCTAssertEqual(answer, audio, "Murf answers with the audio itself")
        XCTAssertEqual(CloudVoiceStubURLProtocol.seen.count, 1)
        let seen = try XCTUnwrap(CloudVoiceStubURLProtocol.seen.first)
        XCTAssertEqual(seen.method, "POST")
        XCTAssertEqual(seen.url.absoluteString, "https://global.api.murf.ai/v1/speech/stream")
        XCTAssertEqual(seen.headers["api-key"], Self.murfKey)
        XCTAssertFalse(String(decoding: seen.body, as: UTF8.self).contains(Self.murfKey))
        XCTAssertEqual(seen.json["text"] as? String, "It is sunny in Wellington today.")
        XCTAssertEqual(seen.json["voiceId"] as? String, "Matthew")
        XCTAssertEqual(seen.json["model"] as? String, "falcon-2.1")
        XCTAssertEqual(seen.json["format"] as? String, "MP3")
        XCTAssertEqual(seen.json["locale"] as? String, "en-US")
    }

    func testMurfReadsAReplyInItsOwnLanguageWhenTheVoiceHasIt() async throws {
        Config.setMurfTTSVoice(.init(id: "Hazel", name: "Hazel", locale: "en-UK", locales: ["en-UK", "fr-FR"]))
        CloudVoiceStubURLProtocol.begin(status: 200, body: Data([1]))

        _ = try await TextToSpeechService().fetchMurfAudio(
            text: "Il fait très beau aujourd'hui et le musée ouvre à neuf heures.", apiKey: Self.murfKey)

        let seen = try XCTUnwrap(CloudVoiceStubURLProtocol.seen.first)
        XCTAssertEqual(seen.json["voiceId"] as? String, "Hazel")
        XCTAssertEqual(seen.json["locale"] as? String, "fr-FR")
    }

    func testAReplyMurfCannotReadIsNotSent() async {
        CloudVoiceStubURLProtocol.begin(status: 200, body: Data([1]))
        do {
            _ = try await TextToSpeechService().fetchMurfAudio(text: "Сегодня солнечно, музей открыт до шести.",
                                                               apiKey: Self.murfKey)
            XCTFail("Russian was sent to Murf")
        } catch TTSError.languageNotSpoken {
        } catch {
            XCTFail("expected languageNotSpoken, got \(error)")
        }
        XCTAssertTrue(CloudVoiceStubURLProtocol.seen.isEmpty)
    }

    func testTheLanguageMurfIsAskedFor() {
        func decide(_ language: String?, _ native: String, _ locales: [String],
                    text: String = "text") -> MurfVoiceLanguage {
            .decide(text: text, language: language, native: native, locales: locales)
        }
        XCTAssertEqual(decide("en", "en-UK", ["en-UK", "en-US"]), .read(locale: "en-UK"), "its own accent first")
        XCTAssertEqual(decide("de", "en-US", ["de-DE", "en-US"]), .read(locale: "de-DE"))
        XCTAssertEqual(decide("nb", "en-US", ["en-US", "no-NO"]), .read(locale: "no-NO"))
        XCTAssertEqual(decide("de", "en-US", ["en-US"]), .notSpoken)
        XCTAssertEqual(decide(nil, "en-US", ["en-US"]), .read(locale: "en-US"), "too short to tell")
        XCTAssertEqual(decide("de", "en-US", []), .read(locale: nil), "the voice's languages aren't known")
        XCTAssertEqual(decide(nil, "", []), .read(locale: nil), "a voice id typed by hand")
        XCTAssertEqual(decide(nil, "en-US", ["en-US"], text: "שלום"), .notSpoken)
        XCTAssertEqual(decide(nil, "en-US", [], text: "Привіт"), .notSpoken)
        XCTAssertEqual(decide("en", "en-US", [], text: "The Hebrew for hello is שלום."), .read(locale: "en-US"))
    }

    func testMurfsOlderKeysAreNamed() {
        XCTAssertTrue(KeyedVoiceRequests.isOlderMurfKey("fixture"))
        XCTAssertFalse(KeyedVoiceRequests.isOlderMurfKey(" ap2_fixture"))
        XCTAssertFalse(KeyedVoiceRequests.isOlderMurfKey(""))
    }

    // MARK: - Inworld's request

    func testTheInworldRequestPostsTheReplyAndDecodesTheAudio() async throws {
        let audio = Data([0xFF, 0xFB, 0x90, 0x00])
        CloudVoiceStubURLProtocol.begin(status: 200, body: Self.inworldAnswer(audio))

        let answer = try await TextToSpeechService().fetchInworldAudio(text: "Сегодня солнечно.",
                                                                       apiKey: Self.inworldKey)

        XCTAssertEqual(answer, audio)
        let seen = try XCTUnwrap(CloudVoiceStubURLProtocol.seen.first)
        XCTAssertEqual(seen.method, "POST")
        XCTAssertEqual(seen.url.absoluteString, "https://api.inworld.ai/tts/v1/voice")
        XCTAssertEqual(seen.headers["Authorization"], "Basic " + Self.inworldKey, "sent as given, not encoded again")
        XCTAssertFalse(String(decoding: seen.body, as: UTF8.self).contains(Self.inworldKey))
        XCTAssertEqual(seen.json["text"] as? String, "Сегодня солнечно.")
        XCTAssertEqual(seen.json["voiceId"] as? String, "Dennis")
        XCTAssertEqual(seen.json["modelId"] as? String, "inworld-tts-2-flash")
        XCTAssertNil(seen.json["language"], "Inworld detects it")
        XCTAssertEqual((seen.json["audioConfig"] as? [String: Any])?["audioEncoding"] as? String, "MP3")
    }

    func testAKeyCopiedWithItsSchemeIsTheSameKey() throws {
        let request = try KeyedVoiceRequests.inworldSpeech(text: "Hi.", apiKey: "Basic fixture", voice: "")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Basic fixture")
    }

    func testAnInworldAnswerWithoutAudioIsAnError() {
        for body in [#"{}"#, #"{"audioContent":""}"#, #"{"audioContent":"***"}"#, "not json"] {
            XCTAssertThrowsError(try KeyedVoiceRequests.inworldAudio(from: Data(body.utf8)), body)
        }
    }

    func testAnEmptyKeyNeverReachesTheNetwork() async {
        CloudVoiceStubURLProtocol.begin(status: 200, body: Data([1]))
        let service = TextToSpeechService()
        _ = try? await service.fetchMurfAudio(text: "Hi.", apiKey: "")
        _ = try? await service.fetchInworldAudio(text: "Hi.", apiKey: "")
        XCTAssertTrue(CloudVoiceStubURLProtocol.seen.isEmpty)
    }

    // MARK: - Refusals

    func testHowEachRefusalIsRead() {
        func read(_ status: Int, _ body: String, _ engine: TTSEngine) -> CloudVoiceRejection? {
            CloudVoiceRejection.classify(statusCode: status, body: body, engine: engine)
        }
        XCTAssertEqual(read(401, #"{"error_code":401,"error_message":"Invalid API key."}"#, .murf), .keyNotAccepted)
        XCTAssertEqual(read(402, "", .murf), .outOfCredit)
        XCTAssertEqual(read(402, "", .inworld), .outOfCredit)
        XCTAssertEqual(read(402, "", .elevenLabs), .refused, "ElevenLabs says something else with it")
        XCTAssertNil(read(403, #"{"error_code":403,"error":"regional_access_denied"}"#, .murf),
                     "a good key in the wrong place is not a bad key")
        XCTAssertNil(read(429, #"{"error":"concurrency_limit_exceeded"}"#, .murf))
        XCTAssertEqual(read(404, #"{"code":5,"message":"Unknown voice: John not found!","details":[]}"#, .inworld),
                       .refused)
        XCTAssertEqual(read(401, "", .inworld), .keyNotAccepted)
    }

    func testARefusedMurfKeyLatchesThatKeyOnly() async {
        CloudVoiceStubURLProtocol.begin(status: 401, body: Data("{}".utf8))
        let service = TextToSpeechService()
        _ = try? await service.fetchMurfAudio(text: "Hello there.", apiKey: Self.murfKey)
        _ = try? await service.fetchMurfAudio(text: "Hello there.", apiKey: Self.murfKey)
        XCTAssertEqual(CloudVoiceStubURLProtocol.seen.count, 1, "a refused key is not tried again")
        XCTAssertTrue(service.keyNotAccepted(.murf, key: Self.murfKey))
        XCTAssertFalse(service.keyNotAccepted(.murf, key: "another-fixture"))
        XCTAssertFalse(service.keyNotAccepted(.inworld, key: Self.murfKey))
    }

    // MARK: - Voice lists

    func testMurfsVoiceList() async throws {
        let body = #"""
        [{"voiceId":"Matthew","displayName":"Matthew","locale":"en-US",
          "supportedLocales":{"es-ES":{"availableStyles":["Conversational"],"detail":"x"},"en-US":{}}},
         {"voiceId":"Hazel","displayName":"Hazel","locale":"en-UK"},
         {"voiceId":"Matthew","displayName":"Again"},{"displayName":"No id"}]
        """#
        CloudVoiceStubURLProtocol.begin(status: 200, body: Data(body.utf8))

        let voices = try await TextToSpeechService.fetchMurfVoices(apiKey: Self.murfKey)

        XCTAssertEqual(voices.map(\.id), ["Matthew", "Hazel"])
        XCTAssertEqual(voices.first?.locales, ["en-US", "es-ES"])
        XCTAssertEqual(voices.last?.locales, [])
        let seen = try XCTUnwrap(CloudVoiceStubURLProtocol.seen.first)
        XCTAssertEqual(seen.method, "GET")
        XCTAssertEqual(seen.url.absoluteString, "https://api.murf.ai/v1/speech/voices?model=falcon-2.1")
        XCTAssertEqual(seen.headers["api-key"], Self.murfKey)
    }

    func testInworldsVoiceList() async throws {
        let body = #"{"voices":[{"voiceId":"Ashley","displayName":"Ashley","languageCode":"en-US"},{"displayName":"x"}]}"#
        CloudVoiceStubURLProtocol.begin(status: 200, body: Data(body.utf8))

        let voices = try await TextToSpeechService.fetchInworldVoices(apiKey: Self.inworldKey)

        XCTAssertEqual(voices.map(\.id), ["Ashley"])
        let seen = try XCTUnwrap(CloudVoiceStubURLProtocol.seen.first)
        XCTAssertEqual(seen.url.host, "api.inworld.ai")
        XCTAssertEqual(seen.url.path, "/voices/v1/voices")
        XCTAssertEqual(seen.headers["Authorization"], "Basic " + Self.inworldKey)
    }

    func testTheVoiceToStartWithSpeaksThePhonesLanguage() {
        let voices = [ListedCloudVoice(id: "A", name: "Anke", locale: "de-DE", locales: []),
                      ListedCloudVoice(id: "B", name: "Bob", locale: "en-US", locales: []),
                      ListedCloudVoice(id: "M", name: "Matthew", locale: "en-US", locales: [])]
        func start(_ language: String, _ list: [ListedCloudVoice]) -> String? {
            ListedCloudVoice.starting(list, defaultID: "M", language: language)?.id
        }
        XCTAssertEqual(start("en-NZ", voices), "M")
        XCTAssertEqual(start("de-DE", voices), "A")
        XCTAssertEqual(start("ja-JP", voices), "M", "no voice of that language: the default")
        XCTAssertEqual(start("en-NZ", Array(voices.prefix(2))), "B")
        XCTAssertNil(start("en", []))
        XCTAssertEqual(ListedCloudVoice.ordered(voices, language: "de").first?.id, "A")
    }

    // MARK: - Long text

    func testLongTextIsCutAtSentencesAndLosesNothing() {
        XCTAssertEqual(KeyedVoiceRequests.pieces(of: "Short.", limit: 100), ["Short."])
        XCTAssertEqual(KeyedVoiceRequests.pieces(of: "One two. Three four. Five", limit: 12),
                       ["One two.", "Three four.", "Five"])
        XCTAssertEqual(KeyedVoiceRequests.pieces(of: "alpha beta gamma", limit: 11), ["alpha beta", "gamma"])
        XCTAssertEqual(KeyedVoiceRequests.pieces(of: "abcdefgh", limit: 3), ["abc", "def", "gh"])
        let long = String(repeating: "The quick brown fox. ", count: 400)
        let pieces = KeyedVoiceRequests.pieces(of: long, limit: KeyedVoiceRequests.inworldTextLimit)
        XCTAssertTrue(pieces.allSatisfy { $0.utf16.count <= KeyedVoiceRequests.inworldTextLimit })
        XCTAssertEqual(pieces.joined(separator: " "), long.trimmingCharacters(in: .whitespaces))
    }

    func testALongTextIsAskedForInPiecesAndPlaysAsOne() async throws {
        let pcm = Data([0x01, 0x00, 0x02, 0x00])
        CloudVoiceStubURLProtocol.begin(
            status: 200, body: Self.inworldAnswer(GeminiSpeechAudio.wav(pcm16Mono: pcm, sampleRate: 24_000)))
        let long = String(repeating: "The quick brown fox. ", count: 150)

        let audio = try await TextToSpeechService().fetchInworldAudio(text: long, apiKey: Self.inworldKey)

        XCTAssertEqual(CloudVoiceStubURLProtocol.seen.count, 2)
        for seen in CloudVoiceStubURLProtocol.seen {
            XCTAssertEqual((seen.json["audioConfig"] as? [String: Any])?["audioEncoding"] as? String, "WAV")
        }
        XCTAssertEqual(audio, GeminiSpeechAudio.wav(pcm16Mono: pcm + pcm, sampleRate: 24_000))
    }

    func testAStreamedWAVWithPlaceholderSizesStillJoins() throws {
        let pcm = Data([0x01, 0x00, 0x02, 0x00])
        var streamed = GeminiSpeechAudio.wav(pcm16Mono: pcm, sampleRate: 24_000)
        streamed.replaceSubrange(40..<44, with: [0xFF, 0xFF, 0xFF, 0xFF])
        XCTAssertEqual(try SpeechWAVJoiner.join([streamed, streamed]),
                       GeminiSpeechAudio.wav(pcm16Mono: pcm + pcm, sampleRate: 24_000))
        XCTAssertThrowsError(try SpeechWAVJoiner.join([Data([1, 2]), streamed]))
        let other = GeminiSpeechAudio.wav(pcm16Mono: pcm, sampleRate: 16_000)
        XCTAssertThrowsError(try SpeechWAVJoiner.join([streamed, other]), "different rates")
    }

    // MARK: - Where it is set

    /// The voices with keys of their own come before the ones that borrow a chat model's key, and a
    /// chosen one never falls back to another paid voice.
    func testTheOrderAndTheFallback() {
        var ready = TTSEngineSelector.Availability(elevenLabsReady: false, kokoroReady: true, openAIReady: true,
                                                   murfReady: true, inworldReady: true)
        func chain(_ preference: TTSEnginePreference) -> [TTSEngine] {
            TTSEngineSelector.chain(preference: preference, availability: ready)
        }
        XCTAssertEqual(chain(.auto), [.murf, .inworld, .openAI, .kokoro, .system])
        XCTAssertEqual(chain(.murf), [.murf, .kokoro, .system])
        XCTAssertEqual(chain(.inworld), [.inworld, .kokoro, .system])
        ready.murfReady = false
        XCTAssertEqual(chain(.murf), [.kokoro, .system])
    }

    func testSearchingForAVoiceSettingFindsTheVoicePage() throws {
        for query in ["voice engine", "Murf", "inworld", "elevenlabs", "NeuTTS", "Kokoro", "text to speech"] {
            let results = SettingsSearch.results(for: query, in: SettingsSearchConditions())
            XCTAssertTrue(results.contains { $0.id == "assistant-voice" }, query)
        }
        let entry = try XCTUnwrap(SettingsIndex.entry("assistant-voice"))
        XCTAssertEqual(entry.destination, .screen(.assistantVoice))
        XCTAssertEqual(AppHelp.topics.first { $0.id == "voice" }?.settingsID, "assistant-voice")
    }
}
