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
        ])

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
            "fényképezd le", "lefotózni", "lefotóznád",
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
}
