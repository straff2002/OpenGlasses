// Written from docs/plans/OV-phrase-sheets/de.json by write-rows.py. Change the sheet, not this.

/// What a German speaker says for the everyday commands and the features (Plan OV).
enum GermanPhrases {
    typealias PhraseSet = CommandPhrases.PhraseSet

    static let row = CommandPhrases.Row(
        questionLeadIns: [
            "wie", "warum", "wieso", "weshalb", "wozu", "wofür", "was passiert wenn",
            "was passiert wenn ich", "was heißt", "was heisst", "was bedeutet", "was macht", "was tut",
            "weißt du wie", "weisst du wie", "wissen sie wie", "kannst du mir sagen wie",
            "kannst du mir erklären wie", "sag mir wie", "zeig mir wie", "erklär mir wie",
            "ist es möglich", "geht es dass", "wenn ich sage", "was ist der beste weg",
        ],
        wordsBefore: [
            "ok", "okay", "hey", "äh", "ähm", "ja", "gut", "na gut", "also", "so", "nun", "jetzt", "dann",
            "und", "komm", "bitte",
        ],
        wordsAfter: ["bitte", "jetzt", "mal", "danke", "sofort", "bitte jetzt"],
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
        ]).adding(CommandPhrases.lens(lens, articles: ["der", "die", "das", "den", "dem"]))

    /// The lens's words. `CommandPhrases.lensRecipe` says which commands each is part of.
    private static let lens: [CommandPhrases.LensWord: [String]] = [
        .next: [
            "weiter", "nächste", "nächster", "nächstes", "der nächste", "die nächste", "das nächste",
        ],
        .nextPage: [
            "nächste seite", "die nächste seite", "zur nächsten seite", "seite weiter",
            "eine seite weiter", "weiterblättern", "umblättern", "blätter um", "blättere um",
        ],
        .nextLine: ["nächste zeile", "die nächste zeile", "zeile weiter", "eine zeile weiter"],
        .nextCard: ["nächste karte", "die nächste karte", "zur nächsten karte"],
        .done: [
            "fertig", "erledigt", "das ist erledigt", "das ist fertig", "schritt fertig",
            "schritt erledigt", "abgeschlossen", "gemacht", "als erledigt markieren", "nächster schritt",
            "der nächste schritt", "zum nächsten schritt",
        ],
        .skip: [
            "überspringen", "überspring das", "überspringe das", "überspring den schritt",
            "überspringe den schritt", "überspring diesen schritt", "überspringe diesen schritt",
            "schritt überspringen", "diesen schritt überspringen", "auslassen", "lass das aus",
        ],
        .back: [
            "zurück", "geh zurück", "gehe zurück", "zurückgehen", "einen zurück", "eins zurück",
            "vorherige", "vorheriger", "vorheriges", "der vorherige", "die vorherige", "das vorherige",
        ],
        .previousPage: [
            "vorherige seite", "die vorherige seite", "vorige seite", "zur vorherigen seite",
            "seite zurück", "eine seite zurück", "zurückblättern", "blätter zurück", "blättere zurück",
        ],
        .previousLine: [
            "vorherige zeile", "die vorherige zeile", "vorige zeile", "zeile zurück", "eine zeile zurück",
        ],
        .previousCard: [
            "vorherige karte", "die vorherige karte", "vorige karte", "karte zurück", "eine karte zurück",
        ],
        .previousStep: [
            "vorheriger schritt", "der vorherige schritt", "voriger schritt", "zum vorherigen schritt",
            "schritt zurück", "einen schritt zurück", "geh einen schritt zurück",
        ],
        .briefing: [
            "was gibt's neues", "was gibts neues", "was gibt es neues", "gibt's was neues",
            "gibts was neues", "gibt es was neues", "gibt es etwas neues", "gibt es neuigkeiten",
            "bring mich auf den neuesten stand", "bring mich auf den neusten stand",
            "hast du was für mich", "hast du etwas für mich", "was steht an", "was ist als nächstes dran",
            "was ist fertig", "überblick", "mein überblick", "zeig meinen überblick",
            "zeig mir meinen überblick", "mein briefing",
        ],
        .close: [
            "schließen", "schliessen", "schließ das", "schliess das", "schließe das", "schliesse das",
            "zumachen", "mach zu", "mach das zu",
        ],
        .hide: [
            "ausblenden", "blend das aus", "blende das aus", "weg damit", "mach das weg", "nimm das weg",
            "versteck das", "verstecken",
        ],
        .clear: ["alles weg", "leeren", "display leeren", "anzeige leeren", "leer machen"],
        .closePage: [
            "seite schließen", "seite schliessen", "schließ die seite", "schliess die seite",
            "schließe die seite", "schliesse die seite", "mach die seite zu",
        ],
        .exit: ["beenden", "verlassen", "abbrechen", "menü verlassen", "raus hier"],
        .showAnswerAgain: [
            "zeig das noch mal", "zeig das nochmal", "zeig das noch einmal", "zeig mir das noch mal",
            "zeig mir das nochmal", "zeig mir das noch einmal", "zeige das noch mal",
            "zeige das noch einmal", "zeig es noch mal", "zeig es nochmal", "zeig es noch einmal",
            "zeig das wieder", "zeig die antwort", "zeig mir die antwort", "zeige die antwort",
            "antwort zeigen", "zeig die antwort noch mal", "zeig die antwort nochmal",
            "zeig die antwort noch einmal", "zeig mir die antwort noch mal",
            "zeig mir die antwort nochmal", "zeig mir die antwort noch einmal", "zeig die letzte antwort",
            "zeig mir die letzte antwort", "zurück zur antwort", "geh zurück zur antwort",
            "zeig das gespräch", "zeig mir das gespräch", "zeige das gespräch", "gespräch zeigen",
            "zeig die unterhaltung", "hol die antwort zurück", "hol das zurück",
        ],
        .earlierAnswer: [
            "vorherige antwort", "die vorherige antwort", "vorige antwort", "frühere antwort", "früher",
            "zeig die vorherige antwort", "zeig mir die vorherige antwort", "zur vorherigen antwort",
            "die antwort davor", "antwort davor",
        ],
        .latestAnswer: [
            "neueste antwort", "die neueste antwort", "neuste antwort", "die neuste antwort", "neueste",
            "die neueste", "neuste", "die neuste", "aktuelle antwort", "die aktuelle antwort",
            "zeig die neueste antwort", "zeig mir die neueste antwort", "zurück zur neuesten antwort",
            "zurück zur neuesten",
        ],
        .sayAgain: [
            "sag das noch mal", "sag das nochmal", "sag das noch einmal", "sag es noch mal",
            "sag es nochmal", "sag es noch einmal", "sag's noch mal", "sag's nochmal", "noch mal sagen",
            "noch einmal sagen", "wiederhol das", "wiederhole das",
        ],
        .openMenu: [
            "menü", "menü öffnen", "öffne das menü", "öffne menü", "mach das menü auf", "zeig das menü",
            "zeige das menü", "zeig menü", "menü zeigen", "menü anzeigen",
        ],
        .showToday: [
            "zeig meinen tag", "zeig mir meinen tag", "zeige meinen tag", "mein tag", "meinen tag zeigen",
            "zeig mir heute", "zeig heute",
        ],
        .stop: ["stopp", "stop", "stoppen", "anhalten", "halt", "halt an", "halte an"],
        .stopVideo: [
            "video stoppen", "stopp das video", "stoppe das video", "stopp video", "video anhalten",
            "halt das video an", "halte das video an", "video beenden", "clip stoppen", "stopp den clip",
            "stoppe den clip",
        ],
        .stopTeleprompter: [
            "teleprompter beenden", "beende den teleprompter", "teleprompter stoppen",
            "stopp den teleprompter", "stoppe den teleprompter", "teleprompter schließen",
            "teleprompter schliessen", "schließ den teleprompter", "schliess den teleprompter",
            "schließe den teleprompter", "schliesse den teleprompter", "teleprompter aus",
            "mach den teleprompter aus",
        ],
        .dismiss: [
            "verwerfen", "ignorieren", "ignorier das", "ignoriere das", "ausblenden", "weg damit",
            "brauche ich nicht", "brauch ich nicht",
        ],
        .later: [
            "später", "nicht jetzt", "jetzt nicht", "vielleicht später", "erinner mich später",
            "erinnere mich später", "erinner mich später daran", "erinnere mich später daran",
            "später erinnern",
        ],
        .notUseful: [
            "nicht hilfreich", "das ist nicht hilfreich", "nicht nützlich", "das ist nicht nützlich",
            "das hilft mir nicht", "das bringt mir nichts", "bringt mir nichts",
        ],
        .readMessage: [
            "lies vor", "lies es vor", "lies das vor", "lies es mir vor", "lies mir das vor", "vorlesen",
            "lesen", "lies die nachricht vor", "lies mir die nachricht vor", "nachricht vorlesen",
        ],
        .sendOnPhone: [
            "am iphone senden", "auf dem iphone senden", "auf meinem iphone senden", "am handy senden",
            "auf dem handy senden", "auf meinem handy senden", "schick es von meinem handy",
            "schick es von meinem iphone", "sende es von meinem iphone", "schick es über mein handy",
            "leg es auf mein handy", "leg es auf mein iphone",
        ],
        .pause: [
            "pause", "pausieren", "mach pause", "mach eine pause", "warte", "warte kurz", "warte mal",
            "kurz warten", "moment", "einen moment", "moment mal",
        ],
        .resume: [
            "fortsetzen", "fortfahren", "mach weiter", "weitermachen", "fahr fort", "lauf weiter",
            "weiterlaufen lassen",
        ],
        .restart: [
            "von vorne", "von vorn", "noch mal von vorne", "nochmal von vorne", "noch einmal von vorne",
            "fang von vorne an", "fang noch mal an", "fang nochmal an", "von anfang an", "zum anfang",
            "zurück zum anfang", "an den anfang", "neu starten",
        ],
        .faster: [
            "schneller", "etwas schneller", "ein bisschen schneller", "bisschen schneller",
            "mach schneller", "zu langsam",
        ],
        .slower: [
            "langsamer", "etwas langsamer", "ein bisschen langsamer", "bisschen langsamer",
            "mach langsamer", "nicht so schnell", "zu schnell",
        ],
        .zoomIn: [
            "reinzoomen", "zoom rein", "zoome rein", "heranzoomen", "zoom ran", "zoom heran", "vergrößern",
            "vergrössern", "größer", "grösser", "näher", "näher ran", "geh näher ran",
        ],
        .zoomOut: [
            "rauszoomen", "zoom raus", "zoome raus", "herauszoomen", "zoom heraus", "verkleinern",
            "kleiner", "weiter weg", "weiter raus",
        ],
        .wholePage: [
            "ganze seite", "die ganze seite", "zeig die ganze seite", "zeig mir die ganze seite",
            "ganze seite zeigen", "gesamte seite", "die gesamte seite",
        ],
        .up: [
            "nach oben", "hoch", "weiter nach oben", "weiter hoch", "geh nach oben", "geh hoch", "rauf",
            "hinauf", "höher",
        ],
        .down: [
            "nach unten", "runter", "weiter nach unten", "weiter runter", "geh nach unten", "geh runter",
            "hinunter", "tiefer",
        ],
        .left: [
            "nach links", "links", "weiter nach links", "weiter links", "geh nach links",
        ],
        .right: [
            "nach rechts", "rechts", "weiter nach rechts", "weiter rechts", "geh nach rechts",
        ],
        .topLeft: [
            "oben links", "links oben", "linke obere ecke", "die linke obere ecke", "obere linke ecke",
            "die obere linke ecke",
        ],
        .topRight: [
            "oben rechts", "rechts oben", "rechte obere ecke", "die rechte obere ecke",
            "obere rechte ecke", "die obere rechte ecke",
        ],
        .bottomLeft: [
            "unten links", "links unten", "linke untere ecke", "die linke untere ecke",
            "untere linke ecke", "die untere linke ecke",
        ],
        .bottomRight: [
            "unten rechts", "rechts unten", "rechte untere ecke", "die rechte untere ecke",
            "untere rechte ecke", "die untere rechte ecke",
        ],
        .nextDiagram: [
            "nächstes diagramm", "das nächste diagramm", "nächste zeichnung", "die nächste zeichnung",
            "nächste abbildung", "die nächste abbildung", "nächstes bild", "das nächste bild",
            "nächster schaltplan", "der nächste schaltplan", "anderes diagramm", "das andere diagramm",
            "die andere zeichnung", "die andere abbildung",
        ],
        .showPage: [
            "zeig die seite", "zeig mir die seite", "zeige die seite", "seite zeigen", "seite anzeigen",
            "die seite", "seite", "zeig das bild", "zeig mir das bild", "bild zeigen", "das bild", "bild",
        ],
        .readPage: [
            "vorlesen", "lies vor", "lies es vor", "lies das vor", "lesen", "lies", "lies das",
            "lies den text", "lies den text vor", "lies mir den text vor", "zeig den text",
            "zeig mir den text", "text zeigen", "der text", "den text", "text",
        ],
        .closeUp: [
            "nahaufnahme", "die nahaufnahme", "zeig die nahaufnahme", "zeig mir die nahaufnahme",
            "aus der nähe", "genauer ansehen", "genauer anschauen", "schau genauer hin",
            "sieh genauer hin", "von nahem",
        ],
        .rightHalf: [
            "rechte hälfte", "die rechte hälfte", "zeig die rechte hälfte", "zeig mir die rechte hälfte",
            "zur rechten hälfte", "rechte seite", "die rechte seite",
        ],
        .leftHalf: [
            "linke hälfte", "die linke hälfte", "zeig die linke hälfte", "zeig mir die linke hälfte",
            "zur linken hälfte", "linke seite", "die linke seite",
        ],
        .goToBottom: [
            "ganz nach unten", "geh ganz nach unten", "ganz unten", "zum seitenende", "ans seitenende",
            "seitenende", "zum ende der seite", "ans ende der seite", "ende der seite", "unterer rand",
            "zum unteren rand",
        ],
        .rows: [
            "zeilen", "die zeilen", "zeig die zeilen", "zeig mir die zeilen", "zeilen zeigen",
            "zeilen anzeigen", "tabellenzeilen", "lies die zeilen", "lies die zeilen vor",
            "lies die tabelle", "lies die tabelle vor", "zeig die tabelle als zeilen",
        ],
        .showRow: [
            "zeig zeile …", "zeig die zeile …", "zeig mir zeile …", "zeig mir die zeile …",
            "zeige zeile …", "zeige die zeile …", "zeig …", "zeig mir …", "zeige …",
        ],
        .zoomInto: [
            "zoom auf …", "zoome auf …", "zoom zu …", "zoom zur …", "zoom zum …", "zoom in die …",
            "zoome in die …", "zoom ins …", "vergrößer …", "vergrösser …", "vergrößere …", "vergrössere …",
            "… vergrößern", "… vergrössern", "zoom … heran", "zoom … ran", "hol … näher ran", "näher an …",
            "näher ran an …", "geh näher an …", "näher zur …", "näher zum …", "zoom nach …",
        ],
        .diagramAt: [
            "das … diagramm", "die … zeichnung", "die … abbildung", "der … schaltplan", "den … schaltplan",
            "das … bild", "… diagramm", "… zeichnung", "… abbildung", "… schaltplan", "… bild",
            "das diagramm …", "die zeichnung …", "die abbildung …", "das bild …", "das …", "die …",
            "der …", "den …",
        ],
        .placeTable: ["tabelle"],
        .placeDiagram: [
            "diagramm", "zeichnung", "abbildung", "schaltplan", "bild", "schema", "skizze",
        ],
        .placeTop: [
            "oben", "oberer teil", "oberen teil", "oberen rand", "obere hälfte", "oben in der mitte",
            "mitte oben", "oben mitte",
        ],
        .placeLeft: ["links", "linke seite", "linken seite", "linken rand", "linken teil"],
        .placeMiddle: ["mitte", "zentrum"],
        .placeRight: ["rechts", "rechte seite", "rechten seite", "rechten rand", "rechten teil"],
        .placeBottom: [
            "unten", "unterer teil", "unteren teil", "unteren rand", "untere hälfte", "unten in der mitte",
            "mitte unten", "unten mitte",
        ],
        .placeTopLeft: [
            "ecke oben links", "ecke links oben", "linken oberen ecke", "oberen linken ecke",
        ],
        .placeTopRight: [
            "ecke oben rechts", "ecke rechts oben", "rechten oberen ecke", "oberen rechten ecke",
        ],
        .placeBottomLeft: [
            "ecke unten links", "ecke links unten", "linken unteren ecke", "unteren linken ecke",
        ],
        .placeBottomRight: [
            "ecke unten rechts", "ecke rechts unten", "rechten unteren ecke", "unteren rechten ecke",
        ],
        .positionTop: ["obere", "oberen", "oberes", "oberer", "oberste", "obersten", "oben"],
        .positionBottom: [
            "untere", "unteren", "unteres", "unterer", "unterste", "untersten", "unten",
        ],
        .positionLeft: ["linke", "linken", "linkes", "linker", "links"],
        .positionRight: ["rechte", "rechten", "rechtes", "rechter", "rechts"],
        .positionFirst: ["erste", "ersten", "erstes", "erster", "1."],
        .positionSecond: ["zweite", "zweiten", "zweites", "zweiter", "2."],
        .positionThird: ["dritte", "dritten", "drittes", "dritter", "3."],
        .positionLast: ["letzte", "letzten", "letztes", "letzter"],
    ]

    private static let stop = PhraseSet(
        phrases: [
            "stopp", "stop", "hör auf", "höre auf", "hör bitte auf", "hör jetzt auf", "hör mal auf",
            "hör endlich auf", "hör sofort auf", "hören sie auf", "hören sie bitte auf", "sei still",
            "sei bitte still", "sei jetzt still", "sei mal still", "sei ruhig", "sei bitte ruhig",
            "sei leise", "seien sie still", "seien sie bitte still", "halt den mund", "halt die klappe",
            "schweig", "kannst du bitte still sein", "kannst du still sein", "nicht mehr reden",
            "lass gut sein", "lass es gut sein",
        ],
        whole: [
            "halt", "halt an", "halt mal", "halt bitte", "aufhören", "bitte aufhören", "jetzt aufhören",
            "sofort aufhören", "kannst du aufhören", "kannst du bitte aufhören", "können sie aufhören",
            "können sie bitte aufhören", "stoppen", "ruhe", "ruhe bitte", "bitte ruhe", "ruhe jetzt",
            "still", "bitte still", "ruhig", "psst", "pst", "genug", "genug jetzt", "jetzt reicht's",
            "es reicht", "das reicht", "das reicht jetzt", "jetzt reicht es", "reicht", "reicht schon",
            "das reicht schon", "das reicht danke", "danke das reicht", "danke reicht", "okay das reicht",
            "genug danke", "schluss", "schluss jetzt", "schluss damit", "jetzt ist schluss", "basta",
            "abbrechen", "bitte abbrechen", "abbruch", "brich ab", "brich das ab", "vergiss es",
            "vergiss das", "ach vergiss es", "ist schon egal", "schon gut", "ist schon gut", "lass es",
            "lass das", "lass mal", "lass", "nein lass", "lass es sein", "nicht so wichtig",
            "ist nicht so wichtig", "macht nichts", "nichts", "doch nicht", "nein doch nicht",
            "nicht weiterlesen", "nicht weiterreden", "nicht vorlesen",
        ],
        questionOpenings: [
            "wo ist der", "wo ist der nächste", "wann ist der", "wann ist der nächste",
            "wann kommt der nächste", "wie weit ist der nächste", "wie heißt der nächste",
            "wie heisst der nächste",
        ])

    private static let interrupt = PhraseSet(
        phrases: ["stopp", "stop", "stopp stopp", "hör auf"],
        whole: [
            "halt", "halt halt", "aufhören", "ruhe", "still", "sei still", "sei ruhig", "genug", "schluss",
            "es reicht", "das reicht", "okay das reicht", "danke das reicht", "pst", "psst", "abbrechen",
            "halt an", "ruhe bitte", "genug jetzt", "halt den mund", "halt die klappe",
        ])

    private static let goodbye = PhraseSet(
        phrases: [
            "tschüss", "tschüs", "tschüssi", "tschau", "ciao", "auf wiedersehen", "auf wiederhören",
            "mach's gut", "machs gut", "das war's", "das wars", "das wär's", "das wärs", "das war alles",
            "das ist alles", "das wäre alles", "das war's für heute", "das wars für heute",
            "gespräch beenden", "beende das gespräch", "beende unser gespräch", "unterhaltung beenden",
            "beende die unterhaltung", "ende des gesprächs", "ich muss los", "ich muss jetzt los",
            "ich muss gehen", "ich muss jetzt gehen", "ich muss weg", "wir hören uns",
            "wir hören uns später", "wir sehen uns", "wir sehen uns später", "man sieht sich",
            "bis zum nächsten mal",
        ],
        whole: [
            "bis später", "okay bis später", "dann bis später", "also bis später", "danke bis später",
            "bis dann", "okay bis dann", "also bis dann", "danke bis dann", "bis bald", "also bis bald",
            "bis morgen", "okay bis morgen", "dann bis morgen", "danke bis morgen", "bis nachher",
            "bis gleich", "gute nacht", "danke gute nacht", "schönen tag noch", "einen schönen tag noch",
            "schönen abend noch", "einen schönen abend noch", "schönes wochenende", "schönen feierabend",
            "ich bin fertig", "ich bin fertig danke", "danke ich bin fertig", "okay ich bin fertig",
            "das wäre dann alles", "das war dann alles", "ich brauche nichts mehr",
            "danke ich brauche nichts mehr", "mehr brauche ich nicht", "nichts weiter danke",
            "nein danke das war's", "adieu", "ade", "baba", "pfiat di", "tschö",
        ],
        around: [
            "danke", "danke dir", "danke schön", "dankeschön", "danke sehr", "vielen dank",
            "vielen lieben dank", "besten dank", "herzlichen dank", "tausend dank", "merci",
            "merci vielmal", "bitte", "für deine hilfe", "für die hilfe", "für ihre hilfe", "für alles",
            "für heute", "für jetzt", "für den moment", "fürs erste", "von mir", "von meiner seite",
            "du hast mir sehr geholfen", "jetzt", "dann", "also", "und", "noch", "erstmal", "erst mal",
            "schon", "soweit", "so weit", "heute", "morgen", "später", "bald", "alles klar", "na dann",
            "avenkin", "tschüss", "tschüs", "tschau", "ciao", "servus", "ade", "auf wiedersehen",
            "mach's gut", "machs gut", "bis dann", "bis später", "bis bald", "bis morgen", "bis nachher",
            "bis gleich", "bis zum nächsten mal", "schönen tag", "einen schönen tag", "schönen tag noch",
            "einen schönen tag noch", "schönen abend", "einen schönen abend", "schönen abend noch",
            "einen schönen abend noch", "schönes wochenende", "ein schönes wochenende",
            "schönen feierabend", "gute nacht", "schlaf gut",
        ],
        thanks: [
            "danke", "danke dir", "danke schön", "dankeschön", "danke sehr", "vielen dank",
            "vielen lieben dank", "besten dank", "herzlichen dank", "tausend dank", "ich danke dir",
            "merci", "merci vielmal",
        ],
        ambiguous: [
            "das war alles", "das ist alles", "das wäre alles", "ich muss los", "ich muss jetzt los",
            "ich muss gehen", "ich muss jetzt gehen", "ich muss weg", "wir hören uns",
            "wir hören uns später", "wir sehen uns", "wir sehen uns später", "bis zum nächsten mal",
        ],
        questionWords: [
            "wie", "wieso", "weshalb", "warum", "wo", "wohin", "woher", "wann", "was", "wer", "wen", "wem",
            "welche", "welcher", "welches", "welchen", "welchem", "wieviel", "wofür", "wozu", "ob", "wenn",
            "falls", "bevor", "dass", "seit", "schreib", "schreibe", "schick", "schicke", "sag", "sage",
            "antworte",
        ])

    private static let photo = PhraseSet(
        phrases: [
            "mach ein foto", "mache ein foto", "mach mal ein foto", "mach bitte ein foto",
            "mach jetzt ein foto", "mach schnell ein foto", "mach noch ein foto", "mach mir ein foto",
            "mach bitte mal ein foto", "mach davon ein foto", "mach hiervon ein foto",
            "machen sie ein foto", "machen sie bitte ein foto", "mach ein bild davon",
            "mach davon ein bild", "mach hiervon ein bild", "mach ein bild von der", "mach ein bild vom",
            "mach ein bild von mir", "mach ein bild von uns", "nimm ein foto auf", "schieß ein foto",
            "schiess ein foto", "schieße ein foto", "knips ein foto", "knips das", "fotografier das",
            "fotografiere das", "fotografier mal", "kannst du ein foto machen",
            "kannst du mal ein foto machen", "kannst du bitte ein foto machen",
            "kannst du bitte mal ein foto machen", "kannst du davon ein foto machen",
            "kannst du ein foto davon machen", "könntest du ein foto machen", "können sie ein foto machen",
            "können sie bitte ein foto machen", "kannst du das fotografieren",
            "kannst du das bitte fotografieren", "mach ein paar fotos", "mach bitte ein paar fotos",
            "mach ein querformatfoto", "mach eine querformataufnahme",
            "kannst du ein foto im querformat machen", "kannst du bitte ein foto im querformat machen",
        ],
        whole: [
            "foto machen", "ein foto machen", "bitte ein foto machen", "foto aufnehmen",
            "ein foto aufnehmen", "bild machen", "ein bild machen", "mach ein bild", "mach mal ein bild",
            "mach bitte ein bild", "mach noch ein bild", "foto bitte", "ein foto bitte", "bitte ein foto",
            "noch ein foto", "noch ein foto bitte", "fotografieren", "fotografier", "fotografiere",
            "knips",
        ])

    private static let photoLandscape = PhraseSet(
        phrases: ["im querformat", "in querformat", "querformatfoto", "querformataufnahme"])

    private static let photoSave = PhraseSet(
        phrases: [
            "speichere es", "speicher es", "speichere das", "speicher das", "speichere sie",
            "speicher sie", "speichere das foto", "speicher das foto", "speichere das bild",
            "speicher das bild", "speichere", "speicher", "speichern", "es speichern", "speichern sie es",
            "speichern sie das foto",
        ],
        around: [
            "und", "und dann", "dann", "danach", "nur", "einfach", "mit meiner brille", "mit der brille",
            "davon", "hiervon", "lokal", "ab", "mir", "auf meinem handy", "auf dem handy",
            "auf meinem telefon", "auf dem telefon", "auf meinem iphone", "in meinen fotos",
            "in den fotos", "in fotos", "in meiner galerie", "in der galerie", "für mich",
        ])

    private static let newTopic = PhraseSet(
        phrases: [
            "neues thema", "neuen thema", "anderes thema", "anderen thema", "themawechsel",
            "themenwechsel", "thema wechseln", "wechsel das thema", "wechsle das thema",
            "wechseln wir das thema", "neues gespräch", "neuen gespräch", "neue unterhaltung",
            "neuen unterhaltung", "neuer chat", "neuen chat", "von vorne anfangen", "von vorn anfangen",
            "von vorne beginnen", "noch mal von vorne", "nochmal von vorne", "noch einmal von vorne",
            "fang von vorne an", "fang noch mal von vorne an", "fang nochmal von vorne an",
            "fangen wir von vorne an", "fangen wir noch mal an", "fangen wir noch mal von vorne an",
            "neu anfangen", "fang neu an", "fangen wir neu an", "vergiss dieses gespräch",
            "vergiss das gespräch", "vergiss unser gespräch", "gespräch zurücksetzen",
            "setz das gespräch zurück", "setze das gespräch zurück",
        ],
        around: [
            "ein", "eine", "einen", "einem", "einer", "mit", "zu", "bitte", "jetzt", "nun", "okay", "ok",
            "gut", "na gut", "also", "so", "dann", "danke", "hey", "ja", "und", "komm", "mal", "lass uns",
            "lasst uns", "wir", "können wir", "ich will", "ich möchte", "ich würde gern", "kannst du",
            "starte", "start", "starten", "beginne", "beginn", "beginnen", "anfangen", "wechseln",
            "machen wir", "ganz",
        ])

    private static let narrationStopNarrating = PhraseSet(
        phrases: [
            "hör auf zu beschreiben", "hör bitte auf zu beschreiben", "höre auf zu beschreiben",
            "hören sie auf zu beschreiben", "hör auf alles zu beschreiben",
            "hör auf mir alles zu beschreiben", "hör auf mit dem beschreiben",
            "hör auf mit der beschreibung", "hör auf zu erzählen was du siehst",
            "hör auf zu sagen was du siehst", "hör auf zu kommentieren", "stopp die beschreibung",
            "stoppe die beschreibung", "beschreibung stoppen", "beende die beschreibung",
            "beschreibung beenden", "kannst du aufhören zu beschreiben",
            "du musst nichts mehr beschreiben",
        ],
        whole: [
            "nicht mehr beschreiben", "beschreib nichts mehr", "beschreibe nichts mehr",
            "beschreib nicht mehr", "beschreibe nicht mehr", "bitte nicht mehr beschreiben",
        ])

    private static let narrationStop = PhraseSet(
        phrases: [
            "hör auf zu beobachten", "hör auf alles zu beobachten", "hör auf die umgebung zu beobachten",
            "hör auf mitzuschauen", "hör auf mitzusehen", "hör auf zuzuschauen", "hör auf zuzusehen",
            "hör auf zu schauen", "hör auf zu gucken", "hör auf hinzuschauen", "beobachtung beenden",
            "beende die beobachtung", "beobachtung stoppen", "stopp die beobachtung",
            "schalt die beobachtung aus", "schalte die beobachtung aus", "schalt die beschreibung aus",
            "schalte die beschreibung aus", "schalt die beschreibung ab", "schalte die beschreibung ab",
            "mach die beschreibung aus", "beschreibung ausschalten", "szenenbeschreibung beenden",
            "szenenbeschreibung ausschalten", "schalt die szenenbeschreibung aus",
            "schalte die szenenbeschreibung aus",
        ],
        whole: [
            "nicht mehr beobachten", "nicht mehr mitschauen", "nicht mehr zuschauen",
            "schau nicht mehr mit", "schau nicht mehr zu", "beobachte nichts mehr", "beschreibung aus",
            "die beschreibung aus", "beobachtung aus", "szenenbeschreibung aus",
        ])

    private static let narrationStartNarrating = PhraseSet(
        phrases: [
            "beschreib was du siehst", "beschreibe was du siehst", "beschreib mir was du siehst",
            "beschreibe mir was du siehst", "beschreib laufend was du siehst",
            "beschreibe laufend was du siehst", "beschreib mir laufend was du siehst",
            "beschreib alles was du siehst", "beschreib mir alles was du siehst",
            "beschreiben sie was sie sehen", "beschreiben sie mir was sie sehen", "fang an zu beschreiben",
            "fang an alles zu beschreiben", "fang mit der beschreibung an", "beschreib unterwegs",
            "beschreib mir unterwegs", "beschreib mir die ganze zeit", "beschreib weiter",
            "beschreibe weiter", "erzähl mir laufend was du siehst", "erzähl mir unterwegs was du siehst",
            "sag mir laufend was du siehst", "sag mir unterwegs was du siehst",
            "sag mir die ganze zeit was du siehst", "starte die beschreibung", "beschreibung starten",
            "beginne mit der beschreibung", "schalt die beschreibung ein", "schalte die beschreibung ein",
            "schalt die beschreibung an", "schalte die beschreibung an", "mach die beschreibung an",
            "beschreibung einschalten", "kannst du beschreiben was du siehst",
            "kannst du mir beschreiben was du siehst", "starte die szenenbeschreibung",
            "szenenbeschreibung starten", "schalt die szenenbeschreibung ein",
            "schalte die szenenbeschreibung ein",
        ],
        whole: [
            "beschreibung an", "die beschreibung an", "szenenbeschreibung an", "weiter beschreiben",
        ])

    private static let narrationStart = PhraseSet(
        phrases: [
            "beobachte die umgebung", "beobachte die szene", "beobachte meine umgebung",
            "beobachte was ich sehe", "beobachte weiter", "fang an zu beobachten", "fang an mitzuschauen",
            "fang an zuzuschauen", "fang an hinzuschauen", "behalt die umgebung im auge",
            "behalte die umgebung im auge", "behalt alles im auge", "behalte alles im auge",
            "halt die augen offen", "halte die augen offen", "schau weiter zu", "schau weiter mit",
            "starte die beobachtung", "beobachtung starten", "schalt die beobachtung ein",
            "schalte die beobachtung ein",
        ],
        whole: [
            "schau mit", "schau mal mit", "schau bitte mit", "schau mit mir mit", "beobachten",
            "beobachtung an",
        ])

    private static let cameraQuestion = PhraseSet(
        phrases: [
            "schau dir das an", "schau dir das mal an", "schau dir mal das", "schau dir diesen",
            "schau dir diese", "schau dir dieses", "guck dir das an", "guck dir das mal an",
            "sieh dir das an", "sieh dir das mal an", "schauen sie sich das an", "schau mal hier",
            "schau hier", "guck mal hier", "guck hier", "sieh mal hier", "schau mal da", "guck mal da",
            "wirf einen blick", "wirf mal einen blick", "was siehst du", "was kannst du sehen",
            "was kannst du erkennen", "was sehen sie", "was sehe ich", "was seh ich", "was schaue ich",
            "worauf schaue ich", "sag mir was du siehst", "erzähl mir was du siehst", "was ist das hier",
            "was ist das da", "was ist das denn", "was ist das für", "was ist dieses", "was ist das dort",
            "was sind das für", "was sind das hier", "was sind das da", "was das ist", "was das hier ist",
            "was das für", "was das da ist", "beschreib das hier", "beschreibe das hier",
            "beschreib mir das hier", "beschreib das bild", "beschreib die umgebung",
            "beschreibe die umgebung", "beschreib mir die umgebung", "beschreibe mir die umgebung",
            "beschreib meine umgebung", "beschreibe meine umgebung", "beschreib den raum",
            "beschreibe den raum", "beschreib mir den raum", "beschreibe mir den raum",
            "beschreib was hier", "beschreib mir was hier", "beschreib was da", "beschreib was vor",
            "vor mir", "direkt vor mir", "um mich herum", "um mich rum", "links von mir", "rechts von mir",
            "hinter mir", "in der hand", "in meiner hand", "was halte ich", "lies das vor",
            "lies das mal vor", "lies das bitte vor", "lies mir das vor", "lies mir das mal vor",
            "lies mir das bitte vor", "lies das hier", "lies mir das hier", "lesen sie das vor",
            "lesen sie mir das vor", "kannst du das lesen", "kannst du das vorlesen",
            "kannst du das bitte vorlesen", "kannst du mir das vorlesen",
            "kannst du mir das bitte vorlesen", "kannst du das entziffern", "lies vor was",
            "lies mir vor was", "lies das schild", "lies mir das schild", "lies die speisekarte",
            "lies mir die speisekarte", "lies die karte", "lies mir die karte", "lies das menü",
            "lies mir das menü", "lies das etikett", "lies mir das etikett", "lies den text",
            "lies mir den text", "lies den zettel", "lies mir den zettel", "lies den brief",
            "lies mir den brief", "lies die packung", "lies mir die packung", "lies die verpackung",
            "lies die aufschrift", "lies diese", "lies diesen", "lies dieses", "lies mir diese",
            "lies mir diesen", "lies mir dieses", "was steht hier", "was steht da", "was steht dort",
            "was steht drauf", "was steht da drauf", "was steht darauf", "was steht auf dem schild",
            "was steht auf dem etikett", "was steht auf dem zettel", "was steht auf dem bildschirm",
            "was steht auf der packung", "was steht auf der verpackung", "was steht auf der dose",
            "was steht auf der flasche", "was steht auf der karte", "was steht auf der speisekarte",
            "was steht auf der tür", "was steht auf diesem", "was steht auf dieser",
            "was steht an der tür", "was steht an der wand", "was da steht", "was hier steht",
            "was drauf steht", "was draufsteht", "erkennst du das", "erkennst du diese",
            "erkennst du diesen", "erkennst du dieses", "identifizier das", "identifiziere das",
            "identifiziere diese", "identifiziere diesen", "identifiziere dieses", "was für eine art",
            "was für eine pflanze", "was für eine blume", "was für ein baum", "was für ein vogel",
            "was für ein tier", "was für ein insekt", "was für ein käfer", "was für ein gebäude",
            "was für eine marke", "was für ein modell", "was für ein gericht", "was für ein schild",
            "welche art von", "welche marke", "von welcher marke", "welches modell", "welche pflanze",
            "welche blume", "welcher baum", "welcher vogel", "welche vögel", "welches tier",
            "welche tiere", "welches insekt", "welches gemälde", "welches kunstwerk", "wer hat das gemalt",
            "wer hat dieses bild gemalt", "von wem ist dieses bild", "von wem ist das bild",
            "wer hat das gemacht", "wer hat das hergestellt", "wo bin ich", "wo sind wir",
            "welches gebäude", "welche straße", "welche strasse", "in welcher straße",
            "in welcher strasse", "welcher laden", "welches geschäft", "welche richtung", "welcher weg",
            "wo geht es hier", "wo geht's hier", "wo ist hier", "wo ist die tür", "wo ist der eingang",
            "wo ist der ausgang", "wo ist die treppe", "wo ist der aufzug", "wo ist der lift",
            "wie weit ist es", "wie weit ist", "wie komme ich", "wie komm ich", "welches essen",
            "welches gericht", "wie viele kalorien", "wieviele kalorien", "wie viel kalorien",
            "welche zutaten", "was ist da drin", "was ist hier drin", "was ist drin", "was kostet",
            "wie viel kostet", "wieviel kostet", "wie teuer ist", "was ist der preis",
            "wie hoch ist der preis", "was steht auf dem preisschild", "lies den preis",
            "lies mir den preis", "scan das", "scann das", "scanne das", "scan mal", "scann mal",
            "scan den code", "scanne den code", "scann den code", "scan den barcode", "scanne den barcode",
            "scan den strichcode", "scanne den strichcode", "scan den qr", "scanne den qr", "scann den qr",
            "kannst du das scannen", "übersetz das", "übersetze das", "übersetz mir das",
            "übersetze mir das", "kannst du das übersetzen", "kannst du mir das übersetzen",
            "übersetz die speisekarte", "übersetze die speisekarte", "übersetz mir die speisekarte",
            "übersetz die karte", "übersetze die karte", "übersetz den text", "übersetze den text",
            "übersetz diesen", "übersetz diese", "übersetz dieses", "welche sprache ist",
            "in welcher sprache", "was für eine sprache", "welche farbe", "welche farben", "welcher farbe",
            "was für eine farbe", "siehst du das", "siehst du hier", "siehst du da", "siehst du den",
            "siehst du die", "siehst du ein", "siehst du eine", "siehst du einen", "siehst du irgendwo",
            "siehst du diese", "siehst du dieses", "siehst du diesen", "kannst du das sehen",
            "kannst du sehen", "kannst du erkennen", "können sie das sehen", "was für ein geldschein",
            "welcher geldschein", "welcher schein", "was hab ich hier", "was habe ich hier",
            "was steht auf dem display", "was für eine münze", "welche münze", "was für ein medikament",
            "welches medikament", "welche tabletten", "welcher bus ist das",
        ])

    private static let cameraPointing = PhraseSet(
        phrases: [
            "das hier", "das da", "das da drüben", "das dort", "dieses ding", "das ding hier",
            "das ding da", "dieses teil", "dieser hier", "diese hier", "dieses hier", "diesen hier",
            "ist das ein", "ist das eine", "ist das hier", "ist das dein", "sind das", "ist dies",
            "hier vorne", "da vorne", "dort vorne", "hier drüben", "da drüben", "dort drüben",
            "genau hier", "genau da", "genau dort",
        ])

    private static let cameraShort = PhraseSet(
        phrases: [
            "was ist das", "was ist dies", "was ist hier", "was ist da", "was sind das", "beschreib das",
            "beschreibe das", "beschreib mir das", "beschreib es", "beschreib mal", "beschreibe es",
            "lies vor", "lies mal", "lies das", "lies es", "lies bitte", "schau mal", "schau her",
            "schau hin", "schau bitte", "guck mal", "guck her", "sieh mal", "sieh her", "scan", "scann",
            "scanne", "scannen", "übersetz mal",
        ],
        whole: [
            "und was ist das", "okay was ist das", "hey was ist das", "was ist das bitte",
            "sag mir was ist das", "das", "und das", "das bitte", "dies", "dieses", "und dieses",
            "und hier", "und da", "und das hier", "lies", "bitte lies", "vorlesen", "bitte vorlesen",
            "lesen", "beschreib", "beschreibe", "beschreiben", "schau", "guck", "sieh", "übersetz",
            "übersetze", "übersetzen", "bitte übersetzen",
        ],
        longestUtterance: 3)

    private static let captionsStart = PhraseSet(
        phrases: [
            "untertitel an", "untertitel ein", "untertitel einschalten", "untertitel anschalten",
            "untertitel anmachen", "untertitel starten", "untertitel aktivieren", "untertitel zeigen",
            "untertitel anzeigen", "untertitel einblenden", "live untertitel an", "live untertitel ein",
            "live untertitel einschalten", "live untertitel starten", "live untertitel aktivieren",
            "live untertitel anzeigen", "schalt die untertitel ein", "schalt untertitel ein",
            "schalt die live untertitel ein", "schalt live untertitel ein", "schalte die untertitel ein",
            "schalte untertitel ein", "schalte die live untertitel ein", "schalte live untertitel ein",
            "schalt die untertitel an", "schalt untertitel an", "schalt die live untertitel an",
            "schalt live untertitel an", "schalte die untertitel an", "schalte untertitel an",
            "schalte die live untertitel an", "schalte live untertitel an", "mach die untertitel an",
            "mach untertitel an", "mach die live untertitel an", "mach live untertitel an",
            "mach mal die untertitel an", "mach bitte die untertitel an",
            "schalt bitte die untertitel ein", "schalte bitte die untertitel ein",
            "schalten sie die untertitel ein", "starte die untertitel", "starte untertitel",
            "starte live untertitel", "starte die live untertitel", "aktiviere die untertitel",
            "aktiviere die live untertitel", "zeig untertitel", "zeig die untertitel",
            "zeig mir die untertitel", "zeige untertitel", "zeige die untertitel", "zeig mir untertitel",
            "blend die untertitel ein", "blende die untertitel ein", "blende untertitel ein",
            "kannst du die untertitel einschalten", "kannst du die untertitel anmachen",
            "stell die untertitel an", "stell untertitel an", "live untertitel anschalten",
            "live untertitel anmachen", "kannst du bitte die untertitel einschalten",
            "kannst du die untertitel anschalten", "die untertitel an", "die untertitel einschalten",
            "die untertitel anschalten", "die live untertitel einschalten", "die untertitel starten",
        ])

    private static let captionsStop = PhraseSet(
        phrases: [
            "untertitel aus", "untertitel ausschalten", "untertitel abschalten", "untertitel ausmachen",
            "untertitel stoppen", "untertitel beenden", "untertitel deaktivieren", "untertitel ausblenden",
            "untertitel weg", "live untertitel aus", "live untertitel ausschalten",
            "live untertitel stoppen", "live untertitel beenden", "live untertitel deaktivieren",
            "schalt die untertitel aus", "schalt untertitel aus", "schalt die live untertitel aus",
            "schalt live untertitel aus", "schalte die untertitel aus", "schalte untertitel aus",
            "schalte die live untertitel aus", "schalte live untertitel aus", "schalt die untertitel ab",
            "schalt untertitel ab", "schalt die live untertitel ab", "schalt live untertitel ab",
            "schalte die untertitel ab", "schalte untertitel ab", "schalte die live untertitel ab",
            "schalte live untertitel ab", "mach die untertitel aus", "mach untertitel aus",
            "mach die live untertitel aus", "mach live untertitel aus", "mach mal die untertitel aus",
            "mach bitte die untertitel aus", "schalt bitte die untertitel aus",
            "schalte bitte die untertitel aus", "schalten sie die untertitel aus", "stopp die untertitel",
            "stopp untertitel", "stoppe die untertitel", "stopp die live untertitel",
            "stoppe die live untertitel", "beende die untertitel", "beende die live untertitel",
            "deaktiviere die untertitel", "deaktiviere die live untertitel", "blend die untertitel aus",
            "blende die untertitel aus", "blende untertitel aus", "mach die untertitel weg",
            "keine untertitel mehr", "hör auf mit den untertiteln", "kannst du die untertitel ausschalten",
            "kannst du die untertitel ausmachen", "stell die untertitel ab", "stell die untertitel aus",
            "live untertitel abschalten", "live untertitel ausmachen",
            "kannst du bitte die untertitel ausschalten", "die untertitel aus",
            "die untertitel ausschalten", "die untertitel abschalten", "die live untertitel ausschalten",
            "die untertitel beenden",
        ])

    private static let hintsStart = PhraseSet(
        phrases: [
            "hinweise an", "hinweise ein", "hinweise einschalten", "hinweise anschalten",
            "hinweise anmachen", "hinweise starten", "hinweise aktivieren", "live hinweise an",
            "live hinweise ein", "live hinweise einschalten", "live hinweise anschalten",
            "live hinweise starten", "live hinweise aktivieren", "schalt die hinweise ein",
            "schalt hinweise ein", "schalt die live hinweise ein", "schalt live hinweise ein",
            "schalte die hinweise ein", "schalte hinweise ein", "schalte die live hinweise ein",
            "schalte live hinweise ein", "schalt die hinweise an", "schalt hinweise an",
            "schalt die live hinweise an", "schalt live hinweise an", "schalte die hinweise an",
            "schalte hinweise an", "schalte die live hinweise an", "schalte live hinweise an",
            "mach die hinweise an", "mach hinweise an", "mach die live hinweise an",
            "mach live hinweise an", "starte die hinweise", "starte hinweise", "starte die live hinweise",
            "starte live hinweise", "aktiviere die hinweise", "aktiviere die live hinweise",
            "gib mir hinweise in dieser besprechung", "gib mir hinweise in diesem meeting",
            "gib mir hinweise in diesem gespräch", "gib mir hinweise während der besprechung",
            "gib mir hinweise während des meetings", "hilf mir mit hinweisen in dieser besprechung",
            "live tipps an", "live tipps einschalten", "live tipps starten", "starte live tipps",
            "stell die hinweise an", "stell hinweise an", "live hinweise anmachen",
            "kannst du die hinweise einschalten", "kannst du bitte die hinweise einschalten",
            "kannst du die hinweise anschalten", "die hinweise an", "die hinweise einschalten",
            "die hinweise anschalten", "die live hinweise einschalten", "die hinweise starten",
        ])

    private static let hintsStop = PhraseSet(
        phrases: [
            "hinweise aus", "hinweise ausschalten", "hinweise abschalten", "hinweise ausmachen",
            "hinweise stoppen", "hinweise beenden", "hinweise deaktivieren", "live hinweise aus",
            "live hinweise ausschalten", "live hinweise abschalten", "live hinweise stoppen",
            "live hinweise beenden", "live hinweise deaktivieren", "schalt die hinweise aus",
            "schalt hinweise aus", "schalt die live hinweise aus", "schalt live hinweise aus",
            "schalte die hinweise aus", "schalte hinweise aus", "schalte die live hinweise aus",
            "schalte live hinweise aus", "schalt die hinweise ab", "schalt hinweise ab",
            "schalt die live hinweise ab", "schalt live hinweise ab", "schalte die hinweise ab",
            "schalte hinweise ab", "schalte die live hinweise ab", "schalte live hinweise ab",
            "mach die hinweise aus", "mach hinweise aus", "mach die live hinweise aus",
            "mach live hinweise aus", "stopp die hinweise", "stopp hinweise", "stoppe die hinweise",
            "stopp die live hinweise", "stopp live hinweise", "stoppe die live hinweise",
            "beende die hinweise", "beende die live hinweise", "deaktiviere die hinweise",
            "deaktiviere die live hinweise", "keine hinweise mehr", "gib mir keine hinweise mehr",
            "hör auf mit den hinweisen", "hör auf mir hinweise zu geben", "live tipps aus",
            "live tipps ausschalten", "live tipps beenden", "beende live tipps", "stell die hinweise ab",
            "stell die hinweise aus", "live hinweise ausmachen", "kannst du die hinweise ausschalten",
            "kannst du bitte die hinweise ausschalten", "die hinweise aus", "die hinweise ausschalten",
            "die hinweise abschalten", "die live hinweise ausschalten", "die hinweise beenden",
        ])

    private static let hintsShow = PhraseSet(
        phrases: [
            "zeig den hinweis", "zeig mir den hinweis", "zeige den hinweis", "zeig den hinweis noch mal",
            "zeig den hinweis nochmal", "zeig den hinweis noch einmal", "zeig mir den hinweis noch mal",
            "zeig mir den hinweis nochmal", "zeig mir den hinweis noch einmal", "zeig den letzten hinweis",
            "zeig mir den letzten hinweis", "hinweis zeigen", "hinweis noch mal zeigen",
            "hinweis anzeigen", "zeig die hinweise", "zeig mir die hinweise", "zeige die hinweise",
            "zeig die hinweise noch mal", "zeig die hinweise nochmal", "zeig die hinweise noch einmal",
            "zeig hinweise", "hinweise zeigen", "hinweise anzeigen", "hol die hinweise zurück",
            "hol den hinweis zurück",
        ])

    private static let hintsAbout = PhraseSet(
        phrases: [
            "achte auf das wort …", "achte auf das stichwort …", "achte auf den begriff …",
            "gib mir hinweise zu …", "gib mir hinweise zur …", "gib mir hinweise zum …",
            "gib mir hinweise über …", "gib mir einen hinweis zu …", "gib mir einen hinweis zur …",
            "gib mir einen hinweis zum …", "gib mir live hinweise zu …", "gib mir live hinweise zur …",
            "gib mir live hinweise zum …", "weise mich auf … hin", "weis mich auf … hin",
        ],
        articles: ["der", "die", "das", "den", "dem"])

    private static let talkThroughStart = PhraseSet(
        phrases: [
            "leite mich an", "leite mich dabei an", "leite mich dadurch",
            "leite mich schritt für schritt an", "leite mich schritt für schritt",
            "leite mich durch den arbeitsablauf", "leite mich durch den ablauf",
            "leite mich durch den auftrag", "führ mich da durch", "führe mich da durch", "führ mich durch",
            "führ mich hindurch", "führ mich hier durch", "führ mich schritt für schritt",
            "führ mich schritt für schritt durch", "führe mich schritt für schritt",
            "führe mich schritt für schritt durch", "führ mich schritt für schritt da durch",
            "führ mich durch den arbeitsablauf", "führe mich durch den arbeitsablauf",
            "führ mich durch den ablauf", "führe mich durch den ablauf", "führ mich durch den auftrag",
            "führe mich durch den auftrag", "führ mich durch diesen auftrag",
            "führe mich durch diesen auftrag", "führ mich durch die arbeit",
            "führ mich durch die anleitung", "geh das schritt für schritt mit mir durch",
            "geh es schritt für schritt mit mir durch", "geh das mit mir durch",
            "geh den ablauf mit mir durch", "begleite mich schritt für schritt",
            "sag mir schritt für schritt was ich tun muss",
            "sag mir schritt für schritt was ich machen muss", "anleitung starten", "starte die anleitung",
            "hilf mir schritt für schritt",
        ])

    private static let talkThroughStop = PhraseSet(
        phrases: [
            "anleitung beenden", "hör auf mich anzuleiten", "hör bitte auf mich anzuleiten",
            "leite mich nicht mehr an", "hör auf mich zu führen", "führ mich nicht mehr",
            "führ mich nicht weiter", "hör auf mich zu begleiten", "begleite mich nicht mehr",
            "beende die anleitung", "anleitung stoppen", "stopp die anleitung", "stoppe die anleitung",
            "anleitung aus", "schalt die anleitung aus", "schalte die anleitung aus",
            "keine anleitung mehr", "du musst mich nicht mehr anleiten",
        ])

    private static let talkThroughJustGo = PhraseSet(
        phrases: [
            "weiter ohne zu fragen", "mach weiter ohne zu fragen", "mach einfach weiter ohne zu fragen",
            "geh weiter ohne zu fragen", "geh einfach weiter ohne zu fragen",
            "weitermachen ohne zu fragen", "weiter ohne nachfragen", "mach weiter ohne nachzufragen",
            "weiter ohne nachzufragen", "frag nicht jedes mal", "frag nicht jedes mal nach",
            "frag mich nicht jedes mal", "frag nicht immer", "frag nicht immer nach",
            "du musst nicht jedes mal fragen", "du musst nicht jedes mal nachfragen",
            "du musst mich nicht jedes mal fragen", "du musst nicht immer fragen",
        ])

    private static let liveStart = PhraseSet(
        phrases: [
            "starte ein live gespräch", "starte das live gespräch", "starte live gespräch",
            "starte ein livegespräch", "starte livegespräch", "beginne ein live gespräch",
            "beginn ein live gespräch", "beginne ein livegespräch", "fang ein live gespräch an",
            "starten sie ein live gespräch", "live gespräch starten", "livegespräch starten",
            "ein live gespräch starten", "live gespräch beginnen", "starte eine live unterhaltung",
            "live unterhaltung starten", "starte eine live sitzung", "starte den live modus",
            "starte live modus", "live modus starten",
        ])

    private static let liveStartMode = PhraseSet(
        phrases: [
            "starte …", "starten sie …", "… starten", "starte den modus …", "starte modus …",
            "modus … starten",
        ],
        articles: ["der", "die", "das", "den", "dem", "ein", "eine", "einen"])

    private static let stepNext = PhraseSet(
        phrases: [
            "weiter", "nächster schritt", "der nächste schritt", "nächsten schritt",
            "den nächsten schritt", "zum nächsten schritt", "geh zum nächsten schritt", "nächster",
            "der nächste", "geh weiter", "gehe weiter", "mach weiter", "weitermachen", "weitergehen",
            "fortfahren", "fahr fort", "weiter geht's", "weiter gehts",
        ],
        wordsBefore: [
            "ok", "okay", "hey", "äh", "ähm", "gut", "na gut", "also", "so", "nun", "jetzt", "dann", "und",
            "komm", "bitte",
        ])

    private static let stepRepeat = PhraseSet(
        phrases: [
            "noch mal", "nochmal", "noch einmal", "wiederholen", "wiederhole", "wiederhol", "wiederhol es",
            "wiederhole es", "wiederhol den schritt", "wiederhole den schritt", "wiederhol diesen schritt",
            "wiederhole diesen schritt", "schritt wiederholen", "den schritt noch mal",
            "den schritt noch einmal", "sag das noch mal", "sag das nochmal", "sag das noch einmal",
            "sag es noch mal", "sag es nochmal", "sag es noch einmal", "sag's noch mal", "sag's nochmal",
            "noch mal sagen", "noch einmal sagen", "wiederhol das", "wiederhole das",
            "lies das noch mal vor", "lies das nochmal vor", "lies das noch einmal vor",
            "lies es noch mal vor", "lies es noch einmal vor", "lies den schritt noch mal vor",
            "lies den schritt nochmal vor", "lies den schritt noch einmal vor", "noch mal vorlesen",
            "noch einmal vorlesen", "was war das", "wie war das", "wie bitte",
        ],
        wordsBefore: [
            "ok", "okay", "hey", "äh", "ähm", "gut", "na gut", "also", "so", "nun", "jetzt", "dann", "und",
            "komm", "bitte",
        ])

    private static let whatWasThat = PhraseSet(
        phrases: [
            "was war das", "was war das gerade", "was hast du gesagt", "was hast du gerade gesagt",
            "was hast du eben gesagt", "was sagtest du", "was hast du gemacht",
            "was hast du gerade gemacht", "was hast du eben gemacht", "was ist passiert",
            "was ist gerade passiert", "sag es", "sag es mir", "sag's", "sag's mir", "wie bitte",
            "wie war das", "sag das noch mal", "sag das nochmal", "sag das noch einmal", "sag es noch mal",
            "sag es nochmal", "sag es noch einmal", "sag's noch mal", "sag's nochmal", "noch mal sagen",
            "noch einmal sagen", "wiederhol das", "wiederhole das",
        ])

    private static let replyNod = PhraseSet(
        phrases: [
            "ja", "jaja", "jo", "genau", "okay", "ok", "mhm", "hm", "hmm", "mm", "gut", "alles klar",
            "klar", "verstehe", "ich verstehe", "verstanden", "aha", "ach so", "achso", "stimmt",
            "richtig", "natürlich", "super", "toll", "schön", "interessant", "in ordnung", "passt",
            "sicher", "eben",
        ],
        around: ["oh", "ah", "äh", "ähm", "na", "also", "sehr"])

    private static let replyWait = PhraseSet(
        phrases: [
            "warte", "warten sie", "warte mal", "warten sie mal", "wart mal", "wart", "warte kurz",
            "warten sie kurz", "warte einen moment", "warten sie einen moment", "moment", "moment mal",
            "einen moment", "ein moment", "einen augenblick", "augenblick", "eine sekunde", "sekunde",
            "eine minute", "kleinen moment", "kurze pause", "pause",
        ],
        around: [
            "nein", "oh", "äh", "ähm", "entschuldigung", "sorry", "bitte", "kurz", "mal", "noch",
        ])

    private static let replyGoOn = PhraseSet(
        phrases: [
            "weiter", "mach weiter", "machen sie weiter", "red weiter", "rede weiter", "reden sie weiter",
            "sprich weiter", "sprechen sie weiter", "erzähl weiter", "erzählen sie weiter", "fahr fort",
            "fahren sie fort", "geht weiter", "du kannst weitermachen", "sie können weitermachen",
            "ich höre", "ich höre zu", "ich bin wieder da",
        ],
        around: ["bitte", "jetzt", "entschuldigung", "sorry", "ruhig", "nur"])
}
