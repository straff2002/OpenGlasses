import Foundation

/// Control live translation mode — continuous spoken language translation.
/// Listens to foreign speech, detects the language, translates, and speaks the translation.
struct LiveTranslationTool: NativeTool {
    let name = "live_translate"
    let description = "Start/stop continuous live translation. Listens to spoken foreign language and translates in real-time. Actions: 'start' (begin translating), 'stop' (end session), 'status' (check if active), 'set_language' (set source/target languages). For a spoken two-way conversation with someone, where each hears the other in their own language, use action 'start' with mode 'conversation' and other_language."

    weak var translationService: LiveTranslationService?
    /// Starts the spoken interpreter for the named language, and says how that went. Takes the
    /// cloud path, so it is reached only by asking for `mode: "conversation"`.
    var startConversation: (@MainActor (String?) -> String)?

    var parametersSchema: [String: Any] {
        [
            "type": "object",
            "properties": [
                "action": [
                    "type": "string",
                    "description": "start, stop, status, or set_language",
                ],
                "source_language": [
                    "type": "string",
                    "description": "Source language code (e.g. 'es' for Spanish, 'ja' for Japanese, 'fr' for French, 'de' for German, 'zh' for Chinese, 'auto' for auto-detect). Default: auto.",
                ],
                "target_language": [
                    "type": "string",
                    "description": "Target language code to translate into (e.g. 'en' for English). Default: en.",
                ],
                "mode": [
                    "type": "string",
                    "description": "'conversation' for the spoken two-way interpreter, which uses the cloud. Leave out for on-device translation.",
                ],
                "other_language": [
                    "type": "string",
                    "description": "With mode 'conversation': the other person's language. Default: the one set in Settings.",
                ],
            ],
            "required": ["action"],
        ]
    }

    func execute(args: [String: Any]) async throws -> String {
        ActivityToolReporting.title("Didn't change live translation")
        let action = (args["action"] as? String ?? "status").lowercased()

        if action == "start", (args["mode"] as? String)?.lowercased() == "conversation" {
            ActivityToolReporting.title("Didn't start the interpreter")
            guard let startConversation else { return "The interpreter isn't available." }
            let other = args["other_language"] as? String ?? args["target_language"] as? String
            return await startConversation(other)
        }

        guard let service = translationService else {
            return "Live translation service not available."
        }

        let source = args["source_language"] as? String ?? "auto"
        let target = args["target_language"] as? String ?? "en"

        switch action {
        case "start":
            ActivityToolReporting.title("Didn't start live translation")
            if await MainActor.run(body: { service.isActive }) {
                return "Live translation is already running. Say 'stop translating' to end it."
            }
            await service.start(from: source, to: target)
            if let refusal = service.startRefusal { return refusal.localizedDescription }
            if service.isActive { ActivityToolReporting.title("Started live translation") }
            let sourceName = languageName(source)
            let targetName = languageName(target)
            return "Live translation started: \(sourceName) → \(targetName). I'll translate speech as I hear it. Say 'stop translating' when you're done."

        case "stop":
            ActivityToolReporting.title(service.isActive ? "Stopped live translation" : "Didn't stop live translation")
            await MainActor.run { service.stop() }
            let count = await MainActor.run { service.translationCount }
            return "Live translation stopped. Translated \(count) phrases."

        case "status":
            ActivityToolReporting.noRow()
            let active = await MainActor.run { service.isActive }
            if active {
                let detected = await MainActor.run { service.lastDetectedLanguage }
                let count = await MainActor.run { service.translationCount }
                let last = await MainActor.run { service.lastTranslation }
                var status = "Live translation is active. \(count) translations so far."
                if !detected.isEmpty {
                    status += " Last detected language: \(languageName(detected))."
                }
                if !last.isEmpty {
                    status += " Last: \(last.prefix(60))."
                }
                return status
            }
            return "Live translation is not running. Say 'start translating' to begin."

        case "set_language", "language", "set":
            if await MainActor.run(body: { service.isActive }) {
                await MainActor.run { service.stop() }
                await service.start(from: source, to: target)
                if let refusal = service.startRefusal { return refusal.localizedDescription }
                ActivityToolReporting.title(service.isActive ? "Changed the languages of live translation" : "Stopped live translation")
                return "Switched to \(languageName(source)) → \(languageName(target))."
            }
            return "Translation isn't running. Start it first with the new languages."

        default:
            return "Unknown action '\(action)'. Use: start, stop, status, or set_language."
        }
    }

    private func languageName(_ code: String) -> String {
        let names: [String: String] = [
            "auto": "auto-detect",
            "en": "English", "es": "Spanish", "fr": "French",
            "de": "German", "it": "Italian", "pt": "Portuguese",
            "ja": "Japanese", "zh": "Chinese", "ko": "Korean",
            "ar": "Arabic", "ru": "Russian", "hi": "Hindi", "he": "Hebrew",
            "nl": "Dutch", "sv": "Swedish", "da": "Danish",
            "no": "Norwegian", "fi": "Finnish", "pl": "Polish", "cs": "Czech",
            "tr": "Turkish", "th": "Thai", "vi": "Vietnamese",
            "id": "Indonesian", "ms": "Malay", "tl": "Filipino", "mi": "Māori",
        ]
        return names[code] ?? code
    }
}
