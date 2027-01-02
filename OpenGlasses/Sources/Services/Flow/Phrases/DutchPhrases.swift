// Written from docs/plans/OV-phrase-sheets/nl.json by write-rows.py. Change the sheet, not this.

/// What a Dutch speaker says for the everyday commands and the features (Plan OV).
enum DutchPhrases {
    typealias PhraseSet = CommandPhrases.PhraseSet

    static let row = CommandPhrases.Row(
        questionLeadIns: [
            "hoe", "waarom", "wat gebeurt er als", "wat gebeurt er wanneer", "wat doet", "wat betekent",
            "is het mogelijk om", "weet je hoe", "weet jij hoe", "weet u hoe", "wat is de beste manier om",
        ],
        wordsBefore: [
            "oké", "ok", "oke", "hé", "hey", "hoi", "ja", "nou", "dus", "nu", "eh", "uh", "alsjeblieft",
            "alstublieft",
        ],
        wordsAfter: ["alsjeblieft", "alstublieft", "graag", "nu", "maar"],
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
        ]).adding(CommandPhrases.lens(lens, articles: ["de", "het"]))

    /// The lens's words. `CommandPhrases.lensRecipe` says which commands each is part of.
    private static let lens: [CommandPhrases.LensWord: [String]] = [
        .next: ["volgende", "de volgende", "verder"],
        .nextPage: ["volgende pagina", "de volgende pagina"],
        .nextLine: ["volgende regel", "regel verder"],
        .nextCard: ["volgende kaart", "de volgende kaart"],
        .done: [
            "klaar", "gedaan", "afgerond", "dat is klaar", "dit is klaar", "volgende stap",
            "markeer als klaar",
        ],
        .skip: [
            "overslaan", "sla over", "sla dit over", "sla deze stap over", "stap overslaan",
        ],
        .back: ["terug", "ga terug", "vorige"],
        .previousPage: ["vorige pagina"],
        .previousLine: ["vorige regel", "regel terug"],
        .previousCard: ["vorige kaart"],
        .previousStep: ["vorige stap", "stap terug"],
        .briefing: [
            "wat is er nieuw", "is er iets nieuws", "is er nog iets nieuws", "praat me bij",
            "heb je iets voor mij", "wat staat er klaar", "toon mijn overzicht",
        ],
        .close: ["sluiten", "sluit", "sluit dat", "sluit dit"],
        .hide: [
            "verberg dat", "verberg dit", "haal dat weg", "haal het weg", "doe dat weg",
        ],
        .clear: ["wissen", "wis dat"],
        .closePage: ["sluit de pagina", "pagina sluiten"],
        .exit: ["afsluiten", "annuleren", "annuleer"],
        .showAnswerAgain: [
            "laat dat nog eens zien", "laat dat opnieuw zien", "laat het nog eens zien",
            "laat het opnieuw zien", "toon dat opnieuw", "toon dat nog eens", "toon het antwoord",
            "toon het laatste antwoord", "laat het antwoord zien", "laat het antwoord nog eens zien",
            "terug naar het antwoord", "toon het gesprek", "laat het gesprek zien",
            "haal het antwoord terug",
        ],
        .earlierAnswer: [
            "eerder", "eerder antwoord", "vorig antwoord", "het vorige antwoord",
            "toon het vorige antwoord", "laat het vorige antwoord zien", "het antwoord daarvoor",
        ],
        .latestAnswer: [
            "nieuwste", "het nieuwste", "nieuwste antwoord", "het nieuwste antwoord",
            "toon het nieuwste antwoord", "terug naar het nieuwste",
        ],
        .sayAgain: [
            "zeg dat nog eens", "zeg dat opnieuw", "zeg het nog eens", "zeg het opnieuw",
            "nog eens zeggen",
        ],
        .openMenu: ["menu", "toon menu", "toon het menu", "open menu", "open het menu"],
        .showToday: ["toon mijn dag", "laat mijn dag zien", "toon vandaag", "laat vandaag zien"],
        .stop: ["stop", "stoppen"],
        .stopVideo: ["stop de video", "stop video", "stop het filmpje"],
        .stopTeleprompter: [
            "stop de autocue", "stop autocue", "sluit de autocue", "stop de teleprompter",
            "sluit de teleprompter",
        ],
        .dismiss: ["negeren", "negeer dat", "negeer dit", "weg ermee"],
        .later: ["later", "niet nu", "herinner me later", "straks"],
        .notUseful: [
            "niet nuttig", "dat is niet nuttig", "niet handig", "daar heb ik niets aan",
        ],
        .readMessage: ["lees voor", "lees het voor", "lees het bericht voor", "lees dat voor"],
        .sendOnPhone: [
            "verstuur het op mijn telefoon", "verstuur het op de telefoon", "zet het op mijn telefoon",
            "stuur het via mijn telefoon",
        ],
        .pause: ["pauze", "pauzeer", "pauzeren", "wacht", "wacht even"],
        .resume: ["hervat", "hervatten", "ga door", "doorgaan", "ga verder"],
        .restart: [
            "opnieuw beginnen", "begin opnieuw", "vanaf het begin", "terug naar het begin",
            "terug naar boven",
        ],
        .faster: ["sneller", "ga sneller", "iets sneller"],
        .slower: ["langzamer", "ga langzamer", "trager", "te snel", "iets langzamer"],
        .zoomIn: ["inzoomen", "zoom in", "dichterbij", "vergroot"],
        .zoomOut: ["uitzoomen", "zoom uit", "verder weg", "verklein"],
        .wholePage: ["hele pagina", "de hele pagina", "toon de hele pagina", "volledige pagina"],
        .up: ["omhoog", "naar boven", "ga omhoog"],
        .down: ["omlaag", "naar beneden", "ga omlaag"],
        .left: ["links", "naar links", "ga naar links"],
        .right: ["rechts", "naar rechts", "ga naar rechts"],
        .topLeft: ["linksboven", "links boven", "linkerbovenhoek", "de linkerbovenhoek"],
        .topRight: ["rechtsboven", "rechts boven", "rechterbovenhoek", "de rechterbovenhoek"],
        .bottomLeft: ["linksonder", "links onder", "linkeronderhoek", "de linkeronderhoek"],
        .bottomRight: ["rechtsonder", "rechts onder", "rechteronderhoek", "de rechteronderhoek"],
        .nextDiagram: [
            "volgende tekening", "de volgende tekening", "volgend schema", "het volgende schema",
            "volgende figuur", "andere tekening", "het andere schema",
        ],
        .showPage: [
            "toon de pagina", "laat de pagina zien", "de pagina", "pagina", "toon de afbeelding",
            "laat de afbeelding zien",
        ],
        .readPage: [
            "lees", "lees het", "lees de tekst", "toon de tekst", "laat de tekst zien", "de tekst",
            "tekst",
        ],
        .closeUp: ["close-up", "van dichtbij", "beter bekijken", "van dichterbij bekijken"],
        .rightHalf: ["rechterhelft", "de rechterhelft", "toon de rechterhelft", "rechter helft"],
        .leftHalf: ["linkerhelft", "de linkerhelft", "toon de linkerhelft", "linker helft"],
        .goToBottom: [
            "helemaal naar beneden", "naar de onderkant", "ga naar de onderkant",
            "onderkant van de pagina", "naar het einde van de pagina", "onderaan de pagina",
        ],
        .rows: [
            "rijen", "de rijen", "toon de rijen", "laat de rijen zien", "lees de tabel",
        ],
        .showRow: ["toon rij …", "toon …", "laat rij … zien", "laat … zien"],
        .zoomInto: ["zoom in op …", "inzoomen op …", "vergroot …", "dichterbij …"],
        .diagramAt: [
            "de … tekening", "… tekening", "het … schema", "… schema", "de … figuur", "… figuur",
            "de … afbeelding",
        ],
        .placeTable: ["tabel"],
        .placeDiagram: ["tekening", "schema", "diagram", "figuur", "afbeelding"],
        .placeTop: ["boven", "bovenkant", "midden boven"],
        .placeLeft: ["links", "linkerkant"],
        .placeMiddle: ["midden", "het midden"],
        .placeRight: ["rechts", "rechterkant"],
        .placeBottom: ["onder", "onderkant", "midden onder"],
        .positionTop: ["bovenste"],
        .positionBottom: ["onderste"],
        .positionLeft: ["linker", "linkse"],
        .positionRight: ["rechter", "rechtse"],
        .positionFirst: ["eerste", "1e"],
        .positionSecond: ["tweede", "2e"],
        .positionThird: ["derde", "3e"],
        .positionLast: ["laatste"],
    ]

    private static let stop = PhraseSet(
        phrases: [
            "stop", "stop maar", "stop ermee", "hou op", "houd op", "hou maar op", "wees stil",
            "hou je mond", "houd je mond", "hou uw mond", "zwijg", "nee laat maar", "laat maar zitten",
            "vergeet het maar", "annuleer dat", "kun je stoppen", "kan je stoppen", "kunt u stoppen",
            "wil je stoppen", "stoppen met praten",
        ],
        whole: ["laat maar", "stil", "annuleer", "genoeg", "stoppen"],
        joinedEndings: ["nu", "maar"],
        questionOpenings: [
            "kun je stoppen met", "kan je stoppen met", "kunt u stoppen met", "wil je stoppen met",
        ])

    private static let interrupt = PhraseSet(
        phrases: ["stop", "stop stop"])

    private static let goodbye = PhraseSet(
        phrases: [
            "tot ziens", "doei", "doeg", "daag", "dag dag", "ciao", "salut", "tot straks", "tot later",
            "tot de volgende keer", "dat was het", "dat was alles", "dat is alles", "ik ben klaar",
            "beëindig het gesprek", "ik moet gaan", "ik moet weg", "ik moet ervandoor", "ik ga ervandoor",
        ],
        whole: ["dag", "tot morgen"],
        around: [
            "nu", "dan", "oké", "ok", "oke", "goed", "bedankt", "dank", "dankjewel", "dankuwel", "merci",
            "je", "jou", "u", "jullie", "wel", "voor", "de", "het", "hulp", "alles", "heel", "erg",
            "hartelijk", "veel", "dat", "hoor", "hé", "zo", "en", "nog", "een", "fijne", "goede",
            "prettige", "leuke", "dag", "avond", "nacht", "weekend", "slaap", "slaapwel", "welterusten",
            "tot", "straks", "later", "ziens", "volgende", "keer", "doei", "daag", "salut", "alsjeblieft",
            "alstublieft", "was", "top", "super", "verder", "vandaag", "allez",
        ],
        thanks: [
            "bedankt", "dank je", "dank je wel", "dankjewel", "dank u", "dank u wel", "dankuwel", "merci",
        ],
        ambiguous: ["ik moet gaan", "ik moet weg", "ik ben klaar"],
        questionWords: [
            "hoe", "hoeveel", "hoelang", "waar", "waarheen", "waarom", "wanneer", "wat", "wie", "welke",
            "welk", "of",
        ])

    private static let photo = PhraseSet(
        phrases: [
            "maak een foto", "maak eens een foto", "maak even een foto", "maak nog een foto", "maak foto",
            "neem een foto", "neem eens een foto", "neem foto", "trek een foto", "trek eens een foto",
            "kun je een foto maken", "kan je een foto maken", "kunt u een foto maken",
            "wil je een foto maken", "kan je een foto nemen", "kan je een foto trekken",
            "maak een liggende foto", "neem een liggende foto", "maak een horizontale foto",
            "neem een horizontale foto",
        ],
        whole: ["foto maken"])

    private static let photoLandscape = PhraseSet(
        phrases: [
            "liggende foto", "horizontale foto", "in liggend formaat", "in landschapsmodus",
            "in landscape",
        ])

    private static let photoSave = PhraseSet(
        phrases: [
            "sla hem op", "sla het op", "sla die op", "sla 'm op", "sla op", "sla de foto op",
            "sla hem lokaal op", "sla het lokaal op", "opslaan", "bewaar hem", "bewaar het", "bewaar die",
            "bewaar 'm", "bewaar de foto", "bewaar", "bewaren",
        ],
        around: [
            "en", "en dan", "dan", "daarna", "alleen", "gewoon", "met mijn bril", "met de bril", "hiervan",
            "daarvan", "lokaal", "op mijn telefoon", "op de telefoon", "op mijn iphone", "in mijn foto's",
            "bij mijn foto's", "in foto's", "in mijn galerij", "in de galerij", "voor mij",
        ])

    private static let newTopic = PhraseSet(
        phrases: [
            "nieuw onderwerp", "ander onderwerp", "nieuw gesprek", "begin opnieuw", "opnieuw beginnen",
            "laten we opnieuw beginnen", "we beginnen opnieuw", "begin een nieuw gesprek",
            "start een nieuw gesprek", "wis het gesprek", "wis dit gesprek", "gesprek wissen",
            "vergeet dit gesprek", "vergeet dat", "reset het gesprek",
        ],
        around: [
            "een", "graag", "alsjeblieft", "alstublieft", "nu", "oké", "ok", "oke", "goed", "dan",
            "bedankt", "dank je", "laten we", "we", "met", "begin", "beginnen", "start", "even", "kunnen",
            "kun je", "ik", "wil",
        ])

    private static let narrationStopNarrating = PhraseSet(
        phrases: [
            "stop met beschrijven", "stop met vertellen", "hou op met beschrijven",
            "houd op met beschrijven", "hou op met vertellen", "houd op met vertellen",
            "stop de beschrijving", "niet meer beschrijven",
        ])

    private static let narrationStop = PhraseSet(
        phrases: [
            "stop met kijken", "stop met meekijken", "hou op met kijken", "houd op met kijken",
            "hou op met meekijken", "houd op met meekijken", "kijk niet meer mee", "niet meer meekijken",
            "zet de beschrijving uit", "schakel de beschrijving uit", "zet het meekijken uit",
        ])

    private static let narrationStartNarrating = PhraseSet(
        phrases: [
            "begin met beschrijven", "begin te beschrijven", "start met beschrijven",
            "beschrijf wat je ziet", "beschrijf wat u ziet", "beschrijf wat ge ziet", "blijf beschrijven",
            "vertel me steeds wat je ziet", "vertel onderweg wat je ziet",
            "beschrijf onderweg wat je ziet", "zet de beschrijving aan", "start de beschrijving",
        ])

    private static let narrationStart = PhraseSet(
        phrases: [
            "begin met kijken", "begin met meekijken", "begin mee te kijken", "start met meekijken",
            "kijk met me mee", "kijk met mij mee", "kijk mee", "blijf kijken", "blijf meekijken",
            "hou de omgeving in de gaten", "houd de omgeving in de gaten", "hou een oogje in het zeil",
        ])

    private static let cameraQuestion = PhraseSet(
        phrases: [
            "kijk naar", "kijk eens", "kijk hier", "waar kijk ik naar", "wat zie je", "wat zie jij",
            "wat ziet u", "wat ziet ge", "wat zie ik", "wat kun je zien", "wat kan je zien",
            "vertel me wat je ziet", "wat is dit", "wat is dat", "wat zijn dit", "wat zijn dat",
            "wat zijn deze", "wat zijn die", "beschrijf dit", "beschrijf dat", "beschrijf wat er",
            "beschrijf mijn omgeving", "wat is er voor me", "wat staat er voor me", "wat ligt er voor me",
            "recht voor me", "vlak voor me", "voor mijn neus", "om me heen", "rondom mij", "rond mij",
            "lees dit", "lees dat eens", "lees dat even", "lees dat voor", "lees eens voor",
            "lees het bord", "lees het menu", "lees de menukaart", "lees de kaart", "lees het etiket",
            "lees het label", "lees de tekst", "lees wat er staat", "lees eens wat er staat",
            "wat staat hier", "wat staat daar", "wat staat erop", "wat staat er op dit",
            "wat staat er op dat", "wat staat er op deze", "wat staat er op die",
            "wat staat er op het bord", "wat staat er geschreven", "wat zegt dit", "wat zegt dat",
            "identificeer dit", "identificeer dat", "herken je dit", "herken je dat", "welk soort",
            "welke soort", "wat voor soort", "welk merk", "welk model", "welke plant", "welke bloem",
            "welke boom", "welke vogel", "welk dier", "welk insect", "welk beestje", "welk schilderij",
            "welk kunstwerk", "wie heeft dit geschilderd", "wie heeft dat geschilderd",
            "wie heeft dit gemaakt", "waar ben ik", "welk gebouw", "welke straat", "welke winkel",
            "welke kant", "welke richting", "hoe ver is", "hoe kom ik", "hoe geraak ik", "welk eten",
            "welk gerecht", "hoeveel calorieën", "welke ingrediënten", "hoeveel kost", "wat kost",
            "hoe duur is", "wat is de prijs", "scan dit", "scan dat", "scan de code", "scan de barcode",
            "scan de streepjescode", "scan de qr", "vertaal dit", "vertaal dat", "vertaal het bord",
            "vertaal het menu", "vertaal de menukaart", "welke taal is", "in welke taal", "welke kleur",
            "wat voor kleur", "neem een kijkje", "zie je dit", "zie je dat", "kun je zien", "kan je zien",
            "kunt u zien",
        ])

    private static let cameraPointing = PhraseSet(
        phrases: [
            "is dit", "dit is", "zijn dit", "dit zijn", "dit hier", "dat daar", "deze hier", "die daar",
            "dit ding", "dat ding", "hier voor me", "daar voor me",
        ])

    private static let cameraShort = PhraseSet(
        phrases: [
            "dit", "scan", "lees voor", "lees eens", "lees even", "kijk even", "wat staat er",
            "beschrijf het", "beschrijf eens", "lees", "zie", "kijk", "beschrijf",
        ],
        whole: ["dat", "en dat"],
        longestUtterance: 3)

    private static let captionsStart = PhraseSet(
        phrases: [
            "ondertiteling aan", "zet ondertiteling aan", "zet de ondertiteling aan",
            "doe de ondertiteling aan", "schakel de ondertiteling in", "start ondertiteling",
            "start de ondertiteling", "toon ondertiteling", "toon de ondertiteling",
            "laat de ondertiteling zien", "ondertitels aan", "zet ondertitels aan",
            "zet de ondertitels aan", "doe de ondertitels aan", "schakel de ondertitels in",
            "start ondertitels", "start de ondertitels", "toon ondertitels", "toon de ondertitels",
            "laat de ondertitels zien", "begin met ondertitelen", "live ondertiteling aan",
            "zet live ondertiteling aan", "zet de live ondertiteling aan", "start live ondertiteling",
            "start de live ondertiteling",
        ])

    private static let captionsStop = PhraseSet(
        phrases: [
            "ondertiteling uit", "zet ondertiteling uit", "zet de ondertiteling uit",
            "doe de ondertiteling uit", "schakel de ondertiteling uit", "stop ondertiteling",
            "stop de ondertiteling", "verberg ondertiteling", "verberg de ondertiteling",
            "ondertitels uit", "zet ondertitels uit", "zet de ondertitels uit", "doe de ondertitels uit",
            "schakel de ondertitels uit", "stop ondertitels", "stop de ondertitels", "verberg ondertitels",
            "verberg de ondertitels", "stop met ondertitelen", "live ondertiteling uit",
            "zet live ondertiteling uit", "zet de live ondertiteling uit", "stop live ondertiteling",
            "stop de live ondertiteling",
        ])

    private static let hintsStart = PhraseSet(
        phrases: [
            "hints aan", "zet hints aan", "zet de hints aan", "schakel de hints in", "start hints",
            "start de hints", "begin met hints", "live hints aan", "zet live hints aan",
            "zet de live hints aan", "schakel de live hints in", "start live hints", "start de live hints",
            "begin met live hints", "geef me hints in deze vergadering",
            "geef me hints tijdens deze vergadering", "geef me hints in dit gesprek",
            "geef me hints tijdens dit gesprek",
        ])

    private static let hintsStop = PhraseSet(
        phrases: [
            "hints uit", "zet hints uit", "zet de hints uit", "schakel de hints uit", "stop hints",
            "stop de hints", "stop met hints", "live hints uit", "zet live hints uit",
            "zet de live hints uit", "schakel de live hints uit", "stop live hints", "stop de live hints",
            "stop met live hints", "geen hints meer", "stop met hints geven",
        ])

    private static let hintsShow = PhraseSet(
        phrases: [
            "toon de hint", "laat de hint zien", "laat me de hint zien", "toon de hint opnieuw",
            "laat de hint opnieuw zien", "laat de hint nog eens zien", "laat de hint weer zien",
            "toon de hints", "laat de hints zien", "laat me de hints zien", "toon de hints opnieuw",
            "laat de hints opnieuw zien", "laat de hints nog eens zien", "laat de hints weer zien",
            "toon hints", "haal de hints terug",
        ])

    private static let hintsAbout = PhraseSet(
        phrases: [
            "geef me hints over …", "geef me een hint over …", "geef hints over …", "hint me over …",
            "luister naar het woord …", "let op het woord …",
        ],
        articles: ["de", "het"])

    private static let talkThroughStart = PhraseSet(
        phrases: [
            "begeleid me erdoorheen", "begeleid me hierdoorheen", "begeleid me stap voor stap",
            "begeleid me door de klus", "begeleid me door deze klus", "begeleid me door de procedure",
            "leid me erdoorheen", "leid me hierdoorheen", "loods me erdoorheen", "praat me erdoorheen",
            "praat me hierdoorheen", "praat me door de klus", "praat me door de procedure",
            "neem het stap voor stap met me door", "start de begeleiding",
        ])

    private static let talkThroughStop = PhraseSet(
        phrases: [
            "stop met begeleiden", "stop met mij begeleiden", "stop met me te begeleiden",
            "stop de begeleiding", "begeleiding uit", "zet de begeleiding uit", "hou op met begeleiden",
            "je hoeft me niet meer te begeleiden",
        ])

    private static let talkThroughJustGo = PhraseSet(
        phrases: [
            "ga door zonder te vragen", "ga verder zonder te vragen", "ga gewoon door zonder te vragen",
            "ga gewoon verder zonder te vragen", "doorgaan zonder te vragen",
            "je hoeft het niet steeds te vragen", "je hoeft niet steeds te vragen",
            "vraag het niet elke keer",
        ])

    private static let liveStart = PhraseSet(
        phrases: [
            "start een live gesprek", "start een livegesprek", "start live gesprek", "start livegesprek",
            "start het live gesprek", "begin een live gesprek", "begin een livegesprek",
            "start een live sessie", "start een livesessie", "start live sessie", "start de live modus",
            "start live modus",
        ])

    private static let liveStartMode = PhraseSet(
        phrases: ["start …", "start … modus", "begin met …"],
        articles: ["de", "het", "een"])

    private static let stepNext = PhraseSet(
        phrases: [
            "volgende", "de volgende", "verder", "volgende stap", "de volgende stap",
            "naar de volgende stap", "ga verder", "ga door", "doorgaan", "verdergaan",
        ])

    private static let stepRepeat = PhraseSet(
        phrases: [
            "herhaal", "herhaal dat", "herhaal de stap", "herhaal deze stap", "stap herhalen", "opnieuw",
            "nog een keer", "nog eens", "lees het nog eens", "lees de stap opnieuw",
            "lees dat opnieuw voor", "zeg dat nog eens", "zeg dat opnieuw", "zeg het nog eens",
            "zeg het opnieuw", "nog eens zeggen", "wat was dat",
        ])

    private static let whatWasThat = PhraseSet(
        phrases: [
            "wat was dat", "wat zei je", "wat zei je net", "wat heb je gedaan", "wat heb je net gedaan",
            "wat deed je", "wat is er gebeurd", "wat gebeurde er", "zeg het", "zeg het maar",
            "herhaal dat", "zeg dat nog eens", "zeg dat opnieuw", "zeg het nog eens", "zeg het opnieuw",
            "nog eens zeggen",
        ])

    private static let replyNod = PhraseSet(
        phrases: [
            "ja", "jaja", "jep", "mhm", "hmm", "mm", "oké", "ok", "oke", "okay", "goed", "prima",
            "precies", "klopt", "juist", "ik snap het", "snap ik", "begrepen", "ik begrijp het",
            "duidelijk", "natuurlijk", "inderdaad", "leuk", "mooi", "interessant",
        ],
        around: ["oh", "o", "ah", "nou", "eh", "uh", "is", "heel"])

    private static let replyWait = PhraseSet(
        phrases: [
            "wacht", "wacht even", "wacht eens", "wacht eens even", "even wachten", "momentje",
            "een moment", "één moment", "moment", "een momentje", "ogenblikje", "een seconde",
            "één seconde", "seconde", "een minuut", "één minuut", "een minuutje", "pauze", "pauzeer",
        ],
        around: [
            "nee", "oh", "sorry", "eh", "uh", "alsjeblieft", "alstublieft", "even", "hé",
        ])

    private static let replyGoOn = PhraseSet(
        phrases: [
            "ga door", "ga maar door", "ga verder", "ga maar verder", "praat verder", "praat maar door",
            "verder", "vertel verder", "ik ben er weer", "ik luister", "je kunt verder", "hervat",
        ],
        around: ["sorry", "alsjeblieft", "alstublieft", "maar", "nu"])
}
