import Foundation

// MARK: - Request (pure)

/// The ElevenLabs transcription request for one dictation turn. Whole-utterance, like OpenAI's: the
/// question's audio is uploaded once, when the turn ends, with the same key as the ElevenLabs voice.
///
/// It is the recogniser that hears te reo Māori, which Apple, Deepgram and the on-device model do
/// not. Without a language chosen it works the language out from the audio.
enum ElevenLabsDictationRequest {

    static let url = URL(string: "https://api.elevenlabs.io/v1/speech-to-text")!
    static let model = "scribe_v3"

    /// The form fields, in order. The vocabulary isn't sent: ElevenLabs charges extra for key terms.
    /// - Parameter language: the language to listen for (ISO 639-1), or nil to detect it.
    static func fields(language: String?) -> [(name: String, value: String)] {
        // Without this a laugh or a door is written into the question as "(laughter)".
        var fields: [(name: String, value: String)] = [("model_id", model), ("tag_audio_events", "false")]
        if let language { fields.append(("language_code", language)) }
        return fields
    }

    static func make(wav: Data, apiKey: String, language: String?,
                     boundary: String = "avenkin-\(UUID().uuidString)") -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = OpenAIDictationRequest.requestTimeout
        request.setValue(apiKey, forHTTPHeaderField: "xi-api-key")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = OpenAIDictationRequest.multipartBody(wav: wav, fields: fields(language: language),
                                                                boundary: boundary)
        return request
    }
}

/// Why an ElevenLabs upload did not produce a transcript. Each case names a fixed token for
/// `PrivacyLog`; none carries the response body.
enum ElevenLabsDictationError: Error, Equatable, LocalizedError {
    case notAllowed
    case noKey
    case noAudio
    case tooLong
    case http(Int)
    case unreadableResponse

    var token: String {
        switch self {
        case .notAllowed: return "notAllowed"
        case .noKey: return "noKey"
        case .noAudio: return "noAudio"
        case .tooLong: return "tooLong"
        case .http(let status): return "http\(status)"
        case .unreadableResponse: return "unreadableResponse"
        }
    }

    var errorDescription: String? {
        switch self {
        case .notAllowed: return String(localized: "Cloud dictation isn't available right now.")
        case .noKey: return String(localized: "No ElevenLabs API key is saved for dictation.")
        case .noAudio: return String(localized: "There was no audio to transcribe.")
        case .tooLong: return String(localized: "The question was too long to transcribe.")
        case .http(let status): return String(localized: "ElevenLabs couldn't transcribe the question (HTTP \(status)).")
        case .unreadableResponse: return String(localized: "ElevenLabs' transcription reply couldn't be read.")
        }
    }
}

// MARK: - Transport

/// One upload per dictation turn to ElevenLabs. The gate is read immediately before the request is
/// built, so a HIPAA flip or a revoked choice after the question keeps the audio on the phone. One
/// attempt: a failure is reported, never retried in a loop.
@MainActor
final class ElevenLabsDictationService {

    var isAllowed: () -> Bool = { CloudDictationGate.live.isConfigured(provider: .elevenLabs) }
    var apiKey: () -> String = { Config.elevenLabsAPIKey }
    /// Māori when it is the chosen language; nil lets ElevenLabs detect it, so someone who moves
    /// between Māori and English is heard in both.
    var language: () -> String? = {
        Config.speechRecognitionLocale == SpeechLocaleResolver.maori ? MaoriText.languageCode : nil
    }
    /// The transport. A seam so tests answer locally.
    var send: (URLRequest) async throws -> (Data, URLResponse) = { request in
        try await URLSession.shared.consentedData(for: request, scope: .speechRecognition)
    }

    func transcribe(samples: [Float], sampleRate: Double, vocabulary: [String]) async throws -> String {
        guard isAllowed() else { throw ElevenLabsDictationError.notAllowed }
        try MedicalEgressGuard.check(.elevenLabsDictation)
        let key = apiKey()
        guard !key.isEmpty else { throw ElevenLabsDictationError.noKey }
        guard !samples.isEmpty, sampleRate > 0 else { throw ElevenLabsDictationError.noAudio }
        guard Double(samples.count) / sampleRate <= OpenAIDictationRequest.maxSeconds else {
            throw ElevenLabsDictationError.tooLong
        }

        let target = OpenAIDictationRequest.uploadSampleRate
        let resampled = PCMConverter.resample(samples, from: sampleRate, to: Double(target))
        let wav = OpenAIDictationRequest.wav(samples: resampled, sampleRate: target)
        let request = ElevenLabsDictationRequest.make(wav: wav, apiKey: key, language: language())
        PrivacyLog.speech(.cloudDictation, .started, bytes: wav.count, detail: PrivacyToken("elevenLabs"))

        let (data, response) = try await send(request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw ElevenLabsDictationError.http(status) }
        guard let text = OpenAIDictationRequest.transcript(from: data) else {
            throw ElevenLabsDictationError.unreadableResponse
        }
        return OpenAIDictationRequest.restoringVocabularySpellings(in: text, vocabulary: vocabulary)
    }
}
