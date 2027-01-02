// Written from docs/plans/OV-phrase-sheets/cs.json by write-rows.py. Change the sheet, not this.

/// What a Czech speaker says for the everyday commands and the features (Plan OV).
enum CzechPhrases {
    typealias PhraseSet = CommandPhrases.PhraseSet

    static let row = CommandPhrases.Row(
        questionLeadIns: [
            "jak mám", "jak můžu", "jak mohu", "jak můžeme", "jak se dá", "jak se dělá", "jak se řekne",
            "jak se říká", "jak to", "jak udělám", "jak udělat", "jak vyfotím", "jak vyfotit",
            "jak ukončím", "jak ukončit", "jak bych", "jak nejlépe", "jak správně", "jak říct",
            "jak řeknu", "jakým způsobem", "co se stane když", "co se stane kdyby", "co bude když",
            "co když", "co znamená", "co dělá", "když řeknu", "proč", "k čemu je", "dá se", "je možné",
            "víš jak", "nevíš jak",
        ],
        wordsBefore: [
            "ok", "okej", "oukej", "dobře", "dobrá", "tak", "no", "hej", "jo", "ano", "teď", "nyní", "už",
            "prosím", "prosím tě",
        ],
        wordsAfter: ["prosím", "prosím tě", "teď", "hned", "už", "děkuju", "děkuji", "díky"],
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
        .next: ["další", "dál", "dále", "následující"],
        .nextPage: [
            "další stránka", "další stránku", "na další stránku", "následující stránka",
            "následující stránku",
        ],
        .nextLine: ["další řádek", "následující řádek", "vpřed"],
        .nextCard: ["další karta", "další kartu", "následující karta"],
        .done: [
            "hotovo", "hotové", "splněno", "je to hotové", "mám to", "dokončeno", "další krok",
            "následující krok", "označ jako hotové",
        ],
        .skip: [
            "přeskočit", "přeskoč", "přeskoč to", "přeskoč tenhle krok", "přeskoč tento krok",
            "přeskočit krok", "vynech to",
        ],
        .back: ["zpět", "zpátky", "vrať se", "jdi zpět", "jdi zpátky", "předchozí"],
        .previousPage: ["předchozí stránka", "předchozí stránku", "o stránku zpět"],
        .previousLine: ["předchozí řádek", "o řádek zpět"],
        .previousCard: ["předchozí karta", "předchozí kartu"],
        .previousStep: ["předchozí krok", "o krok zpět", "krok zpět"],
        .briefing: [
            "co je nového", "je něco nového", "něco nového", "máš pro mě něco", "uveď mě do obrazu",
            "co je připravené", "co je připraveno", "ukaž přehled", "ukaž souhrn",
        ],
        .close: ["zavři", "zavřít", "zavři to", "zavřete", "zavřete to"],
        .hide: ["skryj to", "skrýt", "schovej to", "dej to pryč"],
        .clear: ["vymaž", "vymazat", "vymaž to", "smaž to"],
        .closePage: ["zavři stránku", "zavřít stránku"],
        .exit: ["odejít", "odejdi", "ukončit", "ukonči", "zrušit", "zruš"],
        .showAnswerAgain: [
            "ukaž to znovu", "ukaž to ještě jednou", "ukaž znovu", "znovu to ukaž", "ukaž odpověď",
            "ukaž mi odpověď", "zobraz odpověď", "ukaž odpověď znovu", "ukaž poslední odpověď",
            "zpět k odpovědi", "zpátky k odpovědi", "vrať se k odpovědi", "ukaž rozhovor",
            "ukaž konverzaci",
        ],
        .earlierAnswer: [
            "předchozí odpověď", "ukaž předchozí odpověď", "dřívější odpověď", "ukaž dřívější odpověď",
            "odpověď předtím", "starší odpověď", "dříve",
        ],
        .latestAnswer: [
            "nejnovější", "nejnovější odpověď", "ukaž nejnovější odpověď", "zpět na nejnovější",
            "zpátky na nejnovější",
        ],
        .sayAgain: [
            "řekni to znovu", "řekni to ještě jednou", "zopakuj to", "zopakuj", "zopakujte to",
        ],
        .openMenu: [
            "nabídka", "nabídku", "ukaž nabídku", "zobraz nabídku", "otevři nabídku", "otevřít nabídku",
            "ukaž menu", "zobraz menu", "otevři menu", "otevřít menu",
        ],
        .showToday: [
            "ukaž můj den", "ukaž mi můj den", "zobraz můj den", "ukaž dnešek", "ukaž dnešní den",
        ],
        .stop: ["zastav", "zastavit", "dost", "stačí", "přestaň"],
        .stopVideo: ["zastav video", "vypni video", "zastavit video", "ukonči video"],
        .stopTeleprompter: [
            "zastav teleprompter", "zavři teleprompter", "vypni teleprompter", "ukonči teleprompter",
            "vypni čtecí zařízení",
        ],
        .dismiss: [
            "odmítnout", "odmítni", "odmítni to", "zahoď to", "není potřeba", "to nepotřebuju",
        ],
        .later: [
            "později", "teď ne", "až později", "připomeň to později", "připomeň mi to později",
        ],
        .notUseful: [
            "neužitečné", "to není užitečné", "není to užitečné", "to mi nepomohlo", "nepomohlo to",
            "k ničemu",
        ],
        .readMessage: [
            "přečti", "přečti to nahlas", "přečti zprávu", "přečti mi zprávu", "přečti mi tu zprávu",
            "přečtěte zprávu",
        ],
        .sendOnPhone: [
            "pošli to z mého telefonu", "pošli to z telefonu", "pošlu to z telefonu",
            "dej to na můj telefon", "dej mi to do telefonu",
        ],
        .pause: [
            "pauza", "pozastav", "pozastavit", "počkej", "počkej chvilku", "pozastav to",
        ],
        .resume: ["pokračuj", "pokračovat", "pokračujte", "pokračuj ve čtení"],
        .restart: [
            "od začátku", "znovu od začátku", "začni znovu", "začni od začátku", "zpět na začátek",
            "na začátek",
        ],
        .faster: ["rychleji", "zrychli", "trochu rychleji"],
        .slower: [
            "pomaleji", "zpomal", "trochu pomaleji", "příliš rychle", "moc rychle", "moc rychlé",
        ],
        .zoomIn: [
            "přibliž", "přiblížit", "přibliž to", "zvětši", "zvětšit", "zvětši to", "blíž", "blíže",
        ],
        .zoomOut: ["oddal", "oddálit", "oddal to", "zmenši", "zmenšit", "zmenši to"],
        .wholePage: [
            "celá stránka", "celou stránku", "ukaž celou stránku", "zobraz celou stránku",
        ],
        .up: ["nahoru", "výš", "výše", "posuň nahoru"],
        .down: ["dolů", "níž", "níže", "posuň dolů"],
        .left: ["doleva", "vlevo", "víc doleva", "posuň doleva"],
        .right: ["doprava", "vpravo", "víc doprava", "posuň doprava"],
        .topLeft: ["vlevo nahoře", "nahoře vlevo", "levý horní roh", "horní levý roh"],
        .topRight: ["vpravo nahoře", "nahoře vpravo", "pravý horní roh", "horní pravý roh"],
        .bottomLeft: [
            "vlevo dole", "dole vlevo", "levý dolní roh", "dolní levý roh", "levý spodní roh",
        ],
        .bottomRight: [
            "vpravo dole", "dole vpravo", "pravý dolní roh", "dolní pravý roh", "pravý spodní roh",
        ],
        .nextDiagram: [
            "další schéma", "další diagram", "další nákres", "další výkres", "další obrázek",
            "jiné schéma",
        ],
        .showPage: [
            "ukaž stránku", "zobraz stránku", "stránka", "stránku", "ukaž obrázek", "obrázek",
        ],
        .readPage: [
            "čti", "číst", "přečti to", "přečti mi to", "ukaž text", "zobraz text", "text",
        ],
        .closeUp: [
            "detail", "ukaž detail", "zblízka", "ukaž to zblízka", "podívat se zblízka", "bližší pohled",
        ],
        .rightHalf: [
            "pravá polovina", "pravou polovinu", "ukaž pravou polovinu", "pravá půlka", "pravou půlku",
        ],
        .leftHalf: [
            "levá polovina", "levou polovinu", "ukaž levou polovinu", "levá půlka", "levou půlku",
        ],
        .goToBottom: [
            "úplně dolů", "až dolů", "na konec stránky", "jdi na konec stránky", "konec stránky",
            "spodek stránky",
        ],
        .rows: [
            "řádky", "ukaž řádky", "zobraz řádky", "přečti tabulku", "tabulka po řádcích",
        ],
        .showRow: ["ukaž řádek …", "zobraz řádek …", "ukaž mi řádek …", "ukaž …", "zobraz …"],
        .zoomInto: ["přibliž …", "přibliž na …", "zvětši …", "blíž na …", "zaměř na …"],
        .diagramAt: [
            "… schéma", "… diagram", "… nákres", "… výkres", "… obrázek", "ten …", "to …",
        ],
        .placeTable: ["tabulku"],
        .placeDiagram: ["schéma", "diagram", "nákres", "výkres", "obrázek"],
        .placeTop: ["horní část", "vršek", "nahoře", "nahoru"],
        .placeLeft: ["levou část", "levou stranu", "vlevo"],
        .placeMiddle: ["střed", "prostředek", "prostřední část", "uprostřed", "doprostřed"],
        .placeRight: ["pravou část", "pravou stranu", "vpravo"],
        .placeBottom: ["dolní část", "spodní část", "spodek", "dole"],
        .positionTop: ["horní", "vrchní", "nahoře"],
        .positionBottom: ["dolní", "spodní", "dole"],
        .positionLeft: ["levý", "levé", "vlevo", "nalevo"],
        .positionRight: ["pravý", "pravé", "vpravo", "napravo"],
        .positionFirst: ["první"],
        .positionSecond: ["druhý", "druhé"],
        .positionThird: ["třetí"],
        .positionLast: ["poslední"],
    ]

    private static let stop = PhraseSet(
        phrases: [
            "stop", "mlč", "mlčte", "zmlkni", "buď zticha", "buďte zticha", "buď ticho", "sklapni",
            "přestaň mluvit", "přestaňte mluvit", "přestaň číst",
        ],
        whole: [
            "přestaň", "přestaňte", "už přestaň", "přestaň už", "přestaň prosím", "prosím přestaň",
            "tak přestaň", "dost", "už dost", "tak dost", "dost už", "stačí", "to stačí", "už stačí",
            "už to stačí", "to už stačí", "stačí děkuju", "stačí díky", "stačilo", "ticho", "ticho prosím",
            "prosím ticho", "nemluv", "už nemluv", "už nečti", "nech toho", "nechte toho", "nech to",
            "nech to být", "nech být", "zruš to", "zruš", "zrušit", "zapomeň", "nevadí", "to nevadí",
            "nic", "už nic", "ale nic", "to nic", "zastav", "zastavit", "ukonči to", "konec",
        ])

    private static let interrupt = PhraseSet(
        phrases: ["stop", "stop stop"],
        whole: ["přestaň", "přestaňte", "dost", "ticho", "stačí", "mlč"])

    private static let goodbye = PhraseSet(
        phrases: [
            "na shledanou", "nashledanou", "na viděnou", "sbohem", "čau čau", "pá pá", "papá",
            "zatím ahoj", "zatím čau", "měj se", "mějte se", "tak se měj", "měj se dobře",
            "mějte se dobře", "to je vše", "to je všechno", "to bude vše", "to by bylo vše",
            "myslím že to je vše", "myslím že to je všechno", "pro dnešek vše", "pro dnešek všechno",
            "pro dnešek končím", "skončil jsem", "skončila jsem", "ukonči rozhovor", "ukonči konverzaci",
            "ukončit rozhovor", "konec rozhovoru", "konec konverzace", "musím jít", "musím už jít",
            "musím běžet", "musím končit", "musím letět", "uvidíme se", "uvidíme se zítra",
            "uvidíme se příště", "promluvíme si později",
        ],
        whole: [
            "zatím", "tak zatím", "pá", "tak pá", "tak ahoj", "tak čau", "dobrou noc", "dobrou",
            "hezký den", "hezký večer", "končím", "končíme", "loučím se", "už půjdu", "už nic nepotřebuju",
            "už nic nepotřebuji", "nic dalšího",
        ],
        around: [
            "děkuju", "děkuji", "díky", "dík", "ti", "vám", "moc", "mockrát", "velice", "prosím",
            "za pomoc", "za všechno", "za vše", "moc jsi mi pomohl", "moc jsi mi pomohla", "tak", "a",
            "no", "jo", "ok", "okej", "teď", "zatím", "prozatím", "pro teď", "pro dnešek", "ode mě",
            "hezky", "krásně", "pěkně", "ahoj", "čau", "pá", "na shledanou", "nashledanou", "na viděnou",
            "sbohem", "měj se", "mějte se", "uvidíme se", "uvidíme se zítra", "uvidíme se příště",
            "hezký den", "krásný den", "pěkný den", "hezký zbytek dne", "hezký večer", "dobrou noc",
            "dobrou",
        ],
        thanks: [
            "děkuju", "děkuji", "díky", "dík", "děkuju ti", "děkuji ti", "děkuju moc", "děkuji moc",
            "děkuju vám", "děkuji vám", "díky moc", "moc děkuju", "moc děkuji", "moc díky",
            "mockrát děkuju", "mockrát děkuji",
        ],
        ambiguous: [
            "to je vše", "to je všechno", "to bude vše", "to by bylo vše", "skončil jsem", "skončila jsem",
            "musím jít", "musím už jít", "musím běžet", "musím končit", "musím letět", "uvidíme se",
            "uvidíme se zítra", "uvidíme se příště", "promluvíme si později",
        ],
        questionWords: [
            "jak", "kde", "kam", "kudy", "odkud", "kdy", "co", "čeho", "čemu", "čím", "proč", "kdo",
            "kolik", "kolikátého", "který", "která", "které", "kterou", "kterého", "kterému", "kterém",
            "kterým", "kterých", "jaký", "jaká", "jaké", "jakou", "jakého", "jakému", "jakém", "jakým",
            "jakých", "jestli", "zda", "že", "když", "než", "nakolik", "daleko",
        ])

    private static let photo = PhraseSet(
        phrases: [
            "vyfoť to", "vyfoť", "vyfoťte", "vyfotografuj", "fotni", "udělej fotku", "udělej fotografii",
            "udělej foto", "udělej snímek", "udělej mi fotku", "pořiď fotku", "pořiď snímek",
            "můžeš to vyfotit", "můžeš mě vyfotit", "můžete to vyfotit", "mohl bys to vyfotit",
            "vyfotíš to", "můžeš udělat fotku",
        ],
        whole: ["vyfotit", "vyfotit to", "udělat fotku", "udělat fotografii"],
        notBefore: ["obrazovky", "displeje"])

    private static let photoLandscape = PhraseSet(
        phrases: ["na šířku", "v orientaci na šířku"])

    private static let photoSave = PhraseSet(
        phrases: [
            "ulož ji", "ulož to", "ulož ho", "ulož", "ulož fotku", "ulož tu fotku", "ulož mi ji",
            "uložte ji", "uložte to", "uložit ji", "uložit to", "uložit",
        ],
        around: [
            "a", "a pak", "pak", "potom", "jen", "jenom", "brýlemi", "mými brýlemi", "pomocí brýlí",
            "pomocí mých brýlí", "lokálně", "do telefonu", "v telefonu", "do mobilu", "v mobilu",
            "do fotek", "mezi fotky", "do galerie", "pro mě",
        ])

    private static let newTopic = PhraseSet(
        phrases: [
            "nové téma", "jiné téma", "změň téma", "změníme téma", "nový rozhovor", "nová konverzace",
            "novou konverzaci", "nový chat", "začni znovu", "začni od začátku", "začněme znovu",
            "začneme znovu", "začít znovu", "vymaž rozhovor", "vymaž konverzaci", "smaž konverzaci",
            "resetuj konverzaci", "zapomeň tenhle rozhovor", "zapomeň tuhle konverzaci", "zapomeň na to",
            "zapomeň to",
        ],
        around: [
            "prosím", "teď", "tak", "dobře", "fajn", "ok", "okej", "a", "no", "jo", "hele", "pojďme", "na",
            "můžeme", "můžeš", "chci", "chtěl bych", "chtěla bych", "začni", "začněme", "začneme", "začít",
            "úplně", "děkuju", "děkuji", "díky",
        ])

    private static let narrationStopNarrating = PhraseSet(
        phrases: [
            "přestaň popisovat", "přestaňte popisovat", "přestaň to popisovat", "přestaň mi to popisovat",
            "nepopisuj", "přestaň komentovat", "nekomentuj", "přestaň mi říkat co vidíš",
            "neříkej co vidíš", "neříkej mi co vidíš", "ukonči popis", "ukonči popisování",
            "stop popisování",
        ])

    private static let narrationStop = PhraseSet(
        phrases: [
            "přestaň sledovat", "přestaňte sledovat", "přestaň pozorovat", "přestaň se dívat",
            "přestaň se koukat", "nesleduj okolí", "ukonči sledování", "vypni sledování", "vypni popis",
            "vypni popisování", "vypni komentář",
        ],
        whole: [
            "nesleduj", "už nesleduj", "nedívej se", "už se nedívej", "nekoukej", "už nekoukej",
        ])

    private static let narrationStartNarrating = PhraseSet(
        phrases: [
            "začni popisovat", "začněte popisovat", "začni mi popisovat", "popisuj co vidíš",
            "popisuj mi co vidíš", "popisuj všechno co vidíš", "popisuj vše co vidíš", "popisuj co je",
            "popisuj mi co je", "popisuj okolí", "popisuj cestu", "popisuj průběžně",
            "pokračuj v popisování", "říkej co vidíš", "říkej mi co vidíš", "začni mi říkat co vidíš",
            "komentuj co vidíš", "komentuj okolí", "začni komentovat", "zapni popis", "zapni popisování",
            "zapni komentář",
        ],
        whole: ["popisuj", "popisuj dál", "popisuj mi to"])

    private static let narrationStart = PhraseSet(
        phrases: [
            "sleduj okolí", "sleduj co vidím", "sleduj co se děje", "začni sledovat okolí",
            "začni pozorovat okolí", "hlídej okolí", "dávej pozor na okolí",
        ],
        whole: [
            "začni sledovat", "začni pozorovat", "začni se dívat", "sleduj dál", "dívej se dál",
            "zapni sledování", "pokračuj ve sledování",
        ])

    private static let cameraQuestion = PhraseSet(
        phrases: [
            "podívej se na to", "podívej se na tohle", "podívej se na ten", "podívej se na tu",
            "podívej se na tenhle", "podívej se na tuhle", "podívejte se na to", "koukni na to",
            "koukni na tohle", "koukni na ten", "koukni na tu", "mrkni na to", "mrkni na tohle",
            "podívej se sem", "podívej sem", "koukni sem", "co vidíš", "co vidíte", "co tady vidíš",
            "co tam vidíš", "vidíš tohle", "vidíš tady", "vidíš tam", "vidíš nějaký", "vidíš nějakou",
            "vidíš nějaké", "vidíš někde", "co vidím", "na co se dívám", "na co koukám", "co držím",
            "co to držím", "co je tu vidět", "co je tam vidět", "co je tohle", "co je toto",
            "co je tohleto", "co je tamto", "co je to za", "co to je za", "co jsou to za", "co to jsou za",
            "popiš to", "popiš mi to", "popiš co je", "popiš mi co je", "popiš okolí", "popiš mi okolí",
            "popište to", "přede mnou", "kolem mě", "okolo mě", "nalevo ode mě", "napravo ode mě",
            "přečti to", "přečti mi to", "přečti tohle", "přečti mi tohle", "přečti toto", "přečtěte to",
            "můžeš to přečíst", "můžeš mi to přečíst", "přečti co je", "přečti mi co je", "přečti nápis",
            "přečti mi nápis", "přečti mi ten nápis", "přečti ceduli", "přečti mi ceduli",
            "přečti mi tu ceduli", "přečti tu ceduli", "přečti menu", "přečti mi menu",
            "přečti jídelní lístek", "přečti mi jídelní lístek", "přečti etiketu", "přečti mi etiketu",
            "přečti text", "přečti mi text", "přečti mi ten text", "co je napsáno", "co je tam napsáno",
            "co je tu napsáno", "co je tady napsáno", "co se tu píše", "co se tady píše", "co se tam píše",
            "co tam stojí", "poznáš co to je", "rozpoznej to", "zjisti co to je", "od jaké značky",
            "od jaké je to značky", "kdo to namaloval", "kdo namaloval ten", "kdo to vyrobil",
            "kdo je výrobce", "kde to jsem", "kde jsem teď", "kde se nacházím", "kde to jsme",
            "kde jsme teď", "v jaké jsem ulici", "kterým směrem", "kudy mám jít", "kudy musím jít",
            "kudy se dostanu", "jak se dostanu", "jak daleko", "jak je to daleko", "kde je tady",
            "kde jsou tady", "kde jsou dveře", "kde je východ", "kde je vchod", "kolik to má kalorií",
            "kolik má to kalorií", "kolik kalorií má tohle", "kolik je v tom kalorií",
            "jaké to má složení", "přečti složení", "přečti mi složení", "co je v tom", "z čeho to je",
            "z čeho je to", "jaké jsou v tom ingredience", "obsahuje to", "kolik to stojí",
            "kolik stojí tohle", "kolik stojí ten", "co to stojí", "za kolik je to", "přečti cenu",
            "přečti mi cenu", "jaká je tu cena", "naskenuj to", "naskenuj kód", "naskenuj čárový kód",
            "naskenuj qr", "naskenuj ten qr", "oskenuj to", "oskenuj kód", "načti kód", "načti qr",
            "přelož to", "přelož mi to", "přelož tohle", "přeložte to", "přelož nápis", "přelož ceduli",
            "přelož tu ceduli", "přelož menu", "přelož ten text", "v jakém je to jazyce",
            "v jakém jazyce je", "jakou to má barvu", "jakou barvu má", "jaké je to barvy",
            "jaká je to květina", "jaká to je květina", "jaký je to strom", "jaký to je strom",
            "jaký je to pták", "jaký to je pták", "jaké je to zvíře", "jaké to je zvíře",
            "jaká je to budova", "jaká to je budova", "jaká je to ulice", "jaká to je ulice",
            "jaká je to značka", "jaká to je značka", "jaká je to barva", "jaká to je barva",
            "jaký je to jazyk", "jaký to je jazyk",
        ])

    private static let cameraPointing = PhraseSet(
        phrases: [
            "tady to", "tady ten", "tady ta", "tady tu", "tady tohle", "tadyto", "tadyhle", "tamhle",
            "támhle", "tamhleto", "támhleto", "tamhleten", "tamhleta", "mám v ruce", "přímo tady",
        ])

    private static let cameraShort = PhraseSet(
        phrases: [
            "co to je", "co je to", "co to jsou", "co jsou to", "co je tady", "co je tu", "co je tam",
            "co tam je", "co tu je", "co tady je", "popiš", "popište", "naskenuj", "skenuj", "oskenuj",
        ],
        whole: [
            "co to je prosím", "prosím co to je", "a co to je", "a co je to", "co to tady je",
            "co to tam je", "víš co to je", "nevíš co to je", "řekni mi co to je", "řekni co to je",
            "přečti", "přečti prosím", "čti", "podívej", "podívej se", "koukni", "koukni se", "mrkni",
            "vidíš", "vidíš to", "kde jsem", "a kde jsem", "kde jsme", "tohle", "toto", "tohleto",
            "a tohle", "a toto", "a tamto", "a tady",
        ],
        longestUtterance: 3)

    private static let captionsStart = PhraseSet(
        phrases: [
            "zapni titulky", "zapněte titulky", "zapnout titulky", "titulky zapni", "zapni živé titulky",
            "zapněte živé titulky", "spusť titulky", "spusťte titulky", "spustit titulky",
            "spusť živé titulky", "pusť titulky", "ukaž titulky", "ukažte titulky", "ukázat titulky",
            "zobraz titulky", "zobrazte titulky", "zobrazit titulky", "zobraz živé titulky", "dej titulky",
            "dej tam titulky", "zapni titulkování",
        ])

    private static let captionsStop = PhraseSet(
        phrases: [
            "vypni titulky", "vypněte titulky", "vypnout titulky", "titulky vypni", "vypni živé titulky",
            "vypněte živé titulky", "zastav titulky", "zastavit titulky", "ukonči titulky",
            "ukončit titulky", "skryj titulky", "skrýt titulky", "schovej titulky", "zruš titulky",
            "dej pryč titulky", "dej titulky pryč", "neukazuj titulky", "už žádné titulky",
            "vypni titulkování",
        ])

    private static let hintsStart = PhraseSet(
        phrases: [
            "zapni nápovědy", "zapněte nápovědy", "zapnout nápovědy", "nápovědy zapni", "spusť nápovědy",
            "spusťte nápovědy", "spustit nápovědy", "zapni živé nápovědy", "zapněte živé nápovědy",
            "zapnout živé nápovědy", "živé nápovědy zapni", "spusť živé nápovědy", "spusťte živé nápovědy",
            "spustit živé nápovědy", "začni napovídat", "začni mi napovídat",
            "napovídej mi na téhle schůzce", "napovídej mi na této schůzce", "napovídej mi na schůzce",
            "napovídej mi během schůzky",
        ])

    private static let hintsStop = PhraseSet(
        phrases: [
            "vypni nápovědy", "vypněte nápovědy", "vypnout nápovědy", "nápovědy vypni", "zastav nápovědy",
            "ukonči nápovědy", "ukončit nápovědy", "zruš nápovědy", "vypni živé nápovědy",
            "vypněte živé nápovědy", "vypnout živé nápovědy", "živé nápovědy vypni",
            "zastav živé nápovědy", "ukonči živé nápovědy", "ukončit živé nápovědy", "přestaň napovídat",
            "přestaň mi napovídat", "přestaňte napovídat", "už nenapovídej", "už žádné nápovědy",
            "dost nápověd",
        ])

    private static let hintsShow = PhraseSet(
        phrases: [
            "ukaž nápovědu", "ukaž mi nápovědu", "ukaž nápovědu znovu", "ukaž znovu nápovědu",
            "ukaž nápovědu ještě jednou", "ukaž ještě jednou nápovědu", "zobraz nápovědu znovu",
            "ukaž poslední nápovědu", "vrať nápovědu", "ukaž nápovědy", "ukaž mi nápovědy",
            "ukaž nápovědy znovu", "ukaž znovu nápovědy", "zobraz nápovědy", "vrať nápovědy",
        ])

    private static let hintsAbout = PhraseSet(
        phrases: [
            "sleduj slovo …", "sledujte slovo …", "hlídej slovo …", "hlídejte slovo …",
            "dávej pozor na slovo …", "napovídej na slovo …", "napovídej mi na slovo …",
            "napovídej ke slovu …", "dávej nápovědy na slovo …", "přidej klíčové slovo …",
            "přidejte klíčové slovo …",
        ])

    private static let talkThroughStart = PhraseSet(
        phrases: [
            "proveď mě tím", "proveďte mě tím", "proveď mě postupem", "proveďte mě postupem",
            "proveď mě krok za krokem", "proveďte mě krok za krokem", "proveď mě tím krok za krokem",
            "proveď mě postupem krok za krokem", "proveď mě touhle prací", "proveď mě touto prací",
            "veď mě krok za krokem", "veďte mě krok za krokem", "provázej mě",
            "provázej mě krok za krokem", "zapni provádění", "spusť provádění", "začni provádění",
            "zapni provádění postupem", "spusť provádění postupem",
        ])

    private static let talkThroughStop = PhraseSet(
        phrases: [
            "přestaň mě provádět", "přestaňte mě provádět", "přestaň mě provádět postupem",
            "přestaň mě provázet", "přestaňte mě provázet", "přestaň mě vést", "už mě neprováděj",
            "už mě neprovázej", "už mě neveď", "vypni provádění", "vypněte provádění", "ukonči provádění",
            "zastav provádění", "vypni provádění postupem", "ukonči provádění postupem",
        ])

    private static let talkThroughJustGo = PhraseSet(
        phrases: [
            "pokračuj bez ptaní", "pokračujte bez ptaní", "postupuj bez ptaní", "postupuj dál bez ptaní",
            "jdi dál bez ptaní", "přecházej dál bez ptaní", "pokračuj a neptej se", "jdi dál a neptej se",
            "neptej se pokaždé", "neptejte se pokaždé", "pokaždé se neptej", "neptej se mě pokaždé",
        ])

    private static let liveStart = PhraseSet(
        phrases: [
            "začni živou konverzaci", "začněte živou konverzaci", "zahaj živou konverzaci",
            "spusť živou konverzaci", "spusťte živou konverzaci", "začni živý rozhovor",
            "začněte živý rozhovor", "zahaj živý rozhovor", "zahajte živý rozhovor", "spusť živý rozhovor",
            "spusťte živý rozhovor",
        ])

    private static let liveStartMode = PhraseSet(
        phrases: [
            "spusť …", "spusťte …", "spusť režim …", "spusťte režim …", "zapni režim …", "zapněte režim …",
        ])

    private static let stepNext = PhraseSet(
        phrases: [
            "další", "dál", "dále", "následující", "další krok", "následující krok", "na další krok",
            "pokračuj", "pokračujte", "pokračovat", "jdeme dál", "můžeme dál",
        ])

    private static let stepRepeat = PhraseSet(
        phrases: [
            "opakuj", "opakujte", "zopakuj krok", "zopakujte krok", "zopakujte", "zopakovat", "opakovat",
            "znovu", "ještě jednou", "přečti to znovu", "přečti krok znovu", "přečtěte to znovu",
            "řekni to znovu", "řekni to ještě jednou", "zopakuj to", "zopakuj", "zopakujte to",
            "co to bylo",
        ])

    private static let whatWasThat = PhraseSet(
        phrases: [
            "co to bylo", "co to teď bylo", "co jsi řekl", "co jsi řekla", "co jste řekl", "co jsi říkal",
            "co jsi udělal", "co jsi udělala", "co jste udělal", "co se stalo", "řekni to", "řekněte to",
            "řekni to znovu", "řekni to ještě jednou", "zopakuj to", "zopakuj", "zopakujte to",
        ])

    private static let replyNod = PhraseSet(
        phrases: [
            "ano", "jo", "jojo", "mhm", "hmm", "aha", "ok", "okej", "oukej", "dobře", "dobrá", "jasně",
            "jasný", "chápu", "rozumím", "aha chápu", "přesně", "přesně tak", "správně", "jistě",
            "samozřejmě", "super", "skvělé", "zajímavé", "v pořádku", "pravda",
        ],
        around: ["ó", "ach", "no", "tak", "a"])

    private static let replyWait = PhraseSet(
        phrases: [
            "počkej", "počkejte", "počkej chvíli", "počkejte chvíli", "počkej chvilku", "počkejte chvilku",
            "moment", "momentík", "okamžik", "chvíli", "chvilku", "chvilinku", "chvilka", "vteřinu",
            "vteřinku", "sekundu", "minutu", "minutku", "dej mi chvilku", "dejte mi chvilku",
            "dej mi minutu", "pauza",
        ],
        around: ["ne", "ó", "jé", "promiň", "promiňte", "prosím", "ještě", "no"])

    private static let replyGoOn = PhraseSet(
        phrases: [
            "pokračuj", "pokračujte", "můžeš pokračovat", "můžete pokračovat", "mluv dál", "mluvte dál",
            "povídej dál", "čti dál", "jeď dál", "dál", "dále", "poslouchám", "jsem zpátky",
            "už jsem tady",
        ],
        around: ["prosím", "promiň", "promiňte", "teď", "už", "klidně"])
}
