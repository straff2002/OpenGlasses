// Written from docs/plans/OV-phrase-sheets/fr.json by write-rows.py. Change the sheet, not this.

/// What a French speaker says for the everyday commands and the features (Plan OV).
enum FrenchPhrases {
    typealias PhraseSet = CommandPhrases.PhraseSet

    static let row = CommandPhrases.Row(
        questionLeadIns: [
            "comment", "tu sais comment", "sais tu comment", "est ce que tu sais comment",
            "savez vous comment", "de quelle façon", "qu'est ce qui se passe si",
            "qu'est ce qui se passe quand", "qu'est ce qui arrive si", "qu'est ce qui arrive quand",
            "que se passe t il si", "il se passe quoi si", "ça fait quoi si", "ça fait quoi quand",
            "à quoi ça sert", "que veut dire", "pourquoi est ce que", "pourquoi ça", "pourquoi tu as",
            "pourquoi as tu", "quelle est la meilleure façon de", "c'est quoi la meilleure façon de",
        ],
        wordsBefore: [
            "ok", "okay", "bon", "alors", "hé", "hey", "euh", "oui", "ouais", "allez", "maintenant",
            "s'il te plaît", "s'il vous plaît",
        ],
        wordsAfter: ["s'il te plaît", "s'il vous plaît", "maintenant", "merci"],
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
        ]).adding(CommandPhrases.lens(lens, articles: ["le", "la", "les", "l'"]))

    /// The lens's words. `CommandPhrases.lensRecipe` says which commands each is part of.
    private static let lens: [CommandPhrases.LensWord: [String]] = [
        .next: ["suivant", "suivante", "le suivant", "la suivante"],
        .nextPage: ["page suivante", "la page suivante", "prochaine page"],
        .nextLine: ["ligne suivante", "prochaine ligne", "avance"],
        .nextCard: ["carte suivante", "la carte suivante", "prochaine carte"],
        .done: [
            "terminé", "fait", "c'est fait", "c'est terminé", "fini", "étape suivante", "prochaine étape",
            "marque comme fait",
        ],
        .skip: [
            "passer", "passe", "passe ça", "passe cette étape", "passez cette étape", "saute cette étape",
            "sauter",
        ],
        .back: ["retour", "reviens", "revenez", "précédent", "précédente", "en arrière"],
        .previousPage: ["page précédente", "la page précédente"],
        .previousLine: ["ligne précédente"],
        .previousCard: ["carte précédente"],
        .previousStep: ["étape précédente"],
        .briefing: [
            "quoi de neuf", "qu'est-ce qu'il y a de neuf", "du nouveau", "il y a du nouveau",
            "quelque chose pour moi", "mets-moi au courant", "mettez-moi au courant",
            "qu'est-ce qui est prêt", "montre mon résumé",
        ],
        .close: ["fermer", "ferme", "fermez", "ferme ça", "fermez ça"],
        .hide: ["cache ça", "cachez ça", "enlève ça", "enlevez ça", "range ça"],
        .clear: ["effacer", "efface", "efface ça"],
        .closePage: ["ferme la page", "fermez la page", "fermer la page"],
        .exit: ["quitter", "annuler", "annule"],
        .showAnswerAgain: [
            "montre ça encore", "remontre-moi ça", "remontrez-moi ça", "montre-moi ça encore une fois",
            "montre-le encore", "réaffiche ça", "réaffiche la réponse", "montre la réponse",
            "montre-moi la réponse", "montrez-moi la réponse", "affiche la réponse",
            "affiche la dernière réponse", "montre la dernière réponse", "retour à la réponse",
            "reviens à la réponse", "affiche la conversation", "montre la conversation",
            "montrez-moi la conversation",
        ],
        .earlierAnswer: [
            "réponse précédente", "la réponse précédente", "montre la réponse précédente",
            "affiche la réponse précédente", "plus tôt", "celle d'avant",
        ],
        .latestAnswer: [
            "la plus récente", "plus récente", "réponse la plus récente", "la réponse la plus récente",
            "affiche la réponse la plus récente", "retour à la plus récente",
        ],
        .sayAgain: [
            "redis-le", "redis ça", "redites-le", "dis-le encore", "répète ça", "répétez ça",
        ],
        .openMenu: [
            "menu", "affiche le menu", "ouvre le menu", "ouvrir le menu", "ouvrez le menu",
            "montre le menu",
        ],
        .showToday: [
            "montre ma journée", "montre-moi ma journée", "affiche ma journée", "montrez-moi ma journée",
            "affiche aujourd'hui",
        ],
        .stop: ["arrête", "arrêtez", "stop", "arrêter"],
        .stopVideo: ["arrête la vidéo", "arrêtez la vidéo", "stop la vidéo"],
        .stopTeleprompter: [
            "arrête le téléprompteur", "arrêtez le téléprompteur", "ferme le téléprompteur",
            "arrête le prompteur", "ferme le prompteur",
        ],
        .dismiss: ["ignorer", "ignore", "ignore ça", "ignorez ça", "rejeter"],
        .later: [
            "plus tard", "pas maintenant", "rappelle-moi plus tard", "rappelez-moi plus tard",
        ],
        .notUseful: ["pas utile", "ce n'est pas utile", "c'est pas utile", "inutile"],
        .readMessage: [
            "lis-le", "lisez-le", "lis-le-moi", "lis le message", "lis-moi le message",
            "lisez-moi le message", "lis-le à voix haute",
        ],
        .sendOnPhone: [
            "envoie-le de mon téléphone", "envoie-le depuis mon téléphone",
            "envoyez-le depuis mon téléphone", "mets-le sur mon téléphone", "envoie-le sur mon téléphone",
        ],
        .pause: ["pause", "mets en pause", "mettre en pause", "attends", "attendez"],
        .resume: ["continue", "continuez", "reprends", "reprenez", "reprendre", "poursuis"],
        .restart: [
            "recommence", "recommencez", "recommencer", "depuis le début", "retour au début",
            "reprends au début",
        ],
        .faster: ["plus vite", "va plus vite", "accélère", "accélérez"],
        .slower: ["moins vite", "plus lentement", "ralentis", "ralentissez", "trop vite"],
        .zoomIn: ["zoom avant", "zoome", "agrandis", "agrandir", "plus près", "rapproche"],
        .zoomOut: ["zoom arrière", "dézoome", "réduis", "plus loin", "éloigne"],
        .wholePage: [
            "page entière", "la page entière", "toute la page", "affiche toute la page",
            "montre toute la page",
        ],
        .up: ["en haut", "monte", "vers le haut", "plus haut"],
        .down: ["en bas", "descends", "vers le bas", "plus bas"],
        .left: ["gauche", "à gauche", "vers la gauche"],
        .right: ["droite", "à droite", "vers la droite"],
        .topLeft: [
            "en haut à gauche", "haut gauche", "coin supérieur gauche", "le coin supérieur gauche",
        ],
        .topRight: [
            "en haut à droite", "haut droite", "coin supérieur droit", "le coin supérieur droit",
        ],
        .bottomLeft: [
            "en bas à gauche", "bas gauche", "coin inférieur gauche", "le coin inférieur gauche",
        ],
        .bottomRight: [
            "en bas à droite", "bas droite", "coin inférieur droit", "le coin inférieur droit",
        ],
        .nextDiagram: [
            "schéma suivant", "le schéma suivant", "figure suivante", "la figure suivante",
            "dessin suivant", "autre schéma", "l'autre schéma",
        ],
        .showPage: [
            "montre la page", "montre-moi la page", "affiche la page", "la page", "page",
            "affiche l'image", "image",
        ],
        .readPage: [
            "lire", "lis", "lis ça", "lis le texte", "affiche le texte", "montre le texte", "le texte",
            "texte",
        ],
        .closeUp: ["gros plan", "de près", "regarde de plus près", "voir de près"],
        .rightHalf: ["moitié droite", "la moitié droite", "affiche la moitié droite"],
        .leftHalf: ["moitié gauche", "la moitié gauche", "affiche la moitié gauche"],
        .goToBottom: [
            "tout en bas", "va tout en bas", "va en bas de la page", "bas de la page", "le bas de la page",
            "fin de la page",
        ],
        .rows: [
            "lignes", "les lignes", "affiche les lignes", "montre les lignes", "montre-moi les lignes",
            "lis le tableau",
        ],
        .showRow: [
            "montre la ligne …", "affiche la ligne …", "montre-moi la ligne …", "montre …", "affiche …",
            "montre-moi …",
        ],
        .zoomInto: [
            "zoome sur …", "zoomez sur …", "zoom sur …", "agrandis …", "agrandissez …", "zoome …",
            "plus près de …", "plus près du …",
        ],
        .diagramAt: [
            "le schéma …", "le dessin …", "la figure …", "le … schéma", "le … dessin", "la … figure",
            "celui …", "celle …", "… schéma", "… figure",
        ],
        .placeTable: ["tableau"],
        .placeDiagram: ["schéma", "dessin", "figure", "diagramme"],
        .placeTop: ["en haut", "haut"],
        .placeLeft: ["à gauche", "gauche", "côté gauche"],
        .placeMiddle: ["au milieu", "au centre", "milieu", "centre"],
        .placeRight: ["à droite", "droite", "côté droit"],
        .placeBottom: ["en bas", "bas"],
        .positionTop: ["du haut", "en haut"],
        .positionBottom: ["du bas", "en bas"],
        .positionLeft: ["de gauche", "à gauche"],
        .positionRight: ["de droite", "à droite"],
        .positionFirst: ["premier", "première"],
        .positionSecond: ["deuxième", "second", "seconde"],
        .positionThird: ["troisième"],
        .positionLast: ["dernier", "dernière"],
    ]

    private static let stop = PhraseSet(
        phrases: [
            "arrête", "arrêtez", "stop", "laisse faire", "laisse tomber", "laissez tomber", "annule",
            "annulez", "tais toi", "taisez vous", "chut",
        ],
        whole: ["silence", "oublie ça", "ferme la", "ça suffit"],
        questionOpenings: ["où"])

    private static let interrupt = PhraseSet(
        phrases: ["arrête", "arrêtez", "stop", "arrête arrête"])

    private static let goodbye = PhraseSet(
        phrases: [
            "au revoir", "bye", "ciao", "merci salut", "allez salut", "à la prochaine", "à bientôt",
            "à plus", "à tantôt", "c'est tout", "ce sera tout", "ça sera tout", "ça va être tout",
            "j'ai fini", "j'ai terminé", "termine la conversation", "fin de la conversation",
            "on se parle plus tard", "je dois y aller", "il faut que j'y aille", "faut que j'y aille",
            "je dois partir",
        ],
        whole: ["à plus tard", "bonne journée"],
        around: [
            "merci", "merci beaucoup", "merci bien", "mille fois", "pour ton aide", "pour votre aide",
            "pour l'aide", "pour tout", "pour moi", "pour maintenant", "pour l'instant", "pour le moment",
            "pour aujourd'hui", "maintenant", "là", "alors", "et", "ok", "okay", "d'accord",
            "s'il te plaît", "s'il vous plaît", "bye", "ciao", "salut", "au revoir", "à bientôt", "à plus",
            "à plus tard", "à tantôt", "à demain", "à la prochaine", "bonne journée", "bonne soirée",
            "bonne nuit", "bonne fin de journée", "bonne fin de semaine", "bon week end",
        ],
        thanks: ["merci", "merci beaucoup", "merci bien"],
        ambiguous: [
            "je dois y aller", "il faut que j'y aille", "faut que j'y aille", "je dois partir",
        ],
        questionWords: [
            "comment", "où", "quand", "quoi", "pourquoi", "qui", "quel", "quelle", "quels", "quelles",
            "lequel", "laquelle", "combien", "est ce que", "qu'est", "si",
        ])

    private static let photo = PhraseSet(
        phrases: [
            "prends une photo", "prend une photo", "prenez une photo", "prendre une photo",
            "prends la photo", "prends une autre photo", "prends ça en photo", "prendre ça en photo",
            "fais une photo", "faire une photo", "photographie ça",
        ])

    private static let photoLandscape = PhraseSet(
        phrases: [
            "en paysage", "en mode paysage", "en format paysage", "photo paysage", "à l'horizontale",
            "photo horizontale",
        ])

    private static let photoSave = PhraseSet(
        phrases: [
            "enregistre la", "enregistre le", "enregistre", "enregistre la photo",
            "enregistre cette photo", "enregistrez la", "enregistrez la photo", "enregistrer",
            "l'enregistrer", "sauvegarde la", "sauvegarde", "sauvegarde la photo", "sauvegarder",
            "la sauvegarder", "garde la",
        ],
        around: [
            "et", "et puis", "puis", "ensuite", "juste", "simplement", "seulement", "avec mes lunettes",
            "avec les lunettes", "en utilisant mes lunettes", "de ça", "localement", "en local",
            "sur mon téléphone", "sur le téléphone", "sur mon cellulaire", "sur mon iphone",
            "dans mes photos", "dans photos", "dans la galerie", "dans ma galerie", "dans la pellicule",
            "dans ma pellicule", "pour moi", "tu peux", "peux tu",
        ])

    private static let newTopic = PhraseSet(
        phrases: [
            "nouveau sujet", "change de sujet", "changeons de sujet", "on change de sujet",
            "nouvelle conversation", "nouvelle discussion", "on recommence", "recommence à zéro",
            "on recommence à zéro", "on repart à zéro", "repartons de zéro", "efface la conversation",
            "efface notre conversation", "oublie cette conversation", "oublie la conversation",
            "réinitialise la conversation",
        ],
        around: [
            "un", "une", "s'il te plaît", "s'il vous plaît", "maintenant", "ok", "okay", "d'accord", "bon",
            "allez", "merci", "on", "peut", "commence", "commençons", "commencer", "démarre", "je veux",
            "je voudrais", "peux tu",
        ])

    private static let narrationStopNarrating = PhraseSet(
        phrases: [
            "arrête de décrire", "arrêtez de décrire", "arrêter de décrire", "arrête de me décrire",
            "arrête de raconter ce que tu vois", "arrête de parler de ce que tu vois",
            "arrête la narration", "arrêter la narration", "arrête la description",
        ])

    private static let narrationStop = PhraseSet(
        phrases: [
            "arrête de regarder", "arrêtez de regarder", "arrêter de regarder", "arrête de surveiller",
            "arrête d'observer", "désactive la narration", "désactive la surveillance",
        ])

    private static let narrationStartNarrating = PhraseSet(
        phrases: [
            "commence à décrire", "commencez à décrire", "commencer à décrire", "décris ce que tu vois",
            "décris moi ce que tu vois", "décrivez ce que vous voyez", "décris au fur et à mesure",
            "dis moi au fur et à mesure ce que tu vois", "raconte moi ce que tu vois",
            "commence la narration", "démarre la narration",
        ])

    private static let narrationStart = PhraseSet(
        phrases: [
            "commence à regarder", "commence à surveiller", "surveille la scène", "observe la scène",
            "surveille ce que je vois", "observe ce que je vois", "garde l'œil ouvert",
            "continue de regarder", "continue à regarder", "active la narration de la scène",
        ])

    private static let cameraQuestion = PhraseSet(
        phrases: [
            "regarde ça", "regardez ça", "regarde ceci", "jette un œil", "jette un coup d'œil",
            "qu'est ce que tu vois", "qu'est ce que vous voyez", "que vois tu", "que voyez vous",
            "tu vois quoi", "dis moi ce que tu vois", "qu'est ce que je regarde", "qu'est ce que c'est",
            "c'est quoi ça", "c'est quoi ce", "c'est quoi cette", "décris ça", "décris moi ça",
            "devant moi", "en face de moi", "autour de moi", "lis ça", "lis moi ça", "lis ceci",
            "lis ce qui est écrit", "lis le panneau", "lis la pancarte", "lis l'affiche", "lis le menu",
            "lis l'étiquette", "lis le texte", "qu'est ce qui est écrit", "qu'est ce qu'il y a d'écrit",
            "c'est écrit quoi", "qu'est ce que ça dit", "ça dit quoi", "identifie ça", "identifie ce",
            "tu reconnais ça", "tu reconnais ce", "quelle sorte de", "quel genre de", "quel type de",
            "quelle marque", "quel modèle", "quelle plante", "quelle fleur", "quel oiseau", "quel animal",
            "quel insecte", "quel tableau", "quelle œuvre", "qui a peint", "qui a fait ça", "où suis je",
            "où est ce que je suis", "je suis où", "on est où", "quel bâtiment", "quel édifice",
            "quelle rue", "quel magasin", "dans quelle direction", "à quelle distance",
            "comment me rendre", "comment je me rends", "quel plat", "combien de calories",
            "quels ingrédients", "quels sont les ingrédients", "combien coûte", "combien ça coûte",
            "ça coûte combien", "quel est le prix", "c'est quoi le prix", "scanne ça", "scanne ce",
            "scanne le code", "numérise ça", "traduis ça", "traduis moi ça", "traduis ce",
            "traduis le panneau", "traduis la pancarte", "traduis le menu", "quelle langue",
            "quelle couleur", "peux tu voir", "est ce que tu vois", "vois tu ça", "vois tu ce",
            "tu vois ça",
        ])

    private static let cameraPointing = PhraseSet(
        phrases: [
            "ceci est", "voici", "ça c'est", "celui ci", "celle ci", "ceux ci", "celles ci", "celui là",
            "celle là", "ce truc", "cette affaire là", "là bas", "juste ici", "juste là",
        ])

    private static let cameraShort = PhraseSet(
        phrases: [
            "ceci", "c'est quoi", "lire", "scanne", "regarde", "regardez", "lis", "décris",
        ],
        whole: ["ça", "et ça"],
        longestUtterance: 3)

    private static let captionsStart = PhraseSet(
        phrases: [
            "active les sous titres", "activez les sous titres", "activer les sous titres",
            "mets les sous titres", "mettez les sous titres", "mettre les sous titres",
            "mets des sous titres", "mets moi les sous titres", "allume les sous titres",
            "ouvre les sous titres", "démarre les sous titres", "démarrez les sous titres",
            "lance les sous titres", "lancez les sous titres", "commence les sous titres",
            "affiche les sous titres", "affichez les sous titres", "afficher les sous titres",
            "montre les sous titres", "montre moi les sous titres", "active le sous titrage",
            "activer le sous titrage", "active les sous titres en direct",
            "activer les sous titres en direct", "affiche les sous titres en direct",
        ])

    private static let captionsStop = PhraseSet(
        phrases: [
            "désactive les sous titres", "désactivez les sous titres", "désactiver les sous titres",
            "enlève les sous titres", "enlevez les sous titres", "enlever les sous titres",
            "retire les sous titres", "arrête les sous titres", "arrêtez les sous titres",
            "arrêter les sous titres", "coupe les sous titres", "coupez les sous titres",
            "ferme les sous titres", "éteins les sous titres", "cache les sous titres",
            "cachez les sous titres", "masque les sous titres", "masquer les sous titres",
            "désactive le sous titrage", "désactiver le sous titrage", "arrête le sous titrage",
            "désactive les sous titres en direct", "désactiver les sous titres en direct",
            "arrête les sous titres en direct",
        ])

    private static let hintsStart = PhraseSet(
        phrases: [
            "active les indices", "activez les indices", "activer les indices", "démarre les indices",
            "démarrez les indices", "démarrer les indices", "lance les indices", "lancez les indices",
            "commence les indices", "mets les indices", "mettez les indices",
            "active les indices en direct", "activez les indices en direct",
            "activer les indices en direct", "démarre les indices en direct",
            "démarrez les indices en direct", "démarrer les indices en direct",
            "lance les indices en direct", "lancez les indices en direct",
            "commence les indices en direct", "mets les indices en direct", "mettez les indices en direct",
            "donne-moi des indices dans cette réunion", "donnez-moi des indices dans cette réunion",
            "donne-moi des indices pendant la réunion", "donnez-moi des indices pendant la réunion",
        ])

    private static let hintsStop = PhraseSet(
        phrases: [
            "désactive les indices", "désactivez les indices", "désactiver les indices",
            "arrête les indices", "arrêtez les indices", "arrêter les indices", "coupe les indices",
            "coupez les indices", "enlève les indices", "enlevez les indices",
            "désactive les indices en direct", "désactivez les indices en direct",
            "désactiver les indices en direct", "arrête les indices en direct",
            "arrêtez les indices en direct", "arrêter les indices en direct",
            "coupe les indices en direct", "coupez les indices en direct", "enlève les indices en direct",
            "enlevez les indices en direct", "arrête de me donner des indices",
            "arrêtez de me donner des indices",
        ])

    private static let hintsShow = PhraseSet(
        phrases: [
            "montre l'indice", "montrez l'indice", "montre-moi l'indice", "montrez-moi l'indice",
            "affiche l'indice", "affichez l'indice", "affiche l'indice encore",
            "montre-moi encore l'indice", "montre les indices", "montrez les indices",
            "montre-moi les indices", "montrez-moi les indices", "affiche les indices",
            "affichez les indices", "affiche les indices encore", "montre-moi encore les indices",
            "remontre l'indice", "remontre-moi l'indice", "ramène les indices",
        ])

    private static let hintsAbout = PhraseSet(
        phrases: [
            "donne-moi des indices sur …", "donnez-moi des indices sur …", "donne-moi des indices sur l'…",
            "donnez-moi des indices sur l'…", "donne-moi un indice sur …", "donnez-moi un indice sur …",
            "donne-moi un indice sur l'…", "donnez-moi un indice sur l'…", "surveille le mot …",
            "surveillez le mot …",
        ],
        articles: ["le", "la", "les"])

    private static let talkThroughStart = PhraseSet(
        phrases: [
            "guide-moi", "guidez-moi", "guide-moi étape par étape", "guidez-moi étape par étape",
            "guide-moi pas à pas", "guidez-moi pas à pas", "guide-moi là-dedans",
            "guide-moi dans la procédure", "guidez-moi dans la procédure", "guide-moi dans le travail",
            "accompagne-moi étape par étape", "accompagnez-moi étape par étape",
            "démarre l'accompagnement vocal", "active l'accompagnement vocal",
            "activez l'accompagnement vocal",
        ])

    private static let talkThroughStop = PhraseSet(
        phrases: [
            "arrête de me guider", "arrêtez de me guider", "ne me guide plus", "ne me guidez plus",
            "arrête l'accompagnement", "arrêtez l'accompagnement", "arrête l'accompagnement vocal",
            "arrêtez l'accompagnement vocal", "désactive l'accompagnement vocal",
            "désactivez l'accompagnement vocal",
        ])

    private static let talkThroughJustGo = PhraseSet(
        phrases: [
            "avance sans demander", "avancez sans demander", "avancer sans demander",
            "avance sans me demander", "avancez sans me demander", "continue sans demander",
            "continuez sans demander", "continue sans me demander", "continuez sans me demander",
            "ne me demande pas à chaque fois", "ne me demandez pas à chaque fois",
        ])

    private static let liveStart = PhraseSet(
        phrases: [
            "démarre une conversation en direct", "démarrez une conversation en direct",
            "démarrer une conversation en direct", "démarre la conversation en direct",
            "commence une conversation en direct", "commencez une conversation en direct",
            "lance une conversation en direct", "lancez une conversation en direct",
            "démarre une session en direct", "démarrez une session en direct",
            "lance une session en direct", "lancez une session en direct",
        ])

    private static let liveStartMode = PhraseSet(
        phrases: [
            "démarre …", "démarrez …", "lance …", "lancez …", "démarre le mode …", "démarrez le mode …",
            "lance le mode …", "lancez le mode …",
        ],
        articles: ["le", "la", "un", "une"])

    private static let stepNext = PhraseSet(
        phrases: [
            "suivant", "suivante", "le suivant", "la suivante", "étape suivante", "l'étape suivante",
            "prochaine étape", "la prochaine étape", "continue", "continuez", "continuer", "on continue",
            "poursuis", "poursuivez",
        ])

    private static let stepRepeat = PhraseSet(
        phrases: [
            "répète", "répétez", "répéter", "répète l'étape", "répétez l'étape", "répéter l'étape",
            "encore", "encore une fois", "relis l'étape", "relisez l'étape", "relis-le", "relisez-le",
            "redis-le", "redis ça", "redites-le", "dis-le encore", "répète ça", "répétez ça",
            "c'était quoi",
        ])

    private static let whatWasThat = PhraseSet(
        phrases: [
            "c'était quoi", "c'était quoi ça", "qu'est-ce que c'était", "qu'est-ce que tu as dit",
            "qu'est-ce que vous avez dit", "tu as dit quoi", "qu'est-ce que tu as fait",
            "qu'est-ce que vous avez fait", "tu as fait quoi", "qu'est-ce qui s'est passé", "dis-le",
            "dites-le", "redis-le", "redis ça", "redites-le", "dis-le encore", "répète ça", "répétez ça",
        ])

    private static let replyNod = PhraseSet(
        phrases: [
            "oui", "ouais", "mhm", "hmm", "mm", "ok", "okay", "d'accord", "bien", "très bien", "je vois",
            "compris", "j'ai compris", "je comprends", "bien sûr", "exactement", "exact", "c'est ça",
            "parfait", "super", "génial", "intéressant", "ça marche", "entendu", "en effet",
        ],
        around: ["ah", "oh", "euh", "bon", "ben"])

    private static let replyWait = PhraseSet(
        phrases: [
            "attends", "attendez", "attends un peu", "attendez un peu", "attends une seconde",
            "attendez une seconde", "attends une minute", "attendez une minute", "attends un instant",
            "attendez un instant", "attends un moment", "attendez un moment", "un instant", "un moment",
            "une seconde", "une minute", "deux secondes", "deux minutes", "donne-moi une seconde",
            "donne-moi une minute", "donnez-moi une seconde", "donnez-moi une minute", "pause",
        ],
        around: [
            "non", "pardon", "désolé", "désolée", "euh", "oh", "ah", "s'il te plaît", "s'il vous plaît",
            "juste", "hé",
        ])

    private static let replyGoOn = PhraseSet(
        phrases: [
            "continue", "continuez", "vas-y", "allez-y", "poursuis", "poursuivez", "tu peux continuer",
            "vous pouvez continuer", "reprends", "reprenez", "je t'écoute", "je vous écoute",
            "je suis de retour", "je suis là", "la suite",
        ],
        around: [
            "s'il te plaît", "s'il vous plaît", "pardon", "maintenant", "désolé", "désolée",
        ])
}
