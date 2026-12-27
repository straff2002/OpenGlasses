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
        ],
        whole: ["foto maken"])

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
}
