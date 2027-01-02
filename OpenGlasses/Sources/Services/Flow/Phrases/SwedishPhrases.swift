// Written from docs/plans/OV-phrase-sheets/sv.json by write-rows.py. Change the sheet, not this.

/// What a Swedish speaker says for the everyday commands and the features (Plan OV).
enum SwedishPhrases {
    typealias PhraseSet = CommandPhrases.PhraseSet

    static let row = CommandPhrases.Row(
        questionLeadIns: [
            "hur gör jag", "hur gör man", "hur kan jag", "hur kan man", "hur ska jag", "hur ska man",
            "hur tar jag", "hur tar man", "hur säger jag", "hur säger man", "hur stänger jag",
            "hur stänger man", "hur avslutar jag", "hur avslutar man", "hur funkar", "hur fungerar",
            "hur får jag", "vad händer om", "vad händer när", "vad betyder", "vad gör", "varför",
            "går det att", "kan man", "är det möjligt att", "vet du hur", "vad är det bästa sättet att",
            "om jag säger", "när jag säger", "vad om",
        ],
        wordsBefore: [
            "ok", "okej", "okey", "hej", "så", "ja", "japp", "nu", "snälla", "tack", "bra", "eh", "öh",
            "alltså", "jaha", "du", "kan du", "vill du",
        ],
        wordsAfter: [
            "tack", "snälla", "nu", "då", "är du snäll", "på en gång", "direkt", "tack så mycket",
            "för mig",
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
        ]).adding(CommandPhrases.lens(lens, articles: ["den", "det", "de", "en", "ett"]))

    /// The lens's words. `CommandPhrases.lensRecipe` says which commands each is part of.
    private static let lens: [CommandPhrases.LensWord: [String]] = [
        .next: ["nästa", "näste", "vidare", "nästa tack"],
        .nextPage: [
            "nästa sida", "nästa sidan", "till nästa sida", "bläddra framåt", "bläddra till nästa sida",
        ],
        .nextLine: ["nästa rad", "nästa raden", "framåt", "en rad ner", "ner en rad"],
        .nextCard: ["nästa kort", "nästa kortet", "till nästa kort", "visa nästa kort"],
        .done: [
            "klart", "klar", "färdig", "färdigt", "det är klart", "nu är det klart", "det är gjort",
            "gjort", "nästa steg", "markera som klart", "markera som klar",
        ],
        .skip: [
            "hoppa över", "hoppa över det", "hoppa över den", "hoppa över steget",
            "hoppa över det här steget", "hoppa över detta steg", "skippa", "skippa det", "skippa steget",
        ],
        .back: ["tillbaka", "gå tillbaka", "bakåt", "backa", "föregående", "förra"],
        .previousPage: [
            "föregående sida", "förra sidan", "föregående sidan", "bläddra tillbaka", "en sida tillbaka",
            "tillbaka en sida",
        ],
        .previousLine: [
            "föregående rad", "förra raden", "en rad tillbaka", "tillbaka en rad", "en rad upp",
        ],
        .previousCard: [
            "föregående kort", "förra kortet", "föregående kortet", "ett kort tillbaka",
        ],
        .previousStep: [
            "föregående steg", "förra steget", "ett steg tillbaka", "tillbaka ett steg", "backa ett steg",
        ],
        .briefing: [
            "vad är nytt", "något nytt", "är det något nytt", "vad har hänt", "uppdatera mig",
            "sätt in mig i läget", "vad har jag på gång", "vad står på tur", "vad är nästa", "vad är redo",
            "är något redo", "något till mig", "har du något till mig", "visa översikten", "briefa mig",
        ],
        .close: ["stäng", "stäng den", "stäng det", "stäng fönstret"],
        .hide: [
            "dölj det", "dölj den", "göm det", "göm den", "lägg undan det", "lägg undan den",
            "ta bort det från skärmen",
        ],
        .clear: ["rensa", "rensa det", "rensa skärmen", "rensa bort det"],
        .closePage: ["stäng sidan", "stäng sida", "stäng den här sidan"],
        .exit: ["avsluta", "avbryt", "gå ur", "lämna", "gå ur menyn"],
        .showAnswerAgain: [
            "visa det igen", "visa den igen", "visa igen", "visa svaret", "visa svaret igen",
            "visa mig svaret", "visa det senaste svaret igen", "tillbaka till svaret",
            "gå tillbaka till svaret", "visa konversationen", "visa samtalet", "ta fram det igen",
            "ta tillbaka det", "ta tillbaka svaret",
        ],
        .earlierAnswer: [
            "förra svaret", "föregående svar", "föregående svaret", "visa förra svaret",
            "visa föregående svar", "svaret innan", "tidigare svar", "tidigare",
        ],
        .latestAnswer: [
            "senaste svaret", "senaste", "det senaste svaret", "visa senaste svaret",
            "tillbaka till senaste svaret", "nyaste", "nyaste svaret", "det nyaste svaret",
        ],
        .sayAgain: [
            "säg det igen", "säg det en gång till", "säg igen", "upprepa det", "ta om det",
        ],
        .openMenu: [
            "öppna menyn", "visa menyn", "meny", "menyn", "öppna meny", "visa meny", "ta fram menyn",
        ],
        .showToday: [
            "visa min dag", "visa mig min dag", "visa dagen", "visa idag", "visa dagens översikt",
        ],
        .stop: ["stopp", "stoppa", "sluta", "stanna"],
        .stopVideo: [
            "stoppa videon", "stäng videon", "stäng av videon", "avsluta videon", "stoppa video",
            "stoppa klippet", "stäng klippet",
        ],
        .stopTeleprompter: [
            "stoppa telepromptern", "stäng telepromptern", "stäng av telepromptern",
            "avsluta telepromptern", "stoppa teleprompter", "stäng teleprompter",
        ],
        .dismiss: [
            "avfärda", "avfärda det", "avfärda den", "avfärda kortet", "bort med det", "strunta i den",
            "det behövs inte",
        ],
        .later: [
            "senare", "inte nu", "ta det senare", "vi tar det senare", "påminn mig senare",
            "påminn mig om det senare",
        ],
        .notUseful: [
            "inte användbart", "inte till hjälp", "det är inte användbart", "det hjälpte inte",
            "inte hjälpsamt", "onödigt", "det var onödigt",
        ],
        .readMessage: [
            "läs meddelandet", "läs upp det", "läs upp meddelandet", "läs meddelandet för mig",
            "läs det för mig", "läs upp det för mig",
        ],
        .sendOnPhone: [
            "skicka det från min telefon", "skicka den från min telefon", "skicka från telefonen",
            "skicka det på telefonen", "lägg det på min telefon", "lägg den på telefonen",
        ],
        .pause: [
            "pausa", "paus", "vänta", "vänta lite", "vänta lite grann", "pausa telepromptern", "håll kvar",
        ],
        .resume: [
            "fortsätt", "kör vidare", "återuppta", "spela", "kör igen", "fortsätt läsa",
        ],
        .restart: [
            "börja om", "från början", "börja om från början", "börja från början", "till början",
            "tillbaka till början",
        ],
        .faster: [
            "snabbare", "fortare", "lite snabbare", "lite fortare", "öka farten", "öka hastigheten",
        ],
        .slower: [
            "långsammare", "lite långsammare", "sakta ner", "sakta in", "sänk farten", "för fort",
            "det går för fort", "för snabbt",
        ],
        .zoomIn: [
            "zooma in", "närmare", "förstora", "förstora det", "gå närmare", "zooma in lite",
        ],
        .zoomOut: ["zooma ut", "längre bort", "förminska", "förminska det", "zooma ut lite"],
        .wholePage: ["hela sidan", "visa hela sidan", "visa hela", "hela bladet"],
        .up: ["upp", "uppåt", "flytta upp", "gå upp", "scrolla upp"],
        .down: ["ner", "neråt", "nedåt", "flytta ner", "gå ner", "scrolla ner", "ned"],
        .left: [
            "vänster", "åt vänster", "till vänster", "flytta vänster", "gå till vänster",
        ],
        .right: ["höger", "åt höger", "till höger", "flytta höger", "gå till höger"],
        .topLeft: [
            "uppe till vänster", "längst upp till vänster", "överst till vänster", "övre vänstra hörnet",
            "vänstra övre hörnet",
        ],
        .topRight: [
            "uppe till höger", "längst upp till höger", "överst till höger", "övre högra hörnet",
            "högra övre hörnet",
        ],
        .bottomLeft: [
            "nere till vänster", "längst ner till vänster", "nederst till vänster", "nedre vänstra hörnet",
            "vänstra nedre hörnet",
        ],
        .bottomRight: [
            "nere till höger", "längst ner till höger", "nederst till höger", "nedre högra hörnet",
            "högra nedre hörnet",
        ],
        .nextDiagram: [
            "nästa diagram", "nästa ritning", "nästa figur", "nästa bild", "nästa schema", "annat diagram",
            "det andra schemat", "en annan ritning",
        ],
        .showPage: [
            "visa sidan", "visa mig sidan", "sidan", "visa bilden", "visa mig bilden", "bilden", "bild",
        ],
        .readPage: ["läs", "läs det", "läs texten", "läs upp", "visa texten", "texten", "text"],
        .closeUp: [
            "närbild", "visa närbild", "visa en närbild", "ta en närmare titt", "titta närmare",
            "titta närmare på det",
        ],
        .rightHalf: [
            "högra halvan", "höger halva", "visa högra halvan", "gå till högra halvan", "högra sidan",
        ],
        .leftHalf: [
            "vänstra halvan", "vänster halva", "visa vänstra halvan", "gå till vänstra halvan",
            "vänstra sidan",
        ],
        .goToBottom: [
            "längst ner", "gå längst ner", "scrolla längst ner", "till botten", "gå till botten",
            "slutet av sidan", "botten av sidan", "visa slutet av sidan",
        ],
        .rows: [
            "rader", "raderna", "visa raderna", "visa rader", "läs raderna", "läs tabellen",
            "visa tabellen som rader", "tabellrader",
        ],
        .showRow: ["visa raden …", "visa rad …", "visa mig raden …", "visa …", "visa mig …"],
        .zoomInto: ["zooma in på …", "zooma in …", "förstora …", "gå närmare …", "närmare …"],
        .diagramAt: [
            "… diagrammet", "… ritningen", "… figuren", "… bilden", "… diagram", "… ritning", "den …",
            "det …",
        ],
        .placeTable: ["tabellen", "tabell"],
        .placeDiagram: ["diagrammet", "diagram", "ritningen", "figuren", "bilden", "schemat"],
        .placeTop: ["toppen", "överkanten", "övre delen", "uppe", "överst"],
        .placeLeft: ["vänstra delen", "vänster sida", "vänstra kanten", "vänster"],
        .placeMiddle: ["mitten", "centrum", "mittdelen", "i mitten"],
        .placeRight: ["högra delen", "höger sida", "högra kanten", "höger"],
        .placeBottom: ["botten", "nederkanten", "nedre delen", "längst ner", "nere"],
        .positionTop: ["övre", "översta", "överst", "uppe", "längst upp"],
        .positionBottom: ["nedre", "nedersta", "understa", "nere", "längst ner"],
        .positionLeft: ["vänstra", "vänster", "till vänster"],
        .positionRight: ["högra", "höger", "till höger"],
        .positionFirst: ["första"],
        .positionSecond: ["andra"],
        .positionThird: ["tredje"],
        .positionLast: ["sista"],
    ]

    private static let stop = PhraseSet(
        phrases: [
            "stopp", "var tyst", "håll tyst", "var tyst nu", "tystna", "sluta prata", "sluta snacka",
            "sluta tala", "sluta läsa", "sluta läs", "sluta läsa upp", "håll käften",
        ],
        whole: [
            "sluta", "sluta nu", "sluta då", "snälla sluta", "sluta tack", "tyst", "tyst nu", "tyst tack",
            "stanna", "stanna där", "stoppa", "stoppa nu", "stoppa det", "avbryt", "avbryt det", "nog",
            "nog nu", "det är nog", "räcker", "det räcker", "det räcker nu", "det räcker så",
            "det räcker tack", "tack det räcker", "det är bra så", "lägg av", "lägg ner", "skit i det",
            "glöm det", "det var inget", "inget", "strunt samma", "strunta i det", "låt det vara",
            "nej sluta",
        ])

    private static let interrupt = PhraseSet(
        phrases: ["stopp", "stopp stopp"],
        whole: [
            "sluta", "tyst", "nog", "det räcker", "räcker", "stanna", "stoppa", "avbryt", "var tyst",
        ])

    private static let goodbye = PhraseSet(
        phrases: [
            "hej då", "hejdå", "adjö", "farväl", "ha det bra", "ha det gott", "ha det så bra",
            "ha det fint", "på återseende", "tjing tjing", "hej så länge", "vi ses sen", "vi hörs sen",
            "vi hörs imorgon", "vi pratar sen", "avsluta samtalet", "avsluta konversationen",
            "avsluta vårt samtal", "avsluta chatten", "nu drar jag", "nu sticker jag", "det var allt",
            "det är allt", "det var allt för nu", "det var allt för idag", "jag tror det var allt",
            "nu är jag färdig för idag", "jag måste gå", "jag måste dra", "jag måste sticka",
            "jag måste iväg", "jag måste kila", "vi ses", "vi ses imorgon", "vi ses senare", "vi hörs",
            "vi hörs senare", "vi pratar senare",
        ],
        whole: [
            "tjing", "tja då", "god natt", "godnatt", "sov gott", "ha en bra dag", "ha en fin dag",
            "ha en trevlig kväll", "ha en trevlig helg", "trevlig helg", "nu slutar vi", "nu är vi klara",
            "inget mer", "inget mer tack", "det var det", "det var det hela",
        ],
        around: [
            "tack", "så", "mycket", "för", "hjälpen", "allt", "nu", "då", "ok", "okej", "okey", "tja",
            "ja", "och", "idag", "den", "här", "gången", "länge", "ha", "det", "bra", "gott", "fint", "en",
            "ett", "trevlig", "fin", "dag", "kväll", "helg", "god", "natt", "hej", "hejdå", "vi", "ses",
            "hörs", "du", "var", "tusen", "jättemycket", "super", "tackar", "adjö", "ska", "kompis",
        ],
        thanks: [
            "tack", "tack så mycket", "tack ska du ha", "tackar", "tack för hjälpen", "tusen tack",
            "tack för det", "stort tack",
        ],
        ambiguous: [
            "det var allt", "det är allt", "det var allt för nu", "det var allt för idag",
            "jag tror det var allt", "nu är jag färdig för idag", "jag måste gå", "jag måste dra",
            "jag måste sticka", "jag måste iväg", "jag måste kila", "vi ses", "vi ses imorgon",
            "vi ses senare", "vi hörs", "vi hörs senare", "vi pratar senare",
        ],
        questionWords: [
            "hur", "var", "vart", "när", "vad", "varför", "vem", "vilken", "vilket", "vilka", "om", "att",
            "måste", "ska", "kan", "har", "tror", "vet",
        ])

    private static let photo = PhraseSet(
        phrases: [
            "ta en bild", "ta ett foto", "ta ett kort", "ta bild", "ta foto", "ta en till bild",
            "ta ett till foto", "ta en liggande bild", "ta ett liggande foto", "fota det här",
            "fota det där", "fota det", "fotografera det här", "fotografera det där", "fotografera det",
            "knäpp en bild", "knäpp ett foto", "knäpp ett kort", "knäpp en bild åt mig", "kan du fota",
            "kan du fotografera", "kan du plåta", "plåta det här",
        ],
        whole: [
            "fota", "fotografera", "knäpp", "knäppa", "plåta", "foto", "ta kort", "fota nu",
        ],
        notBefore: ["av skärmen", "av min skärm"])

    private static let photoLandscape = PhraseSet(
        phrases: [
            "liggande format", "liggande bild", "liggande foto", "liggande läge", "på bredden",
            "i bredformat", "landskapsformat", "landskapsläge",
        ])

    private static let photoSave = PhraseSet(
        phrases: [
            "spara den", "spara det", "spara bilden", "spara fotot", "spara kortet", "spara den här",
            "spara det här", "spara ner den", "spara undan den", "behåll den", "behåll bilden",
            "lagra den", "lagra bilden", "spara",
        ],
        around: [
            "och", "och sen", "sen", "sedan", "bara", "med glasögonen", "med mina glasögon", "med kameran",
            "från glasögonen", "från mina glasögon", "i telefonen", "på telefonen", "i min telefon",
            "på min telefon", "i mobilen", "på mobilen", "till telefonen", "till mobilen",
            "till min iphone", "i bilder", "till bilder", "bland bilderna", "i mina bilder",
            "i kamerarullen", "i galleriet", "i biblioteket", "i mitt bildbibliotek", "åt mig", "för mig",
            "till senare", "lokalt", "kan du", "skulle du kunna", "vill du", "av det här", "av det",
            "av mig", "av oss",
        ])

    private static let newTopic = PhraseSet(
        phrases: [
            "nytt ämne", "byt ämne", "vi byter ämne", "nytt samtal", "ny konversation", "nytt ämne tack",
            "börja om", "vi börjar om", "börja om från början", "rensa samtalet", "rensa konversationen",
            "rensa chatten", "nollställ samtalet", "återställ konversationen", "glöm det här samtalet",
            "glöm den här konversationen", "glöm det där", "starta om samtalet", "annat ämne",
            "en ny chatt",
        ],
        around: [
            "tack", "nu", "då", "ok", "okej", "okey", "så", "och", "kan", "vi", "du", "vill", "jag", "ta",
            "prata", "om", "börja", "starta", "ett", "en", "snälla", "helt", "låt", "oss", "bra", "ja",
            "hej", "gärna", "göra",
        ])

    private static let narrationStopNarrating = PhraseSet(
        phrases: [
            "sluta beskriva", "sluta beskriv", "sluta att beskriva", "sluta beskriva vad du ser",
            "sluta berätta vad du ser", "sluta säga vad du ser", "sluta kommentera", "beskriv inte",
            "berätta inte vad du ser", "säg inte vad du ser", "stäng av beskrivningen",
            "stoppa beskrivningen", "avsluta beskrivningen", "sluta med beskrivningen", "sluta syntolka",
            "stäng av syntolkningen",
        ])

    private static let narrationStop = PhraseSet(
        phrases: [
            "sluta titta", "sluta kolla", "sluta bevaka", "sluta hålla utkik", "sluta hålla koll",
            "stäng av bevakningen", "stoppa bevakningen", "avsluta bevakningen", "stäng av övervakningen",
            "sluta titta på omgivningen",
        ],
        whole: ["titta inte", "titta inte mer", "kolla inte", "sluta se", "bevaka inte"])

    private static let narrationStartNarrating = PhraseSet(
        phrases: [
            "börja beskriva", "börja beskriv", "beskriv vad du ser", "beskriv allt du ser",
            "beskriv medan jag går", "beskriv omgivningen medan jag går", "beskriv vägen",
            "fortsätt beskriva", "fortsätt att beskriva", "börja berätta vad du ser",
            "berätta vad du ser medan jag går", "säg vad du ser medan jag går", "börja kommentera",
            "sätt på beskrivningen", "slå på beskrivningen", "starta beskrivningen", "börja syntolka",
        ],
        whole: ["beskriv hela tiden", "syntolka", "beskriv löpande", "beskriv fortlöpande"])

    private static let narrationStart = PhraseSet(
        phrases: [
            "bevaka omgivningen", "börja bevaka omgivningen", "håll utkik", "håll ett öga på omgivningen",
            "håll koll på omgivningen", "håll koll på vad jag ser", "titta på vad jag ser",
            "följ vad som händer framför mig", "börja hålla utkik",
        ],
        whole: [
            "börja titta", "börja kolla", "börja bevaka", "fortsätt titta", "fortsätt kolla",
            "fortsätt bevaka", "sätt på bevakningen", "starta bevakningen", "slå på bevakningen",
        ])

    private static let cameraQuestion = PhraseSet(
        phrases: [
            "titta på det här", "titta på det där", "titta på den här", "titta på den där",
            "kolla på det här", "kolla på det där", "kolla på den här", "kolla på den där",
            "kolla in det här", "titta här", "kolla här", "vad ser du", "vad kan du se", "vad ser du här",
            "vad ser du nu", "kan du se", "ser du något", "ser du någon", "ser du några", "ser du det här",
            "vad tittar jag på", "vad kollar jag på", "vad har jag framför mig", "vad håller jag",
            "vad har jag i handen", "vad finns framför", "framför mig", "runt omkring mig", "omkring mig",
            "runt mig", "till vänster om mig", "till höger om mig", "bakom mig", "vad är det här",
            "vad är det där", "vad är detta", "vad är det för en", "vad är det för ett",
            "vad är det här för", "vad föreställer", "visa mig", "beskriv det här", "beskriv det där",
            "beskriv vad", "beskriv omgivningen", "beskriv rummet", "beskriv bilden", "kan du beskriva",
            "läs det här", "läs det där", "läs detta", "läs upp det här", "läs upp det där",
            "läs upp detta", "kan du läsa det här", "kan du läsa upp det här", "läs vad det står",
            "läs vad som står", "läs skylten", "läs menyn", "läs etiketten", "läs texten", "läs matsedeln",
            "läs lappen", "läs förpackningen", "läs upp skylten", "läs upp menyn", "läs upp etiketten",
            "läs upp texten", "läs upp matsedeln", "läs upp lappen", "läs upp förpackningen",
            "vad står det här", "vad står det där", "vad står det på", "vad står det i texten",
            "vad står det skrivet", "vad är skrivet", "känner du igen", "identifiera det här",
            "identifiera det där", "vilket märke", "vilket modell", "vilken modell", "vilken sorts",
            "vilken typ av", "vilken växt", "vilken blomma", "vilket träd", "vilken fågel", "vilket djur",
            "vilken insekt", "vilken svamp", "vilken byggnad", "vilken gata", "vilken affär",
            "vilken butik", "vilken maträtt", "vem har målat", "vem har gjort", "vem tillverkar",
            "var är jag", "var befinner jag mig", "var är vi", "vilket håll", "åt vilket håll",
            "hur långt är det", "hur kommer jag till", "var ligger", "var är dörren", "var är utgången",
            "var är ingången", "var är trappan", "var är toaletten", "hur många kalorier",
            "vilka ingredienser", "vad innehåller", "innehåller den här", "vad kostar det här",
            "vad kostar den här", "vad är priset", "skanna det här", "skanna den här", "skanna koden",
            "skanna streckkoden", "skanna qr koden", "översätt det här", "översätt det där",
            "översätt skylten", "översätt menyn", "översätt texten", "vilket språk är det här",
            "vilken färg", "vad har den för färg", "vad har det för färg", "vilken kulör", "vilken sedel",
            "vilket mynt",
        ])

    private static let cameraPointing = PhraseSet(
        phrases: [
            "i handen", "i min hand", "jag håller i", "jag har här", "just här", "precis här", "här borta",
            "där borta", "den här grejen", "den här saken", "den här prylen", "den där grejen",
            "här framme",
        ])

    private static let cameraShort = PhraseSet(
        phrases: [
            "vad är det", "beskriv", "skanna", "skanna det", "vad finns här", "vad är här", "vad har vi",
            "och det här",
        ],
        whole: [
            "läs", "läs det", "läs tack", "titta", "titta nu", "kolla", "kolla nu", "ser du", "ser du det",
            "det här", "det där", "den här", "den där", "och den här", "och det där", "och den då",
            "var är jag nu", "vet du vad det är", "vad kan det vara",
        ],
        longestUtterance: 3)

    private static let captionsStart = PhraseSet(
        phrases: [
            "starta textning", "starta textningen", "starta undertexter", "starta undertexterna",
            "starta liveundertexter", "starta livetextning", "sätt på textning", "sätt på textningen",
            "sätt på undertexter", "sätt på undertexterna", "sätt på liveundertexter",
            "sätt på livetextning", "slå på textning", "slå på textningen", "slå på undertexter",
            "slå på undertexterna", "slå på liveundertexter", "slå på livetextning", "visa textning",
            "visa textningen", "visa undertexter", "visa undertexterna", "visa liveundertexter",
            "visa livetextning", "aktivera textning", "aktivera textningen", "aktivera undertexter",
            "aktivera undertexterna", "aktivera liveundertexter", "aktivera livetextning",
            "sätta på textning", "sätta på textningen", "sätta på undertexter", "sätta på undertexterna",
            "sätta på liveundertexter", "sätta på livetextning", "slå igång textning",
            "slå igång textningen", "slå igång undertexter", "slå igång undertexterna",
            "slå igång liveundertexter", "slå igång livetextning", "textning på", "undertexter på",
            "börja texta", "börja texta det som sägs",
        ])

    private static let captionsStop = PhraseSet(
        phrases: [
            "stäng av textning", "stäng av textningen", "stäng av undertexter", "stäng av undertexterna",
            "stäng av liveundertexter", "stäng av livetextning", "stoppa textning", "stoppa textningen",
            "stoppa undertexter", "stoppa undertexterna", "stoppa liveundertexter", "stoppa livetextning",
            "slå av textning", "slå av textningen", "slå av undertexter", "slå av undertexterna",
            "slå av liveundertexter", "slå av livetextning", "dölj textning", "dölj textningen",
            "dölj undertexter", "dölj undertexterna", "dölj liveundertexter", "dölj livetextning",
            "avsluta textning", "avsluta textningen", "avsluta undertexter", "avsluta undertexterna",
            "avsluta liveundertexter", "avsluta livetextning", "stänga av textning",
            "stänga av textningen", "stänga av undertexter", "stänga av undertexterna",
            "stänga av liveundertexter", "stänga av livetextning", "ta bort textning",
            "ta bort textningen", "ta bort undertexter", "ta bort undertexterna",
            "ta bort liveundertexter", "ta bort livetextning", "textning av", "undertexter av",
            "sluta texta", "inga mer undertexter", "ingen mer textning",
        ])

    private static let hintsStart = PhraseSet(
        phrases: [
            "starta livetips", "starta livetipsen", "starta mötestips", "starta tips under mötet",
            "sätt på livetips", "sätt på livetipsen", "sätt på mötestips", "sätt på tips under mötet",
            "slå på livetips", "slå på livetipsen", "slå på mötestips", "slå på tips under mötet",
            "aktivera livetips", "aktivera livetipsen", "aktivera mötestips", "aktivera tips under mötet",
            "börja ge tips", "börja ge mig tips", "ge mig tips under mötet", "ge mig tips i det här mötet",
            "tipsa mig under mötet", "livetips på",
        ])

    private static let hintsStop = PhraseSet(
        phrases: [
            "stäng av livetips", "stäng av livetipsen", "stäng av tipsen", "stäng av mötestipsen",
            "stoppa livetips", "stoppa livetipsen", "stoppa tipsen", "stoppa mötestipsen",
            "slå av livetips", "slå av livetipsen", "slå av tipsen", "slå av mötestipsen",
            "avsluta livetips", "avsluta livetipsen", "avsluta tipsen", "avsluta mötestipsen",
            "livetips av", "sluta ge tips", "sluta ge mig tips", "sluta tipsa", "sluta tipsa mig",
            "inga fler tips", "inga mer tips", "nog med tips",
        ])

    private static let hintsShow = PhraseSet(
        phrases: [
            "visa tipset", "visa tips", "visa tipsen", "visa mig tipset", "visa mig tipsen",
            "visa tipset igen", "visa tipsen igen", "visa tipset en gång till", "visa senaste tipset",
            "ta fram tipset igen", "ta tillbaka tipsen",
        ])

    private static let hintsAbout = PhraseSet(
        phrases: [
            "bevaka ordet …", "lyssna efter ordet …", "lyssna efter …", "håll koll på ordet …",
            "tipsa mig om ordet …", "ge mig livetips om …", "ge mig tips om ordet …",
            "lägg till nyckelordet …", "lägg till sökordet …",
        ])

    private static let talkThroughStart = PhraseSet(
        phrases: [
            "vägled mig", "vägled mig genom det", "vägled mig genom det här", "vägled mig genom jobbet",
            "vägled mig steg för steg", "guida mig genom det", "guida mig genom det här",
            "guida mig genom jobbet", "guida mig genom proceduren", "guida mig steg för steg",
            "ta mig igenom det", "ta mig igenom det steg för steg", "gå igenom det med mig",
            "prata mig igenom det", "led mig genom det", "led mig steg för steg", "starta röstguidningen",
            "starta röstguidning", "sätt på röstguidningen", "slå på röstguidningen",
        ])

    private static let talkThroughStop = PhraseSet(
        phrases: [
            "sluta vägleda mig", "sluta vägled mig", "sluta guida mig", "sluta leda mig",
            "stäng av röstguidningen", "stäng av röstguidning", "stoppa röstguidningen",
            "avsluta röstguidningen", "sluta med röstguidningen", "sluta vägleda mig genom det här",
            "slå av röstguidningen",
        ])

    private static let talkThroughJustGo = PhraseSet(
        phrases: [
            "fortsätt utan att fråga", "kör på utan att fråga", "kör vidare utan att fråga",
            "gå vidare utan att fråga", "bara kör på", "bara fortsätt", "bara gå vidare",
            "fråga inte varje gång", "du behöver inte fråga varje gång", "fortsätt och fråga inte",
            "kör på och fråga inte",
        ])

    private static let liveStart = PhraseSet(
        phrases: [
            "starta en livekonversation", "starta livekonversation", "starta livekonversationen",
            "starta ett livesamtal", "starta livesamtal", "börja en livekonversation",
            "börja ett livesamtal", "starta en livesession", "starta livesession", "starta livesessionen",
            "starta en livechatt", "starta liveläget", "sätt igång liveläget",
        ])

    private static let liveStartMode = PhraseSet(
        phrases: [
            "starta …", "starta läget …", "sätt på …", "sätt på läget …", "byt till …", "öppna …", "kör …",
        ])

    private static let stepNext = PhraseSet(
        phrases: [
            "nästa", "nästa steg", "nästa tack", "vidare", "gå vidare", "fortsätt", "kör vidare",
            "nästa punkt", "till nästa steg", "vi går vidare",
        ])

    private static let stepRepeat = PhraseSet(
        phrases: [
            "upprepa", "upprepa steget", "upprepa det", "repetera", "repetera steget", "igen",
            "en gång till", "säg det igen", "säg det en gång till", "säg om", "läs det igen",
            "läs steget igen", "ta om det", "ta om steget", "vad var det",
        ])

    private static let whatWasThat = PhraseSet(
        phrases: [
            "vad var det", "vad var det där", "vad sa du", "vad sade du", "vad gjorde du",
            "vad gjorde du nyss", "vad hände", "säg det", "säg det igen", "upprepa det", "vad sa du nyss",
            "ta det igen",
        ])

    private static let replyNod = PhraseSet(
        phrases: [
            "ja", "jaha", "japp", "mhm", "hmm", "mm", "okej", "ok", "okey", "visst", "javisst", "bra",
            "jag förstår", "förstår", "förstått", "uppfattat", "precis", "just det", "exakt", "klart",
            "såklart", "självklart", "toppen", "kul", "intressant", "det stämmer",
        ],
        around: ["oh", "åh", "ah", "nå", "så", "eh"])

    private static let replyWait = PhraseSet(
        phrases: [
            "vänta", "vänta lite", "vänta en stund", "vänta ett ögonblick", "vänta en sekund",
            "vänta en minut", "vänta nu", "ett ögonblick", "ett tag", "en sekund", "en minut",
            "ett litet ögonblick", "håll an", "ge mig en sekund", "ge mig en minut", "pausa", "paus",
        ],
        around: ["nej", "oj", "åh", "förlåt", "ursäkta", "snälla", "lite", "eh"])

    private static let replyGoOn = PhraseSet(
        phrases: [
            "fortsätt", "fortsätt du", "du kan fortsätta", "fortsätt prata", "fortsätt läsa", "gå vidare",
            "vidare", "kör på", "jag lyssnar", "jag är tillbaka", "återuppta",
        ],
        around: ["tack", "snälla", "förlåt", "ursäkta", "nu", "bara", "då"])
}
