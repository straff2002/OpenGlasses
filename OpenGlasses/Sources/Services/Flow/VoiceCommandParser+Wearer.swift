import Foundation

extension VoiceCommandParser {
    /// The parser for the language the recogniser listens in now, with English beside it. Read
    /// afresh each time: the wearer can change the language in Settings.
    static var `default`: VoiceCommandParser {
        VoiceCommandParser(language: SpeechLocaleResolver.current.identifier)
    }

    /// The parser with this wearer's assistant name, wake phrases and recogniser language, for
    /// "go to sleep" (Plan ON). Read afresh each time: any of them can change in Settings.
    static var wearers: VoiceCommandParser {
        let language = SpeechLocaleResolver.current.identifier
        return VoiceCommandParser(language: language)
            .named(Config.assistantName)
            .hearingSleep(language: language, names: Config.allActiveWakePhrases + [Config.wakePhrase])
    }
}
