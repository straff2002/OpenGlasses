import Foundation

extension VoiceCommandParser {
    /// The parser with this wearer's assistant name, wake phrases and recogniser language, for
    /// "go to sleep" (Plan ON). Read afresh each time: any of them can change in Settings.
    static var wearers: VoiceCommandParser {
        VoiceCommandParser.default
            .named(Config.assistantName)
            .hearingSleep(language: SpeechLocaleResolver.current.identifier,
                          names: Config.allActiveWakePhrases + [Config.wakePhrase])
    }
}
