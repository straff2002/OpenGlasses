import Foundation
import UIKit

/// Failure modes of the NeuTTS on-device engine.
enum NeuTTSError: LocalizedError, Equatable {
    case notCompiledIn
    case modelUnavailable
    /// The text is in a language NeuTTS does not speak, so the next voice says it.
    case languageNotSpoken
    /// The engine could not open the model, or a voice.
    case modelLoadFailed
    case inferenceFailed

    var errorDescription: String? {
        switch self {
        case .notCompiledIn: return String(localized: "The NeuTTS voice is not in this build")
        case .modelUnavailable: return String(localized: "The NeuTTS voice is not downloaded")
        case .languageNotSpoken: return String(localized: "The NeuTTS voice does not speak this language")
        case .modelLoadFailed: return String(localized: "The NeuTTS voice could not be loaded")
        case .inferenceFailed: return String(localized: "The NeuTTS voice could not say this")
        }
    }
}

/// The NeuTTS voice (Plan PP): free, offline and spoken on this phone's processor, so it works with
/// the app in the background. Eight languages; anything else goes to the next voice.
///
/// The engine is linked behind `NEUTTS_ENABLED` (`Vendor/NeuTTS`). Without it, before the model is
/// downloaded, or where an organisation has not switched it on, it is never ready.
@MainActor
final class NeuTTSEngine {

    let modelStore: NeuTTSModelStore

    #if NEUTTS_ENABLED
    private var synthesizer: NeuTTSSynthesizer?
    #endif
    private var memoryWarning: NSObjectProtocol?

    init(modelStore: NeuTTSModelStore = .shared) {
        self.modelStore = modelStore
        memoryWarning = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.release() }
        }
    }

    deinit {
        if let memoryWarning { NotificationCenter.default.removeObserver(memoryWarning) }
    }

    nonisolated static var isCompiledIn: Bool {
        #if NEUTTS_ENABLED
        return true
        #else
        return false
        #endif
    }

    /// Whether this phone may use the voice at all, downloaded or not.
    nonisolated static var isOffered: Bool { isCompiledIn && Config.neuTTSAllowed }

    var isReady: Bool { Self.isOffered && modelStore.isModelPresent }

    /// Forget the open model. The next reply opens it again.
    func release() {
        #if NEUTTS_ENABLED
        synthesizer = nil
        #endif
    }

    /// `text` as a 16-bit mono WAV, made off the main actor.
    func synthesize(_ text: String) async throws -> Data {
        guard Self.isCompiledIn else { throw NeuTTSError.notCompiledIn }
        guard isReady else { throw NeuTTSError.modelUnavailable }
        guard let language = NeuTTSText.language(of: text, detected: TextToSpeechService.confidentLanguage(of: text),
                                                 appLanguage: Config.preferredLanguageCode),
              let voice = NeuTTSVoiceCatalog.voice(for: language, chosen: Config.neuTTSVoices) else {
            throw NeuTTSError.languageNotSpoken
        }
        #if NEUTTS_ENABLED
        let engine = synthesizer ?? NeuTTSSynthesizer(modelDirectory: modelStore.directory)
        synthesizer = engine
        let spoken = language == "en" ? MaoriPronunciation.spokenForm(of: text, for: .neutts) : text
        let pieces = NeuTTSText.pieces(of: spoken, language: language)
        let reading = NeuTTSText.readingCode(for: language, region: Locale.current.region?.identifier)
        return try await engine.synthesizeWAV(pieces, voice: voice, readingCode: reading)
        #else
        throw NeuTTSError.notCompiledIn
        #endif
    }
}
