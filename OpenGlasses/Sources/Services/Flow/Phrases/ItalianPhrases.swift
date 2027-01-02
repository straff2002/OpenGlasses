// Written from docs/plans/OV-phrase-sheets/it.json by write-rows.py. Change the sheet, not this.

/// What a Italian speaker says for the everyday commands and the features (Plan OV).
enum ItalianPhrases {
    typealias PhraseSet = CommandPhrases.PhraseSet

    static let row = CommandPhrases.Row(
        questionLeadIns: [
            "come faccio a", "come faccio per", "come si fa a", "come si", "come posso", "come fai a",
            "come hai fatto a", "come funziona", "come mai", "sai come", "sa come", "cosa succede se",
            "cosa succede quando", "che cosa succede se", "che succede se", "che succede quando",
            "a cosa serve", "cosa significa", "cosa vuol dire", "perché hai", "perché si",
            "qual è il modo migliore per",
        ],
        wordsBefore: [
            "ok", "okay", "allora", "bene", "va bene", "ehi", "eh", "sì", "dai", "ora", "adesso",
            "per favore",
        ],
        wordsAfter: ["per favore", "per piacere", "ora", "adesso", "grazie"],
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
        ]).adding(CommandPhrases.lens(lens, articles: ["il", "lo", "la", "i", "le"]))

    /// The lens's words. `CommandPhrases.lensRecipe` says which commands each is part of.
    private static let lens: [CommandPhrases.LensWord: [String]] = [
        .next: [
            "avanti", "successivo", "successiva", "il prossimo", "la prossima", "prossimo",
        ],
        .nextPage: ["pagina successiva", "la pagina successiva", "prossima pagina"],
        .nextLine: ["riga successiva", "prossima riga"],
        .nextCard: ["scheda successiva", "la scheda successiva", "prossima scheda"],
        .done: [
            "fatto", "finito", "completato", "ho finito", "ho fatto", "prossimo passo",
            "passaggio successivo", "segna come fatto",
        ],
        .skip: [
            "salta", "salta questo", "salta questo passaggio", "saltare", "salta il passaggio",
        ],
        .back: ["indietro", "torna indietro", "precedente"],
        .previousPage: ["pagina precedente", "la pagina precedente"],
        .previousLine: ["riga precedente"],
        .previousCard: ["scheda precedente"],
        .previousStep: ["passaggio precedente", "passo precedente"],
        .briefing: [
            "che c'è di nuovo", "cosa c'è di nuovo", "ci sono novità", "novità", "c'è qualcosa per me",
            "aggiornami", "cosa è pronto", "cosa c'è di pronto", "mostra il mio riepilogo",
        ],
        .close: ["chiudi", "chiudere", "chiudilo", "chiudila"],
        .hide: ["nascondilo", "nascondila", "togli questo", "toglilo", "mettilo via"],
        .clear: ["cancella", "pulisci"],
        .closePage: ["chiudi la pagina", "chiudere la pagina"],
        .exit: ["esci", "annulla"],
        .showAnswerAgain: [
            "mostramelo di nuovo", "mostramelo ancora", "mostralo di nuovo", "fammelo rivedere",
            "fammelo vedere di nuovo", "mostra la risposta", "mostrami la risposta",
            "mostra di nuovo la risposta", "mostra l'ultima risposta", "mostrami l'ultima risposta",
            "torna alla risposta", "mostra la conversazione", "mostrami la conversazione",
            "riporta la risposta",
        ],
        .earlierAnswer: [
            "risposta precedente", "la risposta precedente", "mostra la risposta precedente",
            "mostrami la risposta precedente", "quella di prima", "meno recente",
        ],
        .latestAnswer: [
            "più recente", "la più recente", "risposta più recente", "la risposta più recente",
            "mostra la risposta più recente", "torna alla più recente",
        ],
        .sayAgain: [
            "ripetilo", "dillo di nuovo", "dillo ancora", "dimmelo di nuovo",
            "ripeti quello che hai detto",
        ],
        .openMenu: [
            "menu", "menù", "mostra il menu", "mostra menu", "apri il menu", "apri menu",
        ],
        .showToday: [
            "mostra la mia giornata", "mostrami la mia giornata", "mostra oggi", "mostrami oggi",
        ],
        .stop: ["stop", "ferma", "basta", "fermati"],
        .stopVideo: ["ferma il video", "stop al video", "interrompi il video"],
        .stopTeleprompter: [
            "ferma il gobbo", "chiudi il gobbo", "ferma il teleprompter", "chiudi il teleprompter",
            "stop teleprompter",
        ],
        .dismiss: ["ignora", "ignoralo", "ignorala", "scarta"],
        .later: ["più tardi", "dopo", "non ora", "non adesso", "ricordamelo più tardi"],
        .notUseful: ["non è utile", "non serve", "non mi serve", "inutile"],
        .readMessage: [
            "leggilo", "leggimelo", "leggi il messaggio", "leggimi il messaggio", "leggilo ad alta voce",
        ],
        .sendOnPhone: [
            "invialo dal telefono", "invialo dal mio telefono", "mandalo dal mio telefono",
            "mettilo sul mio telefono", "invialo dal cellulare",
        ],
        .pause: ["pausa", "metti in pausa", "aspetta", "aspetta un attimo"],
        .resume: ["riprendi", "continua", "vai avanti", "prosegui"],
        .restart: [
            "ricomincia", "dall'inizio", "torna all'inizio", "da capo", "ricomincia da capo",
        ],
        .faster: ["più veloce", "vai più veloce", "accelera", "più in fretta"],
        .slower: ["più lento", "più piano", "rallenta", "vai più piano", "troppo veloce"],
        .zoomIn: ["ingrandisci", "ingrandire", "zoom avanti", "più vicino", "avvicina"],
        .zoomOut: ["rimpicciolisci", "riduci", "zoom indietro", "più lontano", "allontana"],
        .wholePage: [
            "pagina intera", "la pagina intera", "tutta la pagina", "mostra tutta la pagina",
        ],
        .up: ["su", "in su", "verso l'alto", "vai su"],
        .down: ["giù", "in giù", "verso il basso", "vai giù"],
        .left: ["sinistra", "a sinistra", "vai a sinistra"],
        .right: ["destra", "a destra", "vai a destra"],
        .topLeft: [
            "in alto a sinistra", "alto a sinistra", "angolo in alto a sinistra",
            "l'angolo in alto a sinistra",
        ],
        .topRight: [
            "in alto a destra", "alto a destra", "angolo in alto a destra", "l'angolo in alto a destra",
        ],
        .bottomLeft: [
            "in basso a sinistra", "basso a sinistra", "angolo in basso a sinistra",
            "l'angolo in basso a sinistra",
        ],
        .bottomRight: [
            "in basso a destra", "basso a destra", "angolo in basso a destra",
            "l'angolo in basso a destra",
        ],
        .nextDiagram: [
            "schema successivo", "lo schema successivo", "prossimo schema", "figura successiva",
            "la figura successiva", "disegno successivo", "altro schema", "l'altro schema",
        ],
        .showPage: [
            "mostra la pagina", "mostrami la pagina", "la pagina", "pagina", "mostra l'immagine",
            "immagine",
        ],
        .readPage: [
            "leggi", "leggere", "leggi questo", "leggi il testo", "mostra il testo", "il testo", "testo",
        ],
        .closeUp: ["primo piano", "da vicino", "guarda da vicino", "guarda più da vicino"],
        .rightHalf: ["metà destra", "la metà destra", "mostra la metà destra"],
        .leftHalf: ["metà sinistra", "la metà sinistra", "mostra la metà sinistra"],
        .goToBottom: [
            "vai in fondo", "in fondo", "in fondo alla pagina", "fondo della pagina",
            "vai in fondo alla pagina", "fine della pagina",
        ],
        .rows: [
            "righe", "le righe", "mostra le righe", "mostrami le righe", "leggi la tabella",
        ],
        .showRow: ["mostra la riga …", "mostrami la riga …", "mostra …", "mostrami …"],
        .zoomInto: [
            "ingrandisci …", "ingrandisci l'…", "zoom su …", "zoom sulla …", "zoom sullo …", "zoom sul …",
            "zoom sull'…", "avvicina …", "più vicino …",
        ],
        .diagramAt: [
            "lo schema …", "il disegno …", "la figura …", "quello …", "quella …", "il … schema",
            "il … disegno", "la … figura", "… schema", "… figura", "l'… schema", "l'… disegno",
            "l'… figura",
        ],
        .placeTable: ["tabella"],
        .placeDiagram: ["schema", "disegno", "figura", "diagramma"],
        .placeTop: ["in alto", "parte alta"],
        .placeLeft: ["a sinistra", "sinistra", "lato sinistro"],
        .placeMiddle: ["al centro", "centro", "in mezzo"],
        .placeRight: ["a destra", "destra", "lato destro"],
        .placeBottom: ["in basso", "parte bassa"],
        .positionTop: ["in alto"],
        .positionBottom: ["in basso"],
        .positionLeft: ["a sinistra"],
        .positionRight: ["a destra"],
        .positionFirst: ["primo", "prima"],
        .positionSecond: ["secondo", "seconda"],
        .positionThird: ["terzo", "terza"],
        .positionLast: ["ultimo", "ultima"],
    ]

    private static let stop = PhraseSet(
        phrases: [
            "stop", "fermati", "si fermi", "smettila", "la smetta", "annulla", "annulli", "lascia stare",
            "lasci stare", "lascia perdere", "come non detto", "zitto", "zitta", "stai zitto",
            "stai zitta", "sta zitto", "fai silenzio", "basta così", "basta grazie", "basta per favore",
            "adesso basta", "ora basta", "basta basta", "basta parlare",
        ],
        whole: ["basta", "silenzio", "ferma", "non importa"])

    private static let interrupt = PhraseSet(
        phrases: ["stop", "stop stop", "basta basta"],
        whole: ["basta"])

    private static let goodbye = PhraseSet(
        phrases: [
            "arrivederci", "arrivederla", "ciao ciao", "grazie ciao", "grazie mille ciao", "ok ciao",
            "va bene ciao", "a presto", "alla prossima", "è tutto", "ho finito", "nient'altro grazie",
            "termina la conversazione", "chiudi la conversazione", "fine conversazione", "devo andare",
            "devo proprio andare", "devo scappare", "ci sentiamo", "ci sentiamo dopo",
            "ci sentiamo più tardi", "ci vediamo", "ci vediamo dopo",
        ],
        whole: ["a dopo", "a più tardi"],
        around: [
            "grazie", "grazie mille", "mille grazie", "tante grazie", "molte grazie", "di tutto",
            "per tutto", "per l'aiuto", "dell'aiuto", "del tuo aiuto", "del suo aiuto", "per ora",
            "per adesso", "per oggi", "per me", "ora", "adesso", "allora", "via", "va bene", "e",
            "per favore", "ciao", "arrivederci", "a dopo", "a presto", "a più tardi", "a domani",
            "alla prossima", "buona giornata", "buona serata", "buonanotte", "buona notte",
            "sei stato utile", "sei stato gentile",
        ],
        thanks: ["grazie", "grazie mille", "ti ringrazio"],
        ambiguous: [
            "devo andare", "devo proprio andare", "devo scappare", "ci sentiamo", "ci vediamo",
        ],
        questionWords: [
            "come", "dove", "quando", "cosa", "perché", "chi", "quale", "quali", "quanto", "quanti",
            "quante", "a che", "in che", "con che", "se",
        ])

    private static let photo = PhraseSet(
        phrases: [
            "fai una foto", "fammi una foto", "farmi una foto", "fare una foto", "faccia una foto",
            "fai la foto", "fai un'altra foto", "fai una fotografia", "scatta una foto",
            "scattare una foto", "scatti una foto", "scattami una foto", "fotografa questo",
        ])

    private static let photoLandscape = PhraseSet(
        phrases: [
            "in orizzontale", "foto orizzontale", "fotografia orizzontale", "in modalità paesaggio",
        ])

    private static let photoSave = PhraseSet(
        phrases: [
            "salvala", "salvalo", "salvamela", "salva", "salva la foto", "salva l'immagine", "salvarla",
            "salvare", "salvi la foto", "la salvi",
        ],
        around: [
            "e", "e poi", "poi", "solo", "soltanto", "con i miei occhiali", "con gli occhiali",
            "usando i miei occhiali", "usando gli occhiali", "di questo", "in locale", "localmente",
            "sul telefono", "sul mio telefono", "nel telefono", "nel mio telefono", "nelle foto",
            "nelle mie foto", "in foto", "nella galleria", "nel rullino", "per me", "puoi",
        ])

    private static let newTopic = PhraseSet(
        phrases: [
            "nuovo argomento", "cambia argomento", "cambiamo argomento", "nuova conversazione",
            "nuova chat", "ricominciamo", "ricomincia da capo", "ricominciamo da capo",
            "ricomincia da zero", "ripartiamo da zero", "cancella la conversazione",
            "cancella questa conversazione", "dimentica la conversazione",
            "dimentica questa conversazione", "azzera la conversazione",
        ],
        around: [
            "un", "una", "per favore", "adesso", "ora", "ok", "okay", "va bene", "allora", "dai", "grazie",
            "iniziamo", "inizia", "iniziare", "cominciamo", "comincia", "cominciare", "voglio", "vorrei",
            "possiamo", "puoi",
        ])

    private static let narrationStopNarrating = PhraseSet(
        phrases: [
            "smetti di descrivere", "smetta di descrivere", "smettere di descrivere",
            "smetti di raccontare", "smetti di parlare di quello che vedi", "ferma la narrazione",
            "interrompi la narrazione", "ferma la descrizione",
        ])

    private static let narrationStop = PhraseSet(
        phrases: [
            "smetti di guardare", "smetta di guardare", "smettere di guardare", "smetti di osservare",
            "non guardare più", "disattiva la narrazione", "spegni la narrazione",
        ])

    private static let narrationStartNarrating = PhraseSet(
        phrases: [
            "inizia a descrivere", "comincia a descrivere", "descrivi quello che vedi",
            "descrivimi quello che vedi", "descrivi cosa vedi", "descrivimi cosa vedi",
            "descriva quello che vede", "descrivi man mano", "dimmi man mano cosa vedi",
            "raccontami quello che vedi", "inizia la narrazione", "avvia la narrazione",
        ])

    private static let narrationStart = PhraseSet(
        phrases: [
            "inizia a guardare", "comincia a guardare", "inizia a osservare", "osserva la scena",
            "osserva quello che vedo", "tieni d'occhio la scena", "tieni gli occhi aperti",
            "continua a guardare", "attiva la narrazione della scena",
        ])

    private static let cameraQuestion = PhraseSet(
        phrases: [
            "guarda questo", "guarda questa", "guarda qui", "guarda qua", "guardi questo",
            "dai un'occhiata", "dia un'occhiata", "dare un'occhiata", "cosa vedi", "cosa riesci a vedere",
            "cosa puoi vedere", "cosa sto guardando", "cos'è questo", "cos'è questa", "cos'è quello",
            "cos'è quella", "cosa è questo", "cosa sono questi", "cosa sono queste", "cosa sono quelli",
            "cosa sono quelle", "descrivi questo", "descrivimi questo", "davanti a me", "di fronte a me",
            "intorno a me", "attorno a me", "leggi questo", "leggi questa", "leggimi questo", "leggi qui",
            "leggi il cartello", "leggi il menù", "leggi il menu", "leggi l'etichetta", "leggi la scritta",
            "leggi il testo", "cosa c'è scritto", "che c'è scritto", "cosa dice qui", "cosa dice questo",
            "cosa dice il cartello", "identifica questo", "identifica questa", "riconosci questo",
            "riconosci questa", "che tipo di", "che genere di", "che marca", "che modello", "che pianta",
            "che fiore", "che uccello", "che animale", "che insetto", "che quadro", "che opera d'arte",
            "chi ha dipinto", "chi l'ha fatto", "dove mi trovo", "dove sono adesso", "dove sono ora",
            "che edificio", "che palazzo", "in che via", "che strada", "che negozio", "da che parte",
            "in che direzione", "quanto è lontano", "quanto dista", "come ci arrivo", "come arrivo",
            "che cibo", "che piatto", "quante calorie", "che ingredienti", "quali ingredienti",
            "quanto costa", "quanto viene", "qual è il prezzo", "scansiona questo", "scannerizza questo",
            "scansiona il codice", "scansiona il qr", "traduci questo", "traduci questa",
            "traducimi questo", "traduci il cartello", "traduci il menù", "traduci il menu",
            "che lingua è", "in che lingua", "che colore", "riesci a vedere", "vedi questo", "vedi questa",
            "vedi quello", "cosa vede", "che via", "che opera",
        ])

    private static let cameraPointing = PhraseSet(
        phrases: [
            "questo è", "questa è", "questi sono", "queste sono", "è questo", "è questa", "quello è",
            "quella è", "quelli sono", "quelle sono", "questo qui", "questa qui", "questo qua",
            "quello lì", "quella lì", "qui davanti", "lì davanti", "laggiù", "proprio qui", "proprio lì",
        ])

    private static let cameraShort = PhraseSet(
        phrases: [
            "questo", "questa", "quello", "quella", "cos'è", "leggi", "leggimi", "scansiona", "guarda",
            "descrivi", "vedi",
        ],
        longestUtterance: 3)

    private static let captionsStart = PhraseSet(
        phrases: [
            "attiva i sottotitoli", "attivi i sottotitoli", "attivare i sottotitoli", "attiva sottotitoli",
            "metti i sottotitoli", "metta i sottotitoli", "mettere i sottotitoli", "mettimi i sottotitoli",
            "accendi i sottotitoli", "avvia i sottotitoli", "avviare i sottotitoli",
            "inizia i sottotitoli", "fai partire i sottotitoli", "mostra i sottotitoli",
            "mostrami i sottotitoli", "mostrare i sottotitoli", "fammi vedere i sottotitoli",
            "attiva i sottotitoli in tempo reale", "mostra i sottotitoli in tempo reale",
            "attiva i sottotitoli dal vivo",
        ])

    private static let captionsStop = PhraseSet(
        phrases: [
            "disattiva i sottotitoli", "disattivi i sottotitoli", "disattivare i sottotitoli",
            "disattiva sottotitoli", "togli i sottotitoli", "tolga i sottotitoli",
            "togliere i sottotitoli", "leva i sottotitoli", "spegni i sottotitoli",
            "spegnere i sottotitoli", "ferma i sottotitoli", "interrompi i sottotitoli",
            "nascondi i sottotitoli", "nascondere i sottotitoli", "basta sottotitoli",
            "disattiva i sottotitoli in tempo reale", "togli i sottotitoli in tempo reale",
            "disattiva i sottotitoli dal vivo",
        ])

    private static let hintsStart = PhraseSet(
        phrases: [
            "attiva i suggerimenti", "attivare i suggerimenti", "avvia i suggerimenti",
            "avviare i suggerimenti", "accendi i suggerimenti", "inizia i suggerimenti",
            "fai partire i suggerimenti", "metti i suggerimenti", "attiva i suggerimenti dal vivo",
            "attivare i suggerimenti dal vivo", "avvia i suggerimenti dal vivo",
            "avviare i suggerimenti dal vivo", "accendi i suggerimenti dal vivo",
            "inizia i suggerimenti dal vivo", "fai partire i suggerimenti dal vivo",
            "metti i suggerimenti dal vivo", "attiva suggerimenti",
            "dammi suggerimenti in questa riunione", "dammi suggerimenti durante la riunione",
            "dammi suggerimenti in questa conversazione",
        ])

    private static let hintsStop = PhraseSet(
        phrases: [
            "disattiva i suggerimenti", "disattivare i suggerimenti", "ferma i suggerimenti",
            "interrompi i suggerimenti", "spegni i suggerimenti", "togli i suggerimenti",
            "basta con i suggerimenti", "disattiva i suggerimenti dal vivo",
            "disattivare i suggerimenti dal vivo", "ferma i suggerimenti dal vivo",
            "interrompi i suggerimenti dal vivo", "spegni i suggerimenti dal vivo",
            "togli i suggerimenti dal vivo", "basta con i suggerimenti dal vivo", "basta suggerimenti",
            "smetti di darmi suggerimenti", "smettila con i suggerimenti",
        ])

    private static let hintsShow = PhraseSet(
        phrases: [
            "mostra il suggerimento", "mostrami il suggerimento", "fammi vedere il suggerimento",
            "mostra di nuovo il suggerimento", "mostrami di nuovo il suggerimento",
            "fammi rivedere il suggerimento", "mostra i suggerimenti", "mostrami i suggerimenti",
            "fammi vedere i suggerimenti", "mostra di nuovo i suggerimenti",
            "mostrami di nuovo i suggerimenti", "fammi rivedere i suggerimenti", "mostra suggerimenti",
            "riporta i suggerimenti",
        ])

    private static let hintsAbout = PhraseSet(
        phrases: [
            "dammi suggerimenti su …", "dammi suggerimenti sul …", "dammi suggerimenti sulla …",
            "dammi suggerimenti sui …", "dammi suggerimenti sulle …", "dammi suggerimenti sullo …",
            "dammi suggerimenti sugli …", "dammi suggerimenti sull'…", "dammi un suggerimento su …",
            "dammi un suggerimento sul …", "dammi un suggerimento sulla …", "dammi un suggerimento sull'…",
            "fai attenzione alla parola …",
        ],
        articles: ["il", "lo", "la", "i", "gli", "le"])

    private static let talkThroughStart = PhraseSet(
        phrases: [
            "guidami", "guidami passo passo", "guidami passo dopo passo", "guidami in questo",
            "guidami nel lavoro", "guidami in questo lavoro", "guidami nella procedura",
            "guidami attraverso la procedura", "accompagnami passo passo", "avvia la guida vocale",
            "attiva la guida vocale",
        ])

    private static let talkThroughStop = PhraseSet(
        phrases: [
            "smetti di guidarmi", "smettila di guidarmi", "non guidarmi più", "ferma la guida vocale",
            "interrompi la guida vocale", "disattiva la guida vocale", "spegni la guida vocale",
        ])

    private static let talkThroughJustGo = PhraseSet(
        phrases: [
            "vai avanti senza chiedere", "vai avanti senza chiedermelo", "vai avanti senza chiedermi",
            "continua senza chiedere", "continua senza chiedermelo", "prosegui senza chiedere",
            "non chiedermelo ogni volta", "non chiedere ogni volta",
        ])

    private static let liveStart = PhraseSet(
        phrases: [
            "avvia una conversazione dal vivo", "avvia conversazione dal vivo",
            "avvia la conversazione dal vivo", "inizia una conversazione dal vivo",
            "comincia una conversazione dal vivo", "avvia una conversazione live",
            "inizia una conversazione live", "avvia una sessione dal vivo", "inizia una sessione dal vivo",
        ])

    private static let liveStartMode = PhraseSet(
        phrases: [
            "avvia …", "inizia …", "avvia la modalità …", "inizia la modalità …", "avvia modalità …",
        ],
        articles: ["il", "lo", "la", "un", "una"])

    private static let stepNext = PhraseSet(
        phrases: [
            "avanti", "successivo", "successiva", "il prossimo", "la prossima", "prossimo",
            "prossimo passo", "il prossimo passo", "prossimo passaggio", "passaggio successivo",
            "passo successivo", "continua", "continui", "continuare", "vai avanti", "vada avanti",
            "prosegui",
        ])

    private static let stepRepeat = PhraseSet(
        phrases: [
            "ripeti", "ripeta", "ripetere", "ripeti il passo", "ripeti il passaggio",
            "ripeta il passaggio", "di nuovo", "ancora", "ancora una volta", "un'altra volta", "rileggilo",
            "rileggi il passaggio", "ripetilo", "dillo di nuovo", "dillo ancora", "dimmelo di nuovo",
            "ripeti quello che hai detto", "cos'era",
        ])

    private static let whatWasThat = PhraseSet(
        phrases: [
            "cos'era", "cos'era quello", "che cos'era", "che cosa era", "cosa hai detto", "che hai detto",
            "cos'hai detto", "cosa hai fatto", "cos'hai fatto", "che hai fatto", "cosa è successo",
            "cos'è successo", "che è successo", "dillo", "dimmelo", "ripetilo", "dillo di nuovo",
            "dillo ancora", "dimmelo di nuovo", "ripeti quello che hai detto",
        ])

    private static let replyNod = PhraseSet(
        phrases: [
            "sì", "si", "mhm", "hmm", "mm", "ok", "okay", "va bene", "bene", "certo", "capito",
            "ho capito", "capisco", "d'accordo", "esatto", "esattamente", "giusto", "perfetto", "ottimo",
            "bello", "interessante", "chiaro", "vero", "già",
        ],
        around: ["ah", "oh", "eh", "beh", "allora"])

    private static let replyWait = PhraseSet(
        phrases: [
            "aspetta", "aspetti", "aspetta un attimo", "aspetti un attimo", "aspetta un momento",
            "aspetti un momento", "aspetta un secondo", "aspetti un secondo", "aspetta un minuto",
            "aspetti un minuto", "un attimo", "un attimino", "un momento", "un secondo", "un minuto",
            "un minutino", "dammi un attimo", "dammi un secondo", "dammi un minuto", "mi dia un attimo",
            "pausa",
        ],
        around: ["no", "scusa", "scusi", "eh", "oh", "ah", "per favore", "solo"])

    private static let replyGoOn = PhraseSet(
        phrases: [
            "continua", "continui", "vai avanti", "vada avanti", "prosegui", "prosegua", "puoi continuare",
            "può continuare", "vai pure", "riprendi", "riprenda", "ti ascolto", "la ascolto",
            "sono tornato", "sono tornata",
        ],
        around: ["per favore", "scusa", "scusi", "ora", "adesso", "pure"])
}
