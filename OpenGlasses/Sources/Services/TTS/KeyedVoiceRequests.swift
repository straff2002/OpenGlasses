import Foundation

/// The two cloud voices that are only voices: Murf and Inworld (Plan PN). Unlike OpenAI, xAI and
/// Gemini, whose voices borrow the key saved with a chat model, these have a key of their own, kept
/// beside the ElevenLabs one. Their requests are built here as values, as `CloudVoiceRequests` does
/// for the others: the key travels only in a header, and each request goes to the vendor's own
/// fixed address.
enum KeyedVoiceRequests {

    /// The audio a request asks for: MP3 for an ordinary reply, and WAV when a long text goes in
    /// several requests whose audio is joined (`SpeechWAVJoiner`).
    enum Format {
        case mp3
        case wav
    }

    // MARK: Murf

    static let murfSpeechURL = URL(string: "https://global.api.murf.ai/v1/speech/stream")!
    static let murfVoiceCatalogURL = URL(string: "https://api.murf.ai/v1/speech/voices?model=falcon-2.1")!
    /// Murf's fast model, the one priced for spoken replies.
    static let murfSpeechModel = "falcon-2.1"
    static let defaultMurfVoice = "Matthew"
    static let defaultMurfLocale = "en-US"
    /// Murf takes 3,000 characters a request; this leaves room for how it counts them.
    static let murfTextLimit = 2_800
    /// What every key Murf's speech endpoint takes starts with.
    static let murfKeyPrefix = "ap2_"

    /// Whether a typed key can't work: Murf's older keys are refused by the speech endpoint.
    static func isOlderMurfKey(_ key: String) -> Bool {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && !trimmed.hasPrefix(murfKeyPrefix)
    }

    /// POST the text to Murf's speech endpoint, which answers with the audio itself. `locale` is
    /// the language the voice reads in, from `MurfVoiceLanguage`; nil leaves it to the voice.
    static func murfSpeech(text: String, apiKey: String, voice: String, locale: String?,
                           format: Format = .mp3) throws -> URLRequest {
        var request = URLRequest(url: murfSpeechURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "api-key")
        let trimmed = voice.trimmingCharacters(in: .whitespacesAndNewlines)
        var body: [String: Any] = [
            "text": text,
            "voiceId": trimmed.isEmpty ? defaultMurfVoice : trimmed,
            "model": murfSpeechModel,
            "format": format == .mp3 ? "MP3" : "WAV",
            "sampleRate": 24_000,
            "channelType": "MONO"
        ]
        if let locale, !locale.isEmpty { body["locale"] = locale }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    /// GET the voices Murf's fast model offers, for the picker.
    static func murfVoiceCatalog(apiKey: String) -> URLRequest {
        var request = URLRequest(url: murfVoiceCatalogURL)
        request.httpMethod = "GET"
        request.setValue(apiKey, forHTTPHeaderField: "api-key")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    private struct MurfVoice: Decodable {
        /// The styles and names under each language, which the picker does not use.
        struct Ignored: Decodable { init(from decoder: Decoder) throws {} }
        let voiceId: String?
        let displayName: String?
        let locale: String?
        let supportedLocales: [String: Ignored]?
    }

    static func parseMurfVoices(_ data: Data) throws -> [ListedCloudVoice] {
        usable(try JSONDecoder().decode([MurfVoice].self, from: data).map { voice in
            ListedCloudVoice(id: voice.voiceId ?? "", name: voice.displayName ?? "", locale: voice.locale ?? "",
                             locales: (voice.supportedLocales ?? [:]).keys.sorted())
        })
    }

    // MARK: Inworld

    static let inworldSpeechURL = URL(string: "https://api.inworld.ai/tts/v1/voice")!
    static let inworldVoiceCatalogURL = URL(string: "https://api.inworld.ai/voices/v1/voices?pageSize=2000")!
    /// Inworld's faster, cheaper model. It reads the same languages as the larger one.
    static let inworldSpeechModel = "inworld-tts-2-flash"
    static let defaultInworldVoice = "Dennis"
    /// Inworld takes 2,000 UTF-16 units a request.
    static let inworldTextLimit = 1_900

    /// Inworld's key is already Base64 and goes in a Basic header as it is. A key copied with the
    /// word "Basic" in front is the same key.
    private static func inworldAuthorization(_ apiKey: String) -> String {
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.lowercased().hasPrefix("basic ") ? "Basic " + trimmed.dropFirst(6) : "Basic " + trimmed
    }

    /// POST the text to Inworld's speech endpoint. The language is left out, which makes Inworld
    /// detect it from the text.
    static func inworldSpeech(text: String, apiKey: String, voice: String,
                              format: Format = .mp3) throws -> URLRequest {
        var request = URLRequest(url: inworldSpeechURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(inworldAuthorization(apiKey), forHTTPHeaderField: "Authorization")
        let trimmed = voice.trimmingCharacters(in: .whitespacesAndNewlines)
        let body: [String: Any] = [
            "text": text,
            "voiceId": trimmed.isEmpty ? defaultInworldVoice : trimmed,
            "modelId": inworldSpeechModel,
            "audioConfig": [
                "audioEncoding": format == .mp3 ? "MP3" : "WAV",
                "sampleRateHertz": 24_000
            ]
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    enum InworldFailure: Error, Equatable {
        /// A 200 whose body carries no audio, or audio that is not Base64.
        case noAudio
    }

    private struct InworldSpeech: Decodable { let audioContent: String? }

    /// The audio from Inworld's answer, which wraps it in JSON as Base64.
    static func inworldAudio(from data: Data) throws -> Data {
        guard let encoded = (try? JSONDecoder().decode(InworldSpeech.self, from: data))?.audioContent,
              let audio = Data(base64Encoded: encoded), !audio.isEmpty else { throw InworldFailure.noAudio }
        return audio
    }

    /// GET the voices the Inworld key may use, for the picker.
    static func inworldVoiceCatalog(apiKey: String) -> URLRequest {
        var request = URLRequest(url: inworldVoiceCatalogURL)
        request.httpMethod = "GET"
        request.setValue(inworldAuthorization(apiKey), forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    private struct InworldVoices: Decodable {
        struct Voice: Decodable {
            let voiceId: String?
            let displayName: String?
            let languageCode: String?
        }
        let voices: [Voice]?
    }

    static func parseInworldVoices(_ data: Data) throws -> [ListedCloudVoice] {
        usable((try JSONDecoder().decode(InworldVoices.self, from: data).voices ?? []).map { voice in
            ListedCloudVoice(id: voice.voiceId ?? "", name: voice.displayName ?? "",
                             locale: voice.languageCode ?? "", locales: [])
        })
    }

    /// The voices with an id, each once.
    private static func usable(_ voices: [ListedCloudVoice]) -> [ListedCloudVoice] {
        var seen = Set<String>()
        return voices.filter { !$0.id.trimmingCharacters(in: .whitespaces).isEmpty && seen.insert($0.id).inserted }
    }

    // MARK: Long text

    /// `text` in pieces no longer than `limit` UTF-16 units, cut after a sentence where there is
    /// one, else at a space, else where it must be. A reply is already said in short parts
    /// (`WholeReplyParts`); this is for a page read aloud in one go.
    static func pieces(of text: String, limit: Int) -> [String] {
        guard text.utf16.count > limit, limit > 0 else { return [text] }
        var pieces: [String] = []
        var rest = Substring(text)
        while rest.utf16.count > limit {
            var units = 0
            var end = rest.startIndex
            var afterSentence: Substring.Index?
            var afterSpace: Substring.Index?
            for index in rest.indices {
                let character = rest[index]
                units += character.utf16.count
                guard units <= limit else { break }
                end = rest.index(after: index)
                if ".!?…。！？\n".contains(character) { afterSentence = end }
                if character.isWhitespace { afterSpace = end }
            }
            // One character longer than the limit still has to go somewhere.
            if end == rest.startIndex { end = rest.index(after: rest.startIndex) }
            let cut = afterSentence ?? afterSpace ?? end
            pieces.append(String(rest[..<cut]))
            rest = rest[cut...]
        }
        pieces.append(String(rest))
        return pieces.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }
}

/// A voice from Murf's or Inworld's list.
struct ListedCloudVoice: Identifiable, Hashable {
    let id: String
    let name: String
    /// The language the voice is native in, as its vendor writes it ("en-US", Murf's "en-UK").
    let locale: String
    /// Every language the vendor says the voice reads. Empty when the list does not say.
    let locales: [String]

    /// The picker's label: the name and the voice's own language.
    var label: String {
        let shown = name.isEmpty ? id : name
        // Murf writes British English "en-UK"; the region's code is GB.
        let identifier = locale.replacingOccurrences(of: "-UK", with: "-GB")
        guard !identifier.isEmpty,
              let language = Locale.current.localizedString(forIdentifier: identifier) else { return shown }
        return "\(shown) — \(language)"
    }

    /// The list with the voices native in `language` first, then by label.
    static func ordered(_ voices: [ListedCloudVoice], language: String) -> [ListedCloudVoice] {
        let wanted = MurfVoiceLanguage.code(language)
        func byLabel(_ list: [ListedCloudVoice]) -> [ListedCloudVoice] {
            let labelled: [(voice: ListedCloudVoice, label: String)] = list.map { ($0, $0.label) }
            let sorted = labelled.sorted { left, right in
                left.label.localizedStandardCompare(right.label) == .orderedAscending
            }
            return sorted.map(\.voice)
        }
        let native = voices.filter { MurfVoiceLanguage.code($0.locale) == wanted }
        let others = voices.filter { MurfVoiceLanguage.code($0.locale) != wanted }
        return byLabel(native) + byLabel(others)
    }

    /// The voice to start with when none has been chosen: the default when it is listed and native
    /// in `language`, else the first that is, else the default or the first listed.
    static func starting(_ voices: [ListedCloudVoice], defaultID: String, language: String) -> ListedCloudVoice? {
        let wanted = MurfVoiceLanguage.code(language)
        let native = ordered(voices, language: language).filter { MurfVoiceLanguage.code($0.locale) == wanted }
        let standard = voices.first { $0.id == defaultID }
        return native.first { $0.id == defaultID } ?? native.first ?? standard ?? voices.first
    }
}

/// Which language Murf is asked to read a text in, or that the chosen voice can't read it. Murf's
/// request names a language and its voices each read a list of them, so a reply in one the voice
/// does not have goes to the next voice instead of being read as nonsense. Pure.
enum MurfVoiceLanguage: Equatable {
    /// Send it, naming this language, or none when it is not known.
    case read(locale: String?)
    /// Not one of the voice's languages; nothing is sent.
    case notSpoken

    /// A language's bare code, with the two spellings vendors and iOS use for the same one.
    static func code(_ identifier: String) -> String {
        let base = identifier.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map { $0.lowercased() } ?? ""
        switch base {
        case "nb", "nn": return "no"
        case "tl": return "fil"
        case "iw": return "he"
        default: return base
        }
    }

    /// - Parameters:
    ///   - language: the text's language when the recognizer is confident of it, else nil.
    ///   - native: the voice's own locale, empty when the voice was typed by hand.
    ///   - locales: every locale the voice reads, empty when not known.
    static func decide(text: String, language: String?, native: String, locales: [String]) -> MurfVoiceLanguage {
        if let language, !locales.isEmpty {
            let wanted = code(language)
            if code(native) == wanted { return .read(locale: native) }
            guard let match = locales.sorted().first(where: { code($0) == wanted }) else { return .notSpoken }
            return .read(locale: match)
        }
        // Murf's fast model lists no Hebrew, Russian or Ukrainian voice.
        if isMostlyHebrewOrCyrillic(text), !["he", "ru", "uk", "bg", "sr"].contains(code(native)) { return .notSpoken }
        if let language, code(language) != code(native) { return .read(locale: nil) }
        return .read(locale: native.isEmpty ? nil : native)
    }

    static func isMostlyHebrewOrCyrillic(_ text: String) -> Bool {
        let letters = text.unicodeScalars.filter { $0.properties.isAlphabetic }
        let counted = letters.filter { (0x05D0...0x05EA).contains($0.value) || (0x0400...0x04FF).contains($0.value) }
        return counted.count * 2 > letters.count
    }
}

/// Several WAV answers as one, for a text sent in pieces. Pure.
enum SpeechWAVJoiner {

    enum Failure: Error, Equatable {
        /// Not a 16-bit mono WAV, or pieces at different rates.
        case unreadable
    }

    static func join(_ files: [Data]) throws -> Data {
        guard files.count != 1 else { return files[0] }
        var samples = Data()
        var rate: Int?
        for file in files {
            let part = try read(file)
            guard rate == nil || rate == part.rate else { throw Failure.unreadable }
            rate = part.rate
            samples.append(part.samples)
        }
        guard let rate, !samples.isEmpty else { throw Failure.unreadable }
        return GeminiSpeechAudio.wav(pcm16Mono: samples, sampleRate: rate)
    }

    /// The samples and rate of one 16-bit mono PCM WAV. A streamed WAV's sizes can be placeholders,
    /// so a data chunk that claims more than is there is read to the end.
    private static func read(_ file: Data) throws -> (samples: Data, rate: Int) {
        let bytes = [UInt8](file)
        func number(_ offset: Int, _ count: Int) -> Int {
            (0..<count).reduce(0) { $0 | Int(bytes[offset + $1]) << (8 * $1) }
        }
        func tag(_ offset: Int) -> String { String(decoding: bytes[offset..<offset + 4], as: UTF8.self) }
        guard bytes.count >= 12, tag(0) == "RIFF", tag(8) == "WAVE" else { throw Failure.unreadable }
        var offset = 12
        var rate: Int?
        while offset + 8 <= bytes.count {
            let size = number(offset + 4, 4)
            let start = offset + 8
            switch tag(offset) {
            case "fmt ":
                guard start + 16 <= bytes.count, number(start + 2, 2) == 1, number(start + 14, 2) == 16 else {
                    throw Failure.unreadable
                }
                rate = number(start + 4, 4)
            case "data":
                guard let rate, rate > 0 else { throw Failure.unreadable }
                let end = min(start + size, bytes.count)
                return (Data(bytes[start..<(start + (end - start) / 2 * 2)]), rate)
            default:
                break
            }
            offset = start + size + size % 2
        }
        throw Failure.unreadable
    }
}
