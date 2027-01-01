// Written from docs/plans/OV-phrase-sheets by write-rows.py. Change the sheets, not this.

/// How each language answers an approval, by the phrase table's row (Plan OV). English is
/// `RemoteActionVoiceConsent`.
enum ApprovalAnswerPhrases {
    static let byLanguage: [String: ApprovalAnswers] = [
        "ar": arabic,
        "cs": czech,
        "da": danish,
        "de": german,
        "es": spanish,
        "fi": finnish,
        "fr": french,
        "he": hebrew,
        "hi": hindi,
        "hu": hungarian,
        "id": indonesian,
        "mi": maori,
        "ms": malay,
        "nb": norwegian,
        "sv": swedish,
        "th": thai,
        "it": italian,
        "ja": japanese,
        "ko": korean,
        "nl": dutch,
        "pl": polish,
        "pt": portuguese,
        "ru": russian,
        "uk": ukrainian,
        "ur": urdu,
        "yue": cantonese,
        "zh": chinese,
    ]

    private static let arabic = ApprovalAnswers(
        yes: [
            "نعم", "أيوه", "أيوا", "موافق", "موافقة", "أوافق", "حسنا", "تمام", "ماشي", "أكيد", "تفضل",
            "تفضلي", "اسمح", "اسمحي", "أكد",
        ],
        no: [
            "لا", "كلا", "غير موافق", "غير موافقة", "لا أوافق", "أرفض", "ارفض", "رفض", "إلغاء", "ألغ",
            "الغي", "الغيها", "توقف", "لا تفعل", "لا تفعلي", "لا تسمح", "لا تسمحي",
        ],
        always: [
            "دائما", "دايما", "اسمح دائما", "اسمحي دائما", "وافق دائما", "السماح دائما",
        ],
        afterYes: [
            "لا تسألني مرة أخرى", "لا تسأل مرة أخرى", "لا تسأليني مرة أخرى", "لا تسألني مرة ثانية",
        ],
        wholeHome: [
            "للبيت كله", "في البيت كله", "للمنزل كله", "في المنزل كله", "لكل البيت", "لكل المنزل",
            "في كل البيت", "في كل المنزل", "البيت كله", "المنزل كله",
        ],
        around: ["من فضلك", "لو سمحت", "لو سمحتي", "شكرا"])

    private static let czech = ApprovalAnswers(
        yes: [
            "ano", "jo", "jasně", "dobře", "souhlasím", "schvaluji", "schválit", "potvrzuji", "potvrdit",
            "povolit", "povol to", "udělej to", "pokračuj", "do toho",
        ],
        no: [
            "ne", "nikoli", "nikoliv", "nesouhlasím", "zamítám", "zamítnout", "zrušit", "zruš to",
            "nedělej to", "nepovolit", "nepovoluj", "nechci", "stop",
        ],
        always: [
            "vždy", "vždycky", "vždy povolit", "povolit vždy", "vždy povol", "vždycky povol",
        ],
        afterYes: ["už se neptej", "už se mě neptej", "příště se neptej"],
        wholeHome: [
            "pro celý dům", "v celém domě", "pro celou domácnost", "v celé domácnosti", "pro celý byt",
            "v celém bytě", "celý dům",
        ],
        around: ["prosím", "díky", "děkuji"])

    private static let danish = ApprovalAnswers(
        yes: [
            "ja", "jep", "jo", "ja tak", "jo tak", "godkend", "godkendt", "godkend det", "bekræft",
            "bekræftet", "tillad", "tillad det", "gør det", "bare gør det", "gør det bare", "kør",
            "kør bare", "kør på", "fortsæt", "okay", "det er fint", "det er i orden", "i orden",
            "helt fint", "det må du godt",
        ],
        no: [
            "nej", "nej da", "nej nej", "nix", "nej tak", "afvis", "afvist", "nægt", "annuller", "stop",
            "lad være", "gør det ikke", "du må ikke", "det må du ikke", "tillad ikke", "ikke tillad",
            "godkend ikke", "ikke godkendt", "helst ikke", "glem det", "afbryd",
        ],
        always: [
            "altid", "altid ja", "ja altid", "tillad altid", "altid tillad", "godkend altid",
            "altid godkend", "tillad det altid", "godkend det altid",
        ],
        afterYes: [
            "spørg ikke igen", "spørg mig ikke igen", "du skal ikke spørge igen",
            "du behøver ikke spørge igen",
        ],
        wholeHome: [
            "for hele huset", "i hele huset", "hele huset", "for hele hjemmet", "i hele hjemmet",
            "hele hjemmet", "for hele lejligheden", "i hele lejligheden", "alt derhjemme",
        ],
        around: ["tak", "venligst", "mange tak", "er du sød", "er du rar"])

    private static let german = ApprovalAnswers(
        yes: [
            "ja", "jawohl", "jo", "klar", "einverstanden", "in ordnung", "genehmigen", "genehmigt",
            "bestätigen", "bestätigt", "erlauben", "erlaubt", "mach das", "mach es", "nur zu",
        ],
        no: [
            "nein", "nee", "nö", "ablehnen", "abgelehnt", "abbrechen", "nicht erlauben",
            "nicht genehmigen", "mach das nicht", "mach es nicht", "nicht machen", "lass das", "lass es",
            "stopp",
        ],
        always: ["immer", "immer erlauben", "immer genehmigen", "erlaube das immer"],
        afterYes: [
            "frag nicht mehr", "frag mich nicht mehr", "frag nicht noch mal", "frag nicht nochmal",
            "nicht mehr fragen",
        ],
        wholeHome: [
            "für das ganze haus", "fürs ganze haus", "im ganzen haus", "das ganze haus",
            "für die ganze wohnung", "in der ganzen wohnung", "für das ganze zuhause",
            "für mein ganzes zuhause", "im ganzen zuhause",
        ],
        around: ["bitte", "danke"])

    private static let spanish = ApprovalAnswers(
        yes: [
            "sí", "si", "claro", "claro que sí", "de acuerdo", "vale", "dale", "adelante", "aprobar",
            "aprueba", "apruebo", "aprobado", "confirmar", "confirmo", "confirmado", "permitir",
            "permítelo", "hazlo",
        ],
        no: [
            "no", "para nada", "claro que no", "mejor no", "cancelar", "cancela", "cancélalo", "rechazar",
            "rechaza", "rechazo", "denegar", "no permitir", "no lo permitas", "no lo hagas", "detente",
        ],
        always: [
            "siempre", "permitir siempre", "siempre permitir", "permítelo siempre", "permite siempre",
        ],
        afterYes: [
            "no vuelvas a preguntar", "no me vuelvas a preguntar", "no preguntes más",
            "no me preguntes más",
        ],
        wholeHome: [
            "en toda la casa", "para toda la casa", "toda la casa", "en todo el hogar",
            "para todo el hogar", "todo el hogar",
        ],
        around: ["por favor", "porfa", "gracias"])

    private static let finnish = ApprovalAnswers(
        yes: [
            "kyllä", "joo", "juu", "jep", "hyväksyn", "hyväksy", "vahvistan", "vahvista", "salli",
            "sallin", "tee se", "anna mennä", "selvä", "jatka",
        ],
        no: [
            "ei", "en", "älä", "en hyväksy", "hylkää", "peruuta", "kumoa", "lopeta", "stop", "en salli",
            "älä salli", "älä tee sitä", "ei kiitos", "en halua",
        ],
        always: [
            "aina", "salli aina", "sallin aina", "hyväksy aina", "hyväksyn aina", "aina kyllä",
            "kyllä aina",
        ],
        afterYes: [
            "älä kysy enää", "älä kysy uudestaan", "älä kysy jatkossa", "älä enää kysy",
        ],
        wholeHome: [
            "koko kodissa", "koko kotiin", "koko talossa", "koko asunnossa", "koko koti", "koko talo",
            "koko taloudessa",
        ],
        around: ["kiitos", "kiitti", "ole hyvä", "se", "sen", "vain"])

    private static let french = ApprovalAnswers(
        yes: [
            "oui", "ouais", "d'accord", "bien sûr", "approuver", "approuvé", "j'approuve", "confirmer",
            "confirmé", "je confirme", "autoriser", "j'autorise", "vas y", "allez y", "fais le",
            "faites le",
        ],
        no: [
            "non", "bien sûr que non", "pas question", "refuser", "refusé", "je refuse", "annuler",
            "annule", "annulez", "ne pas autoriser", "ne fais pas ça", "ne le fais pas",
            "ne faites pas ça", "ne le faites pas", "arrête", "arrêtez",
        ],
        always: [
            "toujours", "toujours autoriser", "autoriser toujours", "toujours approuver",
        ],
        afterYes: [
            "ne demande plus", "ne me demande plus", "ne demandez plus", "ne me demandez plus",
        ],
        wholeHome: [
            "pour toute la maison", "dans toute la maison", "toute la maison", "pour tout le domicile",
            "dans tout le domicile",
        ],
        around: [
            "s'il te plaît", "s'il te plait", "s'il vous plaît", "s'il vous plait", "merci",
        ])

    private static let hebrew = ApprovalAnswers(
        yes: [
            "כן", "בטח", "בסדר", "מאשר", "מאשרת", "אני מאשר", "אני מאשרת", "אשר", "אשרי", "אישור", "מאושר",
            "קדימה", "תעשה את זה", "תעשי את זה",
        ],
        no: [
            "לא", "ממש לא", "לא מאשר", "לא מאשרת", "אל תאשר", "אל תאשרי", "בטל", "בטלי", "תבטל", "תבטלי",
            "ביטול", "אל תעשה את זה", "אל תעשי את זה", "עצור", "עצרי", "דחה",
        ],
        always: ["תמיד", "תמיד לאשר", "לאשר תמיד", "אשר תמיד", "אשרי תמיד", "תמיד לאפשר"],
        afterYes: ["אל תשאל שוב", "אל תשאלי שוב", "אל תשאל אותי שוב", "אל תשאלי אותי שוב"],
        wholeHome: ["לכל הבית", "בכל הבית", "כל הבית"],
        around: ["בבקשה", "תודה"])

    private static let hindi = ApprovalAnswers(
        yes: [
            "हाँ", "जी हाँ", "ठीक है", "मंज़ूर", "मंज़ूर है", "स्वीकार है", "अनुमति है", "अनुमति दें",
            "अनुमति दो", "कर दो", "कर दीजिए", "करो", "करें", "ज़रूर", "बिल्कुल", "मंज़ूरी दें",
        ],
        no: [
            "नहीं", "जी नहीं", "ना", "बिल्कुल नहीं", "मंज़ूर नहीं", "मंज़ूर नहीं है", "अनुमति नहीं है",
            "अनुमति मत दो", "अनुमति न दें", "मत करो", "मत करें", "मत कीजिए", "रद्द करो", "रद्द करें",
            "रहने दो", "रहने दीजिए", "रुको", "रुकिए", "अस्वीकार करें",
        ],
        always: ["हमेशा", "हमेशा अनुमति दें", "हमेशा अनुमति दो"],
        afterYes: [
            "दोबारा मत पूछो", "दोबारा मत पूछना", "दोबारा मत पूछिए", "दोबारा न पूछें", "फिर मत पूछना",
        ],
        wholeHome: ["पूरे घर के लिए", "पूरे घर में", "पूरे घर"],
        around: ["कृपया", "प्लीज़", "धन्यवाद", "शुक्रिया"])

    private static let hungarian = ApprovalAnswers(
        yes: [
            "igen", "persze", "rendben", "jó", "jóváhagyom", "jóváhagyás", "megerősítem", "engedélyezem",
            "engedélyezés", "csináld", "mehet", "jóváhagyni",
        ],
        no: [
            "nem", "ne", "mégse", "mégsem", "nem engedélyezem", "nem hagyom jóvá", "elutasítom",
            "elutasítás", "ne csináld", "ne engedélyezd", "állj", "megtagadás",
        ],
        always: [
            "mindig", "mindig engedélyezd", "engedélyezd mindig", "mindig engedélyezem",
            "mindig engedélyezés", "engedélyezés mindig",
        ],
        afterYes: ["ne kérdezd többet", "ne kérdezd újra", "ne kérdezz többet"],
        wholeHome: [
            "az egész házban", "az egész házra", "az egész otthonban", "az egész otthonra",
            "az egész lakásban", "az egész lakásra", "az egész ház",
        ],
        around: ["kérem", "kérlek", "köszönöm", "köszi"])

    private static let indonesian = ApprovalAnswers(
        yes: [
            "ya", "iya", "setuju", "saya setuju", "aku setuju", "setujui", "konfirmasi", "lanjutkan",
            "lakukan", "lakukan saja", "izinkan", "boleh", "silakan", "oke", "baik", "baiklah",
        ],
        no: [
            "tidak", "enggak", "nggak", "gak", "ga", "bukan", "jangan", "tidak boleh", "nggak boleh",
            "tidak usah", "nggak usah", "tidak jadi", "nggak jadi", "jangan dulu", "tidak setuju", "batal",
            "batalkan", "tolak", "jangan lakukan", "jangan izinkan", "berhenti", "stop",
        ],
        always: [
            "selalu", "selalu izinkan", "izinkan selalu", "selalu boleh", "selalu setujui",
            "setujui selalu", "ya selalu", "selalu ya",
        ],
        afterYes: [
            "jangan tanya lagi", "tidak usah tanya lagi", "nggak usah tanya lagi",
            "tidak perlu tanya lagi",
        ],
        wholeHome: [
            "untuk seluruh rumah", "di seluruh rumah", "seluruh rumah", "satu rumah", "untuk semua rumah",
            "untuk semua yang di rumah", "semua di rumah",
        ],
        around: ["tolong", "dong", "deh", "lah", "saja", "aja", "terima kasih", "makasih"])

    private static let maori = ApprovalAnswers(
        yes: [
            "āe", "ae", "whakaae", "whakaaetia", "whakaaetia tēnei", "whakaaetia tenei", "whakaaetia tēnā",
            "whakaaetia tena", "āe mārika", "ae marika", "kei te whakaae au", "kei te whakaae ahau",
            "e whakaae ana au", "e whakaae ana ahau", "whakaūngia", "whakaungia", "mahia", "mahia tēnā",
            "mahia tena", "haere tonu", "ka pai",
        ],
        no: [
            "kāo", "kao", "whakakāhore", "whakakahore", "whakakāhoretia", "whakakahoretia", "kāore",
            "kaore", "kāhore", "kahore", "kāre", "kare", "karekau", "horekau", "kaua", "kaua rawa",
            "kaua e mahia", "kaua e whakaaetia", "kāore au e whakaae", "kaore au e whakaae",
            "kāore au i te whakaae", "kaore au i te whakaae", "whakakorea", "waiho", "kāti", "kati",
        ],
        always: [
            "i ngā wā katoa", "i nga wa katoa", "whakaae i ngā wā katoa", "whakaae i nga wa katoa",
            "whakaaetia i ngā wā katoa", "whakaaetia i nga wa katoa", "me whakaae i ngā wā katoa",
            "me whakaae i nga wa katoa",
        ],
        afterYes: [
            "kaua e pātai anō", "kaua e patai ano", "kaua e pātai mai anō", "kaua e patai mai ano",
            "kaua anō e pātai mai", "kaua ano e patai mai",
        ],
        wholeHome: [
            "mō te kāinga katoa", "mo te kainga katoa", "te kāinga katoa", "te kainga katoa",
            "i te kāinga katoa", "i te kainga katoa", "mō te whare katoa", "mo te whare katoa",
            "te whare katoa", "i te whare katoa", "puta noa i te whare", "puta noa i te kāinga",
            "puta noa i te kainga",
        ],
        around: [
            "koa", "tēnā koa", "tena koa", "ngā mihi", "nga mihi", "kia ora", "e hoa", "rā", "ra",
        ])

    private static let malay = ApprovalAnswers(
        yes: [
            "ya", "ye", "yup", "baik", "baiklah", "boleh", "setuju", "saya setuju", "luluskan", "sahkan",
            "benarkan", "teruskan", "buat", "buat saja", "buat je", "silakan", "teruskan saja",
        ],
        no: [
            "tidak", "tak", "tak nak", "tidak mahu", "tak mahu", "jangan", "tolak", "batal", "batalkan",
            "tak boleh", "tidak boleh", "tak setuju", "tidak setuju", "jangan buat", "tak payah",
            "berhenti", "jangan benarkan", "tidak dibenarkan",
        ],
        always: [
            "sentiasa", "sentiasa benarkan", "benarkan sentiasa", "sentiasa boleh", "sentiasa luluskan",
            "selalu benarkan", "benarkan selalu", "sentiasa dibenarkan",
        ],
        afterYes: [
            "jangan tanya lagi", "tak payah tanya lagi", "tak perlu tanya lagi", "lepas ni jangan tanya",
        ],
        wholeHome: [
            "untuk seluruh rumah", "di seluruh rumah", "seluruh rumah", "untuk satu rumah", "seisi rumah",
        ],
        around: ["tolong", "sila", "terima kasih", "lah"])

    private static let norwegian = ApprovalAnswers(
        yes: [
            "ja", "jada", "ja da", "javisst", "jepp", "japp", "godkjenn", "godkjent", "bekreft",
            "bekreftet", "tillat", "gjør det", "kjør på", "sett i gang", "greit",
        ],
        no: [
            "nei", "neida", "nei da", "niks", "avslå", "avvis", "ikke tillat", "ikke godkjenn",
            "ikke bekreft", "ikke gjør det", "avbryt", "stopp",
        ],
        always: [
            "alltid", "alltid ja", "alltid tillat", "tillat alltid", "tillat det alltid",
            "alltid tillat det", "alltid godkjenn", "godkjenn alltid", "godkjenn det alltid",
        ],
        afterYes: [
            "ikke spør igjen", "ikke spør meg igjen", "du trenger ikke spørre igjen",
            "ikke spør neste gang",
        ],
        wholeHome: [
            "for hele huset", "i hele huset", "hele huset", "for hele hjemmet", "i hele hjemmet",
            "hele hjemmet", "for hele boligen", "for hele leiligheten", "alt i huset", "alt hjemme",
        ],
        around: ["takk", "vennligst", "vær så snill", "det", "den", "da"])

    private static let swedish = ApprovalAnswers(
        yes: [
            "ja", "japp", "jadå", "javisst", "ja tack", "ja gärna", "absolut", "visst", "godkänn",
            "godkänner", "godkänt", "bekräfta", "bekräftar", "tillåt", "gör det", "kör", "kör på",
            "fortsätt", "det går bra",
        ],
        no: [
            "nej", "nä", "näe", "nix", "nej tack", "neka", "nekas", "avböj", "avslå", "avbryt",
            "gör inte det", "gör det inte", "inte", "tillåt inte", "godkänn inte", "godkänner inte",
            "stopp", "sluta", "låt bli", "aldrig", "absolut inte", "helst inte",
        ],
        always: [
            "alltid", "tillåt alltid", "alltid tillåt", "ja alltid", "alltid ja", "godkänn alltid",
            "alltid godkänn", "det får du alltid",
        ],
        afterYes: [
            "fråga inte igen", "fråga mig inte igen", "du behöver inte fråga igen",
            "fråga inte nästa gång",
        ],
        wholeHome: [
            "för hela hemmet", "i hela hemmet", "för hela huset", "i hela huset", "för hela lägenheten",
            "hela hemmet", "hela huset",
        ],
        around: ["tack", "snälla", "du", "är du snäll"])

    private static let thai = ApprovalAnswers(
        yes: [
            "ใช่", "ใช่แล้ว", "อนุมัติ", "ยืนยัน", "อนุญาต", "ตกลง", "โอเค", "ได้เลย", "ได้ครับ", "ได้ค่ะ",
            "เอาเลย", "ทำเลย", "จัดการเลย", "ดำเนินการ", "ดำเนินการต่อ",
        ],
        no: [
            "ไม่", "ไม่ใช่", "ไม่อนุมัติ", "ไม่อนุญาต", "ไม่ยืนยัน", "ไม่ตกลง", "ปฏิเสธ", "ยกเลิก", "อย่า",
            "อย่าทำ", "ไม่ต้อง", "ไม่เอา", "ไม่ได้", "ไม่โอเค", "หยุด", "ห้าม",
        ],
        always: [
            "เสมอ", "ตลอด", "อนุญาตเสมอ", "อนุญาตตลอด", "อนุญาตตลอดไป", "อนุมัติเสมอ", "อนุมัติตลอด",
            "ใช่เสมอ", "ได้ตลอด", "ได้เสมอ",
        ],
        afterYes: [
            "ไม่ต้องถามอีก", "ไม่ต้องถามอีกแล้ว", "ไม่ต้องถามแล้ว", "คราวหน้าไม่ต้องถาม",
            "ครั้งต่อไปไม่ต้องถาม",
        ],
        wholeHome: [
            "ทั้งบ้าน", "บ้านทั้งหลัง", "ทั้งบ้านเลย", "ทุกอย่างในบ้าน", "ของทุกอย่างในบ้าน",
        ],
        around: ["ครับ", "ค่ะ", "คะ", "ครับผม", "นะ", "เลย", "จ้ะ", "จ้า", "ขอบคุณ"],
        isUnspaced: true)

    private static let italian = ApprovalAnswers(
        yes: [
            "sì", "si", "certo", "va bene", "d'accordo", "approva", "approvo", "approvato", "conferma",
            "confermo", "confermato", "consenti", "autorizza", "fallo", "procedi", "vai avanti",
            "approvare",
        ],
        no: [
            "no", "certo che no", "assolutamente no", "annulla", "rifiuta", "rifiuto", "nega",
            "non consentire", "non farlo", "lascia stare", "lascia perdere", "fermati", "negare",
        ],
        always: [
            "sempre", "consenti sempre", "sempre consentire", "autorizza sempre", "approva sempre",
        ],
        afterYes: ["non chiedere più", "non chiedermelo più", "non chiedermi più"],
        wholeHome: [
            "per tutta la casa", "in tutta la casa", "tutta la casa", "per l'intera casa", "in tutta casa",
        ],
        around: ["per favore", "per piacere", "grazie"])

    private static let japanese = ApprovalAnswers(
        yes: [
            "はい", "承認", "承認する", "承認します", "承認して", "許可", "許可する", "許可します", "許可して", "お願いします", "どうぞ", "オーケー",
            "了解", "実行して",
        ],
        no: [
            "いいえ", "いや", "ううん", "だめ", "ダメ", "駄目", "拒否", "拒否する", "拒否します", "許可しない", "許可しません", "承認しない",
            "承認しません", "やめて", "やめる", "しないで", "キャンセル", "キャンセルして", "中止", "結構です",
        ],
        always: ["いつも", "常に", "いつも許可", "いつも許可する", "いつも許可して", "常に許可", "常に許可する", "常に許可して"],
        afterYes: ["もう聞かないで", "今後は聞かないで", "次から聞かないで", "次からは聞かないで", "二度と聞かないで"],
        wholeHome: ["家全体", "家全体で", "家全体に", "家中", "家じゅう", "家の中全部"],
        around: ["ください", "ありがとう"],
        isUnspaced: true)

    private static let korean = ApprovalAnswers(
        yes: [
            "네", "예", "응", "그래", "그래요", "좋아", "좋아요", "승인", "승인해", "승인해 줘", "승인해줘", "승인할게요", "허용", "허용해",
            "허용해 줘", "허용해줘", "확인", "진행해", "진행해 줘", "진행해줘", "승인하다",
        ],
        no: [
            "아니", "아니요", "아니오", "아뇨", "안 돼", "안돼", "안 돼요", "안돼요", "거부", "거부해", "취소", "취소해", "취소해 줘",
            "취소해줘", "허용하지 마", "허용하지 마세요", "하지 마", "하지마", "하지 마세요", "하지마세요", "됐어", "됐어요", "그만",
        ],
        always: ["항상", "언제나", "항상 허용", "항상 허용해", "항상 허용해 줘", "항상 허용해줘", "항상 승인", "항상 승인해"],
        afterYes: ["다시 묻지 마", "다시 묻지 마세요", "더 이상 묻지 마", "더 이상 묻지 마세요"],
        wholeHome: ["집 전체", "집 전체에", "집 전체에서", "집 전체에 대해", "집안 전체", "집안 전체에", "온 집안", "온 집안에"],
        around: ["고마워", "고마워요", "감사합니다", "고맙습니다", "부탁해", "부탁해요"])

    private static let dutch = ApprovalAnswers(
        yes: [
            "ja", "jep", "goed", "is goed", "prima", "akkoord", "oké", "goedkeuren", "goedgekeurd",
            "bevestigen", "bevestigd", "toestaan", "sta toe", "doe maar", "doe het", "ga je gang",
            "ga door",
        ],
        no: [
            "nee", "neen", "nee hoor", "weiger", "weigeren", "geweigerd", "afwijzen", "niet goed",
            "niet toestaan", "annuleer", "annuleren", "niet doen", "doe het niet", "doe maar niet",
            "laat maar", "ontkennen",
        ],
        always: [
            "altijd", "altijd toestaan", "altijd goedkeuren", "sta altijd toe", "sta het altijd toe",
            "sta dit altijd toe",
        ],
        afterYes: [
            "vraag het niet meer", "vraag het niet opnieuw", "vraag niet meer", "niet meer vragen",
        ],
        wholeHome: [
            "voor het hele huis", "in het hele huis", "het hele huis", "voor heel het huis",
            "in heel het huis", "heel het huis",
        ],
        around: ["alsjeblieft", "alstublieft", "graag", "dank je", "dankjewel", "bedankt"])

    private static let polish = ApprovalAnswers(
        yes: [
            "tak", "zgoda", "zgadzam się", "dobrze", "jasne", "pewnie", "zatwierdź", "zatwierdzam",
            "potwierdź", "potwierdzam", "zezwól", "zezwalam", "pozwalam", "zrób to", "śmiało",
        ],
        no: [
            "nie", "nie zgadzam się", "odmów", "odmawiam", "odrzuć", "odrzucam", "anuluj", "nie zezwalaj",
            "nie zezwalam", "nie pozwalam", "nie rób tego", "przestań",
        ],
        always: [
            "zawsze", "zawsze zezwalaj", "zezwalaj zawsze", "zawsze pozwalaj", "pozwalaj zawsze",
        ],
        afterYes: ["nie pytaj więcej", "nie pytaj mnie więcej", "nie pytaj ponownie"],
        wholeHome: [
            "dla całego domu", "w całym domu", "cały dom", "dla całego mieszkania", "w całym mieszkaniu",
        ],
        around: ["proszę", "dzięki", "dziękuję"])

    private static let portuguese = ApprovalAnswers(
        yes: [
            "sim", "claro", "claro que sim", "está bem", "tá bom", "tudo bem", "pode", "pode fazer",
            "aprovar", "aprova", "aprovo", "aprovado", "confirmar", "confirmo", "confirmado", "permitir",
            "permita", "faça isso", "faz isso", "vá em frente",
        ],
        no: [
            "não", "claro que não", "de jeito nenhum", "melhor não", "não pode", "cancelar", "cancela",
            "cancele", "negar", "recusar", "recuso", "não permitir", "não permita", "não faça isso",
            "não faz isso", "deixa pra lá", "pare",
        ],
        always: [
            "sempre", "sempre permitir", "permitir sempre", "permita sempre", "sempre permita",
        ],
        afterYes: [
            "não pergunte mais", "não me pergunte mais", "não pergunte de novo", "não perguntes mais",
            "não me perguntes mais",
        ],
        wholeHome: [
            "na casa toda", "para a casa toda", "pra casa toda", "a casa toda", "em toda a casa",
            "para toda a casa", "toda a casa", "na casa inteira", "para a casa inteira",
        ],
        around: ["por favor", "obrigado", "obrigada"])

    private static let russian = ApprovalAnswers(
        yes: [
            "да", "ага", "конечно", "хорошо", "ладно", "согласен", "согласна", "разрешаю", "разрешить",
            "разреши", "подтверждаю", "подтвердить", "одобряю", "одобрить", "давай", "сделай это",
        ],
        no: [
            "нет", "конечно нет", "не надо", "не нужно", "не согласен", "не согласна", "не разрешаю",
            "не разрешай", "не делай", "не делай этого", "отмена", "отмени", "отменить", "отклонить",
            "отклоняю", "запретить", "нельзя", "стоп",
        ],
        always: [
            "всегда", "всегда разрешать", "разрешать всегда", "всегда разрешай", "разрешай всегда",
        ],
        afterYes: [
            "больше не спрашивай", "не спрашивай больше", "больше не спрашивайте", "не спрашивайте больше",
        ],
        wholeHome: [
            "для всего дома", "во всём доме", "по всему дому", "на весь дом", "весь дом",
            "для всей квартиры", "во всей квартире", "по всей квартире",
        ],
        around: ["пожалуйста", "спасибо"])

    private static let ukrainian = ApprovalAnswers(
        yes: [
            "так", "ага", "авжеж", "звісно", "звичайно", "добре", "гаразд", "згоден", "згодна", "дозволяю",
            "дозволити", "дозволь", "підтверджую", "підтвердити", "схвалюю", "схвалити", "давай",
            "зроби це",
        ],
        no: [
            "ні", "звісно ні", "звичайно ні", "не треба", "не потрібно", "не згоден", "не згодна",
            "не дозволяю", "не дозволяй", "не роби", "не роби цього", "скасувати", "скасуй", "відхилити",
            "відхиляю", "заборонити", "стоп",
        ],
        always: [
            "завжди", "завжди дозволяти", "дозволяти завжди", "завжди дозволяй", "дозволяй завжди",
        ],
        afterYes: [
            "більше не питай", "не питай більше", "більше не питайте", "не питайте більше",
        ],
        wholeHome: [
            "для всього дому", "у всьому домі", "в усьому домі", "по всьому дому", "для всього будинку",
            "у всьому будинку", "в усьому будинку", "весь дім", "для всієї квартири", "у всій квартирі",
        ],
        around: ["будь ласка", "дякую", "спасибі"])

    private static let urdu = ApprovalAnswers(
        yes: [
            "ہاں", "جی ہاں", "ٹھیک ہے", "منظور", "منظور ہے", "اجازت ہے", "اجازت دیں", "اجازت دو", "کر دو",
            "کر دیں", "ضرور", "بالکل", "منظور کریں",
        ],
        no: [
            "نہیں", "جی نہیں", "بالکل نہیں", "نہ", "منظور نہیں", "منظور نہیں ہے", "اجازت نہیں ہے",
            "اجازت مت دو", "اجازت نہ دیں", "مت کرو", "مت کریں", "منسوخ کرو", "منسوخ کریں", "رہنے دو",
            "رہنے دیں", "رکو", "رکیں", "مسترد کریں",
        ],
        always: ["ہمیشہ", "ہمیشہ اجازت دیں", "ہمیشہ اجازت دو"],
        afterYes: [
            "دوبارہ مت پوچھو", "دوبارہ مت پوچھنا", "دوبارہ مت پوچھیں", "دوبارہ نہ پوچھیں",
        ],
        wholeHome: ["پورے گھر کے لیے", "پورے گھر میں", "پورے گھر"],
        around: ["براہ کرم", "براہ مہربانی", "پلیز", "شکریہ"])

    private static let cantonese = ApprovalAnswers(
        yes: [
            "係", "系", "係呀", "系呀", "係啊", "系啊", "好", "好呀", "好啊", "得", "可以", "冇問題", "冇问题", "同意", "批准", "允許",
            "允许", "確認", "确认", "做啦",
        ],
        no: [
            "唔係", "唔系", "唔好", "唔得", "唔要", "唔使", "唔使喇", "唔可以", "唔同意", "唔批准", "唔允許", "唔允许", "不", "否", "取消",
            "拒絕", "拒绝", "算啦", "停",
        ],
        always: [
            "永遠", "永远", "一直", "總是", "总是", "永遠允許", "永远允许", "一直允許", "一直允许", "總是允許", "总是允许", "以後都允許", "以后都允许",
            "以後都得", "以后都得",
        ],
        afterYes: ["唔好再問", "唔好再问", "唔使再問", "唔使再问", "以後唔使問", "以后唔使问"],
        wholeHome: ["成間屋", "成间屋", "全屋", "整個家", "整个家", "屋企全部"],
        around: ["唔該", "唔该", "多謝", "多谢", "請", "请"],
        isUnspaced: true)

    private static let chinese = ApprovalAnswers(
        yes: [
            "是", "是的", "对", "對", "好", "好的", "好吧", "可以", "行", "同意", "批准", "允许", "允許", "确认", "確認", "没问题",
            "沒問題",
        ],
        no: [
            "不", "不是", "不好", "不要", "不行", "不可以", "不同意", "不批准", "不允许", "不允許", "否", "拒绝", "拒絕", "取消", "算了",
            "别", "別", "别做", "別做", "不用", "不用了", "停",
        ],
        always: [
            "总是", "總是", "始终", "始終", "一直", "总是允许", "總是允許", "始终允许", "始終允許", "一直允许", "一直允許", "以后都允许", "以後都允許",
            "永远", "永遠", "永远允许", "永遠允許",
        ],
        afterYes: ["不要再问", "不要再問", "别再问", "別再問", "不用再问", "不用再問", "以后别问了", "以後別問了"],
        wholeHome: ["整个家", "整個家", "全屋", "全家", "整个房子", "整個房子", "家里所有的", "家裡所有的"],
        around: ["请", "請", "谢谢", "謝謝"],
        isUnspaced: true)
}
