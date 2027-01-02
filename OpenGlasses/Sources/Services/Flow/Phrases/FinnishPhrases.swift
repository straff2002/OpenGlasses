// Written from docs/plans/OV-phrase-sheets/fi.json by write-rows.py. Change the sheet, not this.

/// What a Finnish speaker says for the everyday commands and the features (Plan OV).
enum FinnishPhrases {
    typealias PhraseSet = CommandPhrases.PhraseSet

    static let row = CommandPhrases.Row(
        questionLeadIns: [
            "miten", "miten voin", "miten minä", "kuinka", "kuinka voin", "miksi", "mitä tapahtuu jos",
            "mitä jos", "mitä tarkoittaa", "mitä tekee", "voiko", "onko mahdollista", "tiedätkö miten",
            "tiedätkö kuinka", "mikä on paras tapa", "jos sanon", "milloin kannattaa",
            "osaatko kertoa miten",
        ],
        wordsBefore: [
            "ok", "okei", "okay", "hei", "no", "joo", "juu", "niin", "nyt", "sitten", "tota", "öö",
            "kuule", "ole hyvä", "please",
        ],
        wordsAfter: ["kiitos", "kiitti", "nyt", "jo", "ole hyvä", "please", "heti"],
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
        ]).adding(CommandPhrases.lens(lens, articles: []))

    /// The lens's words. `CommandPhrases.lensRecipe` says which commands each is part of.
    private static let lens: [CommandPhrases.LensWord: [String]] = [
        .next: ["seuraava", "seuraavaan", "seuraavaksi"],
        .nextPage: ["seuraava sivu", "seuraavalle sivulle", "sivu eteenpäin", "seuraavalle"],
        .nextLine: ["seuraava rivi", "rivi eteenpäin", "seuraavalle riville", "eteenpäin"],
        .nextCard: ["seuraava kortti", "seuraavaan korttiin", "näytä seuraava kortti"],
        .done: [
            "valmis", "tehty", "se on tehty", "on tehty", "hoidettu", "seuraava vaihe",
            "seuraavaan vaiheeseen", "merkitse tehdyksi", "merkitse valmiiksi", "tämä on valmis",
        ],
        .skip: [
            "ohita", "ohita tämä", "ohita vaihe", "ohita tämä vaihe", "hyppää yli", "hypätään yli",
            "skippaa",
        ],
        .back: [
            "takaisin", "palaa", "mene takaisin", "palaa takaisin", "edellinen", "taaksepäin", "takaspäin",
        ],
        .previousPage: ["edellinen sivu", "edelliselle sivulle", "sivu taaksepäin"],
        .previousLine: ["edellinen rivi", "edelliselle riville", "rivi taaksepäin"],
        .previousCard: ["edellinen kortti", "edelliseen korttiin"],
        .previousStep: ["edellinen vaihe", "edelliseen vaiheeseen", "vaihe taaksepäin"],
        .briefing: [
            "mitä uutta", "mitä on uutta", "onko mitään uutta", "onko uutta", "näytä katsaus", "katsaus",
            "mitä on valmiina", "mikä on valmiina", "onko minulle jotain", "onko mulle jotain",
            "mitä seuraavaksi", "kerro mitä on tapahtunut",
        ],
        .close: ["sulje", "sulje se", "sulje tämä", "sulje tuo", "kiinni"],
        .hide: ["piilota", "piilota se", "piilota tämä", "laita pois", "pistä pois"],
        .clear: ["tyhjennä", "tyhjennä näyttö", "pyyhi pois"],
        .closePage: ["sulje sivu", "sulje tämä sivu"],
        .exit: ["poistu", "peruuta", "keskeytä", "poistu valikosta"],
        .showAnswerAgain: [
            "näytä uudestaan", "näytä uudelleen", "näytä se uudestaan", "näytä se uudelleen",
            "näytä vastaus", "näytä vastaus uudestaan", "näytä vastaus uudelleen", "takaisin vastaukseen",
            "palaa vastaukseen", "näytä keskustelu", "tuo se takaisin", "tuo vastaus takaisin",
        ],
        .earlierAnswer: [
            "edellinen vastaus", "näytä edellinen vastaus", "aiempi vastaus", "näytä aiempi vastaus",
            "aikaisempi vastaus", "sitä edellinen vastaus", "aiemmin",
        ],
        .latestAnswer: [
            "uusin vastaus", "näytä uusin vastaus", "viimeisin vastaus", "näytä viimeisin vastaus",
            "uusin", "takaisin uusimpaan",
        ],
        .sayAgain: [
            "sano uudestaan", "sano uudelleen", "sano se uudestaan", "sano se uudelleen", "toista",
            "toista se",
        ],
        .openMenu: ["avaa valikko", "valikko", "näytä valikko", "avaa valikot", "valikko auki"],
        .showToday: [
            "näytä päiväni", "näytä mun päivä", "näytä minun päiväni", "näytä tämä päivä", "näytä tänään",
            "näytä päivän ohjelma",
        ],
        .stop: ["lopeta", "pysäytä", "seis"],
        .stopVideo: ["pysäytä video", "lopeta video", "sammuta video", "video seis"],
        .stopTeleprompter: [
            "sulje teleprompteri", "lopeta teleprompteri", "sammuta teleprompteri", "teleprompteri pois",
        ],
        .dismiss: ["hylkää", "hylkää se", "kuittaa", "ei kiinnosta", "poista kortti"],
        .later: ["myöhemmin", "ei nyt", "muistuta myöhemmin", "muistuta minua myöhemmin"],
        .notUseful: [
            "ei hyödyllinen", "ei ole hyödyllinen", "tästä ei ole hyötyä", "ei auttanut", "turha tieto",
        ],
        .readMessage: [
            "lue viesti", "lue viesti minulle", "lue se", "lue se minulle", "lue se ääneen",
            "lue viesti ääneen",
        ],
        .sendOnPhone: [
            "lähetä puhelimesta", "lähetä se puhelimesta", "lähetä puhelimella", "laita puhelimeen",
            "laita se puhelimeen", "siirrä puhelimeen",
        ],
        .pause: ["tauko", "pidä tauko", "odota", "odota hetki", "hetkinen", "tauolle"],
        .resume: ["jatka", "jatketaan", "jatka lukemista", "anna mennä", "toista eteenpäin"],
        .restart: ["aloita alusta", "alusta", "takaisin alkuun", "alkuun", "alusta uudestaan"],
        .faster: ["nopeammin", "vähän nopeammin", "lisää vauhtia"],
        .slower: ["hitaammin", "vähän hitaammin", "hidasta", "liian nopea", "liian nopeasti"],
        .zoomIn: ["lähennä", "zoomaa", "zoomaa lähemmäs", "lähemmäs", "suurenna"],
        .zoomOut: ["loitonna", "zoomaa ulos", "zoomaa kauemmas", "kauemmas", "pienennä"],
        .wholePage: ["koko sivu", "näytä koko sivu", "koko sivu näkyviin"],
        .up: ["ylös", "ylöspäin", "siirry ylös", "mene ylös"],
        .down: ["alas", "alaspäin", "siirry alas", "mene alas"],
        .left: ["vasemmalle", "siirry vasemmalle", "mene vasemmalle"],
        .right: ["oikealle", "siirry oikealle", "mene oikealle"],
        .topLeft: [
            "vasen yläkulma", "ylös vasemmalle", "vasemmalle ylös", "vasempaan yläkulmaan",
        ],
        .topRight: ["oikea yläkulma", "ylös oikealle", "oikealle ylös", "oikeaan yläkulmaan"],
        .bottomLeft: [
            "vasen alakulma", "alas vasemmalle", "vasemmalle alas", "vasempaan alakulmaan",
        ],
        .bottomRight: ["oikea alakulma", "alas oikealle", "oikealle alas", "oikeaan alakulmaan"],
        .nextDiagram: [
            "seuraava kaavio", "näytä toinen kaavio", "seuraava piirros", "seuraava kuva",
            "näytä toinen kuva",
        ],
        .showPage: ["näytä sivu", "sivu", "näytä kuva", "kuva"],
        .readPage: ["lue", "lue tämä", "näytä teksti", "teksti", "lue teksti"],
        .closeUp: [
            "lähikuva", "näytä lähikuva", "katso lähempää", "katsotaan lähempää", "tarkemmin",
        ],
        .rightHalf: ["oikea puolisko", "oikea puoli", "näytä oikea puoli"],
        .leftHalf: ["vasen puolisko", "vasen puoli", "näytä vasen puoli"],
        .goToBottom: [
            "sivun loppuun", "loppuun", "aivan alas", "sivun alareunaan", "mene sivun loppuun",
        ],
        .rows: [
            "näytä rivit", "rivit", "taulukko riveinä", "lue taulukko", "näytä taulukko riveinä",
        ],
        .showRow: ["näytä rivi …", "näytä …", "näytä minulle rivi …"],
        .zoomInto: ["lähennä …", "zoomaa …", "suurenna …"],
        .diagramAt: ["… kaavio", "… piirros", "… kuva"],
        .placeTable: ["taulukkoa", "taulukkoon", "taulukko"],
        .placeDiagram: [
            "kaaviota", "kaavioon", "kaavio", "piirrosta", "piirrokseen", "kuvaa", "kuvaan",
        ],
        .placeTop: ["yläosaa", "yläosaan", "yläreunaa", "yläreunaan", "yläosa"],
        .placeLeft: [
            "vasenta puolta", "vasempaan puoleen", "vasenta reunaa", "vasempaan reunaan", "vasenta",
            "vasempaan",
        ],
        .placeMiddle: [
            "keskiosaa", "keskiosaan", "keskikohtaa", "keskikohtaan", "keskustaa", "keskelle",
        ],
        .placeRight: [
            "oikeaa puolta", "oikeaan puoleen", "oikeaa reunaa", "oikeaan reunaan", "oikeaa", "oikeaan",
        ],
        .placeBottom: ["alaosaa", "alaosaan", "alareunaa", "alareunaan", "alaosa"],
        .placeTopLeft: ["vasenta yläkulmaa", "ylävasenta kulmaa", "ylävasempaan"],
        .placeTopRight: ["oikeaa yläkulmaa", "yläoikeaa kulmaa", "yläoikeaan"],
        .placeBottomLeft: ["vasenta alakulmaa", "alavasenta kulmaa", "alavasempaan"],
        .placeBottomRight: ["oikeaa alakulmaa", "alaoikeaa kulmaa", "alaoikeaan"],
        .positionTop: ["ylempi", "ylin", "ylhäällä oleva", "yläpuolinen"],
        .positionBottom: ["alempi", "alin", "alhaalla oleva", "alapuolinen"],
        .positionLeft: ["vasen", "vasemmanpuoleinen", "vasemmalla oleva"],
        .positionRight: ["oikea", "oikeanpuoleinen", "oikealla oleva"],
        .positionFirst: ["ensimmäinen", "eka"],
        .positionSecond: ["toinen", "toka"],
        .positionThird: ["kolmas"],
        .positionLast: ["viimeinen", "vika"],
    ]

    private static let stop = PhraseSet(
        phrases: [
            "lopeta", "stop", "stoppi", "seis", "ole hiljaa", "olehan hiljaa", "olisitko hiljaa",
            "ole vaiti", "lopeta jo", "lopeta puhuminen", "lopeta puhumasta", "lopeta lukeminen",
            "lopeta lukemasta", "lakkaa puhumasta", "voit lopettaa", "voitko lopettaa",
            "voisitko lopettaa", "lopetatko",
        ],
        whole: [
            "hiljaa", "hiljaa nyt", "hiljaa jo", "ole jo hiljaa", "shh", "hys", "riittää", "jo riittää",
            "se riittää", "riittää jo", "tuo riittää", "nyt riittää", "riittää kiitos", "kiitos riittää",
            "älä puhu", "älä puhu enää", "älä lue", "älä lue enää", "hiljene", "vaikene", "suu kiinni",
            "peruuta", "peru", "kumoa", "keskeytä", "pysäytä", "anna olla", "antaa olla", "ei mitään",
            "ei se mitään", "unohda", "unohda koko juttu", "ei tarvitse", "ei tarvitse jatkaa", "ei enää",
            "ei kiitos", "poikki",
        ],
        questionOpenings: ["älä", "mitä tapahtuu jos sanon", "mitä jos sanon", "miten sanotaan"])

    private static let interrupt = PhraseSet(
        phrases: ["lopeta", "stop", "stop stop", "stoppi", "seis"],
        whole: [
            "hiljaa", "ole hiljaa", "riittää", "se riittää", "jo riittää", "suu kiinni", "hys",
        ])

    private static let goodbye = PhraseSet(
        phrases: [
            "näkemiin", "hei hei", "moi moi", "heippa heippa", "moikka moikka", "kuulemiin", "hyvästi",
            "nähdään", "nähdään taas", "nähdään huomenna", "nähdään myöhemmin", "kuullaan",
            "kuullaan taas", "palaillaan", "palataan myöhemmin", "jutellaan myöhemmin",
            "puhutaan myöhemmin", "siinä kaikki", "tässä kaikki", "se oli siinä", "siinä oli kaikki",
            "se oli kaikki", "tämä oli tässä", "lopetetaan tähän", "lopetellaan tähän", "päätä keskustelu",
            "päätetään keskustelu", "sulje keskustelu", "keskustelu päättyy", "hyvää päivänjatkoa",
            "mukavaa päivänjatkoa", "hyvää illanjatkoa", "hyvää viikonloppua", "mun pitää mennä",
            "minun pitää mennä", "minun täytyy mennä", "mun täytyy mennä", "mun pitää nyt mennä",
            "minun täytyy nyt mennä", "mun pitää lähteä", "minun täytyy lähteä", "pitää tästä mennä",
            "täytyy tästä lähteä",
        ],
        whole: [
            "heippa", "moikka", "heido", "tsau", "adios", "hyvää yötä", "öitä", "hyvää illanjatkoa hei",
            "pitää mennä", "täytyy mennä", "pitää lähteä", "täytyy lähteä", "lähden nyt", "ei muuta",
            "ei muuta kiitos", "en tarvitse muuta", "olen lopettanut tältä erää",
        ],
        around: [
            "kiitos", "kiitti", "kiitoksia", "paljon", "oikein", "ja", "no", "joo", "juu", "ok", "okei",
            "nyt", "sitten", "niin", "hei", "moi", "avusta", "avustasi", "kaikesta", "tältä erää",
            "tällä kertaa", "tältä päivältä", "tänään", "näkemiin", "hei hei", "moi moi", "moikka",
            "heippa", "kuulemiin", "nähdään", "siinä kaikki", "hyvää päivänjatkoa", "hyvää yötä", "öitä",
            "hyvää illanjatkoa", "mukavaa päivänjatkoa",
        ],
        thanks: [
            "kiitos", "kiitti", "kiitoksia", "kiitos paljon", "paljon kiitoksia", "kiitti paljon",
            "kiitos avusta", "iso kiitos",
        ],
        ambiguous: [
            "siinä kaikki", "tässä kaikki", "se oli siinä", "siinä oli kaikki", "se oli kaikki", "nähdään",
            "mun pitää mennä", "minun pitää mennä", "minun täytyy mennä", "mun täytyy mennä",
            "mun pitää nyt mennä", "minun täytyy nyt mennä", "mun pitää lähteä", "minun täytyy lähteä",
        ],
        questionWords: [
            "miten", "kuinka", "missä", "minne", "mihin", "mistä", "milloin", "koska", "mitä", "mikä",
            "minkä", "miksi", "kuka", "kenen", "paljonko", "montako", "millä", "milloinka", "onko",
            "oliko", "että", "jos", "kun",
        ])

    private static let photo = PhraseSet(
        phrases: [
            "ota kuva", "ota valokuva", "ota foto", "ota otos", "ota kuva tästä", "ota kuva tuosta",
            "ota minusta kuva", "ota musta kuva", "ota meistä kuva", "ota minulle kuva", "ota mulle kuva",
            "nappaa kuva", "nappaa valokuva", "napsaise kuva", "napsauta kuva", "räpsäise kuva",
            "räpsää kuva", "räppää kuva", "otetaan kuva", "otatko kuvan", "ottaisitko kuvan",
            "voitko ottaa kuvan", "voisitko ottaa kuvan", "voitko ottaa valokuvan", "saisinko kuvan tästä",
            "valokuvaa tämä", "ota vaakakuva", "nappaa vaakakuva", "ota vaakasuuntainen kuva",
        ],
        whole: [
            "valokuva", "kuva tästä", "kuva kiitos", "ottaa kuva", "ota yksi", "kuvaa tämä kuvaksi",
        ],
        notBefore: ["näytöstä", "näytöltä", "ruudusta", "ruudulta"])

    private static let photoLandscape = PhraseSet(
        phrases: [
            "vaakakuva", "vaakakuvan", "vaakakuvana", "vaakasuunnassa", "vaakasuuntaisena",
            "vaakasuuntainen", "vaaka asennossa", "vaakatasossa", "vaakana",
        ])

    private static let photoSave = PhraseSet(
        phrases: [
            "tallenna", "tallenna se", "tallenna tämä", "tallenna kuva", "tallenna se kuva",
            "tallenna valokuva", "säästä se", "säästä kuva", "laita talteen", "laita se talteen",
            "ota talteen", "ota se talteen", "pistä talteen",
        ],
        around: [
            "ja", "sitten", "ja sitten", "vain", "pelkästään", "voitko", "voisitko", "laseilla",
            "mun laseilla", "minun laseillani", "näillä laseilla", "laseista", "kameralla", "minulle",
            "mulle", "puhelimeen", "puhelimeeni", "mun puhelimeen", "iphoneen", "kuviin", "kuviini",
            "valokuviin", "galleriaan", "myöhemmäksi", "tästä", "tuosta", "siitä", "minusta", "meistä",
        ])

    private static let newTopic = PhraseSet(
        phrases: [
            "uusi aihe", "uusi keskustelu", "vaihda aihetta", "vaihdetaan aihetta", "aloita alusta",
            "aloitetaan alusta", "aloitetaan puhtaalta pöydältä", "tyhjennä keskustelu",
            "pyyhi keskustelu", "nollaa keskustelu", "unohda tämä keskustelu", "unohda tuo keskustelu",
            "unohda tuo", "unohda äskeinen", "uusi juttu", "puhutaan jostain muusta", "jutellaan muusta",
            "toinen aihe",
        ],
        around: [
            "ok", "okei", "no", "niin", "hei", "nyt", "sitten", "kiitos", "kiitti", "voitko", "voisitko",
            "haluan", "haluaisin", "aloita", "aloitetaan", "otetaan", "joo", "ihan", "kokonaan", "jo",
            "voidaanko", "voisimmeko",
        ])

    private static let narrationStopNarrating = PhraseSet(
        phrases: [
            "lopeta kuvailu", "lopeta kuvaileminen", "lopeta kuvailemasta", "lakkaa kuvailemasta",
            "älä kuvaile", "kuvailu seis", "lopeta selostus", "lopeta selostaminen", "lopeta selostamasta",
            "lakkaa selostamasta", "älä selosta", "lopeta kertominen mitä näet", "älä kerro mitä näet",
            "selostus pois", "kuvailu pois",
        ])

    private static let narrationStop = PhraseSet(
        phrases: [
            "lopeta tarkkailu", "lopeta tarkkaileminen", "lopeta seuraaminen", "lopeta katsominen",
            "lopeta katseleminen", "lakkaa katsomasta", "lakkaa tarkkailemasta", "sammuta kuvailu",
            "sammuta selostus", "sammuta tarkkailu", "kytke tarkkailu pois", "tarkkailu pois",
        ],
        whole: [
            "älä katso", "älä katso enää", "älä tarkkaile", "älä seuraa", "älä enää tarkkaile",
            "lopeta katselu",
        ])

    private static let narrationStartNarrating = PhraseSet(
        phrases: [
            "aloita kuvailu", "käynnistä kuvailu", "ala kuvailla", "rupea kuvailemaan",
            "kuvaile mitä näet", "kuvaile minulle mitä näet", "kuvaile kaikki mitä näet",
            "kuvaile ympäristöä", "kuvaile kun kävelen", "jatka kuvailua", "kerro mitä näet koko ajan",
            "kerro mitä näet kun kävelen", "selosta mitä näet", "selosta ympäristöä", "aloita selostus",
            "käynnistä selostus", "ala selostaa", "kuvailu päälle", "selostus päälle",
            "aloita kuvailu uudestaan",
        ],
        whole: [
            "kuvaile koko ajan", "kuvaile lisää koko ajan", "selosta", "jatka selostamista",
        ])

    private static let narrationStart = PhraseSet(
        phrases: [
            "tarkkaile ympäristöä", "seuraa mitä näen", "pidä silmät auki", "aloita tarkkailu",
            "käynnistä tarkkailu", "ala tarkkailla", "vahdi ympäristöä", "pidä ympäristöä silmällä",
            "seuraa ympäristöä", "tarkkailu päälle",
        ],
        whole: [
            "tarkkaile", "aloita seuraaminen", "ala katsella", "jatka katsomista", "jatka tarkkailua",
            "katso koko ajan",
        ])

    private static let cameraQuestion = PhraseSet(
        phrases: [
            "mitä näet", "mitä sinä näet", "mitä sä näet", "mitä näet tässä", "mitä näkyy",
            "mitä tässä näkyy", "mitä tuolla näkyy", "näetkö tämän", "näetkö tuon", "näetkö tätä",
            "näetkö mitään", "näetkö jossain", "katso tätä", "katso tuota", "katso tänne", "katso tämä",
            "kato tätä", "kato tota", "vilkaise tätä", "vilkaise tuota", "tsekkaa tämä", "mitä katson",
            "mitä minä katson", "mitä mä katson", "mikä tämä on", "mikä tää on", "mikä tuo on",
            "mikä toi on", "mitä tämä on", "mitä tää on", "mitä tuo on", "mitä nämä ovat", "mikä nää on",
            "mitä nuo ovat", "mitä tässä on", "mitä tuossa on", "mitä tuolla on", "kerro mikä tämä on",
            "näytä minulle mitä näet", "mitä pidän kädessäni", "mitä minulla on kädessä",
            "mitä mulla on kädessä", "mitä on edessäni", "mitä edessäni on", "mitä mun edessä on",
            "edessäni oleva", "mitä ympärilläni on", "mitä on ympärilläni", "mitä mun ympärillä on",
            "vasemmalla puolellani", "oikealla puolellani", "mitä takanani on", "kuvaile tämä",
            "kuvaile tuo", "kuvaile tää", "kuvaile toi", "kuvaile mitä", "kuvaile huone",
            "kuvaile minulle tämä", "lue tämä", "lue tää", "lue tuo", "lue toi", "lue nämä",
            "lue tämä minulle", "lue tää mulle", "voitko lukea tämän", "voisitko lukea tämän",
            "lue kyltti", "lue tuo kyltti", "lue ruokalista", "lue etiketti", "lue teksti", "lue lappu",
            "mitä tässä lukee", "mitä tuossa lukee", "mitä siinä lukee", "mitä tuolla lukee",
            "mitä kyltissä lukee", "mitä etiketissä lukee", "mitä paketissa lukee", "mitä tässä sanotaan",
            "mitä tähän on kirjoitettu", "mitä siihen on kirjoitettu", "tunnista tämä", "tunnista tuo",
            "tunnistatko tämän", "millainen tämä on", "minkä merkkinen", "mitä merkkiä tämä on",
            "mikä merkki tämä on", "mikä malli tämä on", "mikä kasvi", "mikä tämä kasvi on", "mikä kukka",
            "mikä puu tämä on", "mikä lintu", "mikä eläin", "mikä ötökkä", "mikä hyönteinen",
            "mikä sieni tämä on", "mikä maalaus", "mikä taideteos", "kuka on maalannut", "kuka maalasi",
            "kuka on tehnyt tämän", "kuka tämän on valmistanut", "missä olen", "missä minä olen",
            "missä mä olen", "missä ollaan", "mikä rakennus", "mikä katu tämä on", "millä kadulla olen",
            "mikä kauppa tämä on", "mihin suuntaan", "kumpaan suuntaan", "kuinka kaukana", "miten pääsen",
            "missä on ovi", "missä ovi on", "missä on uloskäynti", "missä on sisäänkäynti",
            "missä on portaat", "mikä ruoka tämä on", "mikä annos tämä on", "paljonko kaloreita tässä",
            "montako kaloria tässä", "mitä ainesosia", "mitä tässä on sisällä", "mitä tämä sisältää",
            "paljonko tämä maksaa", "mitä tämä maksaa", "kuinka paljon tämä maksaa", "mikä on tämän hinta",
            "lue hinta", "skannaa tämä", "skannaa tuo", "skannaa koodi", "skannaa viivakoodi",
            "skannaa qr koodi", "lue qr koodi", "lue viivakoodi", "käännä tämä", "käännä tää",
            "käännä tuo", "käännä kyltti", "käännä ruokalista", "voitko kääntää tämän",
            "mitä kieltä tämä on", "millä kielellä tämä on", "mikä väri", "minkä värinen", "minkä värisiä",
            "minkä väriset", "mikä tämän väri on", "mikä seteli", "minkä arvoinen seteli", "mikä kolikko",
        ])

    private static let cameraPointing = PhraseSet(
        phrases: [
            "tämä tässä", "tää tässä", "tuo tuolla", "toi tuolla", "tuo tuossa", "toi tossa", "tässä näin",
            "tuolla noin", "tuossa noin", "tässä kädessäni", "tässä mun kädessä", "tätä tässä",
            "tuota tuolla", "juuri tässä", "just tässä", "tuolla päin", "tämä juttu tässä",
            "entä tämä tässä",
        ])

    private static let cameraShort = PhraseSet(
        phrases: [
            "mikä tämä", "mikä tää", "mikä tuo", "mikä toi", "mikäs tämä", "mikäs tuo", "kuvaile",
            "skannaa", "mitä tässä", "mitä tuossa", "mitä siellä",
        ],
        whole: [
            "tämä", "tää", "tuo", "toi", "nämä", "lue", "lue nyt", "katso", "kato", "katsos", "vilkaise",
            "näetkö", "näetkö sen", "missä olen nyt", "entä tämä", "entä tuo", "no tämä", "käännä",
            "tunnista", "mitäs tässä",
        ],
        longestUtterance: 3)

    private static let captionsStart = PhraseSet(
        phrases: [
            "tekstitys päälle", "tekstitykset päälle", "laita tekstitys päälle",
            "laita tekstitykset päälle", "pistä tekstitys päälle", "pane tekstitys päälle",
            "kytke tekstitys päälle", "aloita tekstitys", "käynnistä tekstitys", "näytä tekstitys",
            "näytä tekstitykset", "avaa tekstitys", "livetekstitys päälle", "laita livetekstitys päälle",
            "aloita livetekstitys", "käynnistä livetekstitys", "näytä livetekstitys", "päälle tekstitys",
            "haluan tekstityksen", "tekstitys käyntiin",
        ])

    private static let captionsStop = PhraseSet(
        phrases: [
            "tekstitys pois", "tekstitys pois päältä", "tekstitykset pois", "laita tekstitys pois",
            "laita tekstitykset pois", "kytke tekstitys pois", "sammuta tekstitys", "sammuta tekstitykset",
            "lopeta tekstitys", "piilota tekstitys", "piilota tekstitykset", "ota tekstitys pois",
            "sulje tekstitys", "sammuta livetekstitys", "lopeta livetekstitys", "livetekstitys pois",
            "ei enää tekstitystä", "tekstitys seis",
        ])

    private static let hintsStart = PhraseSet(
        phrases: [
            "aloita livevihjeet", "livevihjeet päälle", "laita livevihjeet päälle",
            "käynnistä livevihjeet", "kytke livevihjeet päälle", "vihjeet päälle", "laita vihjeet päälle",
            "aloita vihjeet", "käynnistä vihjeet", "kytke vihjeet päälle",
            "anna vihjeitä tässä palaverissa", "anna vihjeitä tässä kokouksessa",
            "vihjaa minulle tässä palaverissa", "vihjaa mulle tässä kokouksessa", "ala antaa vihjeitä",
            "rupea antamaan vihjeitä", "aloita vihjaaminen",
        ])

    private static let hintsStop = PhraseSet(
        phrases: [
            "lopeta vihjeet", "lopeta livevihjeet", "vihjeet pois", "livevihjeet pois",
            "vihjeet pois päältä", "laita vihjeet pois", "laita livevihjeet pois", "sammuta vihjeet",
            "sammuta livevihjeet", "kytke vihjeet pois", "kytke livevihjeet pois", "lopeta vihjaaminen",
            "lopeta vihjeiden antaminen", "ei enää vihjeitä", "älä anna enää vihjeitä",
        ])

    private static let hintsShow = PhraseSet(
        phrases: [
            "näytä vihje", "näytä vihjeet", "näytä vihje uudestaan", "näytä vihje uudelleen",
            "näytä vihjeet uudestaan", "näytä vihjeet uudelleen", "näytä viimeisin vihje",
            "näytä edellinen vihje", "näytä minulle vihje", "näytä mulle vihjeet", "tuo vihje takaisin",
            "tuo vihjeet takaisin",
        ])

    private static let hintsAbout = PhraseSet(
        phrases: [
            "kuuntele sanaa …", "tarkkaile sanaa …", "seuraa sanaa …", "vihjaa sanasta …",
            "vihjaa minulle sanasta …", "anna vihje sanasta …", "anna vihjeitä sanasta …",
            "anna vihjeitä aiheesta …", "vihjaa aiheesta …", "lisää avainsana …", "lisää vihjesana …",
        ])

    private static let talkThroughStart = PhraseSet(
        phrases: [
            "opasta minua", "opasta mua", "opasta minua tässä", "opasta mua tässä",
            "opasta minut tämän läpi", "opasta mut tämän läpi", "opasta minua tämän työn läpi",
            "opasta mua tämän työn läpi", "opasta minua vaihe vaiheelta", "opasta mua vaihe vaiheelta",
            "opasta minua toimenpiteen läpi", "ohjaa minut tämän läpi", "neuvo minua vaihe vaiheelta",
            "aloita ääniopastus", "käynnistä ääniopastus", "ääniopastus päälle",
            "laita ääniopastus päälle",
        ])

    private static let talkThroughStop = PhraseSet(
        phrases: [
            "lopeta ääniopastus", "ääniopastus pois", "sammuta ääniopastus", "laita ääniopastus pois",
            "lopeta opastus", "lopeta opastaminen", "lopeta minun opastaminen", "lopeta mun opastaminen",
            "lakkaa opastamasta", "älä opasta enää", "älä opasta minua", "ääniopastus seis",
        ])

    private static let talkThroughJustGo = PhraseSet(
        phrases: [
            "jatka kysymättä", "etene kysymättä", "jatka vain kysymättä", "jatka eteenpäin kysymättä",
            "siirry seuraavaan kysymättä", "mene eteenpäin kysymättä", "älä kysy joka kerta vaan jatka",
            "jatka äläkä kysy", "etene äläkä kysele", "älä kysy joka kerta", "älä kysele joka välissä",
        ])

    private static let liveStart = PhraseSet(
        phrases: [
            "aloita livekeskustelu", "aloita live keskustelu", "käynnistä livekeskustelu",
            "avaa livekeskustelu", "aloita liveistunto", "käynnistä liveistunto", "aloita live istunto",
            "aloita livechatti", "aloita livetila", "käynnistä livetila", "livekeskustelu päälle",
        ])

    private static let liveStartMode = PhraseSet(
        phrases: [
            "aloita …", "käynnistä …", "aloita tila …", "käynnistä tila …", "laita … päälle",
            "kytke … päälle",
        ])

    private static let stepNext = PhraseSet(
        phrases: [
            "seuraava", "seuraava vaihe", "seuraavaan", "seuraavaan vaiheeseen", "seuraava kohta", "jatka",
            "jatketaan", "eteenpäin", "mennään eteenpäin", "siirry seuraavaan",
        ])

    private static let stepRepeat = PhraseSet(
        phrases: [
            "toista", "toista vaihe", "toista se", "toista kohta", "sano uudestaan", "sano uudelleen",
            "sano se uudestaan", "uudestaan", "uudelleen", "vielä kerran", "lue uudestaan",
            "lue vaihe uudestaan", "mitä se oli",
        ])

    private static let whatWasThat = PhraseSet(
        phrases: [
            "mitä se oli", "mitä tuo oli", "mitä sanoit", "mitä sä sanoit", "mikä se oli", "mitä teit",
            "mitä sä teit", "mitä tapahtui", "sano se", "sano uudestaan", "sano se uudestaan", "toista se",
            "toista",
        ])

    private static let replyNod = PhraseSet(
        phrases: [
            "joo", "juu", "kyllä", "niin", "aivan", "mhm", "hmm", "mm", "ok", "okei", "hyvä", "selvä",
            "ymmärrän", "ymmärsin", "tajusin", "juuri niin", "totta", "tottakai", "totta kai",
            "aivan niin", "hienoa", "mahtavaa", "kiva", "mielenkiintoista", "aha", "ahaa", "just",
        ],
        around: ["oi", "ai", "no"])

    private static let replyWait = PhraseSet(
        phrases: [
            "odota", "odottakaa", "odota hetki", "odota vähän", "odota hetkinen", "odotas", "hetki",
            "hetkinen", "pieni hetki", "yksi hetki", "sekunti", "yksi sekunti", "minuutti",
            "yksi minuutti", "anna hetki", "anna minulle hetki", "anna minulle minuutti", "tauko",
        ],
        around: ["ei", "oi", "ai", "anteeksi", "sori", "no", "nyt"])

    private static let replyGoOn = PhraseSet(
        phrases: [
            "jatka", "jatka vain", "jatkakaa", "voit jatkaa", "jatka puhumista", "jatka lukemista",
            "kerro lisää", "anna mennä", "kuuntelen", "minä kuuntelen", "olen takaisin", "tulin takaisin",
        ],
        around: ["kiitos", "anteeksi", "sori", "nyt", "ole hyvä", "vain"])
}
