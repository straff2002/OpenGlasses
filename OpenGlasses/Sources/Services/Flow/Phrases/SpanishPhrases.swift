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
        ])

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
}
