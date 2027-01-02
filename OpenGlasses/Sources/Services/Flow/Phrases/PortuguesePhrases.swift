// Written from docs/plans/OV-phrase-sheets/pt.json by write-rows.py. Change the sheet, not this.

/// What a Portuguese speaker says for the everyday commands and the features (Plan OV).
enum PortuguesePhrases {
    typealias PhraseSet = CommandPhrases.PhraseSet

    static let row = CommandPhrases.Row(
        questionLeadIns: [
            "como", "por que", "porque", "porquê", "o que acontece se", "o que acontece quando",
            "o que é que acontece se", "o que faz", "o que significa", "para que serve", "é possível",
            "você sabe como", "sabe como", "sabes como", "qual é a melhor maneira de",
            "qual a melhor maneira de", "qual é a melhor forma de", "qual a melhor forma de",
        ],
        wordsBefore: [
            "ok", "okay", "tá", "tá bom", "está bem", "olá", "se faz favor", "bom", "então", "ei", "oi",
            "é", "sim", "agora", "por favor",
        ],
        wordsAfter: [
            "por favor", "se faz favor", "por gentileza", "agora", "aí", "obrigado", "obrigada",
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
        ]).adding(CommandPhrases.lens(lens, articles: ["o", "a", "os", "as"]))

    /// The lens's words. `CommandPhrases.lensRecipe` says which commands each is part of.
    private static let lens: [CommandPhrases.LensWord: [String]] = [
        .next: ["próximo", "próxima", "o próximo", "a próxima", "seguinte", "avançar"],
        .nextPage: ["próxima página", "a próxima página", "página seguinte"],
        .nextLine: ["próxima linha", "linha seguinte", "avança"],
        .nextCard: ["próximo cartão", "o próximo cartão", "cartão seguinte"],
        .done: [
            "pronto", "feito", "terminado", "concluído", "terminei", "próximo passo", "próxima etapa",
            "marcar como feito",
        ],
        .skip: [
            "pular", "pula", "pula isso", "pula essa etapa", "pule esta etapa", "pular etapa", "saltar",
            "salta este passo", "salte este passo", "salta este cartão", "salte este cartão",
        ],
        .back: ["voltar", "volta", "volte", "anterior"],
        .previousPage: ["página anterior", "a página anterior"],
        .previousLine: ["linha anterior"],
        .previousCard: ["cartão anterior"],
        .previousStep: ["passo anterior", "etapa anterior"],
        .briefing: [
            "o que há de novo", "o que tem de novo", "quais são as novidades", "alguma novidade",
            "tem algo para mim", "me atualiza", "me atualize", "o que está pronto", "mostra meu resumo",
        ],
        .close: ["fechar", "fecha", "feche", "fecha isso", "feche isso"],
        .hide: ["esconde isso", "esconda isso", "oculta isso", "oculte isso", "tira isso"],
        .clear: ["limpar", "limpa isso"],
        .closePage: ["fecha a página", "feche a página", "fechar a página"],
        .exit: ["sair", "cancelar", "cancela"],
        .showAnswerAgain: [
            "mostra isso de novo", "mostre isso de novo", "me mostra isso de novo", "me mostra de novo",
            "mostra de novo", "mostra a resposta", "mostre a resposta", "me mostra a resposta",
            "mostra a última resposta", "mostre a última resposta", "volta para a resposta",
            "volte para a resposta", "mostra a conversa", "mostre a conversa", "traz a resposta de volta",
            "mostra isso outra vez", "mostre isso outra vez",
        ],
        .earlierAnswer: [
            "resposta anterior", "a resposta anterior", "mostra a resposta anterior",
            "mostre a resposta anterior", "mais antiga", "a de antes",
        ],
        .latestAnswer: [
            "mais recente", "a mais recente", "resposta mais recente", "a resposta mais recente",
            "mostra a resposta mais recente", "volta para a mais recente",
        ],
        .sayAgain: [
            "repete isso", "repita isso", "fala de novo", "fale de novo", "diz de novo", "diga de novo",
            "fala isso de novo", "diz outra vez", "diga outra vez",
        ],
        .openMenu: [
            "menu", "mostra o menu", "mostrar menu", "abre o menu", "abrir menu", "abra o menu",
        ],
        .showToday: [
            "mostra meu dia", "mostre meu dia", "me mostra meu dia", "mostra o dia de hoje",
            "mostre o dia de hoje", "mostra o meu dia", "mostre o meu dia",
        ],
        .stop: ["para", "pare", "parar", "stop"],
        .stopVideo: ["para o vídeo", "pare o vídeo", "parar o vídeo"],
        .stopTeleprompter: [
            "para o teleprompter", "pare o teleprompter", "fecha o teleprompter", "parar o teleprompter",
            "fecha o teleponto", "feche o teleponto", "parar o teleponto",
        ],
        .dismiss: ["dispensar", "dispensa", "dispense", "descartar", "descarta isso"],
        .later: [
            "mais tarde", "depois", "agora não", "me lembra mais tarde", "me lembre depois",
            "lembra-me mais tarde", "lembre-me mais tarde",
        ],
        .notUseful: ["não é útil", "não ajuda", "isso não é útil", "isso não ajuda"],
        .readMessage: [
            "lê para mim", "leia para mim", "lê a mensagem", "leia a mensagem", "lê em voz alta",
            "leia em voz alta",
        ],
        .sendOnPhone: [
            "envia pelo meu celular", "envie pelo meu celular", "manda pelo meu celular",
            "envia pelo celular", "coloca no meu celular", "envia pelo meu telemóvel",
            "envie pelo meu telemóvel", "manda pelo meu telemóvel",
        ],
        .pause: ["pausa", "pausar", "pause", "espera", "espere", "espera aí"],
        .resume: ["continua", "continue", "continuar", "retomar", "segue"],
        .restart: [
            "do início", "do começo", "volta ao início", "volta ao começo", "começa de novo",
            "comece de novo", "recomeçar",
        ],
        .faster: ["mais rápido", "vai mais rápido", "acelera", "acelere", "mais depressa"],
        .slower: [
            "mais devagar", "vai mais devagar", "mais lento", "rápido demais", "demasiado depressa",
        ],
        .zoomIn: ["aproximar", "aproxima", "aproxime", "amplia", "ampliar", "mais perto"],
        .zoomOut: ["afastar", "afasta", "afaste", "mais longe", "reduzir"],
        .wholePage: [
            "página inteira", "a página inteira", "toda a página", "mostra a página inteira",
            "página toda",
        ],
        .up: ["para cima", "sobe", "suba", "acima"],
        .down: ["para baixo", "desce", "desça", "abaixo"],
        .left: ["esquerda", "para a esquerda", "à esquerda"],
        .right: ["direita", "para a direita", "à direita"],
        .topLeft: [
            "em cima à esquerda", "canto superior esquerdo", "o canto superior esquerdo",
            "superior esquerdo",
        ],
        .topRight: [
            "em cima à direita", "canto superior direito", "o canto superior direito", "superior direito",
        ],
        .bottomLeft: [
            "embaixo à esquerda", "canto inferior esquerdo", "o canto inferior esquerdo",
            "inferior esquerdo", "em baixo à esquerda",
        ],
        .bottomRight: [
            "embaixo à direita", "canto inferior direito", "o canto inferior direito", "inferior direito",
            "em baixo à direita",
        ],
        .nextDiagram: [
            "próximo diagrama", "o próximo diagrama", "próxima figura", "a próxima figura",
            "próximo desenho", "outro diagrama", "o outro diagrama",
        ],
        .showPage: [
            "mostra a página", "mostre a página", "me mostra a página", "a página", "página",
            "mostra a imagem", "imagem",
        ],
        .readPage: [
            "ler", "lê", "leia", "lê isso", "leia isso", "lê o texto", "leia o texto", "mostra o texto",
            "o texto", "texto",
        ],
        .closeUp: ["close up", "de perto", "ver de perto", "olha mais de perto"],
        .rightHalf: ["metade direita", "a metade direita", "mostra a metade direita"],
        .leftHalf: ["metade esquerda", "a metade esquerda", "mostra a metade esquerda"],
        .goToBottom: [
            "vai para o final", "vá para o final", "fim da página", "o fim da página", "final da página",
            "vai para o fim da página", "vai até o final",
        ],
        .rows: [
            "linhas", "as linhas", "mostra as linhas", "mostre as linhas", "lê a tabela", "leia a tabela",
        ],
        .showRow: ["mostra a linha …", "mostre a linha …", "mostra …", "mostre …"],
        .zoomInto: [
            "amplia …", "amplie …", "aproxima …", "aproxime …", "aproxima de …", "dá zoom em …",
            "dá zoom no …", "dá zoom na …", "zoom no …", "zoom na …", "mais perto do …", "mais perto da …",
        ],
        .diagramAt: [
            "o diagrama de …", "o desenho de …", "a figura de …", "o de …", "a de …", "… diagrama",
            "… desenho", "… figura", "o diagrama da …", "o da …", "a da …",
        ],
        .placeTable: ["tabela"],
        .placeDiagram: ["diagrama", "desenho", "figura", "esquema"],
        .placeTop: ["em cima", "topo", "parte de cima", "parte superior"],
        .placeLeft: ["esquerda", "lado esquerdo"],
        .placeMiddle: ["meio", "centro"],
        .placeRight: ["direita", "lado direito"],
        .placeBottom: ["embaixo", "em baixo", "parte de baixo", "parte inferior"],
        .positionTop: ["cima"],
        .positionBottom: ["baixo"],
        .positionLeft: ["esquerda"],
        .positionRight: ["direita"],
        .positionFirst: ["primeiro", "primeira"],
        .positionSecond: ["segundo", "segunda"],
        .positionThird: ["terceiro", "terceira"],
        .positionLast: ["último", "última"],
    ]

    private static let stop = PhraseSet(
        phrases: [
            "pare", "pára", "para para", "para por favor", "pode parar", "para com isso", "para de falar",
            "pare de falar", "pára de falar", "cala a boca", "cale a boca", "cala-te", "cale-se",
            "fica quieto", "faz silêncio", "já chega", "deixa pra lá", "deixa para lá", "deixa quieto",
            "deixa estar", "cancela isso", "pode parar de falar",
        ],
        whole: [
            "para", "para aí", "basta", "chega", "silêncio", "cancela", "esquece", "deixa lá",
        ],
        questionOpenings: [
            "pode parar a música", "pode parar a gravação", "pode parar o alarme",
            "pode parar o cronômetro", "pode parar o timer", "pode parar o vídeo",
        ])

    private static let interrupt = PhraseSet(
        phrases: ["pare", "pára", "para para"],
        whole: ["para", "basta", "chega"])

    private static let goodbye = PhraseSet(
        phrases: [
            "tchau", "xau", "adeus", "até logo", "até mais", "até breve", "até a próxima", "até à próxima",
            "é só isso", "era só isso", "isso é tudo", "é tudo por hoje", "é tudo por agora",
            "já terminei", "encerra a conversa", "encerrar a conversa", "termina a conversa",
            "terminar a conversa", "tenho que ir", "tenho de ir", "preciso ir", "já vou indo",
            "vou embora", "a gente se fala", "a gente se vê", "falamos depois", "falamos mais tarde",
        ],
        whole: ["até amanhã", "falou"],
        around: [
            "agora", "então", "ok", "okay", "tá", "está", "bom", "bem", "obrigado", "obrigada", "brigado",
            "brigada", "muito", "muita", "valeu", "por", "pela", "pelo", "ajuda", "tudo", "hoje",
            "enquanto", "mesmo", "só", "isso", "é", "e", "a", "o", "um", "uma", "boa", "noite", "tarde",
            "dia", "ótimo", "ótima", "tenha", "tchau", "xau", "adeus", "até", "logo", "mais", "depois",
            "próxima", "à", "amanhã", "embora", "beijo", "beijos", "abraço", "abraços", "viu", "favor",
            "já", "gente", "se", "fala", "vê",
        ],
        thanks: [
            "obrigado", "obrigada", "muito obrigado", "muito obrigada", "brigado", "brigada", "valeu",
        ],
        ambiguous: ["tenho que ir", "tenho de ir", "preciso ir", "vou embora", "já terminei"],
        questionWords: [
            "como", "onde", "aonde", "quando", "o que", "que horas", "que dia", "quem", "qual", "quanto",
            "quantos", "por que", "porquê",
        ])

    private static let photo = PhraseSet(
        phrases: [
            "tira uma foto", "tire uma foto", "tira foto", "tire foto", "tira outra foto",
            "tire outra foto", "tira uma fotografia", "tire uma fotografia", "bate uma foto",
            "bata uma foto", "faz uma foto", "faça uma foto", "você pode tirar uma foto",
            "pode tirar uma foto pra mim", "pode tirar uma foto para mim", "consegue tirar uma foto",
            "podes tirar uma foto",
        ],
        whole: ["pode tirar uma foto"])

    private static let photoLandscape = PhraseSet(
        phrases: [
            "na horizontal", "foto horizontal", "fotografia horizontal", "em modo paisagem",
            "no modo paisagem", "em formato paisagem",
        ])

    private static let photoSave = PhraseSet(
        phrases: [
            "salva", "salve", "salva ela", "salva a foto", "salve a foto", "salvar", "salvá la", "guarda",
            "guarde", "guarda a", "guarde a", "guarda a foto", "guarde a foto", "guardar", "guardá la",
            "guarda a fotografia", "guarde a fotografia",
        ],
        around: [
            "e", "e depois", "depois", "só", "somente", "apenas", "com meus óculos", "com os meus óculos",
            "com os óculos", "usando meus óculos", "usando os meus óculos", "usando os óculos", "disso",
            "localmente", "no meu celular", "no celular", "no meu telefone", "no telefone",
            "no meu telemóvel", "no telemóvel", "nas minhas fotos", "nas fotos", "na minha galeria",
            "na galeria", "no rolo da câmera", "pra mim", "para mim", "no rolo da câmara",
            "nas minhas fotografias", "nas fotografias",
        ])

    private static let newTopic = PhraseSet(
        phrases: [
            "novo assunto", "assunto novo", "outro assunto", "mudar de assunto", "muda de assunto",
            "vamos mudar de assunto", "nova conversa", "conversa nova", "começar de novo",
            "começa de novo", "comece de novo", "vamos começar de novo", "começar do zero",
            "limpa a conversa", "limpar a conversa", "apaga a conversa", "apagar a conversa",
            "esquece essa conversa", "esquece esta conversa", "esquece isso", "reinicia a conversa",
        ],
        around: [
            "um", "uma", "por favor", "agora", "tá", "bom", "ok", "okay", "então", "vamos", "quero",
            "podemos", "pode", "obrigado", "obrigada", "começar", "começa", "comece", "iniciar", "inicia",
            "inicie",
        ])

    private static let narrationStopNarrating = PhraseSet(
        phrases: [
            "para de descrever", "pare de descrever", "pára de descrever", "deixa de descrever",
            "para de narrar", "pare de narrar", "pára de narrar", "não descreva mais",
            "não descrevas mais", "para de dizer o que você vê", "pare de dizer o que você vê",
            "pare a narração", "pare a descrição",
        ],
        whole: ["para a narração"])

    private static let narrationStop = PhraseSet(
        phrases: [
            "para de olhar", "pare de olhar", "pára de olhar", "deixa de olhar", "para de observar",
            "pare de observar", "não olhe mais", "desliga a narração", "desligue a narração",
            "desligar a narração", "desativa a narração", "desative a narração", "desliga a descrição",
        ])

    private static let narrationStartNarrating = PhraseSet(
        phrases: [
            "começa a descrever", "comece a descrever", "começa a narrar", "comece a narrar",
            "descreve o que você vê", "descreva o que você vê", "descreva o que vê", "descreve o que vês",
            "descreve o que você está vendo", "descreva o que você está vendo", "vai descrevendo",
            "vá descrevendo", "vai me contando o que você vê", "vai me dizendo o que você vê",
            "vai dizendo o que vês", "continua descrevendo", "continue descrevendo",
            "continua a descrever", "narra a cena", "narre a cena", "liga a narração", "ligue a narração",
            "ativa a narração",
        ])

    private static let narrationStart = PhraseSet(
        phrases: [
            "começa a olhar", "comece a olhar", "começa a observar", "comece a observar", "fica olhando",
            "fique olhando", "continua olhando", "continue olhando", "continua a olhar", "fica de olho",
            "fique de olho", "observa a cena", "observe a cena", "acompanha o que eu vejo",
        ])

    private static let cameraQuestion = PhraseSet(
        phrases: [
            "olha isso", "olha isto", "olhe isso", "olhe isto", "olha aqui", "olha aquilo",
            "dá uma olhada", "dê uma olhada", "o que você vê", "o que você está vendo",
            "o que você tá vendo", "o que você consegue ver", "o que vês", "o que estás a ver",
            "o que consegues ver", "o que estou vendo", "o que eu estou vendo", "o que eu tô vendo",
            "o que estou a ver", "o que é isso", "o que é isto", "o que é aquilo", "o que são esses",
            "o que são essas", "o que são estes", "o que são estas", "o que são aqueles",
            "que coisa é essa", "descreve isso", "descreva isso", "descreve isto", "descreve a cena",
            "descreva a cena", "descreve o ambiente", "descreva o ambiente", "na minha frente",
            "à minha frente", "ao meu redor", "à minha volta", "lê isso", "leia isso", "lê isto",
            "leia isto", "lê aquilo", "leia aquilo", "lê pra mim", "lê para mim", "leia para mim",
            "leia pra mim", "lê a placa", "leia a placa", "lê o cardápio", "leia o cardápio",
            "lê a ementa", "lê o menu", "leia o menu", "lê o rótulo", "leia o rótulo", "lê a etiqueta",
            "leia a etiqueta", "lê o texto", "leia o texto", "o que está escrito", "o que tá escrito",
            "o que diz aqui", "o que diz aí", "o que diz isso", "o que diz isto", "o que diz ali",
            "o que diz a placa", "o que diz essa", "o que diz esta", "identifica isso", "identifique isso",
            "identifica isto", "reconhece isso", "reconheces isto", "que tipo de", "qual tipo de",
            "que espécie de", "que marca é", "de que marca", "qual a marca", "qual é a marca",
            "que modelo é", "qual o modelo", "qual é o modelo", "que planta é", "que flor é",
            "que árvore é", "que pássaro é", "que ave é", "que animal é", "que bicho é", "que inseto é",
            "que quadro é", "que obra é", "quem pintou", "quem fez", "onde estou", "onde eu estou",
            "onde é que estou", "onde eu tô", "que prédio é", "que edifício é", "que rua é", "que loja é",
            "para que lado", "pra que lado", "a que distância", "qual a distância", "como chego",
            "como eu chego", "que comida é", "que prato é", "quantas calorias", "quais ingredientes",
            "quais são os ingredientes", "que ingredientes", "quanto custa", "quanto é que custa",
            "qual o preço", "qual é o preço", "escaneia isso", "escaneie isso", "escaneia o código",
            "escaneie o código", "escaneia o qr", "digitaliza isto", "lê o código", "leia o código",
            "traduz isso", "traduza isso", "traduz isto", "traduz a placa", "traduza a placa",
            "traduz o cardápio", "traduza o cardápio", "traduz a ementa", "traduz o menu", "que língua é",
            "que idioma é", "em que língua", "em que idioma", "que cor é", "de que cor", "qual a cor",
            "qual é a cor", "está vendo isso", "tá vendo isso", "estás a ver isto", "consegue ver",
            "consegues ver", "o que é esse", "o que é essa", "o que é este", "o que é esta", "que marca",
            "que modelo", "que planta", "que flor", "que árvore", "que pássaro", "que animal", "que bicho",
            "que inseto", "que prédio", "que rua", "que loja", "que cor", "ler isso", "ler isto",
        ])

    private static let cameraPointing = PhraseSet(
        phrases: [
            "isso aqui", "isto aqui", "esse aqui", "essa aqui", "este aqui", "esta aqui", "esses aqui",
            "essas aqui", "aquilo ali", "aquele ali", "aquela ali", "esse aí", "essa aí", "esses são",
            "essas são", "estes são", "estas são", "bem aqui", "bem ali", "logo ali",
        ])

    private static let cameraShort = PhraseSet(
        phrases: [
            "leia", "lê", "isto", "escaneia", "escaneie", "o que diz", "me descreve", "olha", "olhe",
            "veja", "descreve", "descreva",
        ],
        longestUtterance: 3)

    private static let captionsStart = PhraseSet(
        phrases: [
            "ativa as legendas", "ative as legendas", "ativar as legendas", "liga as legendas",
            "ligue as legendas", "ligar as legendas", "coloca as legendas", "coloque as legendas",
            "colocar as legendas", "põe as legendas", "mostra as legendas", "mostre as legendas",
            "mostrar as legendas", "ativa a legenda", "ative a legenda", "ativar a legenda",
            "liga a legenda", "ligue a legenda", "ligar a legenda", "coloca a legenda",
            "coloque a legenda", "colocar a legenda", "põe a legenda", "mostra a legenda",
            "mostre a legenda", "mostrar a legenda", "ativar legendas", "ligar legendas",
            "mostrar legendas", "bota a legenda", "bota as legendas", "inicia as legendas",
            "inicie as legendas", "activa as legendas", "activar as legendas", "ativa as legendas ao vivo",
            "ative as legendas ao vivo", "liga as legendas ao vivo", "mostra as legendas ao vivo",
        ])

    private static let captionsStop = PhraseSet(
        phrases: [
            "desativa as legendas", "desative as legendas", "desativar as legendas", "desliga as legendas",
            "desligue as legendas", "desligar as legendas", "tira as legendas", "tire as legendas",
            "tirar as legendas", "esconde as legendas", "esconda as legendas", "oculta as legendas",
            "oculte as legendas", "desativa a legenda", "desative a legenda", "desativar a legenda",
            "desliga a legenda", "desligue a legenda", "desligar a legenda", "tira a legenda",
            "tire a legenda", "tirar a legenda", "esconde a legenda", "esconda a legenda",
            "oculta a legenda", "oculte a legenda", "desativar legendas", "desligar legendas",
            "ocultar legendas", "pare as legendas", "parar as legendas", "desactiva as legendas",
            "desactivar as legendas", "desativa as legendas ao vivo", "desative as legendas ao vivo",
            "desliga as legendas ao vivo",
        ])

    private static let hintsStart = PhraseSet(
        phrases: [
            "liga as dicas", "ligue as dicas", "ligar as dicas", "ativa as dicas", "ative as dicas",
            "ativar dicas", "inicia as dicas", "inicie as dicas", "iniciar dicas", "começa as dicas",
            "comece as dicas", "liga as dicas ao vivo", "ligue as dicas ao vivo", "ligar as dicas ao vivo",
            "ativa as dicas ao vivo", "ative as dicas ao vivo", "ativar dicas ao vivo",
            "inicia as dicas ao vivo", "inicie as dicas ao vivo", "iniciar dicas ao vivo",
            "começa as dicas ao vivo", "comece as dicas ao vivo", "me dá dicas nesta reunião",
            "me dê dicas nesta reunião", "me dá dicas nessa reunião", "me dá dicas durante a reunião",
            "me dá dicas nesta conversa", "dá-me dicas nesta reunião", "dê-me dicas nesta reunião",
        ])

    private static let hintsStop = PhraseSet(
        phrases: [
            "desliga as dicas", "desligue as dicas", "desligar as dicas", "desativa as dicas",
            "desative as dicas", "desativar dicas", "encerra as dicas", "encerre as dicas", "parar dicas",
            "tira as dicas", "desliga as dicas ao vivo", "desligue as dicas ao vivo",
            "desligar as dicas ao vivo", "desativa as dicas ao vivo", "desative as dicas ao vivo",
            "desativar dicas ao vivo", "encerra as dicas ao vivo", "encerre as dicas ao vivo",
            "parar dicas ao vivo", "tira as dicas ao vivo", "para com as dicas", "pare com as dicas",
            "chega de dicas", "para de me dar dicas", "pare de me dar dicas", "para de dar dicas",
        ])

    private static let hintsShow = PhraseSet(
        phrases: [
            "mostra a dica", "mostre a dica", "me mostra a dica", "me mostre a dica",
            "mostra a dica de novo", "mostre a dica de novo", "mostra a dica outra vez", "mostra as dicas",
            "mostre as dicas", "me mostra as dicas", "me mostre as dicas", "mostra as dicas de novo",
            "mostre as dicas de novo", "mostra as dicas outra vez", "mostrar dicas",
            "traz as dicas de volta", "traga as dicas de volta",
        ])

    private static let hintsAbout = PhraseSet(
        phrases: [
            "me dá dicas sobre …", "me dê dicas sobre …", "dá dicas sobre …", "dê dicas sobre …",
            "dá-me dicas sobre …", "me dá uma dica sobre …", "quero dicas sobre …",
            "fica atento à palavra …", "fique atento à palavra …",
        ],
        articles: ["o", "a", "os", "as"])

    private static let talkThroughStart = PhraseSet(
        phrases: [
            "me guia", "me guie", "me guia passo a passo", "me guie passo a passo",
            "guia-me passo a passo", "me guia nisso", "me guie nisso", "me guia no serviço",
            "me guie no serviço", "me guia no procedimento", "me guie no procedimento",
            "me acompanha passo a passo", "me acompanhe passo a passo", "liga o guia por voz",
            "ative o guia por voz", "iniciar guia por voz", "guie-me passo a passo",
            "acompanha-me passo a passo", "acompanhe-me passo a passo",
        ])

    private static let talkThroughStop = PhraseSet(
        phrases: [
            "para de me guiar", "pare de me guiar", "não me guia mais", "não me guie mais",
            "não precisa mais me guiar", "desliga o guia por voz", "desligue o guia por voz",
            "para o guia por voz", "pare o guia por voz", "parar o guia por voz",
        ])

    private static let talkThroughJustGo = PhraseSet(
        phrases: [
            "avança sem perguntar", "avance sem perguntar", "avançar sem perguntar",
            "continua sem perguntar", "continue sem perguntar", "segue sem perguntar",
            "siga sem perguntar", "vai sem perguntar", "não precisa perguntar toda vez",
            "não pergunta toda vez", "não pergunte toda vez",
        ])

    private static let liveStart = PhraseSet(
        phrases: [
            "inicia uma conversa ao vivo", "inicie uma conversa ao vivo", "iniciar uma conversa ao vivo",
            "iniciar conversa ao vivo", "inicia a conversa ao vivo", "começa uma conversa ao vivo",
            "comece uma conversa ao vivo", "inicia uma sessão ao vivo", "inicie uma sessão ao vivo",
            "começa uma sessão ao vivo", "comece uma sessão ao vivo",
        ])

    private static let liveStartMode = PhraseSet(
        phrases: [
            "inicia …", "inicie …", "iniciar …", "começa …", "comece …", "inicia o modo …",
            "inicie o modo …", "começa o modo …", "comece o modo …", "inicia modo …",
        ],
        articles: ["o", "a", "um", "uma"])

    private static let stepNext = PhraseSet(
        phrases: [
            "próximo", "próxima", "o próximo", "a próxima", "seguinte", "avançar", "próximo passo",
            "o próximo passo", "próxima etapa", "a próxima etapa", "passo seguinte", "continua",
            "continue", "continuar", "segue", "siga", "pode continuar",
        ])

    private static let stepRepeat = PhraseSet(
        phrases: [
            "repete", "repita", "repetir", "repete o passo", "repita o passo", "repita a etapa",
            "repetir o passo", "repetir a etapa", "de novo", "outra vez", "mais uma vez", "lê de novo",
            "leia de novo", "repete isso", "repita isso", "fala de novo", "fale de novo", "diz de novo",
            "diga de novo", "fala isso de novo", "o que foi isso",
        ])

    private static let whatWasThat = PhraseSet(
        phrases: [
            "o que foi isso", "o que foi isto", "o que você disse", "o que disseste", "o que você fez",
            "o que fizeste", "o que você acabou de fazer", "o que aconteceu", "fala", "diz", "diga",
            "repete isso", "repita isso", "fala de novo", "fale de novo", "diz de novo", "diga de novo",
            "fala isso de novo",
        ])

    private static let replyNod = PhraseSet(
        phrases: [
            "sim", "aham", "uhum", "mhm", "hmm", "mm", "ok", "okay", "tá", "tá bom", "está bem",
            "tudo bem", "certo", "claro", "entendi", "percebi", "percebo", "entendo", "beleza", "exato",
            "exatamente", "isso", "perfeito", "ótimo", "legal", "fixe", "interessante", "com certeza",
            "pois", "pois é",
        ],
        around: ["ah", "oh", "eh", "é", "bom", "então"])

    private static let replyWait = PhraseSet(
        phrases: [
            "espera", "espere", "espera aí", "espere aí", "peraí", "espera um pouco", "espere um pouco",
            "espera um momento", "espere um momento", "um momento", "um momentinho", "só um momento",
            "só um momentinho", "um segundo", "só um segundo", "um minuto", "só um minuto", "um minutinho",
            "só um minutinho", "um instante", "aguarda", "aguarde", "aguenta aí", "pausa",
        ],
        around: ["não", "desculpa", "desculpe", "eh", "ah", "oh", "por favor"])

    private static let replyGoOn = PhraseSet(
        phrases: [
            "continua", "continue", "pode continuar", "podes continuar", "segue", "siga", "prossiga",
            "prossegue", "vai em frente", "vá em frente", "pode falar", "pode seguir", "continua a falar",
            "continue falando", "voltei", "já voltei", "estou ouvindo", "estou a ouvir",
        ],
        around: ["por favor", "desculpa", "desculpe", "agora"])
}
