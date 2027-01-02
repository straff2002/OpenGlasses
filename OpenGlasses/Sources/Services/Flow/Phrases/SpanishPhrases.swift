// Written from docs/plans/OV-phrase-sheets/es.json by write-rows.py. Change the sheet, not this.

/// What a Spanish speaker says for the everyday commands and the features (Plan OV).
enum SpanishPhrases {
    typealias PhraseSet = CommandPhrases.PhraseSet

    static let row = CommandPhrases.Row(
        questionLeadIns: [
            "cómo", "como", "por qué", "para qué", "qué pasa si", "qué pasa cuando", "qué ocurre si",
            "qué sucede si", "qué hace", "qué significa", "es posible", "sabes cómo", "sabés cómo",
            "sabe cómo", "cuál es la mejor manera de", "cuál es la mejor forma de", "de qué manera",
            "de qué forma",
        ],
        wordsBefore: [
            "ok", "okay", "vale", "bueno", "oye", "eh", "sí", "venga", "dale", "ahora", "pues",
            "por favor",
        ],
        wordsAfter: ["por favor", "porfa", "ahora", "ya", "gracias"],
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
        ]).adding(CommandPhrases.lens(lens, articles: ["el", "la", "los", "las"]))

    /// The lens's words. `CommandPhrases.lensRecipe` says which commands each is part of.
    private static let lens: [CommandPhrases.LensWord: [String]] = [
        .next: ["siguiente", "el siguiente", "la siguiente", "próximo"],
        .nextPage: [
            "siguiente página", "la siguiente página", "página siguiente", "próxima página",
        ],
        .nextLine: ["siguiente línea", "línea siguiente", "adelante"],
        .nextCard: ["siguiente tarjeta", "la siguiente tarjeta", "tarjeta siguiente"],
        .done: [
            "listo", "hecho", "terminado", "ya está", "completado", "siguiente paso", "paso siguiente",
            "marcar como hecho",
        ],
        .skip: [
            "omitir", "omite", "omite esto", "omite este paso", "salta este paso", "saltar este paso",
            "sáltalo",
        ],
        .back: ["atrás", "vuelve atrás", "volver", "regresa", "anterior"],
        .previousPage: ["página anterior", "la página anterior"],
        .previousLine: ["línea anterior"],
        .previousCard: ["tarjeta anterior"],
        .previousStep: ["paso anterior", "un paso atrás"],
        .briefing: [
            "qué hay de nuevo", "qué hay nuevo", "hay algo nuevo", "hay algo para mí", "ponme al día",
            "ponme al corriente", "qué está listo", "muestra mi resumen",
        ],
        .close: ["cerrar", "cierra", "cierra eso", "ciérralo", "cierre"],
        .hide: ["oculta eso", "ocúltalo", "esconde eso", "quita eso", "quítalo"],
        .clear: ["borrar", "borra eso", "limpiar"],
        .closePage: ["cierra la página", "cerrar la página"],
        .exit: ["salir", "cancelar", "cancela"],
        .showAnswerAgain: [
            "muéstralo otra vez", "muéstralo de nuevo", "muéstrame eso otra vez", "muéstrame eso de nuevo",
            "muéstramelo otra vez", "muéstramelo de nuevo", "muestra eso otra vez", "muestra la respuesta",
            "muéstrame la respuesta", "muestra la última respuesta", "vuelve a la respuesta",
            "vuelve a mostrar la respuesta", "muestra la conversación", "muéstrame la conversación",
        ],
        .earlierAnswer: [
            "respuesta anterior", "la respuesta anterior", "muestra la respuesta anterior",
            "muéstrame la respuesta anterior", "más antigua", "la de antes",
        ],
        .latestAnswer: [
            "la más reciente", "más reciente", "respuesta más reciente", "la respuesta más reciente",
            "muestra la respuesta más reciente", "vuelve a la más reciente",
        ],
        .sayAgain: [
            "repítelo", "dilo otra vez", "dilo de nuevo", "dímelo otra vez", "vuelve a decirlo",
            "repite eso",
        ],
        .openMenu: [
            "menú", "menu", "muestra el menú", "mostrar menú", "abre el menú", "abrir menú",
        ],
        .showToday: [
            "muestra mi día", "muéstrame mi día", "muestra el día de hoy", "muéstrame el día de hoy",
        ],
        .stop: ["para", "detente", "stop", "alto", "parar"],
        .stopVideo: ["para el video", "para el vídeo", "detén el video", "detén el vídeo"],
        .stopTeleprompter: [
            "para el teleprónter", "detén el teleprónter", "cierra el teleprónter", "para el teleprompter",
            "detén el teleprompter", "cierra el teleprompter",
        ],
        .dismiss: ["descartar", "descarta", "descártalo", "descarta eso"],
        .later: [
            "más tarde", "luego", "ahora no", "después", "recuérdamelo más tarde", "recuérdamelo luego",
        ],
        .notUseful: ["no es útil", "no me sirve", "eso no es útil", "eso no me sirve"],
        .readMessage: [
            "léelo", "léemelo", "lee el mensaje", "léeme el mensaje", "léelo en voz alta",
        ],
        .sendOnPhone: [
            "envíalo desde mi teléfono", "envíalo en mi teléfono", "envíalo desde el teléfono",
            "ponlo en mi teléfono", "envíalo desde el móvil", "envíalo desde mi celular",
        ],
        .pause: ["pausa", "pausar", "espera", "espera un momento"],
        .resume: ["continúa", "continuar", "sigue", "reanudar", "reanuda", "seguir"],
        .restart: [
            "desde el principio", "vuelve al principio", "vuelve a empezar", "empieza de nuevo",
            "volver al inicio", "desde arriba",
        ],
        .faster: ["más rápido", "ve más rápido", "acelera"],
        .slower: ["más lento", "más despacio", "ve más despacio", "demasiado rápido"],
        .zoomIn: ["acercar", "acerca", "acércate", "amplía", "ampliar", "más cerca"],
        .zoomOut: ["alejar", "aleja", "aléjate", "más lejos", "reducir"],
        .wholePage: [
            "página completa", "la página completa", "toda la página", "muestra toda la página",
            "página entera",
        ],
        .up: ["arriba", "sube", "hacia arriba"],
        .down: ["abajo", "baja", "hacia abajo"],
        .left: ["izquierda", "a la izquierda", "hacia la izquierda"],
        .right: ["derecha", "a la derecha", "hacia la derecha"],
        .topLeft: [
            "arriba a la izquierda", "esquina superior izquierda", "la esquina superior izquierda",
            "superior izquierda",
        ],
        .topRight: [
            "arriba a la derecha", "esquina superior derecha", "la esquina superior derecha",
            "superior derecha",
        ],
        .bottomLeft: [
            "abajo a la izquierda", "esquina inferior izquierda", "la esquina inferior izquierda",
            "inferior izquierda",
        ],
        .bottomRight: [
            "abajo a la derecha", "esquina inferior derecha", "la esquina inferior derecha",
            "inferior derecha",
        ],
        .nextDiagram: [
            "siguiente diagrama", "el siguiente diagrama", "siguiente figura", "la siguiente figura",
            "siguiente dibujo", "otro diagrama", "el otro diagrama",
        ],
        .showPage: [
            "muestra la página", "muéstrame la página", "la página", "página", "muestra la imagen",
            "imagen",
        ],
        .readPage: [
            "leer", "lee", "lee esto", "lee eso", "lee el texto", "muestra el texto", "el texto", "texto",
        ],
        .closeUp: ["primer plano", "de cerca", "ver de cerca", "mira más de cerca"],
        .rightHalf: ["mitad derecha", "la mitad derecha", "muestra la mitad derecha"],
        .leftHalf: ["mitad izquierda", "la mitad izquierda", "muestra la mitad izquierda"],
        .goToBottom: [
            "ve al final", "al final", "ve al final de la página", "final de la página",
            "el final de la página", "baja hasta el final",
        ],
        .rows: [
            "filas", "las filas", "muestra las filas", "muéstrame las filas", "lee la tabla",
        ],
        .showRow: ["muestra la fila …", "muéstrame la fila …", "muestra …", "muéstrame …"],
        .zoomInto: [
            "amplía …", "acércate a …", "acércate al …", "acerca …", "haz zoom en …", "más cerca de …",
            "más cerca del …",
        ],
        .diagramAt: [
            "el diagrama de …", "el dibujo de …", "la figura de …", "el de …", "la de …", "… diagrama",
            "… dibujo", "… figura", "el diagrama …", "la figura …",
        ],
        .placeTable: ["tabla"],
        .placeDiagram: ["diagrama", "dibujo", "figura", "esquema"],
        .placeTop: ["arriba", "parte de arriba", "parte superior"],
        .placeLeft: ["izquierda", "lado izquierdo"],
        .placeMiddle: ["centro", "medio"],
        .placeRight: ["derecha", "lado derecho"],
        .placeBottom: ["abajo", "parte de abajo", "parte inferior"],
        .positionTop: ["arriba", "superior"],
        .positionBottom: ["abajo", "inferior"],
        .positionLeft: ["la izquierda", "izquierdo", "izquierda"],
        .positionRight: ["la derecha", "derecho", "derecha"],
        .positionFirst: ["primer", "primero", "primera"],
        .positionSecond: ["segundo", "segunda"],
        .positionThird: ["tercer", "tercero", "tercera"],
        .positionLast: ["último", "última"],
    ]

    private static let stop = PhraseSet(
        phrases: [
            "detente", "deténgase", "stop", "pará", "párale", "para para", "para por favor", "basta ya",
            "ya basta", "cállate", "callate", "cállese", "guarda silencio", "para de hablar",
            "deja de hablar", "dejá de hablar", "olvídalo", "olvidalo", "déjalo así", "dejalo así",
            "cancela eso", "cancelá eso", "basta basta",
        ],
        whole: [
            "para", "para ya", "basta", "silencio", "déjalo", "dejalo", "cancela", "cancelá", "alto",
        ])

    private static let interrupt = PhraseSet(
        phrases: ["detente", "pará", "para para"],
        whole: ["para", "basta"])

    private static let goodbye = PhraseSet(
        phrases: [
            "adiós", "chao", "chau", "bye", "hasta luego", "hasta pronto", "hasta la próxima", "nos vemos",
            "eso es todo", "es todo por ahora", "es todo por hoy", "nada más gracias", "ya terminé",
            "he terminado", "termina la conversación", "terminar la conversación",
            "finaliza la conversación", "me voy", "me tengo que ir", "tengo que irme", "hablamos luego",
            "hablamos después", "hablamos más tarde",
        ],
        whole: ["hasta mañana", "nada más"],
        around: [
            "ahora", "ya", "pues", "entonces", "vale", "ok", "okay", "bueno", "gracias", "muchas",
            "muchísimas", "mil", "por", "todo", "la", "el", "ayuda", "tu", "su", "de", "momento", "hoy",
            "adiós", "chao", "chau", "bye", "hasta", "luego", "pronto", "próxima", "mañana", "después",
            "nos", "vemos", "que", "tengas", "tenga", "te", "vaya", "bien", "muy", "amable", "buen",
            "buena", "buenas", "noche", "noches", "tarde", "tardes", "día", "un", "una", "lindo", "linda",
            "feliz", "favor", "y", "a", "ti", "usted", "cuídate", "cuidate", "saludos", "perfecto",
            "genial", "eso", "es",
        ],
        thanks: ["gracias", "muchas gracias", "mil gracias", "muchísimas gracias"],
        ambiguous: [
            "me voy", "me tengo que ir", "tengo que irme", "ya terminé", "he terminado",
        ],
        questionWords: [
            "cómo", "como", "dónde", "donde", "adónde", "cuándo", "cuando", "qué", "quién", "cuál",
            "cuánto", "cuánta", "cuántos", "cuántas",
        ])

    private static let photo = PhraseSet(
        phrases: [
            "haz una foto", "hazme una foto", "saca una foto", "sácame una foto", "sacá una foto",
            "sacame una foto", "toma una foto", "tómame una foto", "tomá una foto", "tomame una foto",
            "echa una foto", "tira una foto", "toma una fotografía", "haga una foto", "saque una foto",
            "tome una foto", "puedes hacer una foto", "puedes sacar una foto", "puedes tomar una foto",
            "podés sacar una foto", "puede tomar una foto", "puede sacar una foto",
        ])

    private static let photoLandscape = PhraseSet(
        phrases: [
            "en horizontal", "foto horizontal", "fotografía horizontal", "foto apaisada",
            "en formato apaisado", "en modo paisaje",
        ])

    private static let photoSave = PhraseSet(
        phrases: [
            "guárdala", "guardala", "guárdalo", "guárdela", "guárdamela", "guarda", "guardá",
            "guarda la foto", "guardá la foto", "guarde la foto", "guarda la imagen", "guardarla",
            "guardar", "guardar la foto",
        ],
        around: [
            "y", "y luego", "luego", "después", "solo", "sólo", "solamente", "con mis gafas",
            "con las gafas", "con mis lentes", "con los lentes", "usando mis gafas", "usando mis lentes",
            "de esto", "localmente", "en local", "en mi teléfono", "en el teléfono", "en mi móvil",
            "en el móvil", "en mi celular", "en el celular", "en mis fotos", "en fotos", "en la galería",
            "en mi galería", "en el carrete", "para mí",
        ])

    private static let newTopic = PhraseSet(
        phrases: [
            "nuevo tema", "tema nuevo", "cambio de tema", "cambiemos de tema", "cambia de tema",
            "cambiá de tema", "nueva conversación", "conversación nueva", "empecemos de nuevo",
            "empezar de nuevo", "empieza de nuevo", "empezá de nuevo", "empecemos de cero",
            "empezar de cero", "borra la conversación", "borrá la conversación", "borrar la conversación",
            "olvida esta conversación", "olvida eso", "olvidá eso", "reinicia la conversación",
        ],
        around: [
            "un", "una", "por favor", "ahora", "vale", "ok", "okay", "bueno", "venga", "oye", "gracias",
            "vamos a", "quiero", "podemos", "puedes", "empezar", "empieza", "empezá", "empecemos",
            "iniciar", "inicia",
        ])

    private static let narrationStopNarrating = PhraseSet(
        phrases: [
            "deja de describir", "dejá de describir", "deje de describir", "para de describir",
            "pará de describir", "deja de narrar", "dejá de narrar", "deje de narrar", "para de narrar",
            "no describas más", "deja de decirme lo que ves", "deja de contarme lo que ves",
            "detén la narración", "detén la descripción",
        ])

    private static let narrationStop = PhraseSet(
        phrases: [
            "deja de mirar", "dejá de mirar", "deje de mirar", "para de mirar", "pará de mirar",
            "deja de observar", "no mires más", "apaga la narración", "apagá la narración",
            "desactiva la narración", "desactivá la narración", "apaga la descripción",
        ])

    private static let narrationStartNarrating = PhraseSet(
        phrases: [
            "empieza a describir", "empezá a describir", "empiece a describir", "comienza a describir",
            "empieza a narrar", "empezá a narrar", "comienza a narrar", "describe lo que ves",
            "describí lo que ves", "describa lo que ve", "narra lo que ves", "ve describiendo lo que ves",
            "cuéntame lo que vas viendo", "contame lo que vas viendo", "dime lo que vas viendo",
            "sigue describiendo", "seguí describiendo", "narra la escena", "activa la narración",
            "activá la narración",
        ])

    private static let narrationStart = PhraseSet(
        phrases: [
            "empieza a mirar", "empezá a mirar", "empiece a mirar", "comienza a mirar",
            "empieza a observar", "observa la escena", "observa lo que veo", "sigue mirando",
            "seguí mirando", "siga mirando", "sigue observando", "mantente atento", "mantente atenta",
        ])

    private static let cameraQuestion = PhraseSet(
        phrases: [
            "mira esto", "mirá esto", "mire esto", "mira eso", "mirá eso", "mira aquí", "mira acá",
            "mirá acá", "qué ves", "qué ve usted", "qué estás viendo", "qué puedes ver", "qué podés ver",
            "qué estoy viendo", "qué estoy mirando", "dime lo que ves", "decime lo que ves",
            "descríbeme lo que ves", "qué es esto", "qué es eso", "qué es aquello", "qué son estos",
            "qué son estas", "qué son esos", "qué son esas", "describe esto", "describí esto",
            "describe eso", "describe la escena", "describe lo que hay", "describe lo que tengo",
            "qué hay delante", "qué hay enfrente", "qué tengo delante", "qué tengo enfrente",
            "delante de mí", "enfrente de mí", "frente a mí", "a mi alrededor", "lee esto", "lea esto",
            "lee eso", "léeme esto", "leeme esto", "léeme eso", "lee lo que dice", "lee lo que pone",
            "lee el cartel", "lee el letrero", "lee el menú", "lee la carta", "lee la etiqueta",
            "lee el texto", "qué dice aquí", "qué dice acá", "qué dice ahí", "qué dice esto",
            "qué dice eso", "qué dice este", "qué dice esta", "qué dice ese", "qué dice el cartel",
            "qué dice el letrero", "qué dice la etiqueta", "qué pone aquí", "qué pone ahí", "qué pone en",
            "qué está escrito", "qué hay escrito", "identifica esto", "identificá esto", "identifica eso",
            "reconoces esto", "reconocés esto", "reconoces eso", "qué tipo de", "qué clase de",
            "qué marca", "qué modelo", "qué planta", "qué flor", "qué árbol", "qué pájaro", "qué ave es",
            "qué animal", "qué bicho", "qué insecto", "qué cuadro", "qué pintura", "qué obra de arte",
            "quién pintó", "quién hizo", "dónde estoy", "qué edificio", "qué calle", "qué tienda",
            "por dónde se va", "hacia dónde", "a qué distancia", "cómo llego", "qué comida", "qué plato",
            "cuántas calorías", "qué ingredientes", "cuánto cuesta", "cuánto vale", "qué precio",
            "escanea esto", "escaneá esto", "escanea eso", "escanea el código", "escaneá el código",
            "escanea el qr", "escaneá el qr", "traduce esto", "traducí esto", "tradúceme esto",
            "traducime esto", "traduce eso", "traduce el cartel", "traduce el letrero", "traduce el menú",
            "qué idioma es", "en qué idioma", "qué color", "echa un vistazo", "échale un vistazo",
            "ves esto", "ves eso", "puedes ver", "podés ver",
        ])

    private static let cameraPointing = PhraseSet(
        phrases: [
            "esto es", "es esto", "es eso", "estos son", "estas son", "esto de aquí", "esto de acá",
            "eso de ahí", "este de aquí", "esta de aquí", "ese de ahí", "esa de ahí", "aquí mismo",
            "acá mismo", "ahí mismo", "allí mismo",
        ])

    private static let cameraShort = PhraseSet(
        phrases: [
            "esto", "mira", "mirá", "lee", "léelo", "leelo", "escanea", "escaneá", "descríbelo",
            "describilo", "qué dice", "qué pone", "describe",
        ],
        whole: ["eso", "y eso"],
        longestUtterance: 3)

    private static let captionsStart = PhraseSet(
        phrases: [
            "activa los subtítulos", "activá los subtítulos", "active los subtítulos",
            "activar los subtítulos", "activa subtítulos", "activar subtítulos", "pon los subtítulos",
            "poné los subtítulos", "ponga los subtítulos", "ponme los subtítulos", "poner los subtítulos",
            "pon subtítulos", "poner subtítulos", "enciende los subtítulos", "encendé los subtítulos",
            "prende los subtítulos", "prendé los subtítulos", "inicia los subtítulos",
            "iniciar subtítulos", "muestra los subtítulos", "mostrá los subtítulos",
            "muéstrame los subtítulos", "mostrar los subtítulos", "mostrar subtítulos",
            "activa los subtítulos en vivo", "activar subtítulos en vivo",
            "activa los subtítulos en directo", "activar subtítulos en directo",
        ])

    private static let captionsStop = PhraseSet(
        phrases: [
            "desactiva los subtítulos", "desactivá los subtítulos", "desactive los subtítulos",
            "desactivar los subtítulos", "desactiva subtítulos", "desactivar subtítulos",
            "quita los subtítulos", "quitá los subtítulos", "quite los subtítulos",
            "quítame los subtítulos", "quitar los subtítulos", "quitar subtítulos", "apaga los subtítulos",
            "apagá los subtítulos", "apague los subtítulos", "apagar subtítulos", "detén los subtítulos",
            "detener subtítulos", "oculta los subtítulos", "ocultá los subtítulos",
            "ocultar los subtítulos", "ocultar subtítulos", "desactiva los subtítulos en vivo",
            "desactivar subtítulos en vivo", "desactiva los subtítulos en directo",
            "desactivar subtítulos en directo",
        ])

    private static let hintsStart = PhraseSet(
        phrases: [
            "activa las pistas", "active las pistas", "activá las pistas", "activa pistas",
            "inicia las pistas", "inicie las pistas", "iniciar pistas", "empieza las pistas",
            "pon las pistas", "enciende las pistas", "prende las pistas", "activa las pistas en vivo",
            "active las pistas en vivo", "activá las pistas en vivo", "activa pistas en vivo",
            "inicia las pistas en vivo", "inicie las pistas en vivo", "iniciar pistas en vivo",
            "empieza las pistas en vivo", "pon las pistas en vivo", "enciende las pistas en vivo",
            "prende las pistas en vivo", "dame pistas en esta reunión", "dame pistas durante la reunión",
            "dame pistas en esta conversación",
        ])

    private static let hintsStop = PhraseSet(
        phrases: [
            "desactiva las pistas", "desactive las pistas", "desactivá las pistas", "desactiva pistas",
            "detén las pistas", "detenga las pistas", "detener pistas", "quita las pistas",
            "apaga las pistas", "apague las pistas", "desactiva las pistas en vivo",
            "desactive las pistas en vivo", "desactivá las pistas en vivo", "desactiva pistas en vivo",
            "detén las pistas en vivo", "detenga las pistas en vivo", "detener pistas en vivo",
            "quita las pistas en vivo", "apaga las pistas en vivo", "apague las pistas en vivo",
            "no más pistas", "deja de darme pistas", "deja de dar pistas",
        ])

    private static let hintsShow = PhraseSet(
        phrases: [
            "muestra la pista", "muéstrame la pista", "mostrame la pista", "enséñame la pista",
            "muestra la pista otra vez", "muéstrame la pista otra vez", "muéstrame la pista de nuevo",
            "muestra las pistas", "muéstrame las pistas", "mostrame las pistas", "enséñame las pistas",
            "muestra las pistas otra vez", "muéstrame las pistas otra vez",
            "muéstrame las pistas de nuevo", "muestra pistas", "vuelve a mostrar la pista",
            "vuelve a mostrar las pistas",
        ])

    private static let hintsAbout = PhraseSet(
        phrases: [
            "dame pistas sobre …", "dame pistas de …", "dame pistas del …", "dame una pista sobre …",
            "quiero pistas sobre …", "estate atento a la palabra …", "atento a la palabra …",
        ],
        articles: ["el", "la", "los", "las"])

    private static let talkThroughStart = PhraseSet(
        phrases: [
            "guíame", "guíame paso a paso", "guíame con esto", "guíame en esto", "guíame en el trabajo",
            "guíame en este trabajo", "guíame con el procedimiento", "guíame en el procedimiento",
            "guiame paso a paso", "guíeme paso a paso", "guíeme", "llévame paso a paso",
            "acompáñame paso a paso", "inicia la guía por voz", "activa la guía por voz",
        ])

    private static let talkThroughStop = PhraseSet(
        phrases: [
            "deja de guiarme", "deje de guiarme", "dejá de guiarme", "no me guíes más", "ya no me guíes",
            "para la guía por voz", "detén la guía por voz", "detén la guía", "desactiva la guía por voz",
            "quita la guía por voz",
        ])

    private static let talkThroughJustGo = PhraseSet(
        phrases: [
            "avanza sin preguntar", "avanza sin preguntarme", "avance sin preguntar",
            "avanzá sin preguntar", "avanzar sin preguntar", "sigue sin preguntar",
            "sigue sin preguntarme", "siga sin preguntar", "seguí sin preguntar", "continúa sin preguntar",
            "no me preguntes cada vez", "no preguntes cada vez",
        ])

    private static let liveStart = PhraseSet(
        phrases: [
            "inicia una conversación en vivo", "inicie una conversación en vivo",
            "iniciar una conversación en vivo", "inicia conversación en vivo",
            "inicia la conversación en vivo", "empieza una conversación en vivo",
            "empezá una conversación en vivo", "empiece una conversación en vivo",
            "comienza una conversación en vivo", "inicia una conversación en directo",
            "empieza una conversación en directo", "inicia una sesión en vivo",
            "empieza una sesión en vivo", "inicia una sesión en directo",
        ])

    private static let liveStartMode = PhraseSet(
        phrases: [
            "inicia …", "inicie …", "empieza …", "empezá …", "empiece …", "inicia el modo …",
            "inicie el modo …", "empieza el modo …", "inicia modo …",
        ],
        articles: ["el", "la", "un", "una"])

    private static let stepNext = PhraseSet(
        phrases: [
            "siguiente", "el siguiente", "la siguiente", "próximo", "siguiente paso", "el siguiente paso",
            "paso siguiente", "próximo paso", "continúa", "continuar", "continúe", "sigue", "seguir",
            "siga", "adelante",
        ])

    private static let stepRepeat = PhraseSet(
        phrases: [
            "repite", "repetir", "repita", "repítelo", "repítalo", "repite el paso", "repita el paso",
            "repetir el paso", "repite este paso", "otra vez", "de nuevo", "una vez más", "léelo otra vez",
            "lee el paso otra vez", "léelo de nuevo", "dilo otra vez", "dilo de nuevo", "dímelo otra vez",
            "vuelve a decirlo", "repite eso", "qué fue eso",
        ])

    private static let whatWasThat = PhraseSet(
        phrases: [
            "qué fue eso", "qué ha sido eso", "qué era eso", "qué dijiste", "qué has dicho", "qué hiciste",
            "qué has hecho", "qué acabas de hacer", "qué pasó", "qué ha pasado", "dilo", "dímelo",
            "repítelo", "dilo otra vez", "dilo de nuevo", "dímelo otra vez", "vuelve a decirlo",
            "repite eso",
        ])

    private static let replyNod = PhraseSet(
        phrases: [
            "sí", "si", "ajá", "aja", "mhm", "hmm", "mm", "vale", "ok", "okay", "okey", "claro",
            "claro que sí", "ya veo", "entiendo", "entendido", "lo entiendo", "de acuerdo", "bien",
            "muy bien", "exacto", "perfecto", "genial", "qué bien", "interesante", "ya", "cierto",
            "por supuesto",
        ],
        around: ["ah", "oh", "eh", "bueno", "pues"])

    private static let replyWait = PhraseSet(
        phrases: [
            "espera", "espere", "espera un momento", "espere un momento", "espera un segundo",
            "espera un poco", "espérame", "espérate", "un momento", "un momentito", "un segundo",
            "un segundito", "un minuto", "un minutito", "dame un momento", "dame un segundo",
            "dame un minuto", "deme un momento", "aguarda", "aguarde", "pausa",
        ],
        around: ["no", "perdón", "perdona", "eh", "oh", "ah", "por favor", "oye"])

    private static let replyGoOn = PhraseSet(
        phrases: [
            "sigue", "siga", "sigue hablando", "sigue por favor", "continúa", "continúe", "continua",
            "continue", "puedes seguir", "puede seguir", "puedes continuar", "puede continuar", "adelante",
            "dale", "seguí", "ya volví", "te escucho", "le escucho",
        ],
        around: ["por favor", "perdón", "ahora"])
}
