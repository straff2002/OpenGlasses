// Written from docs/plans/OV-phrase-sheets/hu.json by write-rows.py. Change the sheet, not this.

/// What a Hungarian speaker says for the everyday commands and the features (Plan OV).
enum HungarianPhrases {
    typealias PhraseSet = CommandPhrases.PhraseSet

    static let row = CommandPhrases.Row(
        questionLeadIns: [
            "hogyan", "hogy kell", "hogy lehet", "hogy tudok", "hogy tudom", "hogy működik",
            "tudod hogyan", "tudod hogy kell", "mi történik ha", "mi történik amikor", "mi lesz ha",
            "mit jelent", "mit csinál", "mire való", "miért kell", "miért készítettél", "miért csináltál",
            "mi a legjobb módja",
        ],
        wordsBefore: [
            "ok", "oké", "jó", "rendben", "hé", "hát", "na", "igen", "akkor", "most", "kérlek",
            "légy szíves",
        ],
        wordsAfter: ["kérlek", "légy szíves", "legyen szíves", "most", "köszönöm", "köszi"],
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
        ]).adding(CommandPhrases.lens(lens, articles: ["a", "az"]))

    /// The lens's words. `CommandPhrases.lensRecipe` says which commands each is part of.
    private static let lens: [CommandPhrases.LensWord: [String]] = [
        .next: ["következő", "a következő", "tovább"],
        .nextPage: ["következő oldal", "a következő oldal"],
        .nextLine: ["következő sor", "egy sorral tovább"],
        .nextCard: ["következő kártya", "a következő kártya"],
        .done: [
            "kész", "kész van", "készen van", "megvan", "befejeztem", "következő lépés", "jelöld késznek",
        ],
        .skip: [
            "kihagyás", "hagyd ki", "hagyd ki ezt", "hagyd ki ezt a lépést", "ugord át",
            "ugord át ezt a lépést",
        ],
        .back: ["vissza", "menj vissza", "előző", "az előző"],
        .previousPage: ["előző oldal", "az előző oldal"],
        .previousLine: ["előző sor", "egy sorral vissza"],
        .previousCard: ["előző kártya"],
        .previousStep: ["előző lépés", "egy lépéssel vissza"],
        .briefing: [
            "mi újság", "mi az újdonság", "van valami új", "van valami újdonság", "van valami számomra",
            "mi van kész", "mutasd az összefoglalót", "foglald össze mi történt",
        ],
        .close: ["bezárás", "zárd be", "csukd be", "bezár"],
        .hide: ["rejtsd el", "tüntesd el", "vedd le", "tedd el"],
        .clear: ["törlés", "töröld"],
        .closePage: ["zárd be az oldalt", "oldal bezárása"],
        .exit: ["kilépés", "mégse", "lépj ki"],
        .showAnswerAgain: [
            "mutasd újra", "mutasd meg újra", "mutasd még egyszer", "mutasd meg még egyszer",
            "mutasd a választ", "mutasd meg a választ", "mutasd újra a választ",
            "mutasd az utolsó választ", "vissza a válaszhoz", "menj vissza a válaszhoz",
            "mutasd a beszélgetést", "mutasd meg a beszélgetést", "hozd vissza a választ",
        ],
        .earlierAnswer: [
            "korábbi", "korábbi válasz", "a korábbi válasz", "előző válasz", "az előző válasz",
            "mutasd az előző választ", "mutasd meg az előző választ",
        ],
        .latestAnswer: [
            "legújabb", "a legújabb", "legújabb válasz", "a legújabb válasz", "legfrissebb válasz",
            "mutasd a legújabb választ", "vissza a legújabbhoz",
        ],
        .sayAgain: [
            "mondd újra", "mondd még egyszer", "mondd el újra", "mondd el még egyszer", "ismételd meg",
        ],
        .openMenu: ["menü", "mutasd a menüt", "nyisd meg a menüt", "menü megnyitása"],
        .showToday: [
            "mutasd a napomat", "mutasd meg a napomat", "mutasd a mai napot", "mutasd meg a mai napot",
        ],
        .stop: ["állj", "stop", "elég", "állj meg"],
        .stopVideo: ["állítsd le a videót", "videó leállítása", "stop a videóval"],
        .stopTeleprompter: ["állítsd le a súgógépet", "zárd be a súgógépet", "súgógép leállítása"],
        .dismiss: ["elvetés", "vesd el", "nem kell"],
        .later: ["később", "most nem", "majd később", "emlékeztess később"],
        .notUseful: ["nem hasznos", "ez nem hasznos", "ez nem segít", "nem segít"],
        .readMessage: ["olvasd fel", "olvasd fel nekem", "olvasd fel az üzenetet"],
        .sendOnPhone: [
            "küldd el a telefonomról", "küldd a telefonomról", "tedd a telefonomra",
            "küldd el a telefonról",
        ],
        .pause: ["szünet", "várj", "várj egy kicsit", "állítsd meg"],
        .resume: ["folytasd", "folytatás", "mehet tovább", "menj tovább"],
        .restart: [
            "kezdd elölről", "elölről", "az elejéről", "vissza az elejére", "kezdd újra",
        ],
        .faster: ["gyorsabban", "menj gyorsabban", "gyorsíts"],
        .slower: ["lassabban", "menj lassabban", "lassíts", "túl gyors"],
        .zoomIn: ["nagyítás", "nagyíts", "nagyítsd", "közelebb", "nagyíts rá"],
        .zoomOut: ["kicsinyítés", "kicsinyíts", "kicsinyítsd", "távolabb"],
        .wholePage: [
            "teljes oldal", "a teljes oldal", "egész oldal", "az egész oldal", "mutasd az egész oldalt",
            "mutasd a teljes oldalt",
        ],
        .up: ["fel", "felfelé", "menj fel", "feljebb"],
        .down: ["le", "lefelé", "menj le", "lejjebb"],
        .left: ["balra", "menj balra", "bal"],
        .right: ["jobbra", "menj jobbra", "jobb"],
        .topLeft: ["bal felső", "bal felül", "bal felső sarok", "a bal felső sarok"],
        .topRight: ["jobb felső", "jobb felül", "jobb felső sarok", "a jobb felső sarok"],
        .bottomLeft: ["bal alsó", "bal alul", "bal alsó sarok", "a bal alsó sarok"],
        .bottomRight: ["jobb alsó", "jobb alul", "jobb alsó sarok", "a jobb alsó sarok"],
        .nextDiagram: [
            "következő ábra", "a következő ábra", "következő rajz", "a következő rajz", "másik ábra",
            "a másik ábra",
        ],
        .showPage: [
            "mutasd az oldalt", "mutasd meg az oldalt", "az oldal", "oldal", "mutasd a képet", "kép",
        ],
        .readPage: [
            "olvasd", "olvasd el", "olvasás", "mutasd a szöveget", "a szöveg", "szöveg",
        ],
        .closeUp: ["közelkép", "közelről", "nézzük közelebbről", "mutasd közelről"],
        .rightHalf: ["jobb fele", "a jobb fele", "jobb oldali fele", "mutasd a jobb felét"],
        .leftHalf: ["bal fele", "a bal fele", "bal oldali fele", "mutasd a bal felét"],
        .goToBottom: [
            "menj az aljára", "az aljára", "az oldal aljára", "menj az oldal aljára", "az oldal alja",
            "ugorj az aljára",
        ],
        .rows: [
            "sorok", "a sorok", "mutasd a sorokat", "mutasd meg a sorokat", "olvasd a táblázatot",
        ],
        .showRow: ["mutasd …", "mutasd meg …", "mutasd a … sort", "mutasd meg a … sort"],
        .zoomInto: ["nagyítsd …", "nagyíts …", "nagyítsd ki …", "nagyíts rá …", "közelebb …"],
        .diagramAt: [
            "a … ábra", "… ábra", "a … rajz", "… rajz", "a … diagram", "… diagram", "a …",
        ],
        .placeTable: ["táblázatot", "táblázatra"],
        .placeDiagram: ["ábrát", "ábrára", "rajzot", "rajzra", "diagramot", "diagramra"],
        .placeTop: ["felső részt", "felső részre", "tetejére", "tetejét"],
        .placeLeft: ["bal oldalt", "bal oldalra"],
        .placeMiddle: ["közepét", "közepére"],
        .placeRight: ["jobb oldalt", "jobb oldalra"],
        .placeBottom: ["alsó részt", "alsó részre", "aljára", "alját"],
        .placeTopLeft: ["bal felső sarkot", "bal felső sarokra", "bal felső sarokba"],
        .placeTopRight: ["jobb felső sarkot", "jobb felső sarokra", "jobb felső sarokba"],
        .placeBottomLeft: ["bal alsó sarkot", "bal alsó sarokra", "bal alsó sarokba"],
        .placeBottomRight: ["jobb alsó sarkot", "jobb alsó sarokra", "jobb alsó sarokba"],
        .positionTop: ["felső", "legfelső"],
        .positionBottom: ["alsó", "legalsó"],
        .positionLeft: ["bal oldali", "bal"],
        .positionRight: ["jobb oldali", "jobb"],
        .positionFirst: ["első", "1"],
        .positionSecond: ["második", "2"],
        .positionThird: ["harmadik", "3"],
        .positionLast: ["utolsó"],
    ]

    private static let stop = PhraseSet(
        phrases: [
            "állj", "stop", "elég volt", "hagyd abba", "hagyja abba", "mégse", "mégsem", "hagyjuk",
            "csend legyen", "maradj csendben", "legyél csendben", "hallgass el", "fogd be",
        ],
        whole: ["elég", "csend", "felejtsd el", "állítsd le"])

    private static let interrupt = PhraseSet(
        phrases: ["állj", "stop", "állj állj"])

    private static let goodbye = PhraseSet(
        phrases: [
            "viszlát", "viszontlátásra", "köszi szia", "köszönöm szia", "oké szia", "na szia", "szia szia",
            "pá pá", "minden jót", "ennyi volt", "csak ennyi", "ez minden", "ez volt minden", "végeztem",
            "kész vagyok", "beszélgetés vége", "fejezd be a beszélgetést", "később beszélünk",
            "majd beszélünk", "majd később beszélünk", "mennem kell", "el kell mennem", "indulnom kell",
        ],
        around: [
            "köszönöm", "köszi", "kösz", "szépen", "a segítséget", "a segítségedet", "mindent", "most",
            "már", "mára", "egyelőre", "akkor", "na", "hát", "és", "oké", "ok", "kérlek", "szia",
            "sziasztok", "viszlát", "minden jót", "szép napot", "további szép napot", "legyen szép napod",
            "szép estét", "jó éjszakát", "jó éjt",
        ],
        thanks: ["köszönöm", "köszönöm szépen", "köszi", "kösz"],
        ambiguous: ["mennem kell", "el kell mennem", "indulnom kell"],
        questionWords: [
            "hogyan", "hol", "hova", "hová", "honnan", "merre", "mikor", "hánykor", "mit", "mi", "mivel",
            "miért", "kihez", "melyik", "milyen", "meddig", "mennyit", "mennyire", "ha",
        ])

    private static let photo = PhraseSet(
        phrases: [
            "készíts fotót", "készíts egy fotót", "készíts képet", "készíts egy képet",
            "készítsen egy fotót", "készítsen egy képet", "készítenél egy fotót", "készítenél egy képet",
            "készíteni egy fotót", "készíteni egy képet", "csinálj egy fotót", "csinálj egy képet",
            "csinálj képet", "csinálnál egy képet", "csinálni egy képet", "lőj egy képet", "fotózd le",
            "fényképezd le", "lefotózni", "lefotóznád", "készíts egy fekvő képet",
            "készíts egy fekvő fotót", "készíts fekvő képet", "csinálj egy fekvő képet",
            "csinálj egy fekvő fotót",
        ])

    private static let photoLandscape = PhraseSet(
        phrases: [
            "fekvő képet", "fekvő fotót", "fekvő módban", "fekvő formátumban", "fekvő tájolással",
        ])

    private static let photoSave = PhraseSet(
        phrases: [
            "mentsd el", "mentsd le", "mentsd", "mentse el", "mentsd el a képet", "mentsd el a fotót",
            "elmenteni", "menteni",
        ],
        around: [
            "és", "és aztán", "aztán", "majd", "utána", "csak", "a szemüvegemmel", "a szemüveggel",
            "szemüveggel", "erről", "róla", "helyben", "helyileg", "a telefonomra", "a telefonra",
            "a telefonomon", "a telefonon", "a fotók közé", "a fotóim közé", "a képek közé", "a galériába",
            "nekem",
        ])

    private static let newTopic = PhraseSet(
        phrases: [
            "új téma", "váltsunk témát", "új beszélgetés", "új beszélgetést", "kezdjük elölről",
            "kezdjük újra", "kezdjük az elejéről", "kezdjük tiszta lappal", "töröld a beszélgetést",
            "töröld ezt a beszélgetést", "felejtsd el a beszélgetést", "felejtsd el ezt a beszélgetést",
        ],
        around: [
            "egy", "kérlek", "most", "oké", "ok", "jó", "akkor", "na", "köszönöm", "köszi", "kezdj",
            "kezdjünk", "indíts", "legyen", "szeretnék",
        ])

    private static let narrationStopNarrating = PhraseSet(
        phrases: [
            "ne írd le tovább", "ne írd le mit látsz", "ne mondd tovább mit látsz", "fejezd be a leírást",
            "hagyd abba a leírást", "fejezd be a narrációt", "hagyd abba a narrációt",
            "állítsd le a narrációt",
        ])

    private static let narrationStop = PhraseSet(
        phrases: [
            "ne figyelj tovább", "ne figyeld tovább", "ne nézd tovább", "fejezd be a figyelést",
            "hagyd abba a figyelést", "kapcsold ki a narrációt", "kapcsold ki a figyelést",
        ])

    private static let narrationStartNarrating = PhraseSet(
        phrases: [
            "kezdd el leírni", "írd le mit látsz", "írd le amit látsz", "írja le mit lát",
            "meséld el mit látsz", "mondd folyamatosan mit látsz", "folyamatosan mondd mit látsz",
            "mondd közben mit látsz", "indítsd el a narrációt", "kezdd el a narrációt",
        ])

    private static let narrationStart = PhraseSet(
        phrases: [
            "kezdd el figyelni", "kezdj el figyelni", "figyeld a környezetet", "figyeld a környezetemet",
            "figyeld mit látok", "figyeld amit látok", "figyelj tovább", "tartsd nyitva a szemed",
            "kapcsold be a narrációt", "kapcsold be a figyelést",
        ])

    private static let cameraQuestion = PhraseSet(
        phrases: [
            "nézd meg ezt", "ezt nézd meg", "nézze meg ezt", "nézd csak", "vess egy pillantást",
            "mit látsz", "ön mit lát", "mit nézek", "mi ez", "ez micsoda", "az micsoda", "mik ezek",
            "előttem", "körülöttem", "olvasd el ezt", "olvasd fel ezt", "ezt olvasd fel",
            "olvasd fel a feliratot", "olvasd el a feliratot", "olvasd fel a táblát", "olvasd el a táblát",
            "olvasd fel az étlapot", "olvasd fel a menüt", "olvasd fel a címkét", "mi van ide írva",
            "mi van ráírva", "mi van kiírva", "mi van rajta", "mi áll rajta", "mit ír itt",
            "azonosítsd ezt", "felismered ezt", "ismered ezt", "milyen fajta", "milyen típusú",
            "milyen márka", "milyen márkájú", "milyen modell", "milyen növény", "milyen virág",
            "milyen madár", "milyen állat", "milyen bogár", "milyen rovar", "milyen festmény",
            "milyen műalkotás", "ki festette", "ki készítette", "hol vagyok", "hol vagyunk",
            "milyen épület", "melyik utca", "milyen utca", "milyen bolt", "melyik bolt", "merre van",
            "merre menjek", "milyen messze", "hogy jutok", "hogyan jutok", "milyen étel", "hány kalória",
            "milyen összetevők", "mik az összetevők", "mennyibe kerül", "mennyi az ára", "mi az ára",
            "szkenneld be", "olvasd be a kódot", "olvasd be a vonalkódot", "olvasd be a qr kódot",
            "fordítsd le ezt", "ezt fordítsd le", "fordítsd le a táblát", "fordítsd le a feliratot",
            "fordítsd le az étlapot", "fordítsd le a menüt", "milyen nyelven", "milyen nyelvű",
            "milyen színű", "milyen szín", "látod ezt", "látod azt", "mi az ott", "mi van ott", "mit ír",
            "melyik utcában", "milyen utcában", "milyen színben",
        ])

    private static let cameraPointing = PhraseSet(
        phrases: [
            "ez egy", "ez itt", "ezek itt", "ezt itt", "itt ez", "itt van", "ott van", "pont itt", "amott",
            "odaát", "az ott", "pont ott",
        ])

    private static let cameraShort = PhraseSet(
        phrases: ["ezt", "mi ez", "olvasd", "szkenneld", "nézd", "nézze", "látod"],
        whole: ["ez", "az"],
        longestUtterance: 3)

    private static let captionsStart = PhraseSet(
        phrases: [
            "kapcsold be a feliratokat", "kapcsold be a feliratot", "kapcsold be a feliratozást",
            "kapcsolja be a feliratokat", "kapcsolja be a feliratot", "feliratok be", "felirat be",
            "feliratokat be", "feliratot be", "feliratok bekapcsolása", "felirat bekapcsolása",
            "indítsd el a feliratokat", "indítsd el a feliratot", "indítsd el a feliratozást",
            "indítsd a feliratozást", "kezdd el a feliratozást", "mutasd a feliratokat",
            "mutasd a feliratot", "jelenítsd meg a feliratokat", "kérek feliratot",
            "kapcsold be az élő feliratokat", "kapcsold be az élő feliratot",
            "kapcsold be az élő feliratozást",
        ])

    private static let captionsStop = PhraseSet(
        phrases: [
            "kapcsold ki a feliratokat", "kapcsold ki a feliratot", "kapcsold ki a feliratozást",
            "kapcsolja ki a feliratokat", "kapcsolja ki a feliratot", "feliratok ki", "felirat ki",
            "feliratokat ki", "feliratot ki", "feliratok kikapcsolása", "felirat kikapcsolása",
            "állítsd le a feliratokat", "állítsd le a feliratot", "állítsd le a feliratozást",
            "hagyd abba a feliratozást", "fejezd be a feliratozást", "rejtsd el a feliratokat",
            "rejtsd el a feliratot", "vedd le a feliratot", "kapcsold ki az élő feliratokat",
            "kapcsold ki az élő feliratot", "kapcsold ki az élő feliratozást",
        ])

    private static let hintsStart = PhraseSet(
        phrases: [
            "élő tippek be", "kapcsold be az élő tippeket", "kapcsold be a élő tippeket",
            "kapcsolja be az élő tippeket", "kapcsolja be a élő tippeket", "indítsd el az élő tippeket",
            "indítsd el a élő tippeket", "indítsa el az élő tippeket", "indítsa el a élő tippeket",
            "élő tippek indítása", "tippek be", "kapcsold be az tippeket", "kapcsold be a tippeket",
            "kapcsolja be az tippeket", "kapcsolja be a tippeket", "indítsd el az tippeket",
            "indítsd el a tippeket", "indítsa el az tippeket", "indítsa el a tippeket", "tippek indítása",
            "adj tippeket ezen a megbeszélésen", "adj tippeket a megbeszélésen",
            "adj tippeket a beszélgetés közben",
        ])

    private static let hintsStop = PhraseSet(
        phrases: [
            "élő tippek ki", "kapcsold ki az élő tippeket", "kapcsold ki a élő tippeket",
            "kapcsolja ki az élő tippeket", "kapcsolja ki a élő tippeket", "állítsd le az élő tippeket",
            "állítsd le a élő tippeket", "állítsa le az élő tippeket", "állítsa le a élő tippeket",
            "élő tippek leállítása", "tippek ki", "kapcsold ki az tippeket", "kapcsold ki a tippeket",
            "kapcsolja ki az tippeket", "kapcsolja ki a tippeket", "állítsd le az tippeket",
            "állítsd le a tippeket", "állítsa le az tippeket", "állítsa le a tippeket",
            "tippek leállítása", "ne adj több tippet", "ne adjon több tippet", "elég a tippekből",
        ])

    private static let hintsShow = PhraseSet(
        phrases: [
            "mutasd a tippet", "mutasd a tippeket", "mutasd meg a tippet", "mutasd meg a tippeket",
            "mutassa a tippet", "mutassa a tippeket", "mutasd újra a tippet", "mutasd újra a tippeket",
            "mutasd meg újra a tippet", "mutasd meg még egyszer a tippet", "hozd vissza a tippeket",
        ])

    private static let hintsAbout = PhraseSet(
        phrases: [
            "figyelj erre a szóra …", "figyeld ezt a szót …", "figyelje ezt a szót …",
            "figyelj a következő szóra …", "adj tippet erről …", "adj tippeket erről …",
            "adjon tippeket erről …", "adj tippeket ehhez …",
        ],
        articles: ["a", "az"])

    private static let talkThroughStart = PhraseSet(
        phrases: [
            "vezess végig", "vezess végig rajta", "vezess végig ezen", "vezess végig a munkán",
            "vezess végig a folyamaton", "vezess végig lépésről lépésre", "vezessen végig",
            "vezessen végig rajta", "vezessen végig lépésről lépésre", "kísérj végig rajta",
            "végigvezetés indítása", "indítsd el a végigvezetést",
        ])

    private static let talkThroughStop = PhraseSet(
        phrases: [
            "ne vezess tovább", "ne vezessen tovább", "hagyd abba a végigvezetést",
            "hagyja abba a végigvezetést", "állítsd le a végigvezetést", "állítsa le a végigvezetést",
            "végigvezetés leállítása", "fejezd be a végigvezetést",
        ])

    private static let talkThroughJustGo = PhraseSet(
        phrases: [
            "lépj tovább kérdezés nélkül", "lépjen tovább kérdezés nélkül", "továbblépés kérdezés nélkül",
            "menj tovább kérdezés nélkül", "menjen tovább kérdezés nélkül", "folytasd kérdezés nélkül",
            "folytassa kérdezés nélkül", "ne kérdezd meg minden alkalommal", "ne kérdezz rá mindig",
        ])

    private static let liveStart = PhraseSet(
        phrases: [
            "indíts élő beszélgetést", "indíts egy élő beszélgetést", "indítson élő beszélgetést",
            "indítsd el az élő beszélgetést", "indítsa el az élő beszélgetést", "kezdj élő beszélgetést",
            "kezdj egy élő beszélgetést", "kezdjen élő beszélgetést", "élő beszélgetés indítása",
        ])

    private static let liveStartMode = PhraseSet(
        phrases: [
            "indítsd el a …", "indítsd el az …", "indítsa el a …", "indítsa el az …",
            "indítsd el a … módot", "indítsd el az … módot", "indítsa el a … módot",
            "indítsa el az … módot", "… indítása", "… mód indítása",
        ])

    private static let stepNext = PhraseSet(
        phrases: [
            "következő", "a következő", "tovább", "következő lépés", "a következő lépés",
            "jöhet a következő", "folytasd", "folytassa", "folytatás", "mehetünk tovább", "menjünk tovább",
        ])

    private static let stepRepeat = PhraseSet(
        phrases: [
            "ismételd", "ismételje", "ismétlés", "ismételd meg", "ismételje meg", "ismételd meg a lépést",
            "ismételje meg a lépést", "újra", "megint", "még egyszer", "olvasd fel újra", "olvasd el újra",
            "mondd újra", "mondd még egyszer", "mondd el újra", "mondd el még egyszer", "mi volt ez",
        ])

    private static let whatWasThat = PhraseSet(
        phrases: [
            "mi volt ez", "mi volt az", "mit mondtál", "mit mondott", "mit csináltál", "mit csinált",
            "mi történt", "mondd el", "mondja el", "mondd ki", "mondd újra", "mondd még egyszer",
            "mondd el újra", "mondd el még egyszer", "ismételd meg",
        ])

    private static let replyNod = PhraseSet(
        phrases: [
            "igen", "ja", "aha", "ühüm", "hmm", "mhm", "ok", "oké", "jó", "rendben", "értem", "világos",
            "persze", "pontosan", "így van", "szuper", "remek", "nagyszerű", "érdekes", "jól van",
            "megértettem", "igaz", "természetesen",
        ],
        around: ["ó", "á", "hát", "na", "nagyon"])

    private static let replyWait = PhraseSet(
        phrases: [
            "várj", "várjon", "várj csak", "várjál", "várj egy kicsit", "várjon egy kicsit",
            "várj egy pillanatot", "várjon egy pillanatot", "egy pillanat", "egy pillanatot", "pillanat",
            "egy másodperc", "egy másodpercet", "egy perc", "egy percet", "egy kis türelmet",
            "adj egy percet", "szünet",
        ],
        around: [
            "nem", "ó", "bocs", "bocsánat", "elnézést", "kérlek", "légy szíves", "csak", "na",
        ])

    private static let replyGoOn = PhraseSet(
        phrases: [
            "folytasd", "folytassa", "folytathatod", "folytathatja", "mondd tovább", "mondja tovább",
            "beszélj tovább", "menj tovább", "tovább", "hallgatlak", "figyelek", "itt vagyok",
            "visszajöttem",
        ],
        around: ["kérlek", "légy szíves", "bocs", "bocsánat", "most", "csak", "nyugodtan"])
}
