import Foundation

/// What the wearer can say to the app itself, in each language, keyed by the recogniser's language,
/// not the app's. Pure.
///
/// Adding a language is adding a row, or a group to the row it has. English is accepted beside every
/// other language, each phrase under its own language's rules, so a row never changes what the
/// English phrases match. A language with no row for a group hears the English phrases alone.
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

        /// A finished turn that tells the assistant to stop.
        static let stop = Group(name: "stop", tier: .everyday)
        /// Stop, while the assistant is speaking. Narrower than `stop`, because it is looked for
        /// anywhere in what was heard: "quiet" there would cut the assistant off mid-answer.
        static let interrupt = Group(name: "interrupt", tier: .everyday)
        static let goodbye = Group(name: "goodbye", tier: .everyday)
        static let photo = Group(name: "photo", tier: .everyday)
        /// The whole command, once the words around it and the assistant's name are taken off.
        static let sleep = Group(name: "sleep", tier: .everyday)
        /// What must follow the wake phrase while asleep. The first is the one shown and spoken to
        /// the wearer. It is what they tell the assistant to do, never "wake me": "wake me up at
        /// seven" is a request for an alarm, so 叫醒我, "despiértame" and "разбуди меня" stay out.
        static let wakeUp = Group(name: "wake-up", tier: .everyday)
    }

    /// One language's phrases for one group, and the rules that tell the command from a sentence.
    struct PhraseSet: Equatable, Sendable {
        let phrases: [String]
        /// Words allowed around the command: on either side of `sleep`, after a `goodbye`, where
        /// "that's all, thanks for the help" is still a farewell. The other groups allow any.
        var around: [String] = []
        /// Words a recogniser runs onto the end of a one-word stop phrase.
        var joinedEndings: Set<String> = []
        /// Thanks that count as the command when the assistant's name follows.
        var thanks: [String] = []
        /// Phrases here that are also ordinary words, and so are no command once one of
        /// `questionWords` comes before them: "how far do I have to go".
        var ambiguous: Set<String> = []
        var questionWords: [String] = []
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
        let groups: [Group: PhraseSet]
    }

    /// A group as one language says it, with the rules of that language.
    struct Heard: Equatable, Sendable {
        let language: String
        let set: PhraseSet
        let questionLeadIns: [String]
        let isUnspaced: Bool
    }

    let rows: [String: Row]

    // MARK: - Reading it

    /// "zh" for "zh-Hant-TW", "yue-HK" and "zh_CN" alike: the Chinese row holds both scripts.
    static func languageCode(_ identifier: String) -> String {
        let code = String(identifier.prefix { $0 != "-" && $0 != "_" }).lowercased()
        return ["yue", "cmn", "wuu"].contains(code) ? "zh" : code
    }

    /// The group in this language alone, or nil when there is no row for it or it is waiting for a
    /// native read.
    func own(_ group: Group, language identifier: String) -> Heard? {
        let code = Self.languageCode(identifier)
        guard let row = rows[code], let set = row.groups[group] else { return nil }
        if group.tier == .consent, code != "en", row.nativeReadOn == nil { return nil }
        return Heard(language: code, set: set, questionLeadIns: row.questionLeadIns,
                     isUnspaced: row.isUnspaced)
    }

    /// Everything that counts as the command for a recogniser of this language: its own phrases,
    /// then the English ones.
    func heard(_ group: Group, language identifier: String) -> [Heard] {
        let code = Self.languageCode(identifier)
        let codes = code == "en" ? ["en"] : [code, "en"]
        return codes.compactMap { own(group, language: $0) }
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
        "hu": hungarian,
        "ru": russian,
        "uk": ukrainian,
        "ar": arabic,
        "ur": urdu,
        "ko": korean,
        "ja": japanese,
        "zh": chinese,
    ])

    private static let english = Row(
        questionLeadIns: [
            "how do i", "how do you", "how does", "how can i", "how would i", "how do we",
            "how to", "what happens if", "what happens when", "what does", "why does", "why do",
            "is it possible to", "do you know how to", "what's the best way to",
            "what is the best way to", "how did you", "how does it",
        ],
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
                          "capture photo", "snap a photo", "snap a picture", "take a snap"]),
            .sleep: PhraseSet(
                phrases: ["go to sleep", "go back to sleep"],
                around: ["okay", "ok", "now", "please", "hey", "hi", "then", "alright", "all right",
                         "thanks", "thank you", "good night", "goodnight", "goodbye", "bye",
                         "that's all"]),
            .wakeUp: PhraseSet(phrases: ["wake up", "wakeup"]),
        ])

    private static let spanish = Row(groups: [
        .sleep: PhraseSet(
            phrases: ["vete a dormir", "ve a dormir", "ve a dormirte", "duérmete",
                      "anda a dormir"],
            around: ["por favor", "ahora", "ya", "vale", "bueno", "oye", "gracias",
                     "buenas noches"]),
        .wakeUp: PhraseSet(phrases: ["despierta", "despiértate", "despertate"]),
    ])

    private static let french = Row(groups: [
        .sleep: PhraseSet(
            phrases: ["va dormir", "vas dormir", "va te coucher", "endors-toi", "rendors-toi"],
            around: ["s'il te plaît", "s'il vous plaît", "maintenant", "bon", "d'accord", "hé",
                     "merci", "bonne nuit"]),
        .wakeUp: PhraseSet(phrases: ["réveille-toi", "réveillez-vous"]),
    ])

    private static let italian = Row(groups: [
        .sleep: PhraseSet(
            phrases: ["vai a dormire", "va a dormire", "addormentati", "mettiti a dormire"],
            around: ["per favore", "adesso", "ora", "va bene", "ehi", "grazie", "buonanotte",
                     "buona notte"]),
        .wakeUp: PhraseSet(phrases: ["svegliati"]),
    ])

    private static let portuguese = Row(groups: [
        .sleep: PhraseSet(
            phrases: ["vai dormir", "vá dormir", "pode dormir", "durma"],
            around: ["por favor", "agora", "tá bom", "está bem", "ei", "oi", "obrigado",
                     "obrigada", "boa noite"]),
        .wakeUp: PhraseSet(phrases: ["acorda", "acorde"]),
    ])

    private static let dutch = Row(groups: [
        .sleep: PhraseSet(
            phrases: ["ga slapen", "ga maar slapen", "ga nu slapen", "ga weer slapen"],
            around: ["alsjeblieft", "alstublieft", "nu", "oké", "hé", "hoi", "dank je", "bedankt",
                     "welterusten"]),
        .wakeUp: PhraseSet(phrases: ["word wakker", "wakker worden"]),
    ])

    private static let german = Row(groups: [
        .sleep: PhraseSet(
            phrases: ["geh schlafen", "geh jetzt schlafen", "schlaf ein", "geh ins bett"],
            around: ["bitte", "jetzt", "gut", "nun", "danke", "gute nacht", "hallo"]),
        .wakeUp: PhraseSet(phrases: ["wach auf", "aufwachen"]),
    ])

    private static let polish = Row(groups: [
        .sleep: PhraseSet(
            phrases: ["idź spać", "zaśnij"],
            around: ["proszę", "teraz", "dobrze", "dobra", "hej", "dziękuję", "dobranoc"]),
        .wakeUp: PhraseSet(phrases: ["obudź się", "wstawaj"]),
    ])

    private static let hungarian = Row(groups: [
        .sleep: PhraseSet(
            phrases: ["menj aludni", "aludj el", "aludj", "feküdj le aludni"],
            around: ["kérlek", "most", "oké", "jó", "hé", "köszönöm", "jó éjszakát"]),
        .wakeUp: PhraseSet(phrases: ["ébredj fel", "ébredj", "kelj fel"]),
    ])

    private static let russian = Row(groups: [
        .sleep: PhraseSet(
            phrases: ["иди спать", "ложись спать", "засыпай", "усни"],
            around: ["пожалуйста", "теперь", "сейчас", "ладно", "хорошо", "ок", "окей", "эй",
                     "спасибо", "спокойной ночи"]),
        .wakeUp: PhraseSet(phrases: ["проснись", "просыпайся"]),
    ])

    private static let ukrainian = Row(groups: [
        .sleep: PhraseSet(
            phrases: ["йди спати", "іди спати", "лягай спати", "засинай", "засни"],
            around: ["будь ласка", "зараз", "тепер", "добре", "гаразд", "ок", "окей", "гей",
                     "дякую", "на добраніч"]),
        .wakeUp: PhraseSet(phrases: ["прокинься", "прокидайся"]),
    ])

    private static let arabic = Row(groups: [
        .sleep: PhraseSet(
            phrases: ["اذهب للنوم", "اذهب إلى النوم", "اذهبي للنوم", "اذهبي إلى النوم", "روح نام"],
            around: ["من فضلك", "لو سمحت", "الآن", "حسنا", "طيب", "يا", "شكرا", "تصبح على خير"]),
        .wakeUp: PhraseSet(phrases: ["استيقظ", "استيقظي", "اصحى", "اصحي"]),
    ])

    private static let urdu = Row(groups: [
        .sleep: PhraseSet(
            phrases: ["سو جاؤ", "سو جائیں", "سو جاو"],
            around: ["براہ کرم", "مہربانی", "پلیز", "اب", "ٹھیک ہے", "اوکے", "شکریہ", "شب بخیر"]),
        .wakeUp: PhraseSet(phrases: ["جاگ جاؤ", "جاگو", "جاگ جائیں", "اٹھ جاؤ"]),
    ])

    private static let korean = Row(groups: [
        .sleep: PhraseSet(
            phrases: ["가서 자", "자러 가", "이제 자", "잠자", "잠들어", "가서 주무세요"],
            around: ["이제", "제발", "지금", "좀", "오케이", "고마워", "잘 자"]),
        .wakeUp: PhraseSet(phrases: ["일어나", "깨어나", "일어나세요"]),
    ])

    private static let japanese = Row(isUnspaced: true, groups: [
        .sleep: PhraseSet(
            phrases: ["寝て", "ねて", "寝なさい", "眠って", "おやすみして", "スリープして"],
            around: ["ください", "下さい", "もう", "今", "ねえ", "ね", "よ", "いいよ", "じゃあ", "オッケー", "ありがとう",
                     "おやすみ"]),
        .wakeUp: PhraseSet(phrases: ["起きて", "おきて", "目を覚まして"]),
    ])

    private static let chinese = Row(isUnspaced: true, groups: [
        .sleep: PhraseSet(
            phrases: ["去睡觉", "去睡覺", "睡觉", "睡覺", "去睡", "睡吧", "休眠", "进入休眠", "進入休眠"],
            around: ["好的", "好了", "好", "现在", "現在", "请", "請", "你", "可以", "快", "嗯", "吧", "了", "啦",
                     "谢谢", "謝謝", "晚安"]),
        .wakeUp: PhraseSet(phrases: ["醒醒", "醒一醒", "醒来", "醒來", "醒过来", "醒過來", "快醒醒"]),
    ])
}
