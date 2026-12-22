import Foundation

/// "Go to sleep" and "wake up" in each language the app is offered in (Plan ON), keyed by the
/// recogniser's language, not the app's. Pure.
///
/// English is accepted beside every other language. A language with no row here must never lock
/// anyone out: any wake phrase wakes the app there (`wakePhrases(forLanguage:)` is nil).
///
/// A wake phrase here is what the wearer tells the assistant to do, never "wake me": "wake me up
/// at seven" is a request for an alarm, so 叫醒我, "despiértame" and "разбуди меня" stay out.
enum AssistantSleepPhrases {

    struct PhraseSet: Equatable, Sendable {
        /// The whole command, once the polite words and the assistant's name are taken off.
        let sleep: [String]
        /// What must follow the wake phrase. The first is the one shown and spoken to the wearer.
        let wake: [String]
        /// Words allowed around the sleep command.
        let polite: [String]
        /// Whether the script puts no space between words, so phrases are compared by character.
        var unspaced = false
    }

    static let sets: [String: PhraseSet] = [
        "en": PhraseSet(
            sleep: ["go to sleep", "go back to sleep"],
            wake: ["wake up", "wakeup"],
            polite: ["okay", "ok", "now", "please", "hey", "hi", "then", "alright", "all right",
                     "thanks", "thank you", "good night", "goodnight", "goodbye", "bye",
                     "that's all"]),
        "es": PhraseSet(
            sleep: ["vete a dormir", "ve a dormir", "ve a dormirte", "duérmete", "anda a dormir"],
            wake: ["despierta", "despiértate", "despertate"],
            polite: ["por favor", "ahora", "ya", "vale", "bueno", "oye", "gracias", "buenas noches"]),
        "fr": PhraseSet(
            sleep: ["va dormir", "vas dormir", "va te coucher", "endors-toi", "rendors-toi"],
            wake: ["réveille-toi", "réveillez-vous"],
            polite: ["s'il te plaît", "s'il vous plaît", "maintenant", "bon", "d'accord", "hé",
                     "merci", "bonne nuit"]),
        "it": PhraseSet(
            sleep: ["vai a dormire", "va a dormire", "addormentati", "mettiti a dormire"],
            wake: ["svegliati"],
            polite: ["per favore", "adesso", "ora", "va bene", "ehi", "grazie", "buonanotte",
                     "buona notte"]),
        "pt": PhraseSet(
            sleep: ["vai dormir", "vá dormir", "pode dormir", "durma"],
            wake: ["acorda", "acorde"],
            polite: ["por favor", "agora", "tá bom", "está bem", "ei", "oi", "obrigado",
                     "obrigada", "boa noite"]),
        "nl": PhraseSet(
            sleep: ["ga slapen", "ga maar slapen", "ga nu slapen", "ga weer slapen"],
            wake: ["word wakker", "wakker worden"],
            polite: ["alsjeblieft", "alstublieft", "nu", "oké", "hé", "hoi", "dank je", "bedankt",
                     "welterusten"]),
        "de": PhraseSet(
            sleep: ["geh schlafen", "geh jetzt schlafen", "schlaf ein", "geh ins bett"],
            wake: ["wach auf", "aufwachen"],
            polite: ["bitte", "jetzt", "gut", "nun", "danke", "gute nacht", "hallo"]),
        "pl": PhraseSet(
            sleep: ["idź spać", "zaśnij"],
            wake: ["obudź się", "wstawaj"],
            polite: ["proszę", "teraz", "dobrze", "dobra", "hej", "dziękuję", "dobranoc"]),
        "hu": PhraseSet(
            sleep: ["menj aludni", "aludj el", "aludj", "feküdj le aludni"],
            wake: ["ébredj fel", "ébredj", "kelj fel"],
            polite: ["kérlek", "most", "oké", "jó", "hé", "köszönöm", "jó éjszakát"]),
        "ru": PhraseSet(
            sleep: ["иди спать", "ложись спать", "засыпай", "усни"],
            wake: ["проснись", "просыпайся"],
            polite: ["пожалуйста", "теперь", "сейчас", "ладно", "хорошо", "ок", "окей", "эй",
                     "спасибо", "спокойной ночи"]),
        "uk": PhraseSet(
            sleep: ["йди спати", "іди спати", "лягай спати", "засинай", "засни"],
            wake: ["прокинься", "прокидайся"],
            polite: ["будь ласка", "зараз", "тепер", "добре", "гаразд", "ок", "окей", "гей",
                     "дякую", "на добраніч"]),
        "ar": PhraseSet(
            sleep: ["اذهب للنوم", "اذهب إلى النوم", "اذهبي للنوم", "اذهبي إلى النوم", "روح نام"],
            wake: ["استيقظ", "استيقظي", "اصحى", "اصحي"],
            polite: ["من فضلك", "لو سمحت", "الآن", "حسنا", "طيب", "يا", "شكرا", "تصبح على خير"]),
        "ur": PhraseSet(
            sleep: ["سو جاؤ", "سو جائیں", "سو جاو"],
            wake: ["جاگ جاؤ", "جاگو", "جاگ جائیں", "اٹھ جاؤ"],
            polite: ["براہ کرم", "مہربانی", "پلیز", "اب", "ٹھیک ہے", "اوکے", "شکریہ", "شب بخیر"]),
        "ko": PhraseSet(
            sleep: ["가서 자", "자러 가", "이제 자", "잠자", "잠들어", "가서 주무세요"],
            wake: ["일어나", "깨어나", "일어나세요"],
            polite: ["이제", "제발", "지금", "좀", "오케이", "고마워", "잘 자"]),
        "ja": PhraseSet(
            sleep: ["寝て", "ねて", "寝なさい", "眠って", "おやすみして", "スリープして"],
            wake: ["起きて", "おきて", "目を覚まして"],
            polite: ["ください", "下さい", "もう", "今", "ねえ", "ね", "よ", "いいよ", "じゃあ",
                     "オッケー", "ありがとう", "おやすみ"],
            unspaced: true),
        "zh": PhraseSet(
            sleep: ["去睡觉", "去睡覺", "睡觉", "睡覺", "去睡", "睡吧", "休眠", "进入休眠", "進入休眠"],
            wake: ["醒醒", "醒一醒", "醒来", "醒來", "醒过来", "醒過來", "快醒醒"],
            polite: ["好的", "好了", "好", "现在", "現在", "请", "請", "你", "可以", "快", "嗯",
                     "吧", "了", "啦", "谢谢", "謝謝", "晚安"],
            unspaced: true),
    ]

    private static let everywherePolite = ["ok", "okay", "hey"]

    /// "zh" for "zh-Hant-TW", "yue-HK" and "zh_CN" alike: the table's Chinese row holds both scripts.
    static func languageCode(_ identifier: String) -> String {
        let code = String(identifier.prefix { $0 != "-" && $0 != "_" }).lowercased()
        return ["yue", "cmn", "wuu"].contains(code) ? "zh" : code
    }

    static func set(forLanguage identifier: String) -> PhraseSet? { sets[languageCode(identifier)] }

    /// What may follow the wake phrase in this language, the language's own first, or nil when the
    /// table has none and any wake phrase must be enough.
    static func wakePhrases(forLanguage identifier: String) -> [String]? {
        guard let own = set(forLanguage: identifier) else { return nil }
        let english = sets["en"]?.wake ?? []
        return own.wake + english.filter { !own.wake.contains($0) }
    }

    /// The words the wearer is told to say after the wake phrase, or nil when the wake phrase is
    /// enough on its own.
    static func spokenWakePhrase(forLanguage identifier: String) -> String? {
        set(forLanguage: identifier)?.wake.first
    }

    // MARK: - The command

    /// Whether the whole of `text` tells the assistant to go to sleep. Polite words and the
    /// assistant's names may sit on either side; anything else makes it ordinary speech.
    static func isSleepCommand(_ text: String, language: String, names: [String]) -> Bool {
        if languageCode(language) != "en", let own = set(forLanguage: language),
           isSleepCommand(text, set: own, names: names) { return true }
        guard let english = sets["en"] else { return false }
        return isSleepCommand(text, set: english, names: names)
    }

    private static func isSleepCommand(_ text: String, set: PhraseSet, names: [String]) -> Bool {
        let units = { (phrase: String) in self.units(phrase, unspaced: set.unspaced) }
        let commands = Set(set.sleep.map { units($0).joined() })
        let around = (set.polite + everywherePolite + names).map(units).filter { !$0.isEmpty }
        // A word can be polite and start a command too ("ね" and "ねて"), so every way of taking
        // the words off is tried, each remainder once.
        let said = units(text)
        var toTry = [0..<said.count]
        var tried: Set<Range<Int>> = []
        while let range = toTry.popLast() {
            guard !range.isEmpty, tried.insert(range).inserted else { continue }
            let rest = said[range]
            // Joined, because recognisers differ on spacing: "잠 자" and "잠자" are the same words.
            if commands.contains(rest.joined()) { return true }
            for words in around {
                if rest.starts(with: words) {
                    toTry.append((range.lowerBound + words.count)..<range.upperBound)
                }
                if rest.count >= words.count, rest.suffix(words.count).elementsEqual(words) {
                    toTry.append(range.lowerBound..<(range.upperBound - words.count))
                }
            }
        }
        return false
    }

    /// Words, or characters where words are not spaced, folded so case and accents don't matter.
    private static func units(_ text: String, unspaced: Bool) -> [String] {
        let tokens = foldedTokens(text)
        return unspaced ? tokens.joined().map(String.init) : tokens
    }

    static func foldedTokens(_ text: String) -> [String] {
        PhraseMatcher.tokenize(text.replacingOccurrences(of: "’", with: "'")).map(folded)
    }

    static func folded(_ token: String) -> String {
        token.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }
}
