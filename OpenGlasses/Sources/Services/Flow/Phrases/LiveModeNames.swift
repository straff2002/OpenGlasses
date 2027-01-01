// Written from docs/plans/OV-phrase-sheets by write-rows.py. Change the sheets, not this.

/// What each live mode is called when it is started by name, by the phrase table's row and the live
/// mode's id (Plan OU). The name goes in the gap of `CommandPhrases.Group.liveStartMode`.
enum LiveModeNames {
    static let byLanguage: [String: [String: [String]]] = [
        "en": english,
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

    private static let english: [String: [String]] = [
        "standard": ["standard"],
        "museum": ["museum guide"],
        "accessibility": ["blind assistant"],
        "reading": ["reading assistant"],
        "translator": ["live translator"],
        "interpreter": ["interpreter"],
        "tutor": ["language tutor"],
        "golf": ["golf caddy", "golf caddie"],
        "observation": ["observation"],
        "audioDescription": ["audio description"],
        "findSomething": ["find something"],
        "silent": ["silent"],
    ]

    private static let arabic: [String: [String]] = [
        "standard": ["قياسي", "القياسي"],
        "museum": ["دليل المتحف"],
        "accessibility": ["مساعد أعمى", "مساعد المكفوفين"],
        "reading": ["مساعد القراءة"],
        "translator": ["المترجم المباشر"],
        "interpreter": ["المترجم الفوري"],
        "tutor": ["معلم اللغة"],
        "golf": ["كادي الغولف", "كادي الجولف"],
        "observation": ["مراقبة المحيط"],
        "audioDescription": ["الوصف الصوتي"],
        "findSomething": ["العثور على شيء"],
        "silent": ["صامت", "الصامت"],
    ]

    private static let czech: [String: [String]] = [
        "standard": ["standardní"],
        "museum": ["průvodce muzeem"],
        "accessibility": ["asistent pro nevidomé", "asistenta pro nevidomé"],
        "reading": ["asistent čtení", "asistenta čtení"],
        "translator": ["živý překladatel", "živého překladatele"],
        "interpreter": ["tlumočník", "tlumočníka"],
        "tutor": ["učitel jazyků", "učitele jazyků"],
        "golf": ["golfový caddie", "golfového caddieho"],
        "observation": ["pozorování"],
        "audioDescription": ["audiopopis"],
        "findSomething": ["hledání věcí"],
        "silent": ["potichu"],
    ]

    private static let danish: [String: [String]] = [
        "standard": ["standard"],
        "museum": ["museumsguide", "museumsguiden"],
        "accessibility": ["assistent for blinde", "assistenten for blinde", "blindeassistent"],
        "reading": ["læseassistent", "læseassistenten"],
        "translator": ["liveoversætter", "live oversætter", "liveoversætteren"],
        "interpreter": ["tolk", "tolken"],
        "tutor": ["sproglærer", "sproglæreren"],
        "golf": ["golfcaddie", "golf caddie", "golfcaddien"],
        "observation": ["observation"],
        "audioDescription": ["synstolkning", "lydbeskrivelse"],
        "findSomething": ["find noget", "find ting"],
        "silent": ["stille", "lydløs"],
    ]

    private static let german: [String: [String]] = [
        "standard": ["standard"],
        "museum": ["museumsführer"],
        "accessibility": ["assistent für blinde", "assistenten für blinde"],
        "reading": ["leseassistent", "leseassistenten"],
        "translator": ["live übersetzer", "liveübersetzer"],
        "interpreter": ["dolmetscher"],
        "tutor": ["sprachtrainer"],
        "golf": ["golf caddie", "golfcaddie", "golf caddy", "golfcaddy"],
        "observation": ["beobachtung"],
        "audioDescription": ["audiodeskription"],
        "findSomething": ["etwas finden"],
        "silent": ["stumm"],
    ]

    private static let spanish: [String: [String]] = [
        "standard": ["estándar"],
        "museum": ["guía de museo", "guía del museo"],
        "accessibility": ["asistente para personas ciegas", "asistente para ciegos"],
        "reading": ["asistente de lectura"],
        "translator": ["traductor en vivo", "traductor en directo"],
        "interpreter": ["intérprete"],
        "tutor": ["tutor de idiomas"],
        "golf": ["caddie de golf", "caddy de golf"],
        "observation": ["observación"],
        "audioDescription": ["audiodescripción", "audio descripción"],
        "findSomething": ["encontrar algo", "buscar algo"],
        "silent": ["silencioso"],
    ]

    private static let finnish: [String: [String]] = [
        "standard": ["vakio", "vakiotila", "perustila"],
        "museum": ["museo-opas", "museoopas"],
        "accessibility": ["näkövammaisten avustaja"],
        "reading": ["lukuavustaja"],
        "translator": ["livekääntäjä", "live kääntäjä"],
        "interpreter": ["tulkki", "tulkkaus"],
        "tutor": ["kieltenopettaja", "kielenopettaja"],
        "golf": ["golfcaddie", "golf caddie", "caddie"],
        "observation": ["havainnointi", "havainnointitila"],
        "audioDescription": ["kuvailutulkkaus"],
        "findSomething": ["etsintä", "tavaroiden etsintä", "etsi jokin"],
        "silent": ["hiljainen tila", "äänetön tila", "hiljainen"],
    ]

    private static let french: [String: [String]] = [
        "standard": ["standard"],
        "museum": ["guide du musée", "guide de musée"],
        "accessibility": [
            "assistant aveugle", "l'assistant aveugle", "assistant pour aveugles",
            "assistant pour personnes aveugles",
        ],
        "reading": ["assistant de lecture", "l'assistant de lecture"],
        "translator": ["traducteur en direct"],
        "interpreter": ["interprète", "l'interprète"],
        "tutor": ["tuteur de langue", "tuteur de langues"],
        "golf": ["caddie de golf", "caddy de golf"],
        "observation": ["observation", "l'observation"],
        "audioDescription": ["audiodescription", "l'audiodescription"],
        "findSomething": ["trouver quelque chose"],
        "silent": ["silencieux"],
    ]

    private static let hebrew: [String: [String]] = [
        "standard": ["רגיל"],
        "museum": ["מדריך מוזיאון", "מדריך המוזיאון"],
        "accessibility": ["עוזר לעיוורים", "העוזר לעיוורים"],
        "reading": ["עוזר קריאה", "עוזר הקריאה"],
        "translator": ["מתרגם חי", "המתרגם החי"],
        "interpreter": ["מתורגמן", "המתורגמן"],
        "tutor": ["מורה לשפות", "המורה לשפות"],
        "golf": ["קאדי גולף"],
        "observation": ["תצפית"],
        "audioDescription": ["תיאור קולי"],
        "findSomething": ["חיפוש חפץ"],
        "silent": ["שקט"],
    ]

    private static let hindi: [String: [String]] = [
        "standard": ["स्टैंडर्ड"],
        "museum": ["म्यूज़ियम गाइड"],
        "accessibility": ["दृष्टि असिस्टेंट"],
        "reading": ["पढ़ने में मदद"],
        "translator": ["लाइव अनुवादक"],
        "interpreter": ["दुभाषिया"],
        "tutor": ["भाषा ट्यूटर"],
        "golf": ["गोल्फ़ कैडी"],
        "observation": ["अवलोकन"],
        "audioDescription": ["ऑडियो विवरण"],
        "findSomething": ["कुछ ढूँढें"],
        "silent": ["मौन"],
    ]

    private static let hungarian: [String: [String]] = [
        "standard": ["standard"],
        "museum": ["múzeumi kalauz", "múzeumi kalauzt"],
        "accessibility": ["vak asszisztens", "vak asszisztenst"],
        "reading": ["olvasási asszisztens", "olvasási asszisztenst"],
        "translator": ["élő fordító", "élő fordítót"],
        "interpreter": ["tolmács", "tolmácsot"],
        "tutor": ["nyelvtanár", "nyelvtanárt"],
        "golf": ["golfcaddie", "golf caddie", "golfcaddiet"],
        "observation": ["megfigyelés", "megfigyelést"],
        "audioDescription": ["audionarráció", "audionarrációt"],
        "findSomething": ["tárgykeresés", "tárgykeresést"],
        "silent": ["csendes"],
    ]

    private static let indonesian: [String: [String]] = [
        "standard": ["standar"],
        "museum": ["pemandu museum"],
        "accessibility": ["asisten tunanetra"],
        "reading": ["asisten membaca"],
        "translator": ["penerjemah langsung"],
        "interpreter": ["juru bahasa"],
        "tutor": ["tutor bahasa"],
        "golf": ["caddie golf", "kedi golf"],
        "observation": ["observasi", "pengamatan"],
        "audioDescription": ["deskripsi audio"],
        "findSomething": ["cari barang", "cari sesuatu"],
        "silent": ["senyap", "hening"],
    ]

    private static let maori: [String: [String]] = [
        "standard": ["arowhānui", "arowhanui"],
        "museum": [
            "kaiārahi whare taonga", "kaiarahi whare taonga", "kaiārahi whare pupuri taonga",
            "kaiarahi whare pupuri taonga",
        ],
        "accessibility": [
            "kaiāwhina kāpō", "kaiawhina kapo", "kaiāwhina mō te hunga kāpō", "kaiawhina mo te hunga kapo",
        ],
        "reading": ["kaiāwhina pānui", "kaiawhina panui"],
        "translator": ["kaiwhakawhiti reo mataora"],
        "interpreter": ["kaiwhakawhiti reo", "kaiwhakamāori", "kaiwhakamaori"],
        "tutor": ["kaiako reo"],
        "golf": [
            "kaiāwhina korowha", "kaiawhina korowha", "kaiāwhina hahaupōro", "kaiawhina hahauporo",
        ],
        "observation": ["mātaitanga", "mataitanga", "mātai", "matai"],
        "audioDescription": [
            "whakamārama ā-oro", "whakamarama a-oro", "whakaahuatanga ā-oro", "whakaahuatanga a-oro",
        ],
        "findSomething": [
            "rapu mea", "rapu i tētahi mea", "rapu i tetahi mea", "rapua tētahi mea", "rapua tetahi mea",
            "kimihia tētahi mea", "kimihia tetahi mea",
        ],
        "silent": ["wahangū", "wahangu", "ngū", "ngu"],
    ]

    private static let malay: [String: [String]] = [
        "standard": ["standard", "biasa"],
        "museum": ["pemandu muzium"],
        "accessibility": ["pembantu penglihatan"],
        "reading": ["pembantu membaca"],
        "translator": ["penterjemah langsung"],
        "interpreter": ["jurubahasa"],
        "tutor": ["tutor bahasa"],
        "golf": ["kadi golf", "caddy golf"],
        "observation": ["pemerhatian"],
        "audioDescription": ["huraian audio", "deskripsi audio"],
        "findSomething": ["cari sesuatu", "cari barang"],
        "silent": ["senyap"],
    ]

    private static let norwegian: [String: [String]] = [
        "standard": ["standard"],
        "museum": ["museumsguide", "museumsguiden"],
        "accessibility": ["assistent for blinde", "assistenten for blinde"],
        "reading": ["leseassistent", "leseassistenten"],
        "translator": ["direkteoversetter", "direkteoversetteren"],
        "interpreter": ["tolk", "tolken"],
        "tutor": ["språklærer", "språklæreren"],
        "golf": ["golfcaddie", "golfcaddien"],
        "observation": ["observasjon"],
        "audioDescription": ["synstolking", "synstolkingen"],
        "findSomething": ["finn noe"],
        "silent": ["stille"],
    ]

    private static let swedish: [String: [String]] = [
        "standard": ["standard", "standardläget", "standardläge"],
        "museum": ["museiguide", "museiguiden"],
        "accessibility": ["assistent för blinda", "assistenten för blinda"],
        "reading": ["läsassistent", "läsassistenten"],
        "translator": ["liveöversättare", "liveöversättaren", "liveöversättning"],
        "interpreter": ["tolk", "tolken", "tolkläget"],
        "tutor": ["språklärare", "språkläraren"],
        "golf": ["golfcaddie", "golfcaddien", "golfcaddy"],
        "observation": ["observation", "observationsläget"],
        "audioDescription": ["syntolkning", "syntolkningen"],
        "findSomething": ["hitta något", "hitta saker"],
        "silent": ["tyst", "tyst läge", "tysta läget"],
    ]

    private static let thai: [String: [String]] = [
        "standard": ["มาตรฐาน"],
        "museum": ["ไกด์พิพิธภัณฑ์"],
        "accessibility": ["ผู้ช่วยผู้พิการทางการมองเห็น", "ผู้ช่วยคนตาบอด"],
        "reading": ["ผู้ช่วยอ่าน"],
        "translator": ["ผู้แปลภาษาสด", "แปลภาษาสด"],
        "interpreter": ["ล่าม"],
        "tutor": ["ครูสอนภาษา"],
        "golf": ["แคดดี้กอล์ฟ"],
        "observation": ["การสังเกต"],
        "audioDescription": ["คำอธิบายภาพด้วยเสียง"],
        "findSomething": ["ค้นหาสิ่งของ", "หาของ"],
        "silent": ["เงียบ"],
    ]

    private static let italian: [String: [String]] = [
        "standard": ["standard"],
        "museum": ["guida al museo", "guida del museo", "guida museo"],
        "accessibility": [
            "assistente cieco", "l'assistente cieco", "assistente per ciechi", "l'assistente per ciechi",
        ],
        "reading": [
            "assistente alla lettura", "l'assistente alla lettura", "assistente di lettura",
        ],
        "translator": ["traduttore dal vivo"],
        "interpreter": ["interprete", "l'interprete"],
        "tutor": ["tutor linguistico", "tutor di lingue"],
        "golf": ["caddie da golf", "caddy da golf"],
        "observation": ["osservazione", "l'osservazione"],
        "audioDescription": ["audiodescrizione", "l'audiodescrizione"],
        "findSomething": ["trova qualcosa"],
        "silent": ["silenzioso", "silenziosa"],
    ]

    private static let japanese: [String: [String]] = [
        "standard": ["標準"],
        "museum": ["博物館ガイド", "美術館ガイド"],
        "accessibility": ["ブラインドアシスタント"],
        "reading": ["リーディングアシスタント"],
        "translator": ["ライブ翻訳"],
        "interpreter": ["通訳"],
        "tutor": ["語学チューター"],
        "golf": ["ゴルフキャディ", "ゴルフキャディー"],
        "observation": ["見守り"],
        "audioDescription": ["音声解説"],
        "findSomething": ["もの探し", "物探し"],
        "silent": ["静かに待機"],
    ]

    private static let korean: [String: [String]] = [
        "standard": ["표준"],
        "museum": ["박물관 안내"],
        "accessibility": ["시각 장애인 조수", "시각장애인 조수"],
        "reading": ["독서 보조원"],
        "translator": ["라이브 번역기"],
        "interpreter": ["통역"],
        "tutor": ["언어 교사"],
        "golf": ["골프 캐디"],
        "observation": ["관찰"],
        "audioDescription": ["화면 해설"],
        "findSomething": ["물건 찾기"],
        "silent": ["조용히 대기"],
    ]

    private static let dutch: [String: [String]] = [
        "standard": ["standaard"],
        "museum": ["museumgids", "museum gids"],
        "accessibility": ["blinde assistent", "blindenassistent"],
        "reading": ["leesassistent", "lees assistent"],
        "translator": ["live vertaler", "livevertaler"],
        "interpreter": ["tolk"],
        "tutor": ["taalleraar"],
        "golf": ["golfcaddie", "golf caddie", "golfcaddy", "golf caddy"],
        "observation": ["observatie"],
        "audioDescription": ["audiodescriptie", "audio descriptie"],
        "findSomething": ["iets vinden"],
        "silent": ["stil", "stille"],
    ]

    private static let polish: [String: [String]] = [
        "standard": ["standardowy"],
        "museum": ["przewodnik po muzeum", "przewodnika po muzeum"],
        "accessibility": ["asystent dla niewidomych", "asystenta dla niewidomych"],
        "reading": ["asystent czytania", "asystenta czytania"],
        "translator": ["tłumacz na żywo", "tłumacza na żywo"],
        "interpreter": ["tłumacz głosowy", "tłumacza głosowego"],
        "tutor": ["nauczyciel języków", "nauczyciela języków"],
        "golf": ["caddie golfowy", "caddiego golfowego"],
        "observation": ["obserwacja", "obserwację", "obserwacji"],
        "audioDescription": ["audiodeskrypcja", "audiodeskrypcję", "audiodeskrypcji"],
        "findSomething": ["znajdź coś"],
        "silent": ["cichy"],
    ]

    private static let portuguese: [String: [String]] = [
        "standard": ["padrão"],
        "museum": ["guia do museu", "guia de museu"],
        "accessibility": ["assistente cego", "assistente para cegos"],
        "reading": ["assistente de leitura"],
        "translator": ["tradutor ao vivo"],
        "interpreter": ["intérprete"],
        "tutor": ["tutor de idiomas", "tutor de línguas"],
        "golf": ["caddie de golfe", "caddy de golfe"],
        "observation": ["observação"],
        "audioDescription": ["audiodescrição"],
        "findSomething": ["encontrar algo"],
        "silent": ["silencioso"],
    ]

    private static let russian: [String: [String]] = [
        "standard": ["стандартный"],
        "museum": ["гид по музею", "гида по музею"],
        "accessibility": ["ассистент для незрячих", "ассистента для незрячих"],
        "reading": ["ассистент чтения", "ассистента чтения"],
        "translator": ["переводчик в реальном времени", "переводчика в реальном времени"],
        "interpreter": ["устный переводчик", "устного переводчика"],
        "tutor": ["языковой репетитор", "языкового репетитора"],
        "golf": ["гольф-кедди"],
        "observation": ["наблюдение"],
        "audioDescription": ["тифлокомментарий"],
        "findSomething": ["поиск предмета"],
        "silent": ["молчаливый"],
    ]

    private static let ukrainian: [String: [String]] = [
        "standard": ["стандартний"],
        "museum": ["музейний гід", "музейного гіда"],
        "accessibility": ["асистент для незрячих", "асистента для незрячих"],
        "reading": ["асистент читання", "асистента читання"],
        "translator": ["перекладач наживо", "перекладача наживо"],
        "interpreter": ["усний перекладач", "усного перекладача"],
        "tutor": ["мовний репетитор", "мовного репетитора"],
        "golf": ["гольф-кеді"],
        "observation": ["спостереження"],
        "audioDescription": ["аудіодескрипція", "аудіодескрипцію"],
        "findSomething": ["пошук предмета"],
        "silent": ["мовчазний"],
    ]

    private static let urdu: [String: [String]] = [
        "standard": ["معیاری", "سٹینڈرڈ"],
        "museum": ["میوزیم گائیڈ"],
        "accessibility": ["نابینا افراد کا اسسٹنٹ"],
        "reading": ["پڑھنے کا اسسٹنٹ"],
        "translator": ["لائیو مترجم"],
        "interpreter": ["ترجمان"],
        "tutor": ["زبان کا استاد"],
        "golf": ["گولف کیڈی"],
        "observation": ["مشاہدہ"],
        "audioDescription": ["صوتی تفصیل"],
        "findSomething": ["کوئی چیز تلاش کریں"],
        "silent": ["خاموش"],
    ]

    private static let cantonese: [String: [String]] = [
        "standard": ["標準", "标准"],
        "museum": ["博物館導覽", "博物馆导览"],
        "accessibility": ["盲人助手"],
        "reading": ["閱讀助手", "阅读助手"],
        "translator": ["即時翻譯", "即时翻译"],
        "interpreter": ["口譯", "口译"],
        "tutor": ["語言導師", "语言导师"],
        "golf": ["高爾夫球童", "高尔夫球童"],
        "observation": ["觀察", "观察"],
        "audioDescription": ["口述影像"],
        "findSomething": ["尋找物品", "寻找物品", "搵嘢"],
        "silent": ["靜默", "静默"],
    ]

    private static let chinese: [String: [String]] = [
        "standard": ["标准", "標準"],
        "museum": ["博物馆导览", "博物館導覽"],
        "accessibility": ["盲人助手"],
        "reading": ["阅读助手", "閱讀助手"],
        "translator": ["实时翻译", "即時翻譯"],
        "interpreter": ["口译", "口譯"],
        "tutor": ["语言导师", "語言導師"],
        "golf": ["高尔夫球童", "高爾夫桿弟", "高爾夫球童"],
        "observation": ["观察", "觀察"],
        "audioDescription": ["口述影像"],
        "findSomething": ["查找物品", "尋找物品"],
        "silent": ["静默", "靜默"],
    ]
}
