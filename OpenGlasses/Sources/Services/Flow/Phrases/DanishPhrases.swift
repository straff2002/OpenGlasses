// Written from docs/plans/OV-phrase-sheets/da.json by write-rows.py. Change the sheet, not this.

/// What a Danish speaker says for the everyday commands and the features (Plan OV).
enum DanishPhrases {
    typealias PhraseSet = CommandPhrases.PhraseSet

    static let row = CommandPhrases.Row(
        questionLeadIns: [
            "hvordan", "hvorfor", "hvorledes", "hvad sker der hvis", "hvad sker der når", "hvad hvis",
            "hvad betyder", "hvad gør", "hvad er det bedste", "er det muligt at", "kan man",
            "ved du hvordan", "ved du hvorfor", "hvad skal jeg sige for at", "hvad siger man for at",
            "hvad siger jeg for at", "hvornår skal man", "hvor kan man", "må man",
        ],
        wordsBefore: [
            "ok", "okay", "hey", "hej", "ja", "jo", "så", "nå", "øh", "øhm", "altså", "godt", "fint", "nu",
            "lige", "venligst", "please",
        ],
        wordsAfter: [
            "tak", "venligst", "nu", "lige", "er du sød", "er du rar", "tak skal du have", "med det samme",
            "please",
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
        ]).adding(CommandPhrases.lens(lens, articles: []))

    /// The lens's words. `CommandPhrases.lensRecipe` says which commands each is part of.
    private static let lens: [CommandPhrases.LensWord: [String]] = [
        .next: ["næste", "den næste", "videre", "frem"],
        .nextPage: ["næste side", "den næste side", "til næste side"],
        .nextLine: ["næste linje", "en linje frem"],
        .nextCard: ["næste kort", "det næste kort"],
        .done: [
            "færdig", "klaret", "udført", "så er det gjort", "det er gjort", "det er klaret",
            "jeg er færdig med det", "næste trin", "næste skridt", "marker som færdig",
            "markér som færdig",
        ],
        .skip: [
            "spring over", "spring det over", "spring den over", "spring trinnet over",
            "spring det her trin over", "spring dette trin over", "spring trin over",
        ],
        .back: ["tilbage", "gå tilbage", "forrige", "den forrige"],
        .previousPage: ["forrige side", "den forrige side", "en side tilbage"],
        .previousLine: ["forrige linje", "en linje tilbage"],
        .previousCard: ["forrige kort", "det forrige kort", "sidste kort"],
        .previousStep: ["forrige trin", "et trin tilbage", "forrige skridt", "et skridt tilbage"],
        .briefing: [
            "hvad er der nyt", "er der noget nyt", "noget nyt", "hvad nyt", "opdater mig",
            "sæt mig ind i det", "har du noget til mig", "er der noget til mig", "hvad er der klar",
            "hvad ligger der klar", "vis min briefing", "min briefing", "vis oversigten",
        ],
        .close: ["luk", "luk den", "luk det", "luk ned for den", "luk lige"],
        .hide: [
            "skjul det", "skjul den", "gem det væk", "gem den væk", "fjern det", "fjern den",
            "væk med det", "tag det væk",
        ],
        .clear: ["ryd", "ryd det", "ryd skærmen", "slet det fra skærmen"],
        .closePage: ["luk siden", "luk den side"],
        .exit: ["afslut", "annuller", "gå ud", "forlad menuen"],
        .showAnswerAgain: [
            "vis det igen", "vis mig det igen", "vis igen", "vis det en gang til", "vis svaret",
            "vis mig svaret", "vis svaret igen", "vis det sidste svar", "vis det seneste svar",
            "tilbage til svaret", "gå tilbage til svaret", "vis samtalen", "vis mig samtalen",
            "få svaret tilbage", "hent svaret frem",
        ],
        .earlierAnswer: [
            "tidligere svar", "forrige svar", "det forrige svar", "vis det forrige svar",
            "vis mig det forrige svar", "svaret før", "svaret før det", "tidligere", "det tidligere svar",
        ],
        .latestAnswer: [
            "nyeste", "det nyeste", "nyeste svar", "det nyeste svar", "seneste svar",
            "vis det nyeste svar", "tilbage til det nyeste", "tilbage til det seneste svar",
        ],
        .sayAgain: [
            "sig det igen", "sig det en gang til", "sig det lige igen", "kan du sige det igen",
            "vil du gentage det", "gentag lige det",
        ],
        .openMenu: [
            "menu", "vis menuen", "vis menu", "åbn menuen", "åbn menu", "hent menuen frem",
        ],
        .showToday: [
            "vis min dag", "vis mig min dag", "vis i dag", "vis mig i dag", "vis dagen i dag",
        ],
        .stop: ["stop", "stands", "hold op"],
        .stopVideo: [
            "stop videoen", "stop video", "sluk videoen", "luk videoen", "stop klippet",
        ],
        .stopTeleprompter: [
            "stop teleprompteren", "stop teleprompter", "luk teleprompteren", "luk teleprompter",
            "sluk teleprompteren", "afslut teleprompteren",
        ],
        .dismiss: [
            "afvis", "afvis den", "afvis det", "væk med den", "smid den væk", "det skal jeg ikke bruge",
        ],
        .later: [
            "senere", "ikke nu", "vent til senere", "mind mig om det senere", "påmind mig senere",
            "tag den senere",
        ],
        .notUseful: [
            "ikke nyttigt", "det er ikke nyttigt", "det var ikke nyttigt", "ikke brugbart",
            "det kan jeg ikke bruge til noget", "det hjalp ikke", "ikke relevant",
        ],
        .readMessage: [
            "læs den", "læs den op", "læs den højt", "læs beskeden", "læs beskeden op",
            "læs beskeden højt", "læs den for mig", "læs beskeden for mig",
        ],
        .sendOnPhone: [
            "send det på min telefon", "send den på min telefon", "send det på telefonen",
            "send på telefonen", "send det fra min telefon", "læg den klar på min telefon",
            "læg det over på min telefon",
        ],
        .pause: [
            "pause", "sæt på pause", "hold pause", "vent", "vent lidt", "vent lige", "et øjeblik",
            "lige et øjeblik",
        ],
        .resume: ["fortsæt", "genoptag", "kør videre", "bliv ved", "læs videre", "afspil"],
        .restart: [
            "forfra", "start forfra", "begynd forfra", "fra begyndelsen", "fra starten",
            "tilbage til starten", "tilbage til toppen", "fra toppen",
        ],
        .faster: [
            "hurtigere", "lidt hurtigere", "gå hurtigere", "skru op for farten", "sæt farten op",
        ],
        .slower: [
            "langsommere", "lidt langsommere", "gå langsommere", "sæt farten ned", "for hurtigt",
            "det går for hurtigt",
        ],
        .zoomIn: ["zoom ind", "tættere på", "forstør", "forstør det", "gør det større"],
        .zoomOut: ["zoom ud", "længere væk", "formindsk", "gør det mindre"],
        .wholePage: ["hele siden", "vis hele siden", "vis mig hele siden", "fuld side"],
        .up: ["op", "ryk op", "gå op", "rul op", "opad"],
        .down: ["ned", "ryk ned", "gå ned", "rul ned", "nedad"],
        .left: ["venstre", "til venstre", "ryk til venstre", "gå til venstre"],
        .right: ["højre", "til højre", "ryk til højre", "gå til højre"],
        .topLeft: [
            "øverst til venstre", "øverste venstre hjørne", "venstre øverste hjørne", "oppe til venstre",
            "øverste venstre",
        ],
        .topRight: [
            "øverst til højre", "øverste højre hjørne", "højre øverste hjørne", "oppe til højre",
            "øverste højre",
        ],
        .bottomLeft: [
            "nederst til venstre", "nederste venstre hjørne", "venstre nederste hjørne",
            "nede til venstre", "nederste venstre",
        ],
        .bottomRight: [
            "nederst til højre", "nederste højre hjørne", "højre nederste hjørne", "nede til højre",
            "nederste højre",
        ],
        .nextDiagram: [
            "næste diagram", "det næste diagram", "næste tegning", "den næste tegning", "næste figur",
            "den næste figur", "et andet diagram",
        ],
        .showPage: [
            "vis siden", "vis mig siden", "siden", "side", "vis billedet", "vis mig billedet", "billedet",
        ],
        .readPage: [
            "læs det", "læs", "læs op", "læs teksten", "vis teksten", "teksten", "tekst",
        ],
        .closeUp: [
            "nærbillede", "vis nærbilledet", "vis et nærbillede", "se nærmere", "se nærmere på det",
            "kig nærmere", "helt tæt på",
        ],
        .rightHalf: [
            "højre halvdel", "den højre halvdel", "vis højre halvdel", "højre side af siden",
        ],
        .leftHalf: [
            "venstre halvdel", "den venstre halvdel", "vis venstre halvdel", "venstre side af siden",
        ],
        .goToBottom: [
            "helt ned", "gå helt ned", "til bunden", "gå til bunden", "gå ned i bunden", "bunden af siden",
            "nederst på siden", "rul ned til bunden",
        ],
        .rows: [
            "rækker", "rækkerne", "vis rækkerne", "vis mig rækkerne", "vis tabellen som rækker",
            "læs tabellen", "tabellens rækker",
        ],
        .showRow: ["vis række …", "vis rækken …", "vis mig række …", "vis …", "vis mig …"],
        .zoomInto: [
            "zoom ind på …", "zoom ind til …", "forstør …", "tættere på …", "gå tættere på …",
        ],
        .diagramAt: [
            "det … diagram", "… diagram", "den … tegning", "… tegning", "den … figur", "… figur",
            "det … billede", "den …", "det …", "den til …", "den i …",
        ],
        .placeTable: ["tabel", "tabellen"],
        .placeDiagram: [
            "diagram", "diagrammet", "tegning", "tegningen", "figur", "figuren", "billede", "billedet",
        ],
        .placeTop: ["toppen", "øverst", "øverst i midten", "den øverste del", "øverste del"],
        .placeLeft: ["venstre", "venstre side", "venstre del", "den venstre side"],
        .placeMiddle: ["midten", "i midten", "midt på", "midterste del"],
        .placeRight: ["højre", "højre side", "højre del", "den højre side"],
        .placeBottom: [
            "bunden", "nederst", "nederst i midten", "den nederste del", "nederste del",
        ],
        .positionTop: ["øverste", "øvre"],
        .positionBottom: ["nederste", "nedre"],
        .positionLeft: ["venstre", "til venstre"],
        .positionRight: ["højre", "til højre"],
        .positionFirst: ["første", "1"],
        .positionSecond: ["anden", "andet", "2"],
        .positionThird: ["tredje", "3"],
        .positionLast: ["sidste"],
    ]

    private static let stop = PhraseSet(
        phrases: [
            "stop", "stop stop", "stop nu", "stop så", "stop lige", "hold mund", "hold nu mund",
            "hold din mund", "ti stille", "vær stille", "vær nu stille", "hold op med at snakke",
            "hold op med at tale", "stop med at snakke", "stop med at tale", "stoppe med at snakke",
            "stoppe med at tale", "hold op med at læse", "stop med at læse", "stop oplæsningen",
            "glem det bare", "nej glem det", "vil du stoppe", "kan du stoppe", "vil du tie stille",
            "kan du tie stille", "hold bøtte", "klap i",
        ],
        whole: [
            "hold op", "hold nu op", "hold så op", "så hold dog op", "stille", "stille tak", "så stille",
            "stop tak", "nok", "så er det nok", "det er nok", "det er nok nu", "nu er det nok",
            "tak det er nok", "det rækker", "annuller", "annuller det", "annuller lige", "afbryd",
            "afbryd det", "glem det", "ah glem det", "lige meget", "det er lige meget", "ikke noget",
            "det var ikke noget", "lad være", "lad nu være", "lad det være", "lad være med det", "stands",
            "shh", "tys", "så tier du", "stoppe",
        ],
        joinedEndings: ["nu"],
        questionOpenings: [
            "kan du stoppe med", "vil du stoppe med", "kan du lige stoppe med", "kunne du stoppe med",
        ])

    private static let interrupt = PhraseSet(
        phrases: ["stop", "stop stop"],
        whole: [
            "hold op", "stille", "ti stille", "hold mund", "nok", "så er det nok", "tys", "shh",
        ])

    private static let goodbye = PhraseSet(
        phrases: [
            "farvel", "farvel farvel", "hej hej", "hej hej med dig", "vi ses", "vi ses senere",
            "vi ses i morgen", "vi ses snart", "på gensyn", "vi snakkes", "vi snakkes ved", "snakkes",
            "snakkes ved", "vi tales ved", "vi høres ved", "vi taler sammen senere", "hav det godt",
            "hav det rigtig godt", "ha det godt", "kan du ha det godt", "ha en god dag", "hav en god dag",
            "det var det", "det var alt", "det var det hele", "det var så det", "det var alt for nu",
            "det var alt for i dag", "jeg tror det var det", "jeg tror det var alt", "jeg er færdig",
            "nu er jeg færdig", "jeg er færdig for i dag", "afslut samtalen", "afslut samtale",
            "slut samtalen", "samtalen er slut", "jeg skal gå", "jeg skal gå nu", "jeg må gå",
            "jeg må gå nu", "jeg er nødt til at gå", "jeg skal af sted", "jeg må af sted",
            "jeg skal videre", "jeg må videre", "jeg skal løbe", "jeg må løbe", "jeg løber nu",
            "jeg smutter", "jeg smutter nu", "jeg stikker af nu", "tak for i dag", "tak for denne gang",
        ],
        whole: [
            "godnat", "god nat", "sov godt", "hej så", "nå hej", "farvel så", "ses", "tak hej",
            "tak for nu", "god aften", "hav en god aften", "god weekend", "nu går jeg", "jeg går nu",
            "ikke mere i dag", "ikke mere for nu", "bye bye",
        ],
        around: [
            "tak", "mange", "tusind", "skal", "du", "have", "for", "hjælpen", "hjælp", "i", "dag", "nu",
            "så", "ok", "okay", "godt", "fint", "det", "var", "alt", "hele", "farvel", "hej", "vi", "ses",
            "snakkes", "ved", "senere", "god", "dejlig", "fortsat", "rigtig", "aften", "weekend", "nat",
            "eftermiddag", "formiddag", "morgen", "og", "lige", "måde", "lige måde", "med", "dig", "en",
            "ha", "hav", "mand", "da", "jo", "kammerat", "ven",
        ],
        thanks: [
            "tak", "mange tak", "tusind tak", "tak skal du have", "tak for hjælpen", "tak for det",
            "selv tak",
        ],
        ambiguous: [
            "det var det", "det var alt", "jeg er færdig", "jeg skal gå", "jeg må gå", "jeg skal videre",
            "jeg må videre", "jeg skal af sted", "jeg skal løbe",
        ],
        questionWords: [
            "hvordan", "hvor", "hvornår", "hvad", "hvorfor", "hvem", "hvilken", "hvilket", "hvilke", "om",
            "at", "hvis", "når", "er", "skal", "kan", "må", "mon",
        ])

    private static let photo = PhraseSet(
        phrases: [
            "tag et billede", "tag et foto", "tag billede", "tag foto", "tag et billede mere",
            "tag et nyt billede", "tag lige et billede", "tag lige et foto", "tag et hurtigt billede",
            "tag et billed", "knips et billede", "knips et foto", "fotografer det", "fotografer det her",
            "fotografer dette", "kan du tage et billede", "kan du tage et foto",
            "kan du lige tage et billede", "vil du tage et billede", "vil du lige tage et billede",
            "vil du tage et foto", "kunne du tage et billede", "må jeg få et billede",
            "tag et liggende billede", "tag et vandret billede", "tag et liggende foto",
            "tag et vandret foto", "knips et liggende billede",
        ],
        whole: [
            "tage et billede", "knips", "foto", "fotografer", "billede nu", "tag billedet",
        ],
        notBefore: ["ned"])

    private static let photoLandscape = PhraseSet(
        phrases: [
            "på tværs", "liggende billede", "liggende foto", "vandret billede", "vandret foto",
            "liggende format", "i liggende format", "i vandret format", "i bredformat",
            "i landskabsformat", "i landskabstilstand",
        ])

    private static let photoSave = PhraseSet(
        phrases: [
            "gem det", "gem den", "gem billedet", "gem fotoet", "gem det billede", "gem det foto", "gem",
            "gem det hos mig", "gemme det", "gemme billedet", "behold det", "behold billedet",
            "arkiver det",
        ],
        around: [
            "og", "og så", "så", "bagefter", "derefter", "kun", "bare", "lige", "med mine briller",
            "med brillerne", "med kameraet", "fra mine briller", "af det her", "af det", "af mig", "af os",
            "lokalt", "på telefonen", "på min telefon", "på min iphone", "i fotos", "i mine billeder",
            "i mine fotos", "i kamerarullen", "i mit galleri", "i galleriet", "til mig", "til senere",
            "kan du", "vil du",
        ])

    private static let newTopic = PhraseSet(
        phrases: [
            "nyt emne", "et andet emne", "skift emne", "skifte emne", "ny samtale", "en ny samtale",
            "ny chat", "start forfra", "begynd forfra", "starte forfra", "begynde forfra",
            "start en ny samtale", "ryd samtalen", "slet samtalen", "nulstil samtalen", "ryd chatten",
            "glem den her samtale", "glem denne samtale", "glem vores samtale",
            "glem hvad vi har snakket om", "ny snak", "frisk start",
        ],
        around: [
            "en", "et", "lad", "os", "så", "nu", "tak", "ok", "okay", "hej", "hey", "kan", "vi", "du",
            "jeg", "vil", "gerne", "skal", "start", "starte", "begynd", "begynde", "lige", "bare", "med",
            "ja", "venligst", "snakke", "tale", "om", "noget", "godt", "fint", "please", "have", "helt",
            "få", "tage", "på",
        ])

    private static let narrationStopNarrating = PhraseSet(
        phrases: [
            "stop med at beskrive", "stop med at beskrive det", "stop beskrivelsen",
            "hold op med at beskrive", "stop med at fortælle hvad du ser",
            "hold op med at fortælle hvad du ser", "lad være med at beskrive", "beskriv ikke mere",
            "du skal ikke beskrive mere", "ikke mere beskrivelse", "stop med at kommentere",
            "hold op med at kommentere", "stop kommentaren", "stop fortællingen",
            "fortæl ikke hvad du ser", "sig ikke hvad du ser",
        ])

    private static let narrationStop = PhraseSet(
        phrases: [
            "stop med at holde øje", "hold op med at holde øje", "stop med at kigge",
            "hold op med at kigge", "stop med at se med", "hold op med at se med", "stop med at følge med",
            "stop overvågningen", "slå overvågningen fra", "slå beskrivelsen fra", "sluk for beskrivelsen",
            "slå beskrivelse fra", "sluk beskrivelsen",
        ],
        whole: [
            "kig ikke mere", "lad være med at kigge", "stop overvågning", "se ikke mere med",
        ])

    private static let narrationStartNarrating = PhraseSet(
        phrases: [
            "begynd at beskrive", "start med at beskrive", "begynd med at beskrive", "start beskrivelsen",
            "slå beskrivelsen til", "tænd for beskrivelsen", "beskriv hvad du ser",
            "beskriv alt hvad du ser", "beskriv løbende", "beskriv omgivelserne",
            "beskriv det mens jeg går", "fortæl mig hvad du ser mens jeg går",
            "fortæl løbende hvad du ser", "bliv ved med at beskrive", "fortsæt med at beskrive",
            "begynd at fortælle hvad du ser", "start med at fortælle hvad du ser", "begynd at kommentere",
            "kommenter hvad du ser", "sig hvad du ser",
        ],
        whole: ["beskriv løs", "beskriv bare", "bare beskriv"])

    private static let narrationStart = PhraseSet(
        phrases: [
            "begynd at holde øje", "start med at holde øje", "hold øje med omgivelserne",
            "hold øje med mine omgivelser", "hold øje med hvad der sker", "begynd at kigge med",
            "kig med mig", "se med mig", "følg med i hvad jeg ser", "bliv ved med at kigge",
            "fortsæt med at holde øje", "bliv ved med at holde øje", "slå overvågningen til",
            "begynd at se med",
        ],
        whole: [
            "kig med", "se med", "hold øje", "følg med", "start overvågning", "fortsæt med at kigge",
        ])

    private static let cameraQuestion = PhraseSet(
        phrases: [
            "kig på det her", "kig på det", "kig på den her", "kig på den", "kig på dette",
            "kig lige på det", "se på det her", "se på det", "se på den her", "se lige på det her",
            "tag et kig", "kig engang", "se engang", "prøv at se", "prøv at kigge", "kan du se det her",
            "kan du se det", "kan du se den", "kan du se hvad", "kan du se om", "kan du se nogen",
            "kan du se noget", "ser du det her", "ser du noget", "hvad ser du", "hvad kan du se",
            "hvad du kan se", "fortæl mig hvad du ser", "hvad kigger jeg på", "hvad er det jeg kigger på",
            "hvad ser jeg", "hvad er det jeg ser på", "hvad holder jeg", "hvad har jeg i hånden",
            "hvad er det jeg har i hånden", "hvad står jeg med", "hvad er det her", "hvad er dette",
            "hvad er det der", "hvad er det for noget", "hvad er det for en", "hvad er det for et",
            "hvad er det her for noget", "hvad er det her for en", "hvad er det her for et",
            "hvad er disse", "hvad er de her", "hvad er de der", "beskriv det her", "beskriv dette",
            "beskriv hvad der er", "beskriv hvad der står", "beskriv rummet", "beskriv billedet",
            "foran mig", "lige foran mig", "omkring mig", "rundt om mig", "til venstre for mig",
            "til højre for mig", "læs det her", "læs dette", "læs det op", "læs det for mig",
            "læs det højt", "læs lige det", "læs skiltet", "læs mig skiltet", "læs menuen",
            "læs menukortet", "læs etiketten", "læs mærkaten", "læs teksten", "læs hvad der står",
            "kan du læse det", "kan du læse hvad", "kan du læse den", "vil du læse det op",
            "hvad står der her", "hvad står der på det her", "hvad står der på den",
            "hvad står der på skiltet", "hvad står der på pakken", "hvad står der på dåsen",
            "hvad står der på flasken", "hvad står der på etiketten", "hvad står der skrevet",
            "hvad står der på det skilt", "genkend det her", "genkend den her", "kan du genkende",
            "identificer det her", "identificer dette", "hvilken slags", "hvad slags", "hvilket mærke",
            "hvilken model", "hvilken plante", "hvilken blomst", "hvilket træ", "hvilken fugl",
            "hvilket dyr", "hvilket insekt", "hvilken hund", "hvilket maleri", "hvilket kunstværk",
            "hvem har malet", "hvem har lavet det her", "hvem har lavet den", "hvor er jeg henne",
            "hvor står jeg", "hvilken bygning", "hvilken gade", "hvilken vej er jeg på", "hvilken butik",
            "hvilken vej skal jeg", "hvilken retning", "hvor langt er der", "hvordan kommer jeg",
            "hvor er døren", "hvor er udgangen", "hvor er indgangen", "hvor er trappen", "hvilken ret",
            "hvilken mad", "hvor mange kalorier", "hvilke ingredienser", "hvad er der i den her",
            "indeholder den", "hvad koster det her", "hvad koster den", "hvor meget koster det her",
            "hvor meget koster den", "hvad er prisen", "scan det her", "skan det her", "scan koden",
            "skan koden", "scan stregkoden", "skan stregkoden", "scan qr koden", "skan qr koden",
            "oversæt det her", "oversæt dette", "oversæt skiltet", "oversæt menuen", "oversæt menukortet",
            "hvilket sprog er det", "hvilket sprog står der", "hvilken farve", "hvad farve",
            "hvilke farver", "hvilken seddel", "hvilken mønt",
        ])

    private static let cameraPointing = PhraseSet(
        phrases: [
            "er det her", "det her er", "er de her", "de her er", "er dette", "dette er", "er det der",
            "hvad med den her", "hvad med det her", "om det her", "den her ting", "den der ting",
            "lige her", "herovre", "derovre", "den derovre", "den her i hånden", "i min hånd", "her foran",
            "der foran",
        ])

    private static let cameraShort = PhraseSet(
        phrases: [
            "hvad er det", "hvad er den", "hvad er der", "hvad står der", "hvad siger den", "beskriv",
            "beskriv det", "scan", "skan", "scan den", "skan den", "læs lige", "kig lige", "se lige",
        ],
        whole: [
            "det her", "dette", "den her", "og det her", "og den her", "hvad med den", "læs", "kig", "se",
            "kan du se", "ser du", "hvor er jeg", "se her", "kig her", "og det der", "hvad så her",
        ],
        longestUtterance: 3)

    private static let captionsStart = PhraseSet(
        phrases: [
            "slå undertekster til", "slå underteksterne til", "undertekster til",
            "slå lige undertekster til", "tænd for undertekster", "tænd for underteksterne",
            "tænd undertekster", "tænd underteksterne", "start undertekster", "start underteksterne",
            "vis undertekster", "vis underteksterne", "slå liveundertekster til",
            "slå live undertekster til", "start liveundertekster", "start live undertekster",
            "vis live undertekster", "sæt undertekster på", "begynd at tekste",
            "begynd at lave undertekster",
        ])

    private static let captionsStop = PhraseSet(
        phrases: [
            "slå undertekster fra", "slå underteksterne fra", "undertekster fra",
            "slå lige undertekster fra", "sluk for undertekster", "sluk for underteksterne",
            "sluk undertekster", "sluk underteksterne", "stop undertekster", "stop underteksterne",
            "skjul undertekster", "skjul underteksterne", "fjern underteksterne",
            "slå liveundertekster fra", "slå live undertekster fra", "stop live undertekster",
            "ikke flere undertekster", "stop med at tekste", "stop med at lave undertekster",
        ])

    private static let hintsStart = PhraseSet(
        phrases: [
            "slå livetip til", "slå live tip til", "livetip til", "start livetip", "start live tip",
            "tænd for livetip", "slå tip til", "start tip", "start med at give tip",
            "begynd at give mig tip", "giv mig tip under mødet", "giv mig tip til det her møde",
            "giv mig tip i dette møde", "giv mig tip i samtalen", "slå tippene til", "slå livetips til",
            "start livetips", "slå tips til",
        ])

    private static let hintsStop = PhraseSet(
        phrases: [
            "slå livetip fra", "slå live tip fra", "livetip fra", "stop livetip", "stop live tip",
            "sluk for livetip", "sluk livetip", "slå tip fra", "stop tip", "stop tippene",
            "slå tippene fra", "ikke flere tip", "stop med at give tip", "stop med at give mig tip",
            "afslut livetip", "hold op med at give tip", "slå livetips fra", "stop livetips",
            "slå tips fra", "stop tips", "ikke flere tips",
        ])

    private static let hintsShow = PhraseSet(
        phrases: [
            "vis tippet", "vis mig tippet", "vis tippet igen", "vis mig tippet igen",
            "vis tippet en gang til", "vis det sidste tip", "vis det seneste tip", "vis tip",
            "vis tippene", "vis mig tippene", "vis tippene igen", "vis livetip", "få tippet tilbage",
            "hent tippene frem", "vis tips", "vis mig tipsene", "vis tipsene", "vis livetips",
        ])

    private static let hintsAbout = PhraseSet(
        phrases: [
            "giv mig tip om …", "giv mig et tip om …", "giv tip om …", "tip mig om …", "lyt efter ordet …",
            "hold øje med ordet …", "læg mærke til ordet …", "giv mig tip når nogen siger …",
            "tilføj nøgleordet …", "giv mig tips om …",
        ])

    private static let talkThroughStart = PhraseSet(
        phrases: [
            "guid mig", "guid mig igennem det", "guid mig igennem det her", "guid mig igennem",
            "guide mig igennem det", "guid mig igennem opgaven", "guid mig gennem opgaven",
            "guid mig igennem proceduren", "guid mig gennem proceduren", "guid mig igennem jobbet",
            "guid mig trin for trin", "før mig igennem det", "før mig igennem trin for trin",
            "hjælp mig igennem det trin for trin", "tag det trin for trin med mig", "tal mig igennem det",
            "start trinvis guidning", "slå trinvis guidning til", "start guidningen",
        ])

    private static let talkThroughStop = PhraseSet(
        phrases: [
            "stop guidningen", "stop guidning", "stop trinvis guidning", "stop den trinvise guidning",
            "slå trinvis guidning fra", "slå guidningen fra", "sluk for guidningen", "afslut guidningen",
            "stop med at guide mig", "hold op med at guide mig", "du skal ikke guide mig mere",
            "guid mig ikke længere", "stop med at føre mig igennem",
        ])

    private static let talkThroughJustGo = PhraseSet(
        phrases: [
            "bare fortsæt uden at spørge", "fortsæt uden at spørge", "bare kør videre",
            "bare kør videre uden at spørge", "gå videre uden at spørge", "bare gå videre af dig selv",
            "du behøver ikke spørge hver gang", "du skal ikke spørge hver gang", "spørg ikke hver gang",
            "lad være med at spørge hver gang",
        ])

    private static let liveStart = PhraseSet(
        phrases: [
            "start en livesamtale", "start livesamtale", "start livesamtalen", "start en live samtale",
            "start live samtale", "begynd en livesamtale", "begynd en live samtale",
            "start en livesession", "start en live session", "start livesession", "start en live chat",
            "start livetilstand", "start live tilstand",
        ])

    private static let liveStartMode = PhraseSet(
        phrases: [
            "start …", "start … tilstand", "start tilstanden …", "begynd …", "slå … til",
        ],
        articles: ["den", "det", "en", "et"])

    private static let stepNext = PhraseSet(
        phrases: [
            "næste", "næste trin", "næste skridt", "det næste", "den næste", "videre", "gå videre",
            "kom videre", "fortsæt", "til næste trin", "videre til næste", "så videre",
        ])

    private static let stepRepeat = PhraseSet(
        phrases: [
            "gentag", "gentag det", "gentag trinnet", "gentag trin", "sig det igen", "sig det en gang til",
            "en gang til", "igen", "læs det igen", "læs trinnet igen", "læs det op igen", "hvad var det",
            "hvad sagde du", "forfra med trinnet",
        ])

    private static let whatWasThat = PhraseSet(
        phrases: [
            "hvad var det", "hvad var det nu", "hvad var det du sagde", "hvad sagde du",
            "hvad sagde du lige", "hvad har du gjort", "hvad gjorde du", "hvad gjorde du lige",
            "hvad skete der", "hvad er der sket", "sig det", "sig det bare", "sig det igen",
            "sig det en gang til", "gentag det",
        ])

    private static let replyNod = PhraseSet(
        phrases: [
            "ja", "jo", "jep", "mhm", "hmm", "mm", "okay", "ok", "godt", "fint", "jeg forstår", "forstået",
            "jeg er med", "det er klart", "klart", "selvfølgelig", "præcis", "netop", "nemlig", "rigtigt",
            "super", "fedt", "spændende", "interessant", "det giver mening",
        ],
        around: ["åh", "ah", "nå", "så", "øh"])

    private static let replyWait = PhraseSet(
        phrases: [
            "vent", "vent lidt", "vent lige", "vent lige lidt", "vent et øjeblik", "vent et sekund",
            "vent et minut", "lige et øjeblik", "et øjeblik", "øjeblik", "lige et sekund", "et sekund",
            "lige et minut", "et minut", "giv mig et øjeblik", "giv mig et sekund", "giv mig et minut",
            "pause",
        ],
        around: ["nej", "åh", "øh", "undskyld", "venligst", "lige", "hov"])

    private static let replyGoOn = PhraseSet(
        phrases: [
            "fortsæt", "fortsæt bare", "bare fortsæt", "du kan fortsætte", "du kan godt fortsætte",
            "snak videre", "tal videre", "læs videre", "videre", "kør videre", "gå videre", "jeg lytter",
            "jeg er tilbage", "genoptag",
        ],
        around: ["tak", "venligst", "undskyld", "nu", "bare", "så"])
}
