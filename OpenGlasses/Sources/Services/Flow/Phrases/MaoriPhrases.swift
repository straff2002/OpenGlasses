// Written from docs/plans/OV-phrase-sheets/mi.json by write-rows.py. Change the sheet, not this.

/// What a Maori speaker says for the everyday commands and the features (Plan OV).
enum MaoriPhrases {
    typealias PhraseSet = CommandPhrases.PhraseSet

    static let row = CommandPhrases.Row(
        questionLeadIns: [
            "me pēhea", "me pehea", "ka pēhea", "ka pehea", "i pēhea", "i pehea", "pēhea te", "pehea te",
            "pēhea au e", "pehea au e", "he aha ai", "he aha i", "he aha te tikanga", "he aha te huarahi",
            "he aha te mahi a", "ka aha mēnā", "ka aha mena", "ka aha ina", "ka ahatia mēnā",
            "ka ahatia mena", "nā te aha", "na te aha", "mā te aha", "ma te aha",
            "kei te mōhio koe me pēhea", "kei te mohio koe me pehea", "e mōhio ana koe me pēhea",
            "e mohio ana koe me pehea", "kei te mōhio koe ki te", "kei te mohio koe ki te",
        ],
        wordsBefore: [
            "ok", "okay", "ka pai", "tēnā koa", "tena koa", "koa", "tēnā", "tena", "nā", "na", "ā", "a",
            "nō reira", "no reira", "ināianei", "inaianei", "e hoa", "aroha mai", "me",
        ],
        wordsAfter: [
            "koa", "tēnā koa", "tena koa", "ināianei", "inaianei", "e hoa", "ngā mihi", "nga mihi",
            "kia ora",
        ],
        groups: [
            .stop: stop,
            .interrupt: interrupt,
            .goodbye: goodbye,
            .photo: photo,
            .photoLandscape: photoLandscape,
            .photoSave: photoSave,
            .newTopic: newTopic,
            .narrationStopNarrating: narrationStopNarrating,
            .narrationStop: narrationStop,
            .narrationStartNarrating: narrationStartNarrating,
            .narrationStart: narrationStart,
            .cameraQuestion: cameraQuestion,
            .cameraPointing: cameraPointing,
            .cameraShort: cameraShort,
            .captionsStart: captionsStart,
            .captionsStop: captionsStop,
            .hintsStart: hintsStart,
            .hintsStop: hintsStop,
            .hintsShow: hintsShow,
            .hintsAbout: hintsAbout,
            .talkThroughStart: talkThroughStart,
            .talkThroughStop: talkThroughStop,
            .talkThroughJustGo: talkThroughJustGo,
            .liveStart: liveStart,
            .liveStartMode: liveStartMode,
            .stepNext: stepNext,
            .stepRepeat: stepRepeat,
            .whatWasThat: whatWasThat,
            .replyNod: replyNod,
            .replyWait: replyWait,
            .replyGoOn: replyGoOn,
        ]).adding(CommandPhrases.lens(lens, articles: ["te", "ngā", "nga"]))

    /// The lens's words. `CommandPhrases.lensRecipe` says which commands each is part of.
    private static let lens: [CommandPhrases.LensWord: [String]] = [
        .next: ["panuku", "panuku atu", "whakamua", "e whai ake", "te mea e whai ake"],
        .nextPage: [
            "te whārangi e whai ake", "te wharangi e whai ake", "whārangi e whai ake",
            "wharangi e whai ake", "whārangi whai muri", "wharangi whai muri",
        ],
        .nextLine: [
            "te rārangi e whai ake", "te rarangi e whai ake", "rārangi e whai ake", "rarangi e whai ake",
            "rārangi whai muri", "rarangi whai muri",
        ],
        .nextCard: [
            "te kāri e whai ake", "te kari e whai ake", "kāri e whai ake", "kari e whai ake",
            "kāri whai muri", "kari whai muri",
        ],
        .done: [
            "kua oti", "kua oti tēnei", "kua oti tenei", "kua oti i ahau", "kua oti i a au",
            "kua oti te mahi", "kua oti te tūāoma", "kua oti te tuaoma", "kua mutu", "oti",
            "tohua kua oti", "te tūāoma e whai ake", "te tuaoma e whai ake", "tūāoma e whai ake",
            "tuaoma e whai ake",
        ],
        .skip: [
            "pekea", "pekea tēnei", "pekea tenei", "pekea tēnā", "pekea tena", "pekea te tūāoma",
            "pekea te tuaoma", "pekea tēnei tūāoma", "pekea tenei tuaoma", "peke", "hipa atu",
        ],
        .back: ["hoki", "hoki atu", "hoki whakamuri", "whakamuri", "te mea o mua"],
        .previousPage: [
            "te whārangi o mua", "te wharangi o mua", "whārangi o mua", "wharangi o mua",
            "hoki ki te whārangi o mua", "hoki ki te wharangi o mua",
        ],
        .previousLine: ["te rārangi o mua", "te rarangi o mua", "rārangi o mua", "rarangi o mua"],
        .previousCard: ["te kāri o mua", "te kari o mua", "kāri o mua", "kari o mua"],
        .previousStep: [
            "te tūāoma o mua", "te tuaoma o mua", "tūāoma o mua", "tuaoma o mua",
            "hoki ki te tūāoma o mua", "hoki ki te tuaoma o mua",
        ],
        .briefing: [
            "he aha ngā mea hou", "he aha nga mea hou", "he mea hou anō", "he mea hou ano",
            "he aha ngā mea hou māku", "he aha nga mea hou maku", "he kōrero hou māku",
            "he korero hou maku", "whakamōhiotia mai au", "whakamohiotia mai au", "he aha kua rite",
            "whakaaturia te whakarāpopototanga", "whakaaturia te whakarapopototanga",
            "taku whakarāpopototanga", "taku whakarapopototanga",
        ],
        .close: ["kati", "katia", "katia tēnei", "katia tenei", "katia tēnā", "katia tena"],
        .hide: [
            "hunaia tēnā", "hunaia tena", "hunaia tēnei", "hunaia tenei", "hunaia", "huna",
            "tangohia tēnā", "tangohia tena",
        ],
        .clear: ["ūkuia", "ukuia", "mukua", "whakawāteahia", "whakawateahia"],
        .closePage: [
            "katia te whārangi", "katia te wharangi", "katia tēnei whārangi", "katia tenei wharangi",
        ],
        .exit: ["puta", "puta atu", "whakakorea", "whakakore"],
        .showAnswerAgain: [
            "whakaaturia anō", "whakaaturia ano", "whakaaturia mai anō", "whakaaturia mai ano",
            "whakaaturia anō tēnā", "whakaaturia ano tena", "whakaaturia te whakautu",
            "whakaaturia mai te whakautu", "whakaaturia anō te whakautu", "whakaaturia ano te whakautu",
            "whakaaturia te whakautu whakamutunga", "whakahokia mai te whakautu", "hoki ki te whakautu",
            "whakaaturia te kōrerorero", "whakaaturia te korerorero", "whakaaturia mai te kōrerorero",
            "whakaaturia mai te korerorero", "whakahokia mai tēnā", "whakahokia mai tena",
        ],
        .earlierAnswer: [
            "te whakautu o mua", "whakautu o mua", "whakaaturia te whakautu o mua",
            "whakaaturia mai te whakautu o mua", "hoki ki te whakautu o mua",
        ],
        .latestAnswer: [
            "te whakautu hou", "whakautu hou", "te whakautu hou rawa", "te mea hou rawa",
            "whakaaturia te whakautu hou", "whakaaturia te whakautu hou rawa", "hoki ki te whakautu hou",
        ],
        .sayAgain: [
            "tāruatia", "taruatia", "tāruatia tēnā", "taruatia tena", "kīa mai anō", "kia mai ano",
            "kī mai anō", "ki mai ano", "kōrerotia mai anō", "korerotia mai ano",
        ],
        .openMenu: [
            "tahua", "te tahua", "whakaaturia te tahua", "whakaaturia mai te tahua", "huakina te tahua",
        ],
        .showToday: [
            "whakaaturia taku rā", "whakaaturia taku ra", "whakaaturia mai taku rā",
            "whakaaturia mai taku ra", "whakaatu taku rā", "whakaatu taku ra", "whakaaturia tēnei rā",
            "whakaaturia tenei ra", "whakaaturia ngā mahi o te rā", "whakaaturia nga mahi o te ra",
        ],
        .stop: ["kāti", "whakamutua", "whakamutu", "me mutu"],
        .stopVideo: [
            "whakamutua te ataata", "whakamutua te video", "kāti te ataata", "kati te ataata",
        ],
        .stopTeleprompter: [
            "whakamutua te teleprompter", "katia te teleprompter", "whakawetohia te teleprompter",
            "kāti te teleprompter", "kati te teleprompter",
        ],
        .dismiss: ["whakarerea", "whakarerea tēnā", "whakarerea tena", "panaia"],
        .later: [
            "ā muri ake", "a muri ake", "ākuanei", "akuanei", "kaua ināianei", "kaua inaianei",
            "whakamaharatia au ā muri ake", "whakamaharatia au a muri ake",
        ],
        .notUseful: [
            "kāore i te whaihua", "kaore i te whaihua", "ehara i te mea whaihua", "kāore he painga",
            "kaore he painga", "horekau he painga", "kāore i āwhina", "kaore i awhina",
        ],
        .readMessage: [
            "pānuitia", "panuitia", "pānuitia mai", "panuitia mai", "pānuitia te karere",
            "panuitia te karere", "pānuitia mai te karere", "panuitia mai te karere", "pānuihia te karere",
            "panuihia te karere",
        ],
        .sendOnPhone: [
            "tukuna mā taku waea", "tukuna i taku waea", "tukuna mai i taku waea", "tukua mā taku waea",
            "waiho ki taku waea",
        ],
        .pause: ["tatari", "tatari koa", "taihoa", "taihoa koa", "taihoa ake"],
        .resume: ["haere tonu", "haere anō", "haere ano", "pānui tonu", "panui tonu"],
        .restart: [
            "tīmata anō", "timata ano", "tīmataria anō", "timataria ano", "mai i te tīmatanga",
            "mai i te timatanga", "mai anō i te tīmatanga", "mai ano i te timatanga",
            "hoki ki te tīmatanga", "hoki ki te timatanga",
        ],
        .faster: ["kia tere ake", "tere ake", "whakaterehia", "kia tere"],
        .slower: [
            "kia pōturi ake", "kia poturi ake", "pōturi ake", "poturi ake", "āta haere", "ata haere",
            "kia āta haere", "kia ata haere", "he tere rawa", "tere rawa",
        ],
        .zoomIn: [
            "whakanuia", "whakanui", "whakarahia", "topa mai", "tata mai", "kia tata mai",
        ],
        .zoomOut: ["whakaitia", "whakaiti", "topa atu", "tawhiti atu", "kia tawhiti atu"],
        .wholePage: [
            "te whārangi katoa", "te wharangi katoa", "whārangi katoa", "wharangi katoa",
            "whakaaturia te whārangi katoa", "whakaaturia te wharangi katoa",
        ],
        .up: ["runga", "ki runga", "whakarunga", "neke whakarunga", "piki"],
        .down: ["raro", "ki raro", "whakararo", "neke whakararo", "heke"],
        .left: [
            "mauī", "maui", "ki te mauī", "ki te maui", "whakamauī", "whakamaui", "neke ki te mauī",
            "neke ki te maui",
        ],
        .right: ["matau", "ki te matau", "whakamatau", "neke ki te matau", "ki te katau"],
        .topLeft: [
            "runga mauī", "runga maui", "runga ki te mauī", "runga ki te maui", "te kokonga runga mauī",
            "te kokonga runga maui", "kokonga runga mauī", "kokonga runga maui",
        ],
        .topRight: [
            "runga matau", "runga ki te matau", "te kokonga runga matau", "kokonga runga matau",
        ],
        .bottomLeft: [
            "raro mauī", "raro maui", "raro ki te mauī", "raro ki te maui", "te kokonga raro mauī",
            "te kokonga raro maui", "kokonga raro mauī", "kokonga raro maui",
        ],
        .bottomRight: [
            "raro matau", "raro ki te matau", "te kokonga raro matau", "kokonga raro matau",
        ],
        .nextDiagram: [
            "te hoahoa e whai ake", "hoahoa e whai ake", "tērā atu hoahoa", "tera atu hoahoa",
            "tētahi atu hoahoa", "tetahi atu hoahoa", "te whakaahua e whai ake",
        ],
        .showPage: [
            "whakaaturia te whārangi", "whakaaturia te wharangi", "whakaaturia mai te whārangi",
            "whakaaturia mai te wharangi", "te whārangi", "te wharangi", "whārangi", "wharangi",
            "whakaaturia te whakaahua", "te whakaahua",
        ],
        .readPage: [
            "pānuitia", "panuitia", "pānuitia mai", "panuitia mai", "pānui", "panui",
            "pānuitia te tuhinga", "panuitia te tuhinga", "whakaaturia te tuhinga", "te tuhinga",
            "whakaaturia ngā kupu", "whakaaturia nga kupu", "ngā kupu", "nga kupu",
        ],
        .closeUp: [
            "āta tirohia", "ata tirohia", "āta titiro", "ata titiro", "titiro tata", "tirohanga tata",
        ],
        .rightHalf: [
            "te haurua matau", "haurua matau", "whakaaturia te haurua matau", "te taha matau",
            "taha matau",
        ],
        .leftHalf: [
            "te haurua mauī", "te haurua maui", "haurua mauī", "haurua maui", "whakaaturia te haurua mauī",
            "whakaaturia te haurua maui", "te taha mauī", "te taha maui", "taha mauī", "taha maui",
        ],
        .goToBottom: [
            "ki raro rawa", "raro rawa", "haere ki raro rawa", "te mutunga o te whārangi",
            "te mutunga o te wharangi", "haere ki te mutunga o te whārangi",
            "haere ki te mutunga o te wharangi",
        ],
        .rows: [
            "ngā haupae", "nga haupae", "whakaaturia ngā haupae", "whakaaturia nga haupae",
            "whakaaturia mai ngā haupae", "whakaaturia mai nga haupae", "pānuitia ngā haupae",
            "panuitia nga haupae", "pānuitia te tūtohi", "panuitia te tutohi",
        ],
        .showRow: [
            "whakaaturia te haupae …", "whakaaturia mai te haupae …", "whakaaturia haupae …",
            "whakaaturia …", "whakaaturia mai …",
        ],
        .zoomInto: [
            "whakanuia …", "whakarahia …", "topa ki …", "topa mai ki …", "kia tata ki …",
            "titiro tata ki …", "zoom ki …",
        ],
        .diagramAt: ["te hoahoa …", "hoahoa …", "te whakaahua …", "te mea …", "te … hoahoa"],
        .placeTable: ["tūtohi", "tutohi"],
        .placeDiagram: ["hoahoa", "whakaahua"],
        .placeTop: ["runga", "taha o runga", "wāhanga o runga"],
        .placeLeft: ["mauī", "maui", "taha mauī", "taha maui"],
        .placeMiddle: ["waenganui", "waenga", "pokapū"],
        .placeRight: ["matau", "taha matau", "katau"],
        .placeBottom: ["raro", "taha o raro", "wāhanga o raro"],
        .positionTop: ["o runga", "runga", "i runga", "kei runga"],
        .positionBottom: ["o raro", "raro", "i raro", "kei raro"],
        .positionLeft: [
            "mauī", "maui", "ki te mauī", "ki te maui", "kei te taha mauī", "kei te taha maui",
            "i te taha mauī", "i te taha maui",
        ],
        .positionRight: ["matau", "ki te matau", "kei te taha matau", "i te taha matau"],
        .positionFirst: ["tuatahi"],
        .positionSecond: ["tuarua"],
        .positionThird: ["tuatoru"],
        .positionLast: ["whakamutunga"],
    ]

    private static let stop = PhraseSet(
        phrases: [
            "kāti koa", "kati koa", "kāti te kōrero", "kati te korero", "whakamutua te kōrero",
            "whakamutua te korero", "whakamutua tō kōrero", "whakamutua to korero",
        ],
        whole: [
            "kāti", "kati", "kāti tēnā", "kati tena", "kāti rawa", "kati rawa", "kāti ināianei",
            "kati inaianei", "me kāti", "me kati", "ā kāti", "a kati", "kāti tēnā koa", "kati tena koa",
            "tēnā koa kāti", "tena koa kati", "koa kāti", "koa kati", "whakamutua", "whakamutua tēnā",
            "whakamutua tena", "whakamutua koa", "whakamutu", "mutu", "me mutu", "me mutu i konei",
            "ka nui tēnā", "ka nui tena", "kua nui tēnā", "kua nui tena", "turituri", "hoihoi",
            "noho puku", "noho ngū", "noho ngu", "kia ngū", "kia ngu", "kaua e kōrero", "kaua e korero",
            "kaua e kōrero mai", "kaua e korero mai", "whakakorea", "whakakorea tēnā", "whakakorea tena",
            "whakakore", "waiho", "waiho tēnā", "waiho tena", "waiho atu", "hei aha", "hei aha noa",
            "e tū", "e tu",
        ])

    private static let interrupt = PhraseSet(
        phrases: ["kāti", "kāti kāti"],
        whole: [
            "kati", "kati koa", "whakamutua", "me mutu", "turituri", "hoihoi", "noho puku", "e tū", "e tu",
        ])

    private static let goodbye = PhraseSet(
        phrases: [
            "ka kite", "ka kite anō", "ka kite ano", "ka kite anō au i a koe", "ka kite ano au i a koe",
            "ka kite au i a koe", "haere rā", "haere ra", "e noho rā", "e noho ra", "noho ora mai",
            "hei konā", "hei kona", "hei konā rā", "hei kona ra", "hei konā mai", "hei kona mai",
            "hei konei rā", "hei konei ra", "mā te wā", "ma te wa", "ā te wā", "a te wa", "pō mārie",
            "po marie", "heoi anō tāku", "heoi ano taku", "heoi anō mō tēnei wā", "heoi ano mo tenei wa",
            "kua mutu taku kōrero", "kua mutu taku korero", "kua oti aku pātai", "kua oti aku patai",
            "whakamutua te kōrerorero", "whakamutua te korerorero", "whakamutua tēnei kōrerorero",
            "whakamutua tenei korerorero", "whakaotia te kōrerorero", "whakaotia te korerorero",
            "katia te kōrerorero", "katia te korerorero", "me haere au", "me haere ahau",
            "me haere au ināianei", "me haere au inaianei", "me wehe au", "me wehe ahau",
            "me wehe au ināianei", "me wehe au inaianei", "kei te haere au",
        ],
        whole: [
            "heoi anō", "heoi ano", "koinā noa iho", "koina noa iho", "koinā anake", "koina anake",
            "koinā te katoa", "koina te katoa", "kua mutu", "hei āpōpō", "hei apopo", "ā āpōpō", "a apopo",
            "kia pai tō rā", "kia pai to ra", "kia pai te rā", "kia pai te ra", "ngā mihi ka kite",
            "nga mihi ka kite",
        ],
        around: [
            "ngā mihi", "nga mihi", "ngā mihi nui", "nga mihi nui", "nui", "rawa atu", "kia ora", "koa",
            "rā", "ra", "nē", "ne", "anō", "ano", "e hoa", "e hoa mā", "e hoa ma", "ināianei", "inaianei",
            "mō tēnei wā", "mo tenei wa", "mō tēnei rā", "mo tenei ra", "mō te āwhina", "mo te awhina",
            "mō tō āwhina", "mo to awhina", "i tō āwhina", "i to awhina", "mō ngā mea katoa",
            "mo nga mea katoa", "ka kite", "haere rā", "haere ra", "noho ora mai", "hei konā", "hei kona",
            "mā te wā", "ma te wa", "pō mārie", "po marie", "kia pai tō rā", "kia pai to ra",
            "kia pai te rā", "kia pai te ra", "āpōpō", "apopo", "ā āpōpō", "a apopo", "hei āpōpō",
            "hei apopo", "ākuanei", "akuanei", "ā muri ake", "a muri ake", "ā tērā wiki", "a tera wiki",
            "ka pai", "ā", "a",
        ],
        thanks: [
            "ngā mihi", "nga mihi", "ngā mihi nui", "nga mihi nui", "ngā mihi nui ki a koe",
            "nga mihi nui ki a koe",
        ],
        ambiguous: [
            "ka kite", "ka kite anō", "ka kite ano", "mā te wā", "ma te wa", "me haere au",
            "me haere ahau", "me wehe au", "me wehe ahau", "me haere au ināianei", "me haere au inaianei",
            "me wehe au ināianei", "me wehe au inaianei", "kei te haere au",
        ],
        questionWords: [
            "āhea", "ahea", "inahea", "nōnahea", "nonahea", "hea", "aha", "wai", "pēhea", "pehea", "hia",
            "tēhea", "tehea", "ēhea", "ehea", "mēnā", "mena", "mehemea", "ina",
        ])

    private static let photo = PhraseSet(
        phrases: [
            "tangohia he whakaahua", "tangohia he whakaahua whakapae", "tangohia tētahi whakaahua",
            "tangohia tetahi whakaahua", "tangohia tētahi atu whakaahua", "tangohia tetahi atu whakaahua",
            "tangohia koa he whakaahua", "tangohia mai he whakaahua", "tango whakaahua",
            "tango whakaahua whakapae", "tango he whakaahua", "tangohia he pikitia", "tango pikitia",
            "hopukina he whakaahua", "hopu whakaahua", "whakaahuatia tēnei", "whakaahuatia tenei",
        ],
        notBefore: [
            "au", "ahau", "ia", "koe", "māua", "maua", "mātou", "matou", "rāua", "raua", "rātou", "ratou",
            "tāua", "taua", "tātou", "tatou",
        ])

    private static let photoLandscape = PhraseSet(
        phrases: ["whakaahua whakapae", "pikitia whakapae", "kia whakapae", "i te whakapae"])

    private static let photoSave = PhraseSet(
        phrases: [
            "tiakina", "tiakina te whakaahua", "tiakina tēnei", "tiakina tenei", "tiakina tēnā",
            "tiakina tena", "tiaki", "kia tiakina", "penapenahia", "puritia",
        ],
        around: [
            "ā", "a", "ka", "kātahi", "katahi", "kātahi ka", "katahi ka", "hoki", "anake", "noa iho", "me",
            "ki taku waea", "ki te waea", "ki runga i taku waea", "i taku waea", "ki aku whakaahua",
            "ki ngā whakaahua", "ki nga whakaahua", "ki te kohinga whakaahua", "mā aku mōhiti",
            "ma aku mohiti", "mā ngā mōhiti", "ma nga mohiti", "ki aku mōhiti", "ki aku mohiti",
            "ki ngā mōhiti", "ki nga mohiti", "o tēnei", "o tenei", "māku", "maku", "mō ākuanei",
            "mo akuanei", "ka taea e koe", "ka taea e koe te",
        ])

    private static let newTopic = PhraseSet(
        phrases: [
            "kaupapa hou", "kōrerorero hou", "korerorero hou", "tīmata anō", "timata ano", "tīmataria anō",
            "timataria ano", "hurihia te kaupapa", "huria te kaupapa", "ūkuia te kōrerorero",
            "ukuia te korerorero", "mukua te kōrerorero", "mukua te korerorero", "ūkuia tēnei kōrerorero",
            "ukuia tenei korerorero", "mukua tēnei kōrerorero", "mukua tenei korerorero",
            "tautuhia anō te kōrerorero", "tautuhia ano te korerorero", "wareware ki tēnei kōrerorero",
            "wareware ki tenei korerorero", "wareware ki tēnā", "wareware ki tena",
        ],
        around: [
            "he", "me", "koa", "tēnā koa", "tena koa", "tēnā", "tena", "ināianei", "inaianei", "ok",
            "okay", "āe", "ae", "ka pai", "nā", "na", "nō reira", "no reira", "kāti", "kati", "e hoa",
            "tīmata", "timata", "tīmataria", "timataria", "kia", "tātou", "tatou", "tāua", "taua", "mai",
            "ki", "ki te", "tētahi", "tetahi", "ngā mihi", "nga mihi", "kia ora", "mai i te tīmatanga",
            "mai i te timatanga",
        ])

    private static let narrationStopNarrating = PhraseSet(
        phrases: [
            "kāti te whakamārama", "kati te whakamarama", "whakamutua te whakamārama",
            "whakamutua te whakamarama", "whakamutua ngā whakamārama", "whakamutua nga whakamarama",
            "kaua e whakamārama mai", "kaua e whakamarama mai", "kāti te kōrero mō tāu e kite ana",
            "kati te korero mo tau e kite ana", "whakamutua te kōrero mō tāu e kite ana",
            "whakamutua te korero mo tau e kite ana", "kaua e kōrero mai mō tāu e kite ana",
            "kaua e korero mai mo tau e kite ana",
        ])

    private static let narrationStop = PhraseSet(
        phrases: [
            "kāti te mātakitaki", "kati te matakitaki", "whakamutua te mātakitaki",
            "whakamutua te matakitaki", "kaua e mātakitaki", "kaua e matakitaki",
            "whakawetohia te mātakitaki", "whakawetohia te matakitaki", "kāti te titiro", "kati te titiro",
            "whakamutua te titiro", "kaua e titiro",
        ])

    private static let narrationStartNarrating = PhraseSet(
        phrases: [
            "tīmata te whakamārama", "timata te whakamarama", "tīmataria te whakamārama",
            "timataria te whakamarama", "whakamāramatia mai tāu e kite ana",
            "whakamaramatia mai tau e kite ana", "whakamāramahia mai tāu e kite ana",
            "whakamaramahia mai tau e kite ana", "whakamārama haere mai", "whakamarama haere mai",
            "kōrero haere mai mō tāu e kite ana", "korero haere mai mo tau e kite ana",
            "kōrerotia haeretia mai tāu e kite ana", "korerotia haeretia mai tau e kite ana",
        ])

    private static let narrationStart = PhraseSet(
        phrases: [
            "tīmata te mātakitaki", "timata te matakitaki", "tīmataria te mātakitaki",
            "timataria te matakitaki", "mātakitaki tonu", "matakitaki tonu",
            "mātakitakihia tāku e kite ana", "matakitakihia taku e kite ana", "tīmata te titiro",
            "timata te titiro", "titiro tonu",
        ],
        whole: ["kia mataara"])

    private static let cameraQuestion = PhraseSet(
        phrases: [
            "he aha tēnei", "he aha tenei", "he aha tēnā", "he aha tena", "aha tērā", "aha tera",
            "he aha ēnei", "he aha enei", "he aha ēnā", "he aha ena", "he aha ērā", "he aha era",
            "titiro ki tēnei", "titiro ki tenei", "titiro ki tēnā", "titiro ki tena", "titiro ki tērā",
            "titiro ki tera", "tirohia tēnei", "tirohia tenei", "tirohia tēnā", "tirohia tena",
            "he aha tāu e kite ana", "he aha tau e kite ana", "he aha tāu e kite nei",
            "he aha tau e kite nei", "titiro ki konei", "he aha ngā mea e kite ana koe",
            "e kite ana koe i te aha", "he aha tāku e titiro nei", "he aha taku e titiro nei",
            "he aha tāku e kite nei", "he aha taku e kite nei", "e kite ana koe i tēnei",
            "e kite ana koe i tenei", "kei te kite koe i tēnei", "kei te kite koe i tenei",
            "kei mua i a au", "kei mua i ahau", "kei taku aroaro", "huri noa i ahau", "kei taku taha",
            "pānuitia tēnei", "panuitia tenei", "pānuitia tēnā", "panuitia tena", "pānuitia ēnei",
            "panuitia enei", "pānuitia mai tēnei", "panuitia mai tenei", "pānuihia tēnei",
            "panuihia tenei", "pānuitia te tohu", "panuitia te tohu", "pānuitia te tapanga",
            "panuitia te tapanga", "pānuitia te rārangi kai", "panuitia te rarangi kai",
            "he aha kua tuhia", "he aha ngā kupu o runga", "he aha nga kupu o runga",
            "he aha te tikanga o tēnei tohu", "he aha te tikanga o tenei tohu", "tautuhia tēnei",
            "he momo aha", "he aha te momo", "he aha te ingoa o tēnei", "he aha te ingoa o tērā",
            "he aha te waitohu", "he tipu aha", "he rākau aha", "he putiputi aha", "he manu aha",
            "he kararehe aha", "he ngārara aha", "he ika aha", "he mahi toi aha", "nā wai i peita",
            "nā wai i hanga", "he whare aha", "he toa aha", "he tiriti aha", "he kai aha", "kei hea au",
            "kei hea ahau", "kei hea tēnei wāhi", "ko tēhea ara", "mā hea atu", "he pēhea te tawhiti",
            "e hia te tawhiti", "me pēhea au e tae ai ki", "me pēhea taku haere ki",
            "he aha kei roto i tēnei", "e hia ngā karori", "e hia te utu", "he aha te utu",
            "matawaihia tēnei", "matawaihia tenei", "matawaihia te waehere", "matawaihia te waehere qr",
            "whakamāoritia tēnei", "whakamaoritia tenei", "whakapākehātia tēnei", "whakapakehatia tenei",
            "whakamāoritia te tohu", "whakamaoritia te tohu", "whakapākehātia te tohu",
            "whakapakehatia te tohu", "whakawhitia tēnei ki te reo", "whakawhitia tenei ki te reo",
            "whakawhitia te reo o tēnei", "he aha te reo o tēnei", "he tae aha", "he aha te tae",
            "he aha tāku e titiro atu nei", "he aha taku e titiro atu nei", "he aha tāku e titiro ana",
            "he aha taku e titiro ana", "he aha tāku e kite ana", "he aha taku e kite ana",
            "e titiro ana au ki te aha", "e titiro ana ahau ki te aha", "kei te titiro au ki te aha",
            "kei te titiro ahau ki te aha",
        ])

    private static let cameraPointing = PhraseSet(
        phrases: [
            "ko tēnei", "ko tenei", "ko tēnā", "ko tena", "ko ēnei", "ko enei", "ko ērā", "ko era",
            "tēnei mea", "tenei mea", "tēnā mea", "tena mea", "tērā mea", "tera mea", "ēnei mea",
            "enei mea", "ērā mea", "era mea", "kei konei", "kei konā", "kei korā", "i konei tonu",
        ])

    private static let cameraShort = PhraseSet(
        phrases: [
            "pānuitia", "panuitia", "pānui", "panui", "matawai", "matawaihia", "titiro", "tirohia",
        ],
        whole: [
            "tēnei", "tenei", "tēnā", "tena", "tērā", "tera", "ēnei", "enei", "ērā", "era", "pānuitia mai",
            "panuitia mai",
        ],
        longestUtterance: 3)

    private static let captionsStart = PhraseSet(
        phrases: [
            "tīmata ngā kupu hauraro", "timata nga kupu hauraro", "tīmataria ngā kupu hauraro",
            "timataria nga kupu hauraro", "whakakāngia ngā kupu hauraro", "whakakangia nga kupu hauraro",
            "whakakā ngā kupu hauraro", "whakaka nga kupu hauraro", "whakaaturia ngā kupu hauraro",
            "whakaaturia nga kupu hauraro", "whakaaturia mai ngā kupu hauraro",
            "whakaaturia mai nga kupu hauraro", "whakaatu ngā kupu hauraro", "whakaatu nga kupu hauraro",
            "tīmata ngā kupu hauraro mataora", "timata nga kupu hauraro mataora",
            "whakakāngia ngā kupu hauraro mataora", "whakakangia nga kupu hauraro mataora",
            "tīmata ngā captions", "timata nga captions", "whakakāngia ngā captions",
            "whakakangia nga captions", "whakaaturia ngā captions", "whakaaturia nga captions",
        ])

    private static let captionsStop = PhraseSet(
        phrases: [
            "whakamutua ngā kupu hauraro", "whakamutua nga kupu hauraro", "kāti ngā kupu hauraro",
            "kati nga kupu hauraro", "whakawetohia ngā kupu hauraro", "whakawetohia nga kupu hauraro",
            "whakaweto ngā kupu hauraro", "whakaweto nga kupu hauraro", "hunaia ngā kupu hauraro",
            "hunaia nga kupu hauraro", "tangohia ngā kupu hauraro", "tangohia nga kupu hauraro",
            "whakamutua ngā kupu hauraro mataora", "whakamutua nga kupu hauraro mataora",
            "whakawetohia ngā kupu hauraro mataora", "whakawetohia nga kupu hauraro mataora",
            "whakamutua ngā captions", "whakamutua nga captions", "whakawetohia ngā captions",
            "whakawetohia nga captions",
        ])

    private static let hintsStart = PhraseSet(
        phrases: [
            "tīmata ngā tīwhiri mataora", "timata nga tiwhiri mataora", "tīmata ngā tīwhiri",
            "timata nga tiwhiri", "tīmataria ngā tīwhiri mataora", "timataria nga tiwhiri mataora",
            "tīmataria ngā tīwhiri", "timataria nga tiwhiri", "whakakāngia ngā tīwhiri mataora",
            "whakakangia nga tiwhiri mataora", "whakakāngia ngā tīwhiri", "whakakangia nga tiwhiri",
            "homai he tīwhiri i tēnei hui", "homai he tiwhiri i tenei hui", "homai he tīwhiri i te hui",
            "homai he tiwhiri i te hui",
        ])

    private static let hintsStop = PhraseSet(
        phrases: [
            "whakamutua ngā tīwhiri mataora", "whakamutua nga tiwhiri mataora", "whakamutua ngā tīwhiri",
            "whakamutua nga tiwhiri", "kāti ngā tīwhiri mataora", "kati nga tiwhiri mataora",
            "kāti ngā tīwhiri", "kati nga tiwhiri", "whakawetohia ngā tīwhiri mataora",
            "whakawetohia nga tiwhiri mataora", "whakawetohia ngā tīwhiri", "whakawetohia nga tiwhiri",
            "kaua e homai tīwhiri", "kaua e homai tiwhiri",
        ])

    private static let hintsShow = PhraseSet(
        phrases: [
            "whakaaturia ngā tīwhiri", "whakaaturia nga tiwhiri", "whakaaturia te tīwhiri",
            "whakaaturia te tiwhiri", "whakaaturia mai ngā tīwhiri", "whakaaturia mai nga tiwhiri",
            "whakaaturia mai te tīwhiri", "whakaaturia mai te tiwhiri", "whakaaturia anō ngā tīwhiri",
            "whakaaturia ano nga tiwhiri", "whakaaturia anō te tīwhiri", "whakaaturia ano te tiwhiri",
            "whakahokia mai ngā tīwhiri", "whakahokia mai nga tiwhiri",
        ])

    private static let hintsAbout = PhraseSet(
        phrases: [
            "homai he tīwhiri mō …", "homai he tiwhiri mo …", "homai ngā tīwhiri mō …",
            "homai nga tiwhiri mo …", "homai he tīwhiri e pā ana ki …", "homai he tiwhiri e pa ana ki …",
            "whakarongo mō te kupu …", "whakarongo mo te kupu …",
        ],
        articles: ["te", "ngā", "nga", "he", "tētahi"])

    private static let talkThroughStart = PhraseSet(
        phrases: [
            "ārahina au", "arahina au", "ārahina ahau", "arahina ahau", "ārahina mai au", "arahina mai au",
            "ārahina au i tēnei mahi", "arahina au i tenei mahi", "ārahina au i te mahi",
            "arahina au i te mahi", "ārahina au i te hātepe", "arahina au i te hatepe",
            "ārahina au i ia tūāoma", "arahina au i ia tuaoma", "kōrerotia mai ngā tūāoma",
            "korerotia mai nga tuaoma",
        ])

    private static let talkThroughStop = PhraseSet(
        phrases: [
            "whakamutua te ārahi", "whakamutua te arahi", "kāti te ārahi", "kati te arahi",
            "kāti te ārahi i ahau", "kati te arahi i ahau", "kāti te ārahi i a au", "kati te arahi i a au",
            "kaua e ārahi i ahau", "kaua e arahi i ahau", "kaua e ārahi i a au", "kaua e arahi i a au",
        ])

    private static let talkThroughJustGo = PhraseSet(
        phrases: [
            "haere tonu kaua e pātai", "haere tonu kaua e patai", "haere tonu me te kore pātai",
            "haere tonu me te kore patai", "kaua e pātai i ia wā", "kaua e patai i ia wa",
            "kaua e pātai i ia tūāoma", "kaua e patai i ia tuaoma", "kaua e pātai mai i ia wā",
            "kaua e patai mai i ia wa",
        ])

    private static let liveStart = PhraseSet(
        phrases: [
            "tīmata he kōrerorero mataora", "timata he korerorero mataora",
            "tīmataria he kōrerorero mataora", "timataria he korerorero mataora",
            "tīmata te kōrerorero mataora", "timata te korerorero mataora",
            "tīmataria te kōrerorero mataora", "timataria te korerorero mataora",
            "tīmata kōrerorero mataora", "timata korerorero mataora",
            "tīmataria tētahi kōrerorero mataora", "timataria tetahi korerorero mataora",
            "tīmata te aratau mataora", "timata te aratau mataora",
        ])

    private static let liveStartMode = PhraseSet(
        phrases: [
            "tīmata …", "timata …", "tīmataria …", "timataria …", "tīmata te aratau …",
            "timata te aratau …", "tīmataria te aratau …", "timataria te aratau …",
            "whakakāngia te aratau …", "whakakangia te aratau …",
        ],
        articles: ["te", "ngā", "nga", "he", "tētahi"])

    private static let stepNext = PhraseSet(
        phrases: [
            "panuku", "panuku atu", "haere tonu", "whakamua", "e whai ake", "te mea e whai ake",
            "te tūāoma e whai ake", "te tuaoma e whai ake", "tūāoma e whai ake", "tuaoma e whai ake",
            "panuku ki te tūāoma e whai ake", "panuku ki te tuaoma e whai ake",
        ])

    private static let stepRepeat = PhraseSet(
        phrases: [
            "tāruatia", "taruatia", "tāruatia tēnā", "taruatia tena", "tāruatia te tūāoma",
            "taruatia te tuaoma", "tāruarua", "taruarua", "anō", "ano", "kīa mai anō", "kia mai ano",
            "kī mai anō", "ki mai ano", "kōrerotia mai anō", "korerotia mai ano", "pānuitia anō",
            "panuitia ano", "pānuitia mai anō", "panuitia mai ano", "pānuitia anō te tūāoma",
            "panuitia ano te tuaoma", "he aha tērā", "he aha tera",
        ])

    private static let whatWasThat = PhraseSet(
        phrases: [
            "he aha tērā", "he aha tera", "i aha koe", "he aha tāu i mahi ai", "he aha tau i mahi ai",
            "he aha tāu mahi", "he aha tau mahi", "i kī mai koe i te aha", "i ki mai koe i te aha",
            "he aha tāu i kī mai ai", "he aha tau i ki mai ai", "he aha tō kōrero", "he aha to korero",
            "i ahatia", "i aha", "he aha te mea i pā mai", "he aha te mea i pa mai", "kīa mai", "kia mai",
            "kī mai", "ki mai", "kōrerotia mai", "korerotia mai", "tāruatia", "taruatia", "tāruatia tēnā",
            "taruatia tena", "kīa mai anō", "kia mai ano", "kī mai anō", "ki mai ano", "kōrerotia mai anō",
            "korerotia mai ano",
        ])

    private static let replyNod = PhraseSet(
        phrases: [
            "āe", "ae", "ā", "ka pai", "pai", "tika", "he tika", "mārama", "marama", "kua mārama",
            "kua marama", "kei te mārama", "kei te marama", "kei te pai", "ka pai tēnā", "ka pai tena",
            "āe mārika", "ae marika", "ok", "okay", "mhm", "hmm", "mīharo", "miharo",
        ],
        around: ["ō", "o", "ah", "nē", "ne", "rā", "ra"])

    private static let replyWait = PhraseSet(
        phrases: [
            "taihoa", "taihoa koa", "taihoa ake", "tatari", "tatari mai", "tatari koa", "tāria", "taria",
            "taihoa ake nei", "he wā poto", "he wa poto", "kotahi meneti", "kotahi hēkona",
            "kotahi hekona", "okioki",
        ],
        around: ["kāo", "kao", "aroha mai", "koa", "tēnā koa", "tena koa", "ō"])

    private static let replyGoOn = PhraseSet(
        phrases: [
            "haere tonu", "kōrero tonu", "korero tonu", "me haere tonu", "haere tonu mai",
            "kōrero tonu mai", "korero tonu mai", "pānui tonu", "panui tonu", "kei te whakarongo au",
            "kei te whakarongo ahau", "kua hoki mai au", "kua hoki mai ahau",
        ],
        around: ["koa", "tēnā koa", "tena koa", "aroha mai", "ināianei", "inaianei"])
}
