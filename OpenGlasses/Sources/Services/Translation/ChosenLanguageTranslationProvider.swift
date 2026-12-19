import AVFoundation
import Foundation

/// Translated captions of one chosen language (Plan OH P0): Apple's recogniser for that language,
/// on the phone, then whichever translator the Translation role names. The words as heard show while
/// they are being said; the translation replaces them once a line is finished.
@MainActor
final class ChosenLanguageTranslationProvider: TranslationCaptionProvider {

    var onSegment: ((TranslationSegment) -> Void)?
    /// The line being heard, not translated yet. For the phone's screen only.
    var onHearing: ((String) -> Void)?
    /// Listening has ended by itself: the language's model is not on the phone after all
    /// (`modelMissing`), or the recogniser failed.
    var onUnavailable: ((_ modelMissing: Bool) -> Void)?

    private let language: String
    private let translator: any CaptionTextTranslator
    private let engine = SpeechAnalyzerCaptionEngine()
    private var target = "en"
    private var backlog = TranslationBacklog()
    private var running = false

    /// The audio path in, safe on the audio thread.
    var feed: CaptionAnalyzerAudioFeed { engine.feed }

    init(language: String, translator: any CaptionTextTranslator) {
        self.language = language
        self.translator = translator
    }

    func start(direction: TranslationDirectionPolicy) throws {
        guard case .oneWay(let target) = direction else { throw TranslationProviderError.notConfigured }
        self.target = target
        running = true
        engine.onEvent = { [weak self] event in
            guard let self, self.running else { return }
            switch event {
            case .volatile(let text): self.onHearing?(text)
            case .final(let text): self.heard(text)
            }
        }
        engine.onUnavailable = { [weak self] _ in self?.giveUp(modelMissing: true) }
        engine.onFailure = { [weak self] error in
            PrivacyLog.speech(.liveTranslation, .recognitionFailed, detail: PrivacyToken("chosenLanguage"),
                              error: SafeErrorSummary(error))
            self?.giveUp(modelMissing: false)
        }
        engine.start(locale: Locale(identifier: language), contextualStrings: [], anyTranscriber: true)
    }

    func stop() {
        running = false
        engine.stop()
    }

    private func giveUp(modelMissing: Bool) {
        guard running else { return }
        running = false
        onUnavailable?(modelMissing)
    }

    func heard(_ text: String) {
        if SpokenLanguageCatalog.sameLanguage(language, target) {
            onSegment?(TranslationSegment(text: text, isFinal: true, language: language))
        } else if let next = backlog.add(text) {
            translate(next)
        }
    }

    private func translate(_ text: String) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let segment: TranslationSegment
            do {
                let translated = try await self.translator.translate(text, from: self.language, to: self.target)
                segment = TranslationSegment(text: translated, isFinal: true, language: self.language, original: text)
            } catch {
                // The words as heard are still a caption; dropping the line is a lost sentence.
                PrivacyLog.speech(.liveTranslation, .translationUnavailable,
                                  detail: PrivacyToken("chosenLanguage"), error: SafeErrorSummary(error))
                segment = TranslationSegment(text: text, isFinal: true, language: self.language)
            }
            guard self.running else { return }
            self.onSegment?(segment)
            if let next = self.backlog.finished() { self.translate(next) }
        }
    }
}
