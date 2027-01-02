import XCTest
@testable import OpenGlasses

/// Where the app's text tells the wearer what to say, the translation gives a phrase the app hears
/// in that language (Plan OV). Before this, most languages quoted the English word, and a few gave a
/// phrase of their own that nothing listened for ("Alto", where Spanish hears "detente").
final class SpokenPhrasesInAppTextTests: XCTestCase {

    private typealias Group = CommandPhrases.Group

    /// The start of an English string, and the commands it names.
    private let told: [(start: String, commands: [Group])] = [
        ("Auto-advances by listening", [.prompterFaster, .prompterSlower, .prompterPause, .prompterNext, .prompterBack]),
        ("Holds each page still", [.prompterNext, .prompterBack, .prompterPause]),
        ("No auto-advance — drive it with", [.prompterNext, .prompterBack]),
        ("Choose the source and target languages under Translation. Press", [.captionsStart]),
        ("Or say “Start live hints”", [.hintsStart]),
        ("Shows AI responses, live captions", [.taskDone, .taskSkip, .taskBack]),
        ("Until closed keeps an answer", [.answerClose]),
        ("Start a workflow or say “menu”", [.menuOpen]),
        ("Say “what's new”", [.briefing]),
        ("“What's new” —", [.briefing]),
        ("On, the assistant stops talking", [.interrupt]),
        ("Say “Stop” to interrupt", [.interrupt]),
        ("Replies play over the glasses' call link", [.interrupt]),
        ("Say \"take a photo\"", [.photo]),
        ("Say “go to sleep” in a conversation", [.sleep, .wakeUp]),
        ("When something you asked for has fully happened", [.whatWasThat]),
        ("I can take the answer to this step", [.stepNext, .taskBack, .stepRepeat]),
        ("Note added. Say next", [.stepNext]),
        ("Recorded: %@. Say next", [.stepNext]),
        ("This is the last step. Say next", [.stepNext]),
    ]

    /// Strings that quote a word which is also a command, and are not telling anyone to say it to
    /// the listener the phrase table serves.
    private let notCommands: [(start: String, why: String)] = [
        ("Answers are POSTed here", "\"text\" is a value in a web request"),
        ("Arguments must be a valid JSON object", "\"start\" is a value in a typed example"),
        ("It can hear that it's your quiet hours", "\"not now\" is what an agent is told"),
        ("Goals stay on this iPhone", "asked of the assistant, in any words"),
        ("Where “play”, “pause” and “skip” go", "asked of the assistant, in any words"),
        ("Avenkin says the question and listens", "\"skip it\" answers an agent's question, heard in English only"),
        ("The glasses take upright photos", "a photo command with its shape inside it; the test below reads it"),
        ("Say \"yes\"", "answers an approval, which has its own reader; the test below reads it"),
        ("Your display's busy. Say", "asked of the assistant, in any words"),
        ("While another app is using the in-lens display", "asked of the assistant, in any words"),
    ]

    /// Every language the app's text is complete in, and the recogniser that goes with it.
    private let languages = [
        "ar": "ar-SA", "cs": "cs-CZ", "da": "da-DK", "de": "de-DE", "es": "es-ES", "es-MX": "es-MX",
        "fi": "fi-FI", "fr": "fr-FR", "fr-CA": "fr-CA",
        "he": "he-IL", "hi": "hi-IN", "hu": "hu-HU", "id": "id-ID", "it": "it-IT", "ja": "ja-JP", "ko": "ko-KR",
        "mi": "mi-NZ", "ms": "ms-MY", "nb": "nb-NO", "nl": "nl-NL",
        "pl": "pl-PL", "pt-BR": "pt-BR", "pt-PT": "pt-PT", "ru": "ru-RU", "sv": "sv-SE", "th": "th-TH",
        "uk": "uk-UA", "ur": "ur-PK", "zh-Hans": "zh-CN", "zh-Hant": "zh-TW",
    ]

    private func catalog() throws -> [String: [String: String]] {
        let url = SourceTree.appSourcesRoot.appendingPathComponent("Resources/Localizable.xcstrings")
        let root = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        let strings = try XCTUnwrap(root?["strings"] as? [String: [String: Any]])
        return strings.mapValues { entry in
            (entry["localizations"] as? [String: [String: Any]] ?? [:]).compactMapValues {
                ($0["stringUnit"] as? [String: Any])?["value"] as? String
            }
        }
    }

    /// What `text` puts in quotation marks, in any of the languages' marks. A single mark inside a
    /// word is an apostrophe, but Korean puts its particles straight after the closing one.
    private func quoted(_ text: String) -> [[String]] {
        let marks = "“”„\"«»「」『』״"
        let pattern = "[\(marks)]([^\(marks)]+)[\(marks)]|(?<!\\w)['‘]([^'‘’]+)['’](?![\\w&&[^가-힣]])"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            [1, 2].compactMap { Range(match.range(at: $0), in: text) }.first
                .map { PhraseMatcher.tokenize(String(text[$0])) }
        }
    }

    private func phrases(_ command: Group, _ recogniser: String) -> [[String]] {
        let row = CommandPhrases.shipped.rows[CommandPhrases.languageCode(recogniser)]
        return (row?.groups[command]?.phrases ?? []).map { PhraseMatcher.tokenize($0) }
    }

    func testEveryLanguageIsToldAPhraseItsRecogniserHears() throws {
        let catalog = try catalog()
        for (start, commands) in told {
            let strings = catalog.filter { $0.key.hasPrefix(start) }
            XCTAssertFalse(strings.isEmpty, "No string starts with: \(start)")
            for (key, values) in strings {
                for (language, recogniser) in languages {
                    guard let text = values[language] else {
                        XCTFail("\(language) has no translation of: \(key.prefix(60))")
                        continue
                    }
                    let said = quoted(text)
                    for command in commands where !phrases(command, recogniser).contains(where: said.contains) {
                        XCTFail("\(language) names no phrase for \(command.name), in: \(text.prefix(120))")
                    }
                }
            }
        }
    }

    /// The question the app's own text suggests asking with the camera. Korean, Japanese, Arabic, Malay
    /// and te reo Māori did not hear their own translation of it until 2027-01-02, so the assistant
    /// answered without a picture.
    func testEveryLanguageLooksWhenAskedWhatTheWearerIsLookingAt() throws {
        let values = try XCTUnwrap(try catalog()["What am I looking at?"])
        for (language, recogniser) in languages {
            let question = try XCTUnwrap(values[language], "\(language) has no translation")
            XCTAssertEqual(VisionIntentDetector.classify(question, language: recogniser), .vision,
                           "\(language): \(question)")
            XCTAssertTrue(QuickHelpTurnRecognizer.isQuickHelp(question), "\(language): \(question)")
        }
    }

    /// The Photo Shape setting names a phrase for one landscape photo, and the app hears it as one.
    func testEveryLanguageIsToldAPhraseForALandscapePhoto() throws {
        let entry = try XCTUnwrap(try catalog().first { $0.key.hasPrefix("The glasses take upright photos") })
        for (language, recogniser) in languages {
            let text = try XCTUnwrap(entry.value[language], language)
            let parser = VoiceCommandParser(language: recogniser)
            XCTAssertTrue(quoted(text).contains { parser.isLandscapePhoto($0.joined(separator: " ")) },
                          "\(language) names no landscape photo phrase, in: \(text)")
        }
    }

    /// An approval's hints quote, in order, the words its own reader takes as those answers, in the
    /// language's own words (Plan OV).
    func testTheApprovalHintsQuoteTheWordsTheAppHears() throws {
        let hints: [(hint: String, answers: [String])] = [
            ("All of it is on your phone. Say yes or no.", ["yes", "no"]),
            ("Say \"yes\" or \"no\", or tap.", ["yes", "no"]),
            ("Say \"yes\", \"no\" or \"always\", or tap.", ["yes", "no", "always"]),
            ("Say \"yes\", \"no\", \"always\" or \"always for the whole home\", or tap.", ["yes", "no", "always", "home"]),
            ("Nothing yet. When you're asked to approve something, choose Always allow, or say “always”.", ["always"]),
        ]
        let catalog = try catalog()
        for (hint, answers) in hints {
            let values = try XCTUnwrap(catalog[hint], hint)
            for (language, recogniser) in languages {
                let text = try XCTUnwrap(values[language], "\(language): \(hint)")
                let said = quoted(text).suffix(answers.count).map { $0.joined(separator: " ") }
                XCTAssertEqual(said.map { answer($0, recogniser) }, answers, "\(language): \(text)")
                for word in said where language != "es" && language != "es-MX" && language != "it" {
                    XCTAssertNil(answer(word, "en-US"), "\(language) quotes the English “\(word)”")
                }
            }
        }
    }

    /// Someone who reads a button aloud has answered.
    func testTheApprovalButtonsSaidAloudAreAnswers() throws {
        let catalog = try catalog()
        for (button, meaning) in [("Approve", "yes"), ("Deny", "no"), ("Always allow…", "always")] {
            let values = try XCTUnwrap(catalog[button], button)
            for (language, recogniser) in languages {
                let label = try XCTUnwrap(values[language], "\(language): \(button)")
                XCTAssertEqual(answer(label, recogniser), meaning, "\(language): \(label)")
            }
        }
    }

    /// What an approval makes of `text`, in the order the card asks: always first, then yes or no.
    private func answer(_ text: String, _ recogniser: String) -> String? {
        switch RemoteActionVoiceConsent.interpretAlways(text, language: recogniser) {
        case .wholeHome: return "home"
        case .thisOne: return "always"
        case nil: return RemoteActionVoiceConsent.interpret(text, language: recogniser).map { $0 ? "yes" : "no" }
        }
    }

    /// A new string that quotes a command joins one of the two lists above.
    func testEveryStringThatQuotesACommandIsListed() throws {
        let english = try XCTUnwrap(CommandPhrases.shipped.rows["en"])
        let words: Set<[String]> = Set(english.groups.filter { group, _ in
            group.view != .places && group.view != .positions
        }.values.flatMap(\.phrases).map { PhraseMatcher.tokenize($0) })
        let listed = told.map(\.start) + notCommands.map(\.start)
        for key in try catalog().keys where quoted(key).contains(where: words.contains) {
            XCTAssertTrue(listed.contains(where: key.hasPrefix), "Not listed: \(key.prefix(120))")
        }
        for (start, why) in notCommands {
            XCTAssertTrue(try catalog().keys.contains { $0.hasPrefix(start) }, "Gone from the app: \(start) (\(why))")
        }
    }
}
