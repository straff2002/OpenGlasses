// Written from docs/plans/OV-phrase-sheets/nb.json by write-rows.py. Change the sheet, not this.

/// What a Norwegian speaker says for the everyday commands and the features (Plan OV).
enum NorwegianPhrases {
    typealias PhraseSet = CommandPhrases.PhraseSet

    static let row = CommandPhrases.Row(
        questionLeadIns: [
            "hvordan", "hvorfor", "hva skjer hvis", "hva skjer når", "hva betyr", "hva gjør", "hva om",
            "hvis jeg sier", "når jeg sier", "er det mulig å", "går det an å", "vet du hvordan",
            "hva er den beste måten å",
        ],
        wordsBefore: [
            "ok", "okei", "oki", "hei", "greit", "så", "nå", "da", "eh", "øh", "altså", "du",
            "vær så snill", "vær så snill og", "kan du", "kunne du", "vennligst",
        ],
        wordsAfter: [
            "takk", "tusen takk", "nå", "da", "er du snill", "vær så snill", "er du grei", "for meg",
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
        ]).adding(CommandPhrases.lens(lens, articles: ["den", "det", "de", "en", "et", "ei"]))

    /// The lens's words. `CommandPhrases.lensRecipe` says which commands each is part of.
    private static let lens: [CommandPhrases.LensWord: [String]] = [
        .next: ["neste", "videre", "den neste", "det neste"],
        .nextPage: [
            "neste side", "neste siden", "neste side takk", "bla om", "bla videre", "til neste side",
            "gå til neste side",
        ],
        .nextLine: ["neste linje", "neste linja", "ned en linje", "fremover"],
        .nextCard: ["neste kort", "neste kortet", "til neste kort"],
        .done: [
            "ferdig", "gjort", "utført", "fullført", "det er gjort", "jeg er ferdig", "neste trinn",
            "neste steg", "merk som ferdig", "marker som ferdig", "ferdig med den",
        ],
        .skip: [
            "hopp over", "hopp over det", "hopp over dette", "hopp over den", "hopp over trinnet",
            "hopp over dette trinnet", "hopp over steget",
        ],
        .back: ["tilbake", "gå tilbake", "forrige", "den forrige", "det forrige"],
        .previousPage: [
            "forrige side", "forrige siden", "en side tilbake", "bla tilbake", "tilbake en side",
        ],
        .previousLine: ["forrige linje", "forrige linja", "en linje tilbake", "opp en linje"],
        .previousCard: ["forrige kort", "forrige kortet"],
        .previousStep: [
            "forrige trinn", "forrige steg", "et trinn tilbake", "ett trinn tilbake", "ett steg tilbake",
        ],
        .briefing: [
            "hva er nytt", "noe nytt", "er det noe nytt", "oppdater meg", "er det noe til meg",
            "har du noe til meg", "briefing", "gi meg en briefing", "hva er klart", "hva er det neste",
            "vis oversikten",
        ],
        .close: ["lukk", "lukk det", "lukk den", "steng", "steng det"],
        .hide: ["skjul det", "skjul den", "legg det bort", "ta det bort", "ta den bort"],
        .clear: ["tøm", "fjern", "fjern det", "tøm skjermen"],
        .closePage: ["lukk siden", "steng siden", "lukk sida"],
        .exit: ["avslutt", "avbryt", "gå ut"],
        .showAnswerAgain: [
            "vis det igjen", "vis det en gang til", "vis meg det igjen", "vis svaret", "vis svaret igjen",
            "vis meg svaret", "vis meg svaret igjen", "vis det siste svaret igjen", "tilbake til svaret",
            "gå tilbake til svaret", "vis samtalen", "vis meg samtalen", "hent det tilbake",
            "hent svaret tilbake",
        ],
        .earlierAnswer: [
            "forrige svar", "forrige svaret", "vis forrige svar", "vis det forrige svaret",
            "tidligere svar", "tidligere", "svaret før", "svaret før det",
        ],
        .latestAnswer: [
            "siste svar", "siste svaret", "vis siste svar", "vis det siste svaret", "nyeste svar",
            "det nyeste svaret", "nyeste", "tilbake til det siste",
        ],
        .sayAgain: ["si det igjen", "si det en gang til", "si det på nytt", "gjenta det"],
        .openMenu: ["åpne menyen", "vis menyen", "meny", "menyen", "åpne meny", "vis meny"],
        .showToday: [
            "vis dagen min", "vis meg dagen min", "vis i dag", "vis meg i dag", "vis dagen i dag",
        ],
        .stop: ["stopp", "stans"],
        .stopVideo: [
            "stopp video", "stopp videoen", "stopp klippet", "stans videoen", "lukk videoen",
        ],
        .stopTeleprompter: [
            "stopp teleprompteren", "stopp teleprompter", "lukk teleprompteren", "avslutt teleprompteren",
            "slå av teleprompteren",
        ],
        .dismiss: ["avvis", "avvis det", "avvis den", "fjern kortet", "vekk med det"],
        .later: ["senere", "ikke nå", "minn meg på det senere", "ta det senere"],
        .notUseful: [
            "ikke nyttig", "det er ikke nyttig", "det var ikke nyttig", "det hjalp ikke", "ubrukelig",
        ],
        .readMessage: [
            "les den", "les den opp", "les det opp", "les opp", "les meldingen", "les meldingen for meg",
            "les opp meldingen",
        ],
        .sendOnPhone: [
            "send den på telefonen", "send det på telefonen", "send på telefonen",
            "send den fra telefonen", "send det fra telefonen min", "legg den på telefonen",
        ],
        .pause: ["pause", "sett på pause", "vent", "vent litt", "hold der"],
        .resume: ["fortsett", "gjenoppta", "les videre", "kjør videre", "spill av"],
        .restart: [
            "start på nytt", "start forfra", "begynn på nytt", "fra begynnelsen", "fra starten",
            "helt til toppen",
        ],
        .faster: ["raskere", "fortere", "øk farten", "litt fortere"],
        .slower: [
            "saktere", "langsommere", "senk farten", "litt saktere", "for fort", "det går for fort",
        ],
        .zoomIn: ["zoom inn", "nærmere", "forstørr", "zoom nærmere"],
        .zoomOut: ["zoom ut", "lenger ut", "forminsk"],
        .wholePage: ["hele siden", "vis hele siden", "hele sida", "full side"],
        .up: ["opp", "gå opp", "flytt opp", "bla opp"],
        .down: ["ned", "gå ned", "flytt ned", "bla ned"],
        .left: ["venstre", "til venstre", "gå til venstre", "flytt til venstre"],
        .right: ["høyre", "til høyre", "gå til høyre", "flytt til høyre"],
        .topLeft: [
            "øverst til venstre", "oppe til venstre", "øverste venstre hjørne", "venstre hjørne øverst",
        ],
        .topRight: [
            "øverst til høyre", "oppe til høyre", "øverste høyre hjørne", "høyre hjørne øverst",
        ],
        .bottomLeft: [
            "nederst til venstre", "nede til venstre", "nederste venstre hjørne", "venstre hjørne nederst",
        ],
        .bottomRight: [
            "nederst til høyre", "nede til høyre", "nederste høyre hjørne", "høyre hjørne nederst",
        ],
        .nextDiagram: [
            "neste diagram", "neste tegning", "neste figur", "et annet diagram", "en annen tegning",
            "en annen figur",
        ],
        .showPage: [
            "vis siden", "vis meg siden", "siden", "vis bildet", "vis meg bildet", "bildet",
        ],
        .readPage: ["les teksten", "les det", "les", "vis teksten", "teksten", "tekst"],
        .closeUp: [
            "nærbilde", "vis nærbilde", "vis meg nærbildet", "se nærmere", "ta en nærmere titt",
            "les det på nært hold",
        ],
        .rightHalf: [
            "høyre halvdel", "høyre halvdelen", "vis høyre halvdel", "den høyre halvdelen",
        ],
        .leftHalf: [
            "venstre halvdel", "venstre halvdelen", "vis venstre halvdel", "den venstre halvdelen",
        ],
        .goToBottom: [
            "gå til bunnen", "helt ned", "til bunnen", "nederst på siden", "bunnen av siden",
            "vis bunnen av siden",
        ],
        .rows: [
            "vis radene", "rader", "radene", "vis meg radene", "les tabellen", "vis tabellen som rader",
        ],
        .showRow: ["vis rad …", "vis meg rad …", "vis …", "vis meg …"],
        .zoomInto: [
            "zoom inn på …", "zoom inn mot …", "zoom inn i …", "forstørr …", "nærmere på …",
            "gå nærmere …",
        ],
        .diagramAt: [
            "… diagram", "… diagrammet", "… tegning", "… tegningen", "… figur", "… figuren", "den …",
            "det …",
        ],
        .placeTable: ["tabellen", "tabell"],
        .placeDiagram: ["diagrammet", "diagram", "tegningen", "tegning", "figuren", "figur"],
        .placeTop: ["toppen", "øverst", "øverste del", "øvre del"],
        .placeLeft: ["venstre side", "venstresiden", "venstre del"],
        .placeMiddle: ["midten", "i midten", "midt på", "midtpartiet"],
        .placeRight: ["høyre side", "høyresiden", "høyre del"],
        .placeBottom: ["bunnen", "nederst", "nederste del", "nedre del"],
        .positionTop: ["øverste", "øvre", "øverst"],
        .positionBottom: ["nederste", "nedre", "nederst"],
        .positionLeft: ["venstre", "til venstre"],
        .positionRight: ["høyre", "til høyre"],
        .positionFirst: ["første"],
        .positionSecond: ["andre"],
        .positionThird: ["tredje"],
        .positionLast: ["siste"],
    ]

    private static let stop = PhraseSet(
        phrases: [
            "stopp", "stopp stopp", "slutt å snakke", "slutt å prate", "slutt å lese", "stopp å snakke",
            "stopp å lese", "stopp opplesingen", "ikke snakk mer", "vær stille", "vær helt stille",
            "ti stille", "hold kjeft", "hysj",
        ],
        whole: [
            "slutt", "slutt nå", "slutt da", "slutt med det", "slutt med det der", "kan du slutte",
            "stille", "stille nå", "stille takk", "det holder", "det holder nå", "det er nok", "nok nå",
            "nok", "avbryt", "avbryt det", "glem det", "bare glem det", "glem det da", "ikke bry deg",
            "det var ingenting", "ingenting", "samme det", "dropp det", "bare dropp det", "kutt ut",
            "kutt", "la være", "la det være", "nei glem det", "stans", "stans det",
        ])

    private static let interrupt = PhraseSet(
        phrases: ["stopp", "stopp stopp"],
        whole: ["slutt", "stille", "hysj", "det holder", "nok nå", "stans"])

    private static let goodbye = PhraseSet(
        phrases: [
            "ha det bra", "ha det godt", "hadet bra", "hadet godt", "ha en fin dag videre", "farvel",
            "adjø", "morna", "på gjensyn", "vi snakkes", "vi snakkes senere", "vi prates",
            "snakkes senere", "prates senere", "snakk med deg senere", "vi ses", "vi sees",
            "vi ses senere", "vi sees senere", "ses senere", "det var alt", "det var alt for nå",
            "det var alt for i dag", "det var det hele", "det var det jeg lurte på",
            "jeg tror det var alt", "jeg er ferdig for i dag", "nå er jeg ferdig for i dag",
            "avslutt samtalen", "avslutt samtale", "avslutte samtalen", "jeg må gå", "nå må jeg gå",
            "jeg må stikke", "jeg må løpe", "jeg må dra", "jeg må av gårde",
        ],
        whole: [
            "ha det", "hade", "hadet", "ha en fin dag", "ha en god dag", "ha en fin kveld",
            "ha en god kveld", "ha en fin helg", "god helg", "god natt", "natta", "snakkes", "prates",
            "jeg logger av", "jeg gir meg", "nå gir jeg meg", "jeg stikker", "da stikker jeg",
            "ikke noe mer", "det var det", "det var det ja",
        ],
        around: [
            "takk", "tusen", "mange", "skal", "du", "ha", "det", "bra", "godt", "en", "et", "fin", "fint",
            "god", "dag", "kveld", "helg", "natt", "videre", "for", "i", "hjelpen", "alt", "sammen", "nå",
            "da", "så", "vel", "ok", "okei", "greit", "supert", "flott", "senere", "hei", "morna", "hadet",
            "farvel", "vi", "snakkes", "ses", "sees", "og", "meg",
        ],
        thanks: [
            "takk", "tusen takk", "mange takk", "takk skal du ha", "takk for hjelpen",
            "tusen takk for hjelpen", "takker",
        ],
        ambiguous: [
            "ha det bra", "ha det godt", "jeg må gå", "nå må jeg gå", "jeg må stikke", "jeg må løpe",
            "jeg må dra", "jeg må av gårde", "det var alt", "det var det hele", "det var det jeg lurte på",
            "vi ses", "vi sees", "vi snakkes", "vi prates",
        ],
        questionWords: [
            "hvordan", "hvor", "når", "hva", "hvorfor", "hvem", "hvilken", "hvilket", "hvilke", "om", "at",
            "skal", "vil", "kan", "bør", "å", "få", "ønsker", "håper", "sier",
        ])

    private static let photo = PhraseSet(
        phrases: [
            "ta et bilde", "ta bilde", "ta bildet", "ta et foto", "ta foto", "knips et bilde",
            "knips et foto", "ta et nytt bilde", "ta et bilde til", "ta et nytt foto", "ta meg et bilde",
            "tar du et bilde", "fotografer dette", "fotografer det", "fotografer det her",
            "kan du fotografere", "kunne du fotografere", "ta et liggende bilde", "ta et liggende foto",
            "knips et liggende bilde", "ta et stående bilde", "knips dette", "knips det her",
        ],
        whole: ["knips", "knips det", "fotografer", "ta bilder", "fotografere dette"],
        notBefore: ["av mobilskjermen", "av telefonskjermen"])

    private static let photoLandscape = PhraseSet(
        phrases: [
            "liggende bilde", "liggende foto", "i liggende format", "liggende format", "i liggende",
            "i bredformat", "i landskapsmodus",
        ])

    private static let photoSave = PhraseSet(
        phrases: [
            "lagre det", "lagre den", "lagre", "lagre bildet", "lagre fotoet", "arkiver det",
            "arkiver den", "arkiver", "arkiver bildet", "ta vare på det", "ta vare på den",
            "ta vare på bildet", "behold det", "behold bildet",
        ],
        around: [
            "og", "så", "deretter", "etterpå", "bare", "kan du", "kunne du", "vil du", "med brillene",
            "med brillene mine", "med kameraet", "fra brillene", "for meg", "til senere", "av dette",
            "av det", "av meg", "av oss", "lokalt", "på telefonen", "på telefonen min", "til telefonen",
            "til telefonen min", "på mobilen", "på mobilen min", "på iphonen", "i bilder", "til bilder",
            "i kamerarullen", "til kamerarullen", "i galleriet", "i biblioteket", "i bildebiblioteket",
        ])

    private static let newTopic = PhraseSet(
        phrases: [
            "nytt tema", "nytt emne", "ny samtale", "en ny samtale", "ny chat", "bytt tema", "bytt emne",
            "start på nytt", "begynn på nytt", "start forfra", "begynn forfra", "start med blanke ark",
            "blanke ark", "slett samtalen", "tøm samtalen", "fjern samtalen", "nullstill samtalen",
            "glem denne samtalen", "glem samtalen", "glem det vi snakket om", "glem alt vi har snakket om",
        ],
        around: [
            "en", "et", "kan", "du", "vi", "jeg", "vil", "ha", "la", "oss", "nå", "ok", "okei", "greit",
            "bare", "da", "så", "vær", "snill", "er", "takk", "start", "starte", "begynn", "begynne",
            "med", "til", "om", "på", "hei", "litt", "helt", "gjerne",
        ])

    private static let narrationStopNarrating = PhraseSet(
        phrases: [
            "slutt å beskrive", "stopp å beskrive", "stopp beskrivelsen", "slutt med beskrivelsen",
            "ikke beskriv", "ikke beskriv mer", "slutt å fortelle hva du ser", "ikke fortell hva du ser",
            "ikke si hva du ser", "slutt å si hva du ser", "slutt å kommentere", "stopp kommentarene",
            "stopp fortellingen",
        ])

    private static let narrationStop = PhraseSet(
        phrases: [
            "slutt å følge med", "stopp å følge med", "slutt å overvåke", "stopp overvåkingen",
            "slå av overvåkingen", "slå av beskrivelsen", "skru av beskrivelsen", "slå av synstolkingen",
            "stopp synstolkingen", "slutt å holde øye", "stopp scenebeskrivelsen", "slutt å kikke rundt",
        ],
        whole: ["slutt å se", "ikke se", "ikke se mer", "ikke følg med"])

    private static let narrationStartNarrating = PhraseSet(
        phrases: [
            "begynn å beskrive", "start beskrivelsen", "start beskrivelse", "beskriv det du ser",
            "beskriv hva du ser", "beskriv underveis", "beskriv omgivelsene underveis",
            "beskriv mens jeg går", "fortell hva du ser underveis", "begynn å fortelle hva du ser",
            "si hva du ser underveis", "fortsett å beskrive", "slå på beskrivelsen",
            "start beskrivelsen på nytt",
        ],
        whole: ["beskriv videre", "beskriv fortløpende", "slå på synstolkingen"])

    private static let narrationStart = PhraseSet(
        phrases: [
            "hold øye med omgivelsene", "følg med på omgivelsene", "begynn å følge med på omgivelsene",
            "overvåk omgivelsene", "start overvåkingen", "følg med på det jeg ser", "se det jeg ser",
            "hold utkikk", "hold øynene åpne", "start scenebeskrivelsen",
        ],
        whole: [
            "følg med", "begynn å følge med", "fortsett å følge med", "fortsett å se", "start å se",
            "slå på overvåkingen",
        ])

    private static let cameraQuestion = PhraseSet(
        phrases: [
            "hva ser du", "hva kan du se", "hva ser du her", "hva er det jeg ser på", "hva ser jeg på",
            "hva er dette", "hva er det her", "hva er det der", "hva er disse", "hva er de der",
            "hva holder jeg", "hva har jeg i hånden", "se på dette", "se på det her", "se på det der",
            "se her", "beskriv dette", "beskriv det her", "beskriv hva", "fortell meg hva du ser",
            "foran meg", "rundt meg", "les dette", "les det", "les det her", "les disse", "les dem",
            "les skiltet", "les menyen", "les etiketten", "hva står det", "hva står det her",
            "hva står det på", "hva står skrevet", "kan du lese dette", "kan du lese det",
            "identifiser dette", "identifiser det", "kjenner du igjen", "hva slags", "hvilket merke",
            "hvilken modell", "hvilken plante", "hvilken blomst", "hvilken fugl", "hvilket dyr",
            "hvilket insekt", "hvilket maleri", "hvem har malt", "hvem har laget", "hvor er jeg",
            "hvor er", "hvilken bygning", "hvilken gate", "hvilken butikk", "hvilken vei",
            "hvor langt er det dit", "hvordan kommer jeg", "hvilken mat", "hvilken rett",
            "hvor mange kalorier er det i", "hvilke ingredienser", "hva koster", "hva er prisen",
            "skann dette", "skann det her", "skann koden", "skann strekkoden", "skann qr",
            "oversett dette", "oversett det her", "oversett skiltet", "oversett menyen",
            "hvilket språk er", "hvilken farge", "ta en titt", "ta en kikk", "sjekk dette", "ser du dette",
            "ser du det her", "ser du noe", "ser du noen", "kan du se",
        ])

    private static let cameraPointing = PhraseSet(
        phrases: [
            "dette er", "det der er", "er dette", "er det her", "er det der", "er disse", "dette her",
            "den der", "den her", "de der", "disse her", "om dette", "om det her", "her er", "her borte",
            "der borte", "akkurat her", "rett her", "rett der",
        ])

    private static let cameraShort = PhraseSet(
        phrases: [
            "dette", "det der", "det her", "hva er det", "hva nå da", "les", "skann", "se", "kikk", "titt",
            "beskriv",
        ],
        whole: ["hva da", "og dette", "og det der"],
        longestUtterance: 3)

    private static let captionsStart = PhraseSet(
        phrases: [
            "slå på teksting", "start teksting", "start tekstingen", "slå på tekstingen",
            "skru på teksting", "skru på tekstingen", "sett på teksting", "sett på tekstingen",
            "teksting på", "vis teksting", "vis tekstingen", "start direkteteksting",
            "start direktetekstingen", "slå på direkteteksting", "skru på direkteteksting",
            "slå på undertekster", "begynn å tekste", "starte teksting", "starte tekstingen",
        ])

    private static let captionsStop = PhraseSet(
        phrases: [
            "stopp teksting", "stopp tekstingen", "slå av teksting", "slå av tekstingen",
            "skru av teksting", "skru av tekstingen", "teksting av", "skjul teksting", "skjul tekstingen",
            "avslutt teksting", "avslutt tekstingen", "fjern tekstingen", "stopp direkteteksting",
            "slå av direkteteksting", "skru av direkteteksting", "slå av undertekster", "slutt å tekste",
            "stoppe tekstingen",
        ])

    private static let hintsStart = PhraseSet(
        phrases: [
            "slå på direktetips", "start direktetips", "skru på direktetips", "start tips",
            "start tipsene", "start direktetipsene", "slå på tips", "slå på tipsene", "skru på tipsene",
            "direktetips på", "tips på", "begynn å gi meg tips", "gi meg tips i dette møtet",
            "gi meg tips under møtet", "hjelp meg med tips i møtet",
        ])

    private static let hintsStop = PhraseSet(
        phrases: [
            "stopp direktetips", "slå av direktetips", "skru av direktetips", "stopp tips",
            "stopp tipsene", "stopp direktetipsene", "slå av tips", "slå av tipsene", "skru av tipsene",
            "direktetips av", "tips av", "avslutt direktetips", "slutt å gi meg tips", "slutt med tipsene",
            "ikke flere tips",
        ])

    private static let hintsShow = PhraseSet(
        phrases: [
            "vis tips", "vis tipsene", "vis tipset", "vis meg tipset", "vis meg tipsene",
            "vis tipset igjen", "vis tipsene igjen", "vis det siste tipset", "hent tilbake tipset",
            "hent tilbake tipsene",
        ])

    private static let hintsAbout = PhraseSet(
        phrases: [
            "gi meg tips om …", "tips meg om …", "gi meg direktetips om …", "gi tips om …",
            "lytt etter ordet …", "hør etter ordet …", "følg med på ordet …", "legg til nøkkelordet …",
        ])

    private static let talkThroughStart = PhraseSet(
        phrases: [
            "veiled meg gjennom det", "veiled meg gjennom dette", "veiled meg gjennom jobben",
            "veiled meg gjennom denne jobben", "veiled meg gjennom prosedyren", "veiled meg",
            "veiled meg gjennom", "veiled meg trinn for trinn", "ta meg gjennom det",
            "ta meg gjennom det trinn for trinn", "guide meg gjennom det", "snakk meg gjennom det",
            "start muntlig veiledning", "start veiledningen", "slå på muntlig veiledning",
        ])

    private static let talkThroughStop = PhraseSet(
        phrases: [
            "stopp veiledningen", "stopp muntlig veiledning", "stopp den muntlige veiledningen",
            "slutt å veilede meg", "ikke veiled meg mer", "slå av veiledningen",
            "slå av muntlig veiledning", "avslutt veiledningen", "avslutt muntlig veiledning",
            "slutt å snakke meg gjennom det",
        ])

    private static let talkThroughJustGo = PhraseSet(
        phrases: [
            "bare gå videre", "fortsett uten å spørre", "gå videre uten å spørre",
            "bare gå videre uten å spørre", "ikke spør hver gang", "du trenger ikke spørre hver gang",
            "bare kjør på",
        ])

    private static let liveStart = PhraseSet(
        phrases: [
            "start en direktesamtale", "start direktesamtale", "start direktesamtalen",
            "begynn en direktesamtale", "start en direkteøkt", "start direkteøkt", "start direkteøkten",
            "start direktemodus", "start en live samtale", "start livemodus",
        ])

    private static let liveStartMode = PhraseSet(
        phrases: ["start …", "start modus …", "start … modus", "start modusen …"])

    private static let stepNext = PhraseSet(
        phrases: [
            "neste", "neste trinn", "neste steg", "neste punkt", "neste en", "gå videre", "videre",
            "fortsett",
        ])

    private static let stepRepeat = PhraseSet(
        phrases: [
            "gjenta", "gjenta det", "gjenta trinnet", "gjenta steget", "si det igjen",
            "si det en gang til", "en gang til", "igjen", "les det igjen", "les trinnet igjen",
            "hva var det",
        ])

    private static let whatWasThat = PhraseSet(
        phrases: [
            "hva var det", "hva var det der", "hva gjorde du", "hva gjorde du nå", "hva sa du", "si det",
            "si det igjen", "hva skjedde", "gjenta det",
        ])

    private static let replyNod = PhraseSet(
        phrases: [
            "ja", "jo", "jada", "jepp", "mhm", "hmm", "mm", "ok", "okei", "oki", "greit", "fint", "bra",
            "jeg forstår", "forstått", "skjønner", "jeg skjønner", "selvfølgelig", "klart", "akkurat",
            "nettopp", "nemlig", "riktig", "supert", "kult", "interessant", "det stemmer",
        ],
        around: ["åh", "ah", "nå", "så", "eh"])

    private static let replyWait = PhraseSet(
        phrases: [
            "vent", "vent litt", "vent et øyeblikk", "vent et sekund", "vent et minutt", "vent nå",
            "et øyeblikk", "øyeblikk", "bare et øyeblikk", "et sekund", "bare et sekund", "et minutt",
            "bare et minutt", "gi meg et øyeblikk", "gi meg et sekund", "gi meg et minutt", "pause",
        ],
        around: ["nei", "oi", "åh", "unnskyld", "beklager", "vær så snill", "litt", "eh"])

    private static let replyGoOn = PhraseSet(
        phrases: [
            "fortsett", "bare fortsett", "du kan fortsette", "snakk videre", "les videre", "videre",
            "gå videre", "kjør på", "jeg lytter", "jeg hører", "jeg er tilbake", "gjenoppta",
        ],
        around: ["takk", "vær så snill", "unnskyld", "beklager", "nå", "bare", "da"])
}
