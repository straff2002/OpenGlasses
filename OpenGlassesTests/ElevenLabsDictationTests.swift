import XCTest
@testable import OpenGlasses

/// Questions heard by ElevenLabs, the one recogniser offered that lists te reo Māori: what is sent,
/// when nothing may be, and what a reply or a refusal turns into. No network and no Keychain.
@MainActor
final class ElevenLabsDictationTests: XCTestCase {

    private let second = [Float](repeating: 0.01, count: 16_000)

    private func service(allowed: Bool = true, key: String = "test-invented", language: String? = nil,
                         status: Int = 200, reply: String = #"{"text":" Tēnā koe. "}"#,
                         sent: @escaping (URLRequest) -> Void = { _ in }) -> ElevenLabsDictationService {
        let service = ElevenLabsDictationService()
        service.isAllowed = { allowed }
        service.apiKey = { key }
        service.language = { language }
        service.send = { request in
            sent(request)
            return (Data(reply.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
        return service
    }

    func testTheRequestCarriesTheKeyTheModelAndTheAudio() throws {
        let wav = OpenAIDictationRequest.wav(samples: [0, 0.5], sampleRate: 16_000)
        let request = ElevenLabsDictationRequest.make(wav: wav, apiKey: "test-invented", language: nil, boundary: "edge")
        XCTAssertEqual(request.url?.absoluteString, "https://api.elevenlabs.io/v1/speech-to-text")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "xi-api-key"), "test-invented")
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        let body = try XCTUnwrap(request.httpBody)
        let text = String(decoding: body, as: UTF8.self)
        XCTAssertTrue(text.contains("name=\"model_id\"\r\n\r\nscribe_v3\r\n"))
        XCTAssertTrue(text.contains("name=\"tag_audio_events\"\r\n\r\nfalse\r\n"))
        XCTAssertFalse(text.contains("language_code"), "no language chosen: ElevenLabs works it out")
        XCTAssertNotNil(body.range(of: wav))
    }

    func testAChosenLanguageIsNamed() async throws {
        var body = ""
        let service = service(language: "mi") { body = String(decoding: $0.httpBody ?? Data(), as: UTF8.self) }
        let text = try await service.transcribe(samples: second, sampleRate: 16_000, vocabulary: [])
        XCTAssertEqual(text, "Tēnā koe.")
        XCTAssertTrue(body.contains("name=\"language_code\"\r\n\r\nmi\r\n"))
    }

    func testNothingIsSentWithoutTheGateAKeyOrUsableAudio() async {
        let long = [Float](repeating: 0, count: Int(OpenAIDictationRequest.maxSeconds * 1_000) + 1_000)
        let cases: [(ElevenLabsDictationService, [Float], ElevenLabsDictationError)] = [
            (service(allowed: false) { _ in XCTFail("sent") }, second, .notAllowed),
            (service(key: "") { _ in XCTFail("sent") }, second, .noKey),
            (service { _ in XCTFail("sent") }, [], .noAudio),
            (service { _ in XCTFail("sent") }, long, .tooLong),
        ]
        for (service, samples, expected) in cases {
            do {
                _ = try await service.transcribe(samples: samples, sampleRate: samples == long ? 1_000 : 16_000, vocabulary: [])
                XCTFail("\(expected) was let through")
            } catch {
                XCTAssertEqual(error as? ElevenLabsDictationError, expected)
            }
        }
    }

    func testAFailureIsNamedByItsStatusAndNeverByTheReply() async {
        for (status, reply, expected) in [(401, #"{"detail":"secret detail"}"#, ElevenLabsDictationError.http(401)),
                                          (200, "not json", .unreadableResponse)] {
            do {
                _ = try await service(status: status, reply: reply).transcribe(samples: second, sampleRate: 16_000, vocabulary: [])
                XCTFail("\(expected) was accepted")
            } catch let error as ElevenLabsDictationError {
                XCTAssertEqual(error, expected)
                XCTAssertFalse((error.errorDescription ?? "").contains("secret detail"))
            } catch { XCTFail("\(error)") }
        }
    }

    func testTheVocabularysSpellingComesBack() async throws {
        let text = try await service(reply: #"{"text":"Replace the XR7720."}"#)
            .transcribe(samples: second, sampleRate: 16_000, vocabulary: ["XR-7720"])
        XCTAssertEqual(text, "Replace the XR-7720.")
    }

    // MARK: - When Māori is heard, spoken and explained

    func testMaoriIsHeardOnlyByElevenLabs() {
        func hears(_ preference: String, _ recogniser: ASREnginePreference, app: String = "en") -> Bool {
            SpeechLocaleResolver.hearsMaori(preference: preference, recogniser: recogniser, appLanguage: app)
        }
        XCTAssertTrue(hears(SpeechLocaleResolver.maori, .elevenLabs))
        XCTAssertTrue(hears(SpeechLocaleResolver.automatic, .elevenLabs, app: "mi"))
        XCTAssertFalse(hears(SpeechLocaleResolver.automatic, .elevenLabs), "an English app on automatic")
        XCTAssertFalse(hears("en-NZ", .elevenLabs, app: "mi"), "another language was chosen")
        for recogniser in ASREnginePreference.allCases where recogniser != .elevenLabs {
            XCTAssertFalse(hears(SpeechLocaleResolver.maori, recogniser, app: "mi"), "\(recogniser)")
        }
    }

    func testAMaoriReplyNamesItsLanguageAndAModelThatListsIt() {
        let maori = TextToSpeechService.elevenLabsBody(for: "Kei te pēhea te huarere i Te Whanganui-a-Tara āpōpō? He rangi paki.")
        XCTAssertEqual(maori["model_id"] as? String, TextToSpeechService.elevenLabsMaoriModelID)
        XCTAssertEqual(maori["language_code"] as? String, "mi")
        for other in ["Tomorrow will be fine in Wellington.", "Morgen wordt het mooi weer.", "Besok cuaca cerah."] {
            let body = TextToSpeechService.elevenLabsBody(for: other)
            XCTAssertEqual(body["model_id"] as? String, TextToSpeechService.elevenLabsModelID, other)
            XCTAssertNil(body["language_code"], other)
        }
    }

    func testTheNoticeIsDueOnceInMaoriWhenTheScreenIsClear() {
        XCTAssertTrue(MaoriNotice.isDue(appLanguage: "mi", screenIsClear: true, alreadyRead: false))
        XCTAssertFalse(MaoriNotice.isDue(appLanguage: "en", screenIsClear: true, alreadyRead: false))
        XCTAssertFalse(MaoriNotice.isDue(appLanguage: "mi", screenIsClear: false, alreadyRead: false))
        XCTAssertFalse(MaoriNotice.isDue(appLanguage: "mi", screenIsClear: true, alreadyRead: true))
    }
}
