import Foundation

/// Whether an utterance asks for quick help seeing: read this, describe this, what colour, which
/// banknote, find my keys, what is around me. The daily allowance never counts or refuses such a
/// turn, for anyone, with or without VoiceOver (Plan NH, owner 2026-12-26).
///
/// Decided before the turn is sent, like `FirstAidTurnRecognizer`, because at zero nothing may
/// reach a model to find out. When in doubt it says yes: a false match costs one free turn, a missed
/// one could refuse someone who can't see the thing they are asking about. A search or a reading of
/// messages is not quick help, so "help me find a hotel" and "read my email" are left out. Two more nets catch what the
/// phrases miss: `freeingTools` (the model used a seeing tool, in any language) and a short
/// follow-up window, both in `AllowanceService`.
///
/// A Live session is never quick help. It counts for as long as it is connected.
enum QuickHelpTurnRecognizer {

    /// A turn that ran one of these is quick help whatever it said, and is not counted.
    static let freeingTools: Set<String> = [
        "reading_assist", "navigation_assist", "identify_color", "identify_money",
        "identify_medication", "look_closely", "object_memory",
    ]

    /// How long after quick help a question about the same thing ("and the line under it?") is
    /// still part of it. A follow-up does not start another window.
    static let followUpWindow: TimeInterval = 45

    static func isQuickHelp(_ utterance: String) -> Bool {
        if ReadingRequestClassifier.isReadingRequest(utterance) { return true }
        let text = normalise(utterance)
        guard !text.isEmpty else { return false }
        if wholeRequests.contains(where: { text == $0 || text.hasSuffix(" " + $0) }) { return true }
        return phrases.values.contains { $0.contains { text.contains($0) } }
    }

    /// Requests that only mean this when nothing follows: "what's this", but not "what's this
    /// week's weather".
    static let wholeRequests: [String] = [
        "what is this", "what's this", "what is that", "what's that", "describe it",
        "qué es esto", "c'est quoi", "qu'est-ce que c'est", "cos'è questo", "che cos'è",
        "was ist das", "was ist dies", "was ist das denn", "was sind das", "lies das", "lies vor",
        "wat is dit", "wat is dat", "o que é isto", "o que é isso", "mi ez",
        "что это", "що це", "ما هذا", "یہ کیا ہے", "מה זה",
        "co to jest", "co to", "co to takiego", "co to jest takiego",
        "co je to", "co to je", "co je tohle", "co je toto",
        "यह क्या है", "ये क्या है", "वह क्या है", "वो क्या है",
        "he aha tēnei", "he aha tenei", "he aha tēnā", "he aha tena", "he aha tērā", "he aha tera",
    ]

    /// By language. The app's own languages.
    static let phrases: [String: [String]] = [
        "en": [
            "what do you see", "what can you see", "what am i looking at",
            "what am i holding", "in front of me", "describe this", "describe that", "describe what",
            "describe the room", "describe the scene", "describe the picture", "describe the photo",
            "describe my surroundings", "what's around me", "what is around me",
            "what colour", "what color", "which colour", "which color",
            "which banknote", "what banknote", "which note is", "what note is", "which bill is",
            "what bill is", "how much money is this", "which coin", "what coin",
            "find my", "where are my", "where is my", "where's my",
            "where is the door", "where's the door", "is there a step", "are there stairs",
            "is the light on", "are the lights on", "anything in my way", "is the way clear",
        ],
        "es": ["qué ves", "que ves", "delante de mí", "delante de mi", "enfrente de mí", "describe esto",
               "describe lo que", "alrededor de mí", "de qué color", "de que color", "qué color", "qué billete",
               "que billete", "dónde están mis", "donde estan mis", "dónde está mi", "donde esta mi",
               "encuentra mi"],
        "fr": ["que vois-tu", "qu'est-ce que tu vois", "devant moi", "décris ce", "décris-moi",
               "autour de moi", "quelle couleur", "de quelle couleur", "quel billet", "où sont mes",
               "où est mon", "où est ma", "trouve mes", "trouve mon", "trouve ma"],
        "it": ["cosa vedi", "che cosa vedi", "davanti a me", "descrivi questo", "descrivi quello",
               "intorno a me", "di che colore", "che colore", "che banconota", "quale banconota",
               "dove sono le mie", "dove sono i miei", "dov'è il mio", "dov'è la mia", "trova il mio",
               "trova le mie", "leggi questo", "leggimi questo", "cosa c'è scritto"],
        "de": ["was siehst du", "was kannst du sehen", "was kannst du erkennen", "was sehe ich", "was seh ich",
               "worauf schaue ich", "was halte ich", "was habe ich in der hand", "was hab ich in der hand",
               "was ist in meiner hand", "was habe ich hier", "was hab ich hier", "vor mir", "um mich herum",
               "um mich rum", "links von mir", "rechts von mir", "hinter mir", "beschreib das", "beschreibe das",
               "beschreib mir", "beschreibe mir", "beschreib was", "beschreibe was", "beschreib den raum",
               "beschreibe den raum", "beschreib das zimmer", "beschreibe das zimmer", "beschreib die umgebung",
               "beschreibe die umgebung", "beschreib meine umgebung", "beschreibe meine umgebung", "was ist das hier",
               "was ist das da", "was ist das für ein", "welche farbe", "was für eine farbe", "welcher schein",
               "welcher geldschein", "was für ein schein", "was für ein geldschein", "welche banknote",
               "was für eine banknote", "welche note ist das", "wie viel geld ist das", "wieviel geld ist das",
               "welche münze", "was für eine münze", "wo ist mein", "wo sind meine", "wo hab ich mein",
               "wo habe ich mein", "finde mein", "finde meine", "such mein", "hilf mir mein handy",
               "hilf mir meine schlüssel", "hilf mir meinen schlüssel", "find mein", "wo ist die tür",
               "wo ist die treppe", "wo ist der eingang", "wo ist der ausgang", "ist da eine stufe",
               "ist hier eine stufe", "kommt da eine stufe", "ist da eine treppe", "ist hier eine treppe",
               "gibt es hier eine treppe", "gibt es hier stufen", "sind da stufen", "sind hier stufen",
               "ist das licht an", "ist das licht aus", "brennt das licht", "brennt licht", "ist der weg frei",
               "steht mir was im weg", "steht mir etwas im weg", "ist etwas im weg", "ist was im weg", "lies das vor",
               "lies das mal vor", "lies das bitte vor", "lies mir das vor", "lies mir das mal vor",
               "lies mir das bitte vor", "lies das hier", "lies mir das hier", "lies das schild", "lies mir das schild",
               "lies das etikett", "lies mir das etikett", "kannst du das lesen", "kannst du das vorlesen",
               "kannst du mir das vorlesen", "was steht hier", "was steht da", "was steht dort", "was steht drauf",
               "was steht darauf", "was hier steht", "was da steht", "was drauf steht", "was draufsteht",
               "was steht auf dem schild", "was steht auf dem etikett", "was steht auf der packung",
               "was steht auf der dose", "was steht auf diesem", "was steht auf dieser"],
        "nl": ["wat zie je", "voor me staat", "voor me ligt", "recht voor me", "beschrijf dit", "beschrijf wat", "om me heen",
               "om mij heen", "welke kleur", "welk biljet", "welk briefje", "waar zijn mijn", "waar is mijn",
               "vind mijn", "zoek mijn"],
        "pt": ["o que você vê", "o que voce ve", "o que estás a ver", "na minha frente", "à minha frente",
               "descreva isso", "descreva isto", "descreva o que", "ao meu redor", "que cor", "qual é a cor",
               "que nota é", "qual nota", "onde estão meus", "onde estão minhas", "onde está meu",
               "onde está minha", "encontre meu", "encontre minha", "leia isso", "leia isto",
               "o que está escrito"],
        "hu": ["mit látsz", "mi van előttem", "előttem", "írd le", "körülöttem", "milyen színű", "melyik bankjegy",
               "milyen bankjegy", "hol van a kulcsom", "hol vannak a kulcsaim", "hol van a telefonom", "olvasd fel ezt", "ezt olvasd fel",
               "mi van ráírva"],
        "ru": ["что ты видишь", "передо мной", "опиши это", "опиши что", "опиши комнату", "вокруг меня", "какого цвета", "какой цвет",
               "какая купюра", "какая это купюра", "где мои", "где мой", "где моя", "найди мои", "найди мой",
               "найди мою", "прочитай это", "прочти это", "прочитай вслух", "что здесь написано", "что тут написано"],
        "uk": ["що ти бачиш", "переді мною", "опиши це", "опиши що", "опиши кімнату", "навколо мене", "якого кольору", "який колір",
               "яка купюра", "яка це купюра", "де мої", "де мій", "де моя", "знайди мої", "знайди мій",
               "знайди мою", "прочитай це", "прочитай вголос", "що тут написано"],
        "pl": ["co widzisz", "co tu widzisz", "co tam widzisz", "na co patrzę", "co trzymam", "co mam w ręce",
               "co mam w ręku", "co mam w dłoni", "co mam przed sobą", "przede mną", "opisz to", "opisz mi to",
               "opisz ten", "opisz tę", "opisz tą", "opisz co", "opisz mi co", "opisz pokój", "opisz mi pokój",
               "opisz pomieszczenie", "opisz mi pomieszczenie", "opisz otoczenie", "opisz mi otoczenie", "wokół mnie",
               "dookoła mnie", "jakiego koloru", "jakiego to koloru", "jakiego to jest koloru", "jaki kolor ma",
               "jaki kolor mają", "jaki to kolor", "jaki to jest kolor", "jaki to banknot", "jaki to jest banknot",
               "który to banknot", "co to za banknot", "jaki to nominał", "ile to pieniędzy", "jaka to moneta",
               "jaka to jest moneta", "co to za moneta", "gdzie jest mój", "gdzie jest moja", "gdzie jest moje",
               "gdzie są moje", "gdzie mam klucze", "gdzie mam telefon", "gdzie mam okulary", "gdzie moje klucze",
               "gdzie mój telefon", "gdzie moje okulary", "znajdź mój telefon", "znajdź moje klucze",
               "znajdź moje okulary", "znajdź moją laskę", "znajdź mi klucze", "znajdź klucze",
               "pomóż mi znaleźć klucze", "gdzie są drzwi", "gdzie są schody", "czy są tu schody", "czy tu są schody",
               "czy jest tu stopień", "czy światło jest włączone", "czy świeci się światło", "czy światło się świeci",
               "czy droga jest wolna", "czy coś stoi mi na drodze", "przeczytaj to", "przeczytaj mi to",
               "przeczytaj ten", "przeczytaj mi ten", "przeczytaj tę etykietę", "przeczytaj mi tę etykietę",
               "przeczytaj etykietę", "przeczytaj napis", "przeczytaj mi napis", "odczytaj to", "odczytaj mi to",
               "co jest napisane", "co tu jest napisane", "co tutaj jest napisane", "co tam jest napisane",
               "co jest tu napisane", "co jest tam napisane", "co tu pisze", "co tutaj pisze", "co tam pisze"],
        "cs": ["co vidíš", "co vidíte", "přede mnou", "popiš tohle", "popiš toto", "popiš mi to", "popiš co", "popiš mi co",
               "popiš místnost", "popiš okolí", "je kolem mě", "je okolo mě", "jakou barvu", "má barvu", "jaká barva", "jaké barvy",
               "jaká je to barva", "jaká bankovka", "která bankovka", "jaká je to bankovka", "za bankovku", "kde je můj",
               "kde je moje", "kde jsou moje", "kde jsou mé", "kde mám klíče", "kde mám telefon", "kde mám brýle",
               "najdi můj", "najdi moje", "najdi mé", "najdi mi klíče", "přečti tohle", "přečti toto", "přečti to",
               "přečti mi tohle", "přečti mi toto", "přečti mi to", "co je tu napsan", "co je tu napsán",
               "co je tady napsan", "co je tady napsán", "co je tam napsan", "co je tam napsán", "co se tu píše",
               "co se tady píše", "co se tam píše"],
        "ar": ["ماذا ترى", "أمامي", "صف لي", "صف هذا", "من حولي", "ما لون", "أي لون", "أي ورقة نقدية",
               "ما فئة", "أين مفاتيحي", "أين هاتفي", "ابحث عن مفاتيحي", "اقرأ هذا", "اقرأ لي هذا", "ماذا مكتوب"],
        "ur": ["کیا دیکھ", "میرے سامنے", "اسے بیان", "میرے ارد گرد", "کون سا رنگ", "کس رنگ",
               "کون سا نوٹ", "میری چابیاں کہاں", "میرا فون کہاں", "یہ پڑھ", "پڑھ کر سنا",
               "کیا لکھا"],
        // Both spellings of the nasal sign: कहाँ and कहां.
        "hi": ["क्या देख रहे", "क्या देख रही", "क्या दिख रहा", "क्या दिखाई दे रहा", "क्या दिखता है", "मेरे सामने", "मेरे आसपास",
               "मेरे आस पास", "मेरे चारों ओर", "इसका वर्णन", "कमरे का वर्णन", "किस रंग", "कौन सा रंग", "कौनसा रंग", "क्या रंग",
               "रंग क्या है", "कौन सा नोट", "कौनसा नोट", "कितने का नोट", "कितने रुपये का नोट", "चाबी कहाँ", "चाबी कहां",
               "चाबियाँ कहाँ", "चाबियां कहां", "मेरा फ़ोन कहाँ", "मेरा फोन कहाँ", "मेरा फोन कहां", "मेरा चश्मा कहाँ",
               "मेरा चश्मा कहां", "चाबी ढूँढ", "चाबी ढूंढ", "चाबी ढूँढो", "चाबी ढूंढो", "चाबियाँ ढूँढो", "चाबियां ढूंढो",
               "इसे पढ़ो", "इसे पढ़ें", "इसे पढ़िए", "यह पढ़ो", "ये पढ़ो", "यह पढ़ें", "इसे पढ़कर", "यह पढ़कर", "ये पढ़कर", "क्या लिखा"],
        "he": ["מה אתה רואה", "מה את רואה", "לפניי", "מולי", "תאר לי", "תאר את", "תארי", "מסביבי", "סביבי",
               "איזה צבע", "באיזה צבע", "איזה שטר", "איפה המפתחות", "איפה הטלפון", "תקרא לי את זה",
               "תקריא את זה", "הקרא את זה", "מה כתוב"],
        // With and without macrons, which a recogniser may leave out.
        "mi": ["he aha tāu e kite", "he aha tau e kite", "he aha ō kite", "he aha o kite", "kei mua i a au",
               "kei mua i ahau", "kei aku ringa", "whakaahuatia mai tēnei", "whakaahuatia mai tenei",
               "whakaahuatia tēnei", "whakaahuatia tenei", "whakaahuatia te rūma", "whakaahuatia te ruma",
               "kei ōku taha", "kei oku taha", "e karapoti ana i a au", "he aha te tae", "he aha te kara",
               "ko tēhea moni pepa", "ko tehea moni pepa", "he aha tēnei moni", "he aha tenei moni",
               "kei hea aku", "kei hea taku", "kei hea tōku", "kei hea toku", "kimihia aku", "kimihia taku",
               "kei hea te tatau", "he arapiki kei", "kei te kā te raiti", "kei te ka te raiti",
               "kei te kā te rama", "kei te ka te rama", "pānuitia mai tēnei", "panuitia mai tenei",
               "pānuitia tēnei", "panuitia tenei", "pānuihia mai tēnei", "panuihia mai tenei", "pānuihia tēnei",
               "panuihia tenei", "he aha ngā kupu kei", "he aha nga kupu kei", "he aha te tuhinga kei"],
        "ja": ["何が見え", "目の前", "周りを説明して", "様子を説明して", "周りに何", "何色", "どのお札", "いくらのお札", "何円札",
               "私の鍵", "鍵はどこ", "鍵を探して", "これを読んで", "これ読んで", "ここを読んで", "これを読み上げて", "何て書いて", "なんて書いて", "これは何", "これ何"],
        "ko": ["뭐가 보", "무엇이 보", "내 앞에", "앞에 뭐", "주변을 설명해", "이걸 설명해", "주변에 뭐", "무슨 색", "어떤 색", "얼마짜리 지폐",
               "무슨 지폐", "내 열쇠", "열쇠 찾아", "이거 읽어", "이걸 읽어", "이것 좀 읽어", "뭐라고 써", "뭐라고 쓰여", "이게 뭐"],
        "zh": ["你看到", "你看見", "你看见", "我面前", "我前面", "描述一下", "描述这", "描述這", "我周围", "我周圍", "什么颜色", "什麼顏色",
               "多少钱的钞票", "多少錢的鈔票", "哪张钞票", "哪張鈔票", "我的钥匙", "我的鑰匙", "帮我找钥匙", "幫我找鑰匙",
               "读一下这", "讀一下這", "念一下这", "唸一下這", "写着什么", "寫著什麼", "写的什么",
               "寫的什麼", "这是什么", "這是什麼"],
    ]

    /// Lower case, straight apostrophes, no closing or Spanish opening punctuation, single spaces.
    private static func normalise(_ text: String) -> String {
        text.lowercased()
            .replacingOccurrences(of: "\u{2019}", with: "'")
            .components(separatedBy: CharacterSet(charactersIn: "?!.,¿¡؟،।。？！、，\""))
            .joined(separator: " ")
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }
}
