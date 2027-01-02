import Foundation

/// What the wearer can say to the app itself, in each language, keyed by the recogniser's language,
/// not the app's. Pure.
///
/// Adding a language is adding a row, or a group to the row it has. English is accepted beside every
/// other language, each phrase under its own language's rules, so a row never changes what the
/// English phrases match. A language with no row for a group hears the English phrases alone.
///
/// The commands of every language but English are written from the sheets in
/// `docs/plans/OV-phrase-sheets` (`Phrases/`), where a native reader corrects them.
struct CommandPhrases: Equatable, Sendable {

    /// What a wrong match costs, which decides when a language's phrases may be used.
    enum Tier: Sendable {
        /// Interrupts or ends something the wearer can start again.
        case everyday
        /// Starts or stops one feature.
        case feature
        /// Consent, money or privacy. Matches nothing in a language until a native speaker has read
        /// its phrases (`Row.nativeReadOn`).
        case consent
    }

    /// One command's phrases.
    struct Group: Hashable, Sendable {
        let name: String
        let tier: Tier
        /// The view on the lens that has to be up for it, or nil for a command that is not the lens's
        /// (`CommandPhrases+Lens`).
        var view: LensView?

        /// A finished turn that tells the assistant to stop.
        static let stop = Group(name: "stop", tier: .everyday)
        /// Stop, while the assistant is speaking. Narrower than `stop`, because it is looked for
        /// anywhere in what was heard: "quiet" there would cut the assistant off mid-answer.
        static let interrupt = Group(name: "interrupt", tier: .everyday)
        static let goodbye = Group(name: "goodbye", tier: .everyday)
        static let photo = Group(name: "photo", tier: .everyday)
        /// Words anywhere in a photo command that ask for a landscape one: "take a photo in
        /// landscape". Never a command by themselves, and never the bare word where it also means
        /// scenery: "take a photo of the landscape".
        static let photoLandscape = Group(name: "photo-landscape", tier: .everyday)
        /// "…and save it" in a photo command. When nothing else is asked, the photo is saved and no
        /// model is involved (`savesPhotoOnly(_:language:)`). Never a command by itself.
        static let photoSave = Group(name: "photo-save", tier: .everyday)
        /// Start the conversation afresh. The whole command, once the words around it are taken off:
        /// inside a longer sentence "new topic" is content, and the reset cannot be undone.
        static let newTopic = Group(name: "new-topic", tier: .everyday)

        /// Scene narration, and the silent watching under it. The stop forms are looked for before
        /// the start forms, and all four before `stop`: "stop narrating" holds both.
        static let narrationStopNarrating = Group(name: "narration-stop-narrating", tier: .everyday)
        static let narrationStop = Group(name: "narration-stop", tier: .everyday)
        static let narrationStartNarrating = Group(name: "narration-start-narrating", tier: .everyday)
        static let narrationStart = Group(name: "narration-start", tier: .everyday)

        /// A question about something in view, which sends a picture with it. Looked for anywhere
        /// in what was said, and never a command: nothing is consumed, the turn is still answered.
        static let cameraQuestion = Group(name: "camera-question", tier: .everyday)
        /// Pointing at something: "is that", "over here".
        static let cameraPointing = Group(name: "camera-pointing", tier: .everyday)
        /// Words that ask for a look only when little else is said (`PhraseSet.longestUtterance`).
        static let cameraShort = Group(name: "camera-short", tier: .everyday)
        /// Words that keep the camera instructions in the model's prompt. Wider than the questions
        /// ("identify", "scan"), because a match costs a longer prompt and takes no picture.
        static let cameraPrompt = Group(name: "camera-prompt", tier: .everyday)
        /// The whole command, once the words around it and the assistant's name are taken off.
        static let sleep = Group(name: "sleep", tier: .everyday)
        /// What must follow the wake phrase while asleep. The first is the one shown and spoken to
        /// the wearer. It is what they tell the assistant to do, never "wake me": "wake me up at
        /// seven" is a request for an alarm, so 叫醒我, "despiértame" and "разбуди меня" stay out.
        static let wakeUp = Group(name: "wake-up", tier: .everyday)

        /// Captions on and off. Everything that was said, bar the words the row lets stand before and
        /// after it (`Heard.isOnly`): "how do I turn on captions" is a question. Read before `stop`,
        /// which "stop captions" opens with.
        static let captionsStart = Group(name: "captions-start", tier: .feature)
        static let captionsStop = Group(name: "captions-stop", tier: .feature)

        /// Live hints on, off, and the last one shown again. Everything that was said, as captions are.
        static let hintsStart = Group(name: "hints-start", tier: .feature)
        static let hintsStop = Group(name: "hints-stop", tier: .feature)
        static let hintsShow = Group(name: "hints-show", tier: .feature)
        /// "Hint me about …": each phrase has a gap for the word to listen for (`Heard.named(in:)`).
        static let hintsAbout = Group(name: "hints-about", tier: .feature)

        /// Talk-through on a procedure. The last takes each step without asking, so it says so in
        /// words that are never a step's own: not "continue", "next" or "go on".
        static let talkThroughStart = Group(name: "talk-through-start", tier: .feature)
        static let talkThroughStop = Group(name: "talk-through-stop", tier: .feature)
        static let talkThroughJustGo = Group(name: "talk-through-just-go", tier: .feature)

        /// Start a live conversation (Plan OU). The whole command, as captions are, so "how do I start
        /// a live conversation" stays a question.
        static let liveStart = Group(name: "live-start", tier: .feature)
        /// "Start …", a live mode's name in the gap. It is a command only when the gap holds one of
        /// `LiveModeNames`, whole: "start the washing machine" fills the gap too, and is a question for
        /// the assistant (`LiveStartVoiceCommand`).
        static let liveStartMode = Group(name: "live-start-mode", tier: .feature)

        /// A running procedure's step words, with "back" the lens's (`taskBack`). They move between
        /// steps and record nothing. "Done" is not here: on a step that asks yes or no it is an answer.
        static let stepNext = Group(name: "step-next", tier: .feature)
        static let stepRepeat = Group(name: "step-repeat", tier: .feature)
        /// Asks for the reply a quiet turn did not say, in the half minute after it
        /// (`QuietReplayWindow`).
        static let whatWasThat = Group(name: "what-was-that", tier: .feature)

        /// Said over a reply, as everything that was said (`ReplyInterjection`): a nod, which leaves it
        /// going, "hold on", which pauses it, and "go on", which picks it up again.
        static let replyNod = Group(name: "reply-nod", tier: .everyday)
        static let replyWait = Group(name: "reply-wait", tier: .everyday)
        static let replyGoOn = Group(name: "reply-go-on", tier: .everyday)
    }

    /// One language's phrases for one group, and the rules that tell the command from a sentence.
    struct PhraseSet: Equatable, Sendable {
        let phrases: [String]
        /// Phrases that are the command only as everything that was said, bar the assistant's name.
        /// For a natural word that also opens or closes ordinary sentences: "para" is stop in
        /// Spanish, and "for". `sleep` and `newTopic` have no need of it, being whole already.
        var whole: [String] = []
        /// Words allowed around the command: on either side of `sleep` and `newTopic`, after a
        /// `goodbye`, where "that's all, thanks for the help" is still a farewell. The other groups
        /// allow any.
        var around: [String] = []
        /// Words a recogniser runs onto the end of a one-word stop phrase.
        var joinedEndings: Set<String> = []
        /// Thanks that count as the command when the assistant's name follows.
        var thanks: [String] = []
        /// Whether thanks also count with the name before them, as Japanese and Korean say it.
        var thanksMayFollowName = false
        /// Phrases here that are also ordinary words, and so are no command once one of
        /// `questionWords` comes before them: "how far do I have to go".
        var ambiguous: Set<String> = []
        var questionWords: [String] = []
        /// For `stop` alone: openings that make a finished turn a question about stopping something,
        /// not a stop ("kun je stoppen met"). `Row.questionLeadIns` never demotes a stop, because a
        /// missed one costs more, so a language lists the few it needs here. Not read while the
        /// assistant is speaking.
        var questionOpenings: [String] = []
        /// What turns a phrase into something else when it comes straight after it: Japanese and
        /// Korean put the tense at the end, so "took a photo" opens with "take a photo". Not read for
        /// `stop`, and not for the groups that any words may surround.
        var notBefore: [String] = []
        /// Whether the last word of a phrase may run on, for a language that puts its endings there:
        /// Korean "이게 뭐" is also "이게 뭐야" and "이게 뭐예요". For the groups that any words may
        /// surround, and not for `whole`.
        var lastWordMayGoOn = false
        /// The longest thing said that `phrases` are looked for in, or nil for any length: in words,
        /// or in characters where words are not spaced. Three English words are about five
        /// characters of Japanese and four of Chinese.
        var longestUtterance: Int?
        /// For a phrase with a gap: articles that come off the front of what is named in it, "the
        /// warranty" being listened for as "warranty".
        var articles: [String] = []
        /// Instead of the row's own `wordsBefore`, for a command that allows fewer.
        var wordsBefore: [String]?
        /// The same for `wordsAfter`.
        var wordsAfter: [String]?
    }

    /// One language.
    struct Row: Equatable, Sendable {
        /// Whether the script puts no space between words, so phrases are compared by character.
        var isUnspaced = false
        /// The day a native speaker's read of these phrases was recorded, "2027-01-31".
        var nativeReadOn: String?
        /// Openings that make the utterance a question about a command.
        ///
        /// Polite imperatives ("can you", "could you", "please") are deliberately absent: treating
        /// them as questions would turn the politest phrasing of a real command into a no-op. Keep
        /// the list narrow for the same reason: a lead-in that is only sometimes a question
        /// ("can i") costs a working command when it guesses wrong.
        var questionLeadIns: [String] = []
        /// Words that may come before a feature's command, any number of them, where the command has
        /// to be all that was said: "okay, please", "so".
        var wordsBefore: [String] = []
        /// What may come after it, one of them: "please".
        var wordsAfter: [String] = []
        let groups: [Group: PhraseSet]

        /// The same row with more groups, for the ones a sheet does not hold.
        func adding(_ more: [Group: PhraseSet]) -> Row {
            Row(isUnspaced: isUnspaced, nativeReadOn: nativeReadOn, questionLeadIns: questionLeadIns,
                wordsBefore: wordsBefore, wordsAfter: wordsAfter,
                groups: groups.merging(more) { _, new in new })
        }
    }

    /// A group as one language says it, with the rules of that language.
    struct Heard: Equatable, Sendable {
        let language: String
        let set: PhraseSet
        let questionLeadIns: [String]
        let isUnspaced: Bool
        let wordsBefore: [String]
        let wordsAfter: [String]

        /// Whether one of the phrases is somewhere in `text`, as whole words. For the groups that
        /// any words may surround.
        func isSaid(in text: String, except ignored: Set<String> = []) -> Bool {
            let said = PhraseMatcher.units(text, unspaced: isUnspaced)
            guard !said.isEmpty else { return false }
            if PhraseMatcher.isWhole(said, of: set.whole, unspaced: isUnspaced) { return true }
            if let longest = set.longestUtterance {
                // Words as the recogniser spaced them, so "T-shirt" is one.
                let length = isUnspaced ? said.count : text.split(whereSeparator: \.isWhitespace).count
                if length > longest { return false }
            }
            return set.phrases.contains {
                !ignored.contains($0)
                    && !PhraseMatcher.ranges(of: $0, in: said, unspaced: isUnspaced,
                                             lastWordMayGoOn: set.lastWordMayGoOn).isEmpty
            }
        }

        /// Whether `text` is one of the phrases, any number of times, and nothing else but the words
        /// allowed around it.
        func isAll(of text: String) -> Bool {
            let said = PhraseMatcher.units(text, unspaced: isUnspaced)
            // The words around are compared in the parts an apostrophe joins: "let's start a new topic"
            // is a new topic with "let", "s" and "start" about it.
            let around = set.around.map { $0.replacingOccurrences(of: "'", with: " ") }
            return set.phrases.contains { phrase in
                let found = PhraseMatcher.ranges(of: phrase, in: said, unspaced: isUnspaced)
                guard !found.isEmpty else { return false }
                let rest = said.indices.filter { index in !found.contains { $0.contains(index) } }.map { said[$0] }
                return PhraseMatcher.consists(rest.flatMap { $0.split(separator: "'").map(String.init) },
                                              of: around, unspaced: isUnspaced)
            }
        }

        /// Whether `text` is one of the phrases, once, with nothing before it but `wordsBefore` and
        /// nothing after it but one of `wordsAfter`. For the features' commands: "okay, captions on
        /// please" is one, "captions on the telly" isn't.
        func isOnly(_ text: String) -> Bool {
            let said = PhraseMatcher.units(text, unspaced: isUnspaced)
            let before = set.wordsBefore ?? wordsBefore
            let after = [[]] + (set.wordsAfter ?? wordsAfter).map { PhraseMatcher.units($0, unspaced: isUnspaced) }
            return set.phrases.contains { phrase in
                PhraseMatcher.ranges(of: phrase, in: said, unspaced: isUnspaced).contains { found in
                    after.contains(Array(said[found.upperBound...]))
                        && PhraseMatcher.consists(Array(said[..<found.lowerBound]), of: before,
                                                  unspaced: isUnspaced)
                }
            }
        }

        /// What was said in the gap of one of the phrases, as it was written: "R-410A" of "okay, hint
        /// me about R-410A please". Nil when that is not all that was said.
        func named(in text: String) -> String? {
            PhraseGap.filling(of: set.phrases, in: text, before: set.wordsBefore ?? wordsBefore,
                              after: set.wordsAfter ?? wordsAfter, articles: set.articles, unspaced: isUnspaced)
        }

        /// Everything the gap could hold, the shortest first, for a command that knows what it is
        /// looking for: "the bottom" and "bottom" of "the one at the bottom".
        func names(in text: String) -> [String] {
            PhraseGap.fillings(of: set.phrases, in: text, before: set.wordsBefore ?? wordsBefore,
                               after: set.wordsAfter ?? wordsAfter, articles: set.articles, unspaced: isUnspaced)
        }
    }

    let rows: [String: Row]

    // MARK: - Reading it

    /// "zh" for "zh-Hant-TW", "yue-HK" and "zh_CN" alike: the Chinese row holds both scripts. "nb"
    /// for Norwegian by its other name, "no".
    static func languageCode(_ identifier: String) -> String {
        let code = String(identifier.prefix { $0 != "-" && $0 != "_" }).lowercased()
        if code == "no" { return "nb" }
        return ["yue", "cmn", "wuu"].contains(code) ? "zh" : code
    }

    /// The key of the Cantonese row. It is a row beside the Chinese one, not a language code:
    /// `languageCode(_:)` stays "zh" for these recognisers, which is what replies and modes go by.
    static let cantoneseRow = "yue"

    /// Whether a recogniser for this language writes Cantonese, which the Chinese row's Mandarin
    /// phrases rarely match: "yue-HK", "zh-HK", "zh-Hant-MO".
    static func writesCantonese(_ identifier: String) -> Bool {
        let parts = identifier.lowercased().split { $0 == "-" || $0 == "_" }
        return parts.first == "yue" || parts.first == "zh" && (parts.contains("hk") || parts.contains("mo"))
    }

    /// The group in this language alone, or nil when there is no row for it or it is waiting for a
    /// native read.
    func own(_ group: Group, language identifier: String) -> Heard? {
        // A Cantonese recogniser has a row of its own and never hears the Mandarin one.
        let code = Self.writesCantonese(identifier) ? Self.cantoneseRow : Self.languageCode(identifier)
        guard let row = rows[code], let set = row.groups[group] else { return nil }
        if group.tier == .consent, code != "en", row.nativeReadOn == nil { return nil }
        // "How do I say tot ziens" asks about the goodbye as much as "hoe zeg ik tot ziens" does.
        // Never the other way round: another language's lead-ins leave the English phrases alone.
        let english = code == "en" ? [] : rows["en"]?.questionLeadIns ?? []
        return Heard(language: code, set: set, questionLeadIns: row.questionLeadIns + english,
                     isUnspaced: row.isUnspaced, wordsBefore: row.wordsBefore, wordsAfter: row.wordsAfter)
    }

    /// Everything that counts as the command for a recogniser of this language: its own phrases,
    /// then the English ones.
    func heard(_ group: Group, language identifier: String) -> [Heard] {
        let languages = Self.languageCode(identifier) == "en" ? ["en"] : [identifier, "en"]
        return languages.compactMap { own(group, language: $0) }
    }

    /// Whether a photo command also says to save the photo and asks for nothing else: "take a photo
    /// with my glasses and save it to my phone". It has to be made of one language's photo and save
    /// phrases and the words allowed around them, whole, so "take a photo, tell me what it says and
    /// save it" and "take a photo but don't save it" are not. Asked only of a photo command.
    func savesPhotoOnly(_ text: String, language identifier: String) -> Bool {
        let languages = Self.languageCode(identifier) == "en" ? ["en"] : [identifier, "en"]
        return languages.contains { language in
            guard let save = own(.photoSave, language: language), save.isSaid(in: text) else { return false }
            let shot = [Group.photo, .photoLandscape].compactMap { own($0, language: language)?.set }
            return PhraseMatcher.consists(
                PhraseMatcher.units(text, unspaced: save.isUnspaced),
                of: shot.flatMap { $0.phrases + $0.whole } + save.set.phrases + save.set.around
                    + save.wordsBefore + save.wordsAfter,
                unspaced: save.isUnspaced)
        }
    }

    /// The groups a parser listens for, each with what it means there.
    typealias Commands<Command> = [(group: Group, command: Command)]

    /// The first of `commands` that is all that was said.
    func only<Command>(_ commands: Commands<Command>, in text: String,
                       language identifier: String) -> Command? {
        commands.first { heard($0.group, language: identifier).contains { $0.isOnly(text) } }?.command
    }

    // MARK: - The table

    static let shipped = CommandPhrases(rows: [
        "en": english,
        "es": spanish,
        "fr": french,
        "it": italian,
        "pt": portuguese,
        "nl": dutch,
        "de": german,
        "pl": polish,
        "cs": czech,
        "hu": hungarian,
        "ru": russian,
        "uk": ukrainian,
        "ar": arabic,
        "ur": urdu,
        "hi": hindi,
        "he": hebrew,
        "sv": swedish,
        "da": danish,
        "nb": norwegian,
        "fi": finnish,
        "th": thai,
        "id": indonesian,
        "ms": malay,
        "ko": korean,
        "ja": japanese,
        "yue": cantonese,
        "zh": chinese,
        "mi": maori,
    ])

    private static let english = Row(
        questionLeadIns: [
            "how do i", "how do you", "how does", "how can i", "how would i", "how do we",
            "how to", "what happens if", "what happens when", "what does", "why does", "why do",
            "is it possible to", "do you know how to", "what's the best way to",
            "what is the best way to", "how did you", "how does it",
        ],
        wordsBefore: ["ok", "okay", "hey", "please", "uh", "um", "yeah", "yep", "now", "so"],
        wordsAfter: ["please"],
        groups: [
            .stop: PhraseSet(
                phrases: ["stop", "nevermind", "never mind", "cancel", "shut up", "be quiet",
                          "quiet"],
                joinedEndings: PhraseMatcher.stopJoinSuffixes),
            .interrupt: PhraseSet(
                phrases: ["stop", "stop stop"],
                joinedEndings: PhraseMatcher.stopJoinSuffixes),
            .goodbye: PhraseSet(
                phrases: ["goodbye", "good bye", "bye", "that's all", "thats all",
                          "i'm done", "im done", "end conversation",
                          "got to go", "gotta go", "i have to go", "talk to you later",
                          "talk later"],
                around: ["now", "then", "ok", "okay", "thanks", "thank", "you", "please", "bye",
                         "goodbye", "for", "the", "help", "everything", "that", "all", "much",
                         "very", "so", "again", "later", "night", "and", "have", "a", "good",
                         "one", "day", "cheers", "it", "was", "great", "appreciate", "i"],
                thanks: ["thanks", "thank you"],
                ambiguous: ["got to go", "gotta go", "i have to go"],
                // Wider than the lead-ins because the question can open anywhere: "so how far do i
                // have to go".
                questionWords: ["how", "where", "when", "what", "why", "who", "which", "do",
                                "does", "did", "should", "must"]),
            .photo: PhraseSet(
                phrases: ["take a picture", "take a photo", "take photo", "take picture",
                          "capture photo", "snap a photo", "snap a picture", "take a snap",
                          "take a landscape photo", "take a landscape picture",
                          "take landscape photo", "snap a landscape photo"]),
            .photoLandscape: PhraseSet(
                phrases: ["landscape photo", "landscape picture", "in landscape", "landscape mode"]),
            .photoSave: PhraseSet(
                phrases: ["save", "save it", "save that", "save this", "save the photo",
                          "save the picture", "store it", "store the photo", "keep it"],
                around: ["and", "then", "just", "only", "can you", "could you", "will you", "would you",
                         "with my glasses", "with the glasses", "with the camera", "using my glasses",
                         "using the glasses", "from my glasses", "on my glasses", "for me", "for later",
                         "of this", "of that", "of it", "of me", "of us", "locally", "to my phone",
                         "to the phone", "on my phone", "on the phone", "to my iphone", "on my iphone",
                         "to my photos", "to photos", "in my photos", "in photos", "to my camera roll",
                         "to the camera roll", "in my camera roll", "to my gallery", "in my gallery",
                         "to my library", "to my photo library"]),
            .newTopic: PhraseSet(
                phrases: ["new topic", "new conversation", "start over", "start fresh",
                          "start again", "clear the conversation", "clear conversation",
                          "clear our conversation", "forget this conversation", "forget that",
                          "reset the conversation", "fresh start"],
                around: ConversationClassifier.fillerWords.sorted()),
            .narrationStopNarrating: PhraseSet(
                phrases: ["stop narrating", "stop describing", "stop talking about what you see",
                          "quiet narration", "stop the narration", "stop narration"]),
            .narrationStop: PhraseSet(
                phrases: ["stop watching", "stop looking", "stop scene narration",
                          "turn off narration", "turn off watching", "stop watching the scene"]),
            .narrationStartNarrating: PhraseSet(
                phrases: ["start narrating", "start describing", "narrate what you see",
                          "describe as i go", "describe what you see",
                          "tell me what you see as i go", "start narration", "narrate the scene",
                          "restart narrating", "restart describing", "restart narration"]),
            .narrationStart: PhraseSet(
                phrases: ["start watching", "watch the scene", "keep an eye out",
                          "start scene narration", "watch what i see", "keep watching",
                          "restart watching", "restart scene narration"]),
            .cameraQuestion: PhraseSet(phrases: englishCameraQuestions),
            .cameraPointing: PhraseSet(
                phrases: ["this is", "that is", "these are", "those are",
                          "this isn't", "that isn't", "these aren't", "those aren't",
                          "is this", "is that", "are these", "are those",
                          "about this", "about that",
                          "here is", "over here", "over there", "right here", "right there"]),
            .cameraShort: PhraseSet(
                phrases: ["this", "that", "that's", "what's this", "what's that",
                          "read", "scan", "look", "see", "describe"],
                longestUtterance: 3),
            .cameraPrompt: PhraseSet(
                phrases: ["look at", "what is this", "what's this", "whats this",
                          "read this", "identify", "what do you see", "describe what",
                          "scan", "qr code", "barcode", "what does this say",
                          "translate this", "read the sign", "what brand"]),
            .sleep: PhraseSet(
                phrases: ["go to sleep", "go back to sleep"],
                around: ["okay", "ok", "now", "please", "hey", "hi", "then", "alright", "all right",
                         "thanks", "thank you", "good night", "goodnight", "goodbye", "bye",
                         "that's all"]),
            .wakeUp: PhraseSet(phrases: ["wake up", "wakeup"]),
            .captionsStart: PhraseSet(
                phrases: ["start captions", "start the captions", "start live captions",
                          "turn on captions", "turn captions on", "turn on the captions",
                          "turn on live captions", "captions on", "show captions"]),
            .captionsStop: PhraseSet(
                phrases: ["stop captions", "stop the captions", "stop live captions",
                          "turn off captions", "turn captions off", "turn off the captions",
                          "turn off live captions", "captions off", "hide captions"]),
            .hintsStart: PhraseSet(
                phrases: ["start live hints", "start hints", "start the hints", "turn on live hints",
                          "turn live hints on", "live hints on", "hint me in this meeting",
                          "start hinting"]),
            .hintsStop: PhraseSet(
                phrases: ["stop hints", "stop live hints", "stop the hints", "turn off live hints",
                          "turn live hints off", "live hints off", "end live hints", "stop hinting"]),
            .hintsShow: PhraseSet(
                phrases: ["show hints", "show the hints", "show hints again", "show the hint",
                          "show me the hint", "show the hint again", "show me the hints",
                          "bring the hints back"]),
            .hintsAbout: PhraseSet(
                phrases: ["hint me about …", "give me hints about …", "hint me on …"],
                articles: ["the"]),
            .talkThroughStart: PhraseSet(
                phrases: ["talk me through it", "talk me through this", "talk me through the job",
                          "talk me through the procedure", "talk me through", "talk me through this job"],
                wordsBefore: englishTalkThroughBefore),
            .talkThroughStop: PhraseSet(
                phrases: ["stop talking me through", "stop talking me through it",
                          "stop talking me through this", "stop the talk through", "stop talk through",
                          "stop talking me through the job"],
                wordsBefore: englishTalkThroughBefore),
            .talkThroughJustGo: PhraseSet(
                phrases: ["just go", "just go ahead", "just keep going", "just move me on"],
                wordsBefore: englishTalkThroughBefore),
            .liveStart: PhraseSet(
                phrases: ["start a live conversation", "start live conversation", "start the live conversation",
                          "begin a live conversation", "start a live session", "start live session",
                          "start a live chat", "start live mode"]),
            .liveStartMode: PhraseSet(phrases: ["start …", "start … mode"], articles: ["the", "a", "an"]),
            .stepNext: PhraseSet(
                phrases: ["next", "next step", "next one", "go on", "continue", "carry on"],
                wordsBefore: englishStepBefore),
            .stepRepeat: PhraseSet(
                phrases: ["repeat", "repeat that", "repeat it", "repeat the step", "repeat step",
                          "say again", "say that again", "say it again", "again", "what was that",
                          "read it again"],
                wordsBefore: englishStepBefore),
            .whatWasThat: PhraseSet(
                phrases: ["what was that", "what did you do", "what did you just do", "say it", "say that",
                          "say that again", "what happened", "what did you say", "repeat that"],
                wordsBefore: ["please"]),
            .replyNod: PhraseSet(
                phrases: ["uh huh", "mm hmm", "mhm", "mm", "hmm", "yeah", "yep", "yup", "yes", "right",
                          "ok", "okay", "alright", "all right", "sure", "i see", "got it", "gotcha",
                          "makes sense", "that makes sense", "of course", "exactly", "true", "cool",
                          "great", "nice", "good", "wow", "interesting", "fair enough", "i understand",
                          "understood"],
                around: ["oh", "ah", "um", "uh", "well", "so"]),
            .replyWait: PhraseSet(
                phrases: ["wait", "wait wait", "hold on", "hang on", "one moment", "one second", "one sec",
                          "one minute", "just a moment", "just a second", "just a sec", "just a minute",
                          "give me a moment", "give me a second", "give me a sec", "give me a minute",
                          "wait a moment", "wait a second", "wait a sec", "wait a minute",
                          "hold on a moment", "hold on a second", "hold on a sec", "hold on a minute",
                          "hang on a moment", "hang on a second", "hang on a sec", "hang on a minute",
                          "pause"],
                around: ["please", "no", "oh", "um", "uh", "sorry", "hey", "just"]),
            .replyGoOn: PhraseSet(
                phrases: ["go on", "go ahead", "carry on", "continue", "keep going", "keep talking",
                          "you can continue", "you can go on", "you were saying", "as you were",
                          "go on then", "i'm back", "i'm listening", "resume"],
                around: ["please", "sorry", "now", "you", "then"]),
        ]).adding(englishLensGroups)

    /// Fewer than the row's: talk-through never allowed "yeah", "yep" or "please" there.
    private static let englishTalkThroughBefore = ["ok", "okay", "hey", "uh", "um", "now", "so"]

    /// Never "yeah" or "yep": on a step that asks yes or no, "yeah, next" is a yes.
    private static let englishStepBefore = ["ok", "okay", "hey", "please", "uh", "um", "now"]

    /// Phrases are matched as whole words, so the plurals are listed. So is "where is", which first
    /// counted because "here is" sits inside it, and is asked about what is in view.
    private static let englishCameraQuestions = [
        // Direct camera/vision requests
        "look at", "looking at", "what do you see", "what can you see",
        "what am i looking at", "what is this", "what's this", "what is that", "what's that",
        "what are these", "what are those",
        "show me", "describe what", "describe what's", "tell me what you see",
        "in front of me", "ahead of me", "around me",

        // Reading/text recognition
        "read this", "read that", "read these", "read them", "read the", "what does it say",
        "what does this say", "what does that say", "read the sign", "read the menu",
        "read the label", "what's written", "what is written",

        // Object/scene identification
        "identify this", "identify that", "recognize this", "recognize that",
        "what kind of", "what type of", "what brand", "what brands", "what model", "what models",
        "what plant", "what plants", "what flower", "what flowers", "what bird", "what birds",
        "what animal", "what animals", "what bug", "what bugs", "what insect", "what insects",
        "what painting", "what paintings", "what artwork", "what artworks",
        "who painted", "who made",

        // Spatial/navigation
        "where am i", "where is", "what building", "what buildings", "what street", "what streets",
        "what store", "what stores", "which way", "how far", "how do i get",

        // Food/product
        "what food", "what foods", "what dish", "what dishes", "how many calories",
        "what ingredients", "how much does", "what's the price", "what's it cost",

        // QR/barcode
        "scan this", "scan that", "scan the code", "scan the barcode", "scan the qr",

        // Translation of visible text
        "translate this", "translate that", "translate the sign", "translate the menu",
        "what language is",

        // Color/appearance
        "what color", "what colors", "what colour", "what colours",

        // Explicit camera
        "take a look", "check this out", "see this", "see that",
        "can you see", "do you see",
    ]

    private static let spanish = SpanishPhrases.row.adding([
        .sleep: PhraseSet(
            phrases: ["vete a dormir", "ve a dormir", "ve a dormirte", "duérmete",
                      "anda a dormir"],
            around: ["por favor", "ahora", "ya", "vale", "bueno", "oye", "gracias",
                     "buenas noches"]),
        .wakeUp: PhraseSet(phrases: ["despierta", "despiértate", "despertate"]),
    ])

    private static let french = FrenchPhrases.row.adding([
        .sleep: PhraseSet(
            phrases: ["va dormir", "vas dormir", "va te coucher", "endors-toi", "rendors-toi"],
            around: ["s'il te plaît", "s'il vous plaît", "maintenant", "bon", "d'accord", "hé",
                     "merci", "bonne nuit"]),
        .wakeUp: PhraseSet(phrases: ["réveille-toi", "réveillez-vous"]),
    ])

    private static let italian = ItalianPhrases.row.adding([
        .sleep: PhraseSet(
            phrases: ["vai a dormire", "va a dormire", "addormentati", "mettiti a dormire"],
            around: ["per favore", "adesso", "ora", "va bene", "ehi", "grazie", "buonanotte",
                     "buona notte"]),
        .wakeUp: PhraseSet(phrases: ["svegliati"]),
    ])

    private static let portuguese = PortuguesePhrases.row.adding([
        .sleep: PhraseSet(
            phrases: ["vai dormir", "vá dormir", "pode dormir", "durma"],
            around: ["por favor", "agora", "tá bom", "está bem", "ei", "oi", "obrigado",
                     "obrigada", "boa noite"]),
        .wakeUp: PhraseSet(phrases: ["acorda", "acorde"]),
    ])

    private static let dutch = DutchPhrases.row.adding([
        .sleep: PhraseSet(
            phrases: ["ga slapen", "ga maar slapen", "ga nu slapen", "ga weer slapen"],
            around: ["alsjeblieft", "alstublieft", "nu", "oké", "hé", "hoi", "dank je", "bedankt",
                     "welterusten"]),
        .wakeUp: PhraseSet(phrases: ["word wakker", "wakker worden"]),
    ])

    private static let german = GermanPhrases.row.adding([
        .sleep: PhraseSet(
            phrases: ["geh schlafen", "geh jetzt schlafen", "schlaf ein", "geh ins bett",
                      "geh wieder schlafen", "geh bitte schlafen", "geh jetzt ins bett",
                      "leg dich schlafen", "leg dich hin", "schlafen gehen", "schlaf weiter"],
            around: ["bitte", "jetzt", "gut", "nun", "danke", "gute nacht", "hallo", "okay", "ok",
                     "also", "dann", "so", "mal", "ja", "tschüss", "vielen dank"]),
        .wakeUp: PhraseSet(phrases: ["wach auf", "aufwachen", "wach wieder auf", "wach bitte auf",
                                    "werd wach", "steh auf"]),
    ])

    private static let polish = PolishPhrases.row.adding([
        .sleep: PhraseSet(
            phrases: ["idź spać", "zaśnij", "idź już spać", "kładź się spać", "śpij", "uśnij"],
            around: ["proszę", "teraz", "dobrze", "dobra", "hej", "dziękuję", "dobranoc", "już",
                     "ok", "okej", "no", "to", "a", "dzięki"]),
        .wakeUp: PhraseSet(phrases: ["obudź się", "wstawaj", "zbudź się", "wstań", "ocknij się"]),
    ])

    private static let czech = CzechPhrases.row.adding([
        .sleep: PhraseSet(
            phrases: ["jdi spát", "běž spát", "jdi už spát", "usni", "spi"],
            around: ["prosím", "teď", "už", "tak", "dobře", "ok", "okej", "hej", "děkuju", "děkuji", "díky",
                     "dobrou noc"]),
        .wakeUp: PhraseSet(phrases: ["probuď se", "vzbuď se", "vstávej"]),
    ])

    private static let maori = MaoriPhrases.row.adding([
        .sleep: PhraseSet(
            phrases: ["haere ki te moe", "haere moe", "e moe", "me moe koe"],
            around: ["koa", "tēnā koa", "ināianei", "ka pai", "pai", "heoi", "kia ora", "ngā mihi", "pō mārie"]),
        .wakeUp: PhraseSet(phrases: ["e oho", "oho mai", "maranga", "maranga mai"]),
    ])

    private static let hungarian = HungarianPhrases.row.adding([
        .sleep: PhraseSet(
            phrases: ["menj aludni", "aludj el", "aludj", "feküdj le aludni"],
            around: ["kérlek", "most", "oké", "jó", "hé", "köszönöm", "jó éjszakát"]),
        .wakeUp: PhraseSet(phrases: ["ébredj fel", "ébredj", "kelj fel"]),
    ])

    private static let russian = RussianPhrases.row.adding([
        .sleep: PhraseSet(
            phrases: ["иди спать", "ложись спать", "засыпай", "усни"],
            around: ["пожалуйста", "теперь", "сейчас", "ладно", "хорошо", "ок", "окей", "эй",
                     "спасибо", "спокойной ночи"]),
        .wakeUp: PhraseSet(phrases: ["проснись", "просыпайся"]),
    ])

    private static let ukrainian = UkrainianPhrases.row.adding([
        .sleep: PhraseSet(
            phrases: ["йди спати", "іди спати", "лягай спати", "засинай", "засни"],
            around: ["будь ласка", "зараз", "тепер", "добре", "гаразд", "ок", "окей", "гей",
                     "дякую", "на добраніч"]),
        .wakeUp: PhraseSet(phrases: ["прокинься", "прокидайся"]),
    ])

    private static let arabic = ArabicPhrases.row.adding([
        .sleep: PhraseSet(
            phrases: ["اذهب للنوم", "اذهب إلى النوم", "اذهبي للنوم", "اذهبي إلى النوم", "روح نام"],
            around: ["من فضلك", "لو سمحت", "الآن", "حسنا", "طيب", "يا", "شكرا", "تصبح على خير"]),
        .wakeUp: PhraseSet(phrases: ["استيقظ", "استيقظي", "اصحى", "اصحي"]),
    ])

    private static let urdu = UrduPhrases.row.adding([
        .sleep: PhraseSet(
            phrases: ["سو جاؤ", "سو جائیں", "سو جاو"],
            around: ["براہ کرم", "مہربانی", "پلیز", "اب", "ٹھیک ہے", "اوکے", "شکریہ", "شب بخیر"]),
        .wakeUp: PhraseSet(phrases: ["جاگ جاؤ", "جاگو", "جاگ جائیں", "اٹھ جاؤ"]),
    ])

    private static let hindi = HindiPhrases.row.adding([
        .sleep: PhraseSet(
            phrases: ["सो जाओ", "सो जाइए", "सो जाएँ"],
            around: ["प्लीज़", "कृपया", "अब", "अभी", "तुम", "आप", "ठीक है", "ओके", "अच्छा", "चलो", "धन्यवाद", "शुक्रिया",
                     "थैंक यू", "शुभ रात्रि", "गुड नाइट"]),
        .wakeUp: PhraseSet(phrases: ["जाग जाओ", "जागो", "जाग जाइए", "जाग जाएँ", "उठ जाओ", "उठो"]),
    ])

    private static let hebrew = HebrewPhrases.row.adding([
        .sleep: PhraseSet(
            phrases: ["לך לישון", "לכי לישון", "תלך לישון", "תלכי לישון", "תירדם", "תירדמי"],
            around: ["בבקשה", "עכשיו", "כבר", "טוב", "בסדר", "אוקיי", "היי", "תודה", "לילה טוב"]),
        .wakeUp: PhraseSet(phrases: ["תתעורר", "תתעוררי", "התעורר", "התעוררי", "קום", "קומי"]),
    ])

    private static let swedish = SwedishPhrases.row.adding([
        .sleep: PhraseSet(
            phrases: ["gå och lägg dig", "gå och sov", "somna", "sov", "gå i viloläge", "viloläge",
                      "gå i vila", "dags att sova"],
            around: ["snälla", "nu", "okej", "tack", "då", "så", "god natt", "är du snäll"]),
        .wakeUp: PhraseSet(phrases: ["vakna", "vakna upp", "vakna nu", "vakna till", "dags att vakna"]),
    ])
    private static let danish = DanishPhrases.row.adding([
        .sleep: PhraseSet(
            phrases: ["gå i dvale", "gå bare i dvale", "gå nu i dvale", "læg dig til at sove", "gå i seng",
                      "gå til ro", "sov nu", "tag en lur"],
            around: ["venligst", "tak", "nu", "så", "okay", "ok", "godt", "lige", "bare", "hej", "godnat",
                     "god nat", "sov godt", "farvel", "mange tak", "er du sød"]),
        .wakeUp: PhraseSet(phrases: ["vågn op", "vågn", "vågn nu op", "vågn lige op", "vågn så op"]),
    ])
    private static let norwegian = NorwegianPhrases.row.adding([
        .sleep: PhraseSet(
            phrases: ["gå i dvale", "gå og legg deg", "legg deg til å sove", "gå og sov", "sov",
                      "gå i hvilemodus"],
            around: ["vær så snill", "er du snill", "nå", "takk", "ok", "okei", "greit", "da", "så", "hei",
                     "god natt"]),
        .wakeUp: PhraseSet(phrases: ["våkn opp", "våkne opp", "våkn", "våkne"]),
    ])
    private static let finnish = FinnishPhrases.row.adding([
        .sleep: PhraseSet(
            phrases: ["mene nukkumaan", "mee nukkumaan", "käy nukkumaan", "rupea nukkumaan", "nuku",
                      "mene lepotilaan", "siirry lepotilaan", "mene unille"],
            around: ["ole hyvä", "nyt", "kiitos", "kiitti", "hyvää yötä", "ok", "okei", "hei", "no", "jo",
                     "sitten"]),
        .wakeUp: PhraseSet(phrases: ["herää", "herää jo", "herää nyt", "heräähän", "herää taas"]),
    ])
    private static let thai = ThaiPhrases.row.adding([
        .sleep: PhraseSet(
            phrases: ["ไปนอนได้แล้ว", "ไปนอนเถอะ", "ไปนอน", "เข้าโหมดสลีป", "พักได้แล้ว", "ไปพักได้แล้ว",
                      "หลับได้แล้ว", "เข้าสู่โหมดพัก"],
            around: ["ช่วย", "ตอนนี้", "โอเค", "งั้น", "นะ", "ครับ", "ค่ะ", "คะ", "จ้า", "จ้ะ", "เลย",
                     "ก่อน", "ขอบคุณ", "ราตรีสวัสดิ์", "ฝันดี"]),
        .wakeUp: PhraseSet(phrases: ["ตื่นได้แล้ว", "ตื่นสิ", "ตื่นเถอะ", "ตื่นขึ้นมา", "ตื่น"]),
    ])
    private static let indonesian = IndonesianPhrases.row.adding([
        .sleep: PhraseSet(
            phrases: ["tidurlah", "tidur sana", "pergi tidur", "tidur dulu", "silakan tidur",
                      "kamu tidur saja", "istirahat dulu", "tidur lagi"],
            around: ["tolong", "sekarang", "oke", "ya", "dong", "deh", "aja", "saja", "terima kasih",
                     "makasih", "selamat malam", "selamat tidur", "sudah", "baik", "hei"]),
        .wakeUp: PhraseSet(phrases: ["bangun", "bangunlah", "ayo bangun", "bangun dong", "aktif lagi"]),
    ])
    private static let malay = MalayPhrases.row.adding([
        .sleep: PhraseSet(
            phrases: ["pergi tidur", "tidur", "tidurlah", "masuk mod tidur", "awak boleh tidur",
                      "tidur dulu", "pergi rehat", "rehatlah"],
            around: ["tolong", "sila", "sekarang", "dulu", "ya", "lah", "okey", "baik", "baiklah",
                     "terima kasih", "selamat malam", "awak boleh", "boleh"]),
        .wakeUp: PhraseSet(phrases: ["bangun", "bangunlah", "bangun semula", "aktif semula", "hidup semula"]),
    ])
    private static let korean = KoreanPhrases.row.adding([
        .sleep: PhraseSet(
            phrases: ["가서 자", "자러 가", "이제 자", "잠자", "잠들어", "가서 주무세요"],
            around: ["이제", "제발", "지금", "좀", "오케이", "고마워", "잘 자"]),
        .wakeUp: PhraseSet(phrases: ["일어나", "깨어나", "일어나세요"]),
    ])

    private static let japanese = JapanesePhrases.row.adding([
        .sleep: PhraseSet(
            phrases: ["寝て", "ねて", "寝なさい", "眠って", "おやすみして", "スリープして"],
            around: ["ください", "下さい", "もう", "今", "ねえ", "ね", "よ", "いいよ", "じゃあ", "オッケー", "ありがとう",
                     "おやすみ"]),
        .wakeUp: PhraseSet(phrases: ["起きて", "おきて", "目を覚まして"]),
    ])

    /// The Mandarin phrases for sleep and waking were heard here before Cantonese had a row, and stay.
    private static let cantonese = CantonesePhrases.row.adding([
        .sleep: PhraseSet(
            phrases: ["去瞓覺", "去瞓觉", "瞓覺", "瞓觉", "去瞓", "瞓啦", "休眠", "进入休眠", "進入休眠",
                      "去睡觉", "去睡覺", "睡觉", "睡覺", "去睡", "睡吧"],
            around: ["好嘅", "好的", "好了", "好", "而家", "现在", "現在", "唔該", "唔该", "请", "請", "你", "可以", "快", "快啲", "嗯",
                     "吧", "了", "啦", "喇", "先", "多謝", "多谢", "谢谢", "謝謝", "早唞", "晚安"]),
        .wakeUp: PhraseSet(phrases: ["醒啦", "醒喇", "醒返", "醒翻", "起身", "醒醒", "醒一醒", "醒来", "醒來", "醒过来", "醒過來",
                                     "快醒醒"]),
    ])

    private static let chinese = ChinesePhrases.row.adding([
        .sleep: PhraseSet(
            phrases: ["去睡觉", "去睡覺", "睡觉", "睡覺", "去睡", "睡吧", "休眠", "进入休眠", "進入休眠"],
            around: ["好的", "好了", "好", "现在", "現在", "请", "請", "你", "可以", "快", "嗯", "吧", "了", "啦",
                     "谢谢", "謝謝", "晚安"]),
        .cameraPrompt: PhraseSet(phrases: ["看看", "这是什么", "扫描", "识别", "读一下", "二维码"]),
        .wakeUp: PhraseSet(phrases: ["醒醒", "醒一醒", "醒来", "醒來", "醒过来", "醒過來", "快醒醒"]),
    ])
}
