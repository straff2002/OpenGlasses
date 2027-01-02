// Written from docs/plans/OV-phrase-sheets/pl.json by write-rows.py. Change the sheet, not this.

/// What a Polish speaker says for the everyday commands and the features (Plan OV).
enum PolishPhrases {
    typealias PhraseSet = CommandPhrases.PhraseSet

    static let row = CommandPhrases.Row(
        questionLeadIns: [
            "jak mam", "jak mogę", "jak można", "jak możemy", "jak możesz", "jak się", "jak zrobić",
            "jak to", "jak robić", "jak zrobię", "jak zakończyć", "jak skończyć", "jak powiedzieć",
            "jak mówić", "jak powiem", "jak ty", "jak działa", "jak najlepiej", "jak poprawnie", "jak byś",
            "jak będzie", "w jaki sposób", "co się stanie jeśli", "co się stanie jak", "co się stanie gdy",
            "co się stanie kiedy", "co będzie jeśli", "co będzie jak", "co jeśli", "co znaczy",
            "co to znaczy", "co oznacza", "co robi", "kiedy mówię", "kiedy powiem", "jeśli powiem",
            "gdy powiem", "dlaczego", "czemu", "po co", "do czego służy", "czy można", "czy da się",
            "da się", "wiesz jak", "czy wiesz jak", "nie wiesz jak",
        ],
        wordsBefore: [
            "tak", "ok", "okej", "dobra", "dobrze", "no", "no to", "to", "a", "i", "hej", "ej", "słuchaj",
            "więc", "teraz", "już", "proszę", "możesz", "czy możesz", "mógłbyś", "mogłabyś", "czy mógłbyś",
            "czy mogłabyś",
        ],
        wordsAfter: ["proszę", "teraz", "już", "od razu", "natychmiast", "dzięki", "dziękuję"],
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
        .next: [
            "dalej", "następny", "następna", "następne", "kolejny", "kolejna", "kolejne",
        ],
        .nextPage: [
            "następna strona", "następną stronę", "na następną stronę", "kolejna strona", "kolejną stronę",
            "przewróć stronę",
        ],
        .nextLine: [
            "następna linijka", "następny wers", "następny wiersz", "następna linia", "kolejna linijka",
            "do przodu",
        ],
        .nextCard: ["następna karta", "następną kartę", "kolejna karta", "kolejną kartę"],
        .done: [
            "gotowe", "zrobione", "zrobiłem", "zrobiłam", "zrobiłem to", "zrobiłam to", "skończone",
            "skończyłem", "skończyłam", "wykonane", "następny krok", "kolejny krok", "oznacz jako gotowe",
            "oznacz jako zrobione",
        ],
        .skip: [
            "pomiń", "pomiń to", "pomiń ten krok", "pomiń krok", "pominąć", "przeskocz", "przeskocz to",
            "przeskocz ten krok",
        ],
        .back: [
            "wróć", "wstecz", "cofnij", "cofnij się", "z powrotem", "do tyłu", "poprzedni", "poprzednia",
            "poprzednie",
        ],
        .previousPage: [
            "poprzednia strona", "poprzednią stronę", "na poprzednią stronę", "stronę wcześniej",
            "wróć do poprzedniej strony",
        ],
        .previousLine: [
            "poprzednia linijka", "poprzedni wers", "poprzedni wiersz", "poprzednia linia",
            "linijkę wcześniej",
        ],
        .previousCard: ["poprzednia karta", "poprzednią kartę"],
        .previousStep: [
            "poprzedni krok", "krok wstecz", "krok do tyłu", "cofnij krok", "wróć do poprzedniego kroku",
        ],
        .briefing: [
            "co nowego", "jest coś nowego", "czy jest coś nowego", "coś nowego", "masz coś dla mnie",
            "masz dla mnie coś", "masz coś nowego", "co mnie ominęło", "co przegapiłem", "co przegapiłam",
            "co jest gotowe", "przegląd dnia", "pokaż przegląd dnia",
        ],
        .close: ["zamknij", "zamknij to", "zamknąć"],
        .hide: ["ukryj to", "ukryj", "schowaj to", "schowaj", "zabierz to"],
        .clear: ["wymaż", "wyczyść", "wymaż to", "wyczyść to", "wyczyść ekran"],
        .closePage: ["zamknij stronę", "zamknąć stronę"],
        .exit: ["wyjdź", "wyjście", "wyjść", "zakończ", "anuluj", "anulować"],
        .showAnswerAgain: [
            "pokaż to jeszcze raz", "pokaż jeszcze raz", "pokaż mi to jeszcze raz", "jeszcze raz to pokaż",
            "pokaż to ponownie", "pokaż ponownie", "pokaż to znowu", "pokaż odpowiedź",
            "pokaż mi odpowiedź", "wyświetl odpowiedź", "pokaż odpowiedź jeszcze raz",
            "pokaż jeszcze raz odpowiedź", "pokaż ostatnią odpowiedź", "pokaż mi ostatnią odpowiedź",
            "wróć do odpowiedzi", "przywróć odpowiedź", "pokaż rozmowę", "pokaż mi rozmowę",
        ],
        .earlierAnswer: [
            "poprzednia odpowiedź", "poprzednią odpowiedź", "pokaż poprzednią odpowiedź",
            "pokaż mi poprzednią odpowiedź", "wcześniejsza odpowiedź", "wcześniejszą odpowiedź",
            "pokaż wcześniejszą odpowiedź", "wróć do poprzedniej odpowiedzi", "wcześniej",
        ],
        .latestAnswer: [
            "najnowsza odpowiedź", "najnowszą odpowiedź", "pokaż najnowszą odpowiedź", "najnowsza",
            "wróć do najnowszej", "wróć do najnowszej odpowiedzi", "ostatnia odpowiedź",
        ],
        .sayAgain: [
            "powtórz", "powtórz to", "powtórzyć", "powiedz to jeszcze raz", "powiedz jeszcze raz",
            "możesz to powtórzyć",
        ],
        .openMenu: [
            "menu", "pokaż menu", "pokaż mi menu", "otwórz menu", "otworzyć menu", "wyświetl menu",
        ],
        .showToday: [
            "pokaż mój dzień", "pokaż mi mój dzień", "wyświetl mój dzień", "mój dzień",
            "pokaż dzisiejszy dzień", "pokaż plan dnia",
        ],
        .stop: ["zatrzymaj", "zatrzymać", "przestań", "wystarczy", "dość", "koniec"],
        .stopVideo: [
            "zatrzymaj wideo", "zatrzymaj film", "zatrzymaj filmik", "zatrzymać wideo", "wyłącz wideo",
            "wyłącz film", "wyłącz filmik",
        ],
        .stopTeleprompter: [
            "zatrzymaj teleprompter", "wyłącz teleprompter", "zamknij teleprompter",
            "zakończ teleprompter", "zatrzymać teleprompter", "wyłączyć teleprompter",
        ],
        .dismiss: ["odrzuć", "odrzuć to", "odrzucić", "nie trzeba", "niepotrzebne"],
        .later: [
            "później", "nie teraz", "potem", "może później", "przypomnij później", "przypomnij mi później",
            "przypomnij mi o tym później", "przypomnij mi potem",
        ],
        .notUseful: [
            "nieprzydatne", "to nie jest przydatne", "nie jest przydatne", "nie przyda się",
            "nie przyda mi się", "to mi się nie przyda", "bezużyteczne", "to nie pomogło", "nie pomogło",
        ],
        .readMessage: [
            "przeczytaj", "przeczytaj to", "przeczytaj mi to", "przeczytaj na głos",
            "przeczytaj to na głos", "przeczytaj wiadomość", "przeczytaj mi wiadomość",
            "przeczytaj tę wiadomość", "przeczytaj mi tę wiadomość", "przeczytać wiadomość",
        ],
        .sendOnPhone: [
            "wyślij z telefonu", "wyślij to z telefonu", "wyślij z mojego telefonu",
            "wyślij to z mojego telefonu", "wyślę z telefonu", "wyślę to z telefonu", "daj to na telefon",
            "daj mi to na telefon", "przenieś to na telefon",
        ],
        .pause: [
            "pauza", "wstrzymaj", "zapauzuj", "wstrzymać", "czekaj", "poczekaj", "zaczekaj",
            "poczekaj chwilę", "zaczekaj chwilę", "zatrzymaj na chwilę", "wstrzymaj teleprompter",
        ],
        .resume: [
            "wznów", "wznowić", "kontynuuj", "kontynuować", "czytaj dalej", "jedź dalej", "leć dalej",
        ],
        .restart: [
            "od początku", "od nowa", "jeszcze raz od początku", "zacznij od początku", "zacznij od nowa",
            "zacząć od początku", "wróć na początek", "wróć do początku", "na początek",
        ],
        .faster: ["szybciej", "trochę szybciej", "przyspiesz", "przyśpiesz", "przyspieszyć"],
        .slower: [
            "wolniej", "trochę wolniej", "zwolnij", "zwolnić", "za szybko", "zbyt szybko",
        ],
        .zoomIn: [
            "przybliż", "przybliżyć", "przybliż to", "powiększ", "powiększyć", "powiększ to", "bliżej",
        ],
        .zoomOut: [
            "oddal", "oddalić", "oddal to", "pomniejsz", "pomniejszyć", "pomniejsz to", "zmniejsz",
        ],
        .wholePage: [
            "cała strona", "całą stronę", "pokaż całą stronę", "pokaż mi całą stronę",
            "wyświetl całą stronę",
        ],
        .up: [
            "w górę", "do góry", "wyżej", "przesuń w górę", "przesuń do góry", "przewiń w górę",
            "przewiń do góry",
        ],
        .down: [
            "w dół", "na dół", "niżej", "przesuń w dół", "przesuń na dół", "przewiń w dół",
        ],
        .left: ["w lewo", "na lewo", "lewo", "przesuń w lewo", "bardziej w lewo"],
        .right: ["w prawo", "na prawo", "prawo", "przesuń w prawo", "bardziej w prawo"],
        .topLeft: [
            "lewy górny róg", "górny lewy róg", "w lewym górnym rogu", "u góry po lewej",
            "po lewej u góry", "na górze po lewej", "po lewej na górze",
        ],
        .topRight: [
            "prawy górny róg", "górny prawy róg", "w prawym górnym rogu", "u góry po prawej",
            "po prawej u góry", "na górze po prawej", "po prawej na górze",
        ],
        .bottomLeft: [
            "lewy dolny róg", "dolny lewy róg", "w lewym dolnym rogu", "na dole po lewej",
            "po lewej na dole", "u dołu po lewej",
        ],
        .bottomRight: [
            "prawy dolny róg", "dolny prawy róg", "w prawym dolnym rogu", "na dole po prawej",
            "po prawej na dole", "u dołu po prawej",
        ],
        .nextDiagram: [
            "następny schemat", "kolejny schemat", "inny schemat", "następny rysunek", "kolejny rysunek",
            "następny diagram", "kolejny diagram", "następny obrazek",
        ],
        .showPage: [
            "pokaż stronę", "pokaż mi stronę", "wyświetl stronę", "strona", "stronę", "pokaż obraz",
            "pokaż obrazek", "obraz", "obrazek",
        ],
        .readPage: [
            "czytaj", "przeczytaj", "przeczytać", "przeczytaj to", "przeczytaj mi to", "przeczytaj tekst",
            "przeczytaj stronę", "pokaż tekst", "wyświetl tekst", "tekst",
        ],
        .closeUp: [
            "zbliżenie", "pokaż zbliżenie", "z bliska", "pokaż z bliska", "pokaż to z bliska",
            "przyjrzyj się", "przyjrzyj się bliżej", "przyjrzyj się temu",
        ],
        .rightHalf: [
            "prawa połowa", "prawą połowę", "pokaż prawą połowę", "pokaż mi prawą połowę", "prawa połówka",
        ],
        .leftHalf: [
            "lewa połowa", "lewą połowę", "pokaż lewą połowę", "pokaż mi lewą połowę", "lewa połówka",
        ],
        .goToBottom: [
            "na sam dół", "idź na sam dół", "przewiń na sam dół", "na koniec strony",
            "przejdź na koniec strony", "koniec strony", "na dół strony", "dół strony",
        ],
        .rows: [
            "wiersze", "pokaż wiersze", "pokaż mi wiersze", "wyświetl wiersze", "przeczytaj tabelę",
            "pokaż tabelę", "wiersz po wierszu",
        ],
        .showRow: [
            "pokaż wiersz …", "pokaż mi wiersz …", "wyświetl wiersz …", "pokaż …", "pokaż mi …",
            "wyświetl …",
        ],
        .zoomInto: [
            "przybliż …", "powiększ …", "przybliż mi …", "powiększ mi …", "zrób zbliżenie na …",
            "zbliżenie na …",
        ],
        .diagramAt: [
            "… schemat", "… rysunek", "… diagram", "… wykres", "… obrazek", "… ilustracja", "ten …",
            "ta …",
        ],
        .placeTable: ["tabelę", "tabelkę", "tabela"],
        .placeDiagram: ["schemat", "rysunek", "diagram", "wykres", "obrazek", "ilustrację"],
        .placeTop: ["górę", "górną część", "górną część strony", "na górze", "u góry"],
        .placeLeft: ["lewą stronę", "lewą część", "po lewej", "z lewej"],
        .placeMiddle: ["środek", "środkową część", "na środku", "pośrodku", "w środku"],
        .placeRight: ["prawą stronę", "prawą część", "po prawej", "z prawej"],
        .placeBottom: ["dół", "dolną część", "dolną część strony", "na dole", "u dołu"],
        .positionTop: ["górny", "górna", "na górze", "u góry"],
        .positionBottom: ["dolny", "dolna", "na dole", "u dołu"],
        .positionLeft: ["lewy", "lewa", "po lewej", "z lewej", "po lewej stronie"],
        .positionRight: ["prawy", "prawa", "po prawej", "z prawej", "po prawej stronie"],
        .positionFirst: ["pierwszy", "pierwsza"],
        .positionSecond: ["drugi", "druga"],
        .positionThird: ["trzeci", "trzecia"],
        .positionLast: ["ostatni", "ostatnia"],
    ]

    private static let stop = PhraseSet(
        phrases: [
            "stop", "bądź cicho", "zamilcz", "ucisz się", "zamknij się", "zatrzymaj się", "przestań mówić",
            "przestań gadać", "przestań czytać", "skończ mówić", "skończ gadać", "skończ czytać",
            "przestań już mówić", "przestań już gadać", "przestań już czytać", "przestań to czytać",
        ],
        whole: [
            "przestań", "przestań już", "już przestań", "przestań proszę", "proszę przestań",
            "dobra przestań", "no przestań", "wystarczy", "już wystarczy", "wystarczy już", "to wystarczy",
            "to już wystarczy", "tyle wystarczy", "dobra wystarczy", "ok wystarczy", "okej wystarczy",
            "wystarczy dzięki", "wystarczy dziękuję", "dziękuję wystarczy", "dzięki wystarczy", "starczy",
            "już starczy", "starczy już", "dobra starczy", "dość", "już dość", "dość już", "dosyć",
            "już dosyć", "dosyć już", "cicho", "cicho już", "cicho proszę", "cicho bądź", "cisza",
            "cisza proszę", "proszę o ciszę", "milcz", "nie mów", "nie mów już", "już nie mów",
            "nic nie mów", "nie gadaj", "nie gadaj już", "nie czytaj", "nie czytaj już", "już nie czytaj",
            "skończ", "skończ już", "przerwij", "przerwij to", "zatrzymaj", "zatrzymaj to", "stój",
            "koniec", "daj spokój", "anuluj", "anuluj to", "anulować", "zapomnij", "nieważne",
            "to nieważne", "już nieważne", "a nieważne", "mniejsza z tym", "mniejsza o to", "nic",
            "już nic", "nic już", "a nic", "nie nic", "to nic",
        ])

    private static let interrupt = PhraseSet(
        phrases: ["stop", "stop stop"],
        whole: [
            "przestań", "przestań już", "przestań mówić", "wystarczy", "już wystarczy", "dość", "dosyć",
            "cicho", "bądź cicho", "cisza", "zamilcz", "zatrzymaj", "dobra wystarczy", "starczy",
            "już dość", "skończ", "zamknij się",
        ])

    private static let goodbye = PhraseSet(
        phrases: [
            "do widzenia", "do zobaczenia", "do zobaczenia jutro", "do usłyszenia", "do następnego razu",
            "żegnaj", "żegnam", "żegnam się", "pa pa", "trzymaj się", "to już wszystko",
            "to będzie wszystko", "to by było na tyle", "to byłoby na tyle", "to tyle", "to tyle na dziś",
            "to tyle na dzisiaj", "na dziś to wszystko", "na dzisiaj to wszystko", "na dziś kończę",
            "na dzisiaj kończę", "na dziś skończyłem", "na dziś skończyłam", "kończę na dziś",
            "kończę na dzisiaj", "kończymy na dziś", "kończymy na dzisiaj", "zakończ rozmowę",
            "zakończyć rozmowę", "zakończmy rozmowę", "koniec rozmowy", "zakończ czat", "muszę iść",
            "muszę już iść", "muszę lecieć", "muszę już lecieć", "muszę kończyć", "muszę już kończyć",
            "muszę uciekać", "muszę spadać", "pogadamy później", "porozmawiamy później",
            "odezwę się później",
        ],
        whole: [
            "na razie", "to na razie", "no to na razie", "dobra na razie", "ok na razie", "okej na razie",
            "dzięki na razie", "nara", "no to nara", "pa", "to pa", "no to pa", "dobra pa", "papa",
            "to cześć", "no to cześć", "dobra cześć", "to hej", "no to hej", "bywaj", "do jutra",
            "to do jutra", "no to do jutra", "do następnego", "dobranoc", "dobrej nocy", "miłego dnia",
            "miłego wieczoru", "dziękuję miłego dnia", "dzięki miłego dnia", "to wszystko",
            "dobra to wszystko", "ok to wszystko", "okej to wszystko", "to wszystko dzięki",
            "to wszystko dziękuję", "dziękuję to wszystko", "dzięki to wszystko", "to wszystko na dziś",
            "to wszystko na dzisiaj", "to wszystko na razie", "to wszystko na teraz", "chyba to wszystko",
            "to chyba wszystko", "to by było wszystko", "kończę", "kończymy", "to kończymy",
            "dobra kończymy", "spadam", "to spadam", "uciekam", "dobra lecę", "to lecę", "no to lecę",
            "nic więcej", "nic więcej dziękuję", "nic więcej dzięki", "już nic więcej nie potrzebuję",
            "nic więcej nie potrzebuję",
        ],
        around: [
            "dziękuję", "dzięki", "dzięki wielkie", "wielkie dzięki", "ci", "bardzo", "serdecznie",
            "ślicznie", "pięknie", "proszę", "za pomoc", "za wszystko", "bardzo mi pomogłeś",
            "bardzo mi pomogłaś", "a", "i", "no", "to", "ok", "okej", "już", "teraz", "na dziś",
            "na dzisiaj", "na razie", "na teraz", "ode mnie", "pa", "pa pa", "cześć", "hej", "do widzenia",
            "do zobaczenia", "do jutra", "do usłyszenia", "do następnego", "do następnego razu",
            "trzymaj się", "miłego dnia", "miłego wieczoru", "miłego weekendu", "dobrego dnia",
            "wszystkiego dobrego", "dobranoc", "dobrej nocy",
        ],
        thanks: [
            "dziękuję", "dzięki", "dziękuję ci", "dziękuję bardzo", "bardzo dziękuję",
            "bardzo ci dziękuję", "dziękuję serdecznie", "dzięki bardzo", "wielkie dzięki",
            "dzięki wielkie", "dzięki ci",
        ],
        ambiguous: [
            "do widzenia", "do zobaczenia", "do zobaczenia jutro", "do usłyszenia", "trzymaj się",
            "to już wszystko", "to będzie wszystko", "to tyle", "muszę iść", "muszę już iść",
            "muszę lecieć", "muszę już lecieć", "muszę kończyć", "muszę już kończyć", "muszę uciekać",
            "muszę spadać", "pogadamy później", "porozmawiamy później", "odezwę się później",
        ],
        questionWords: [
            "jak", "gdzie", "dokąd", "którędy", "skąd", "kiedy", "co", "czego", "czemu", "czym",
            "dlaczego", "po co", "kto", "komu", "kogo", "ile", "czy", "który", "która", "które", "którą",
            "której", "którego", "którym", "o której", "jaki", "jaka", "jakie", "jaką", "jakiej",
            "jakiego", "jakim", "daleko", "że", "żeby", "zanim", "jeśli", "napisz", "odpisz", "wyślij",
            "powiedz", "przekaż", "przetłumacz", "zanotuj",
        ])

    private static let photo = PhraseSet(
        phrases: [
            "zrób zdjęcie", "zrób mi zdjęcie", "zrób nam zdjęcie", "zrób temu zdjęcie", "zrób tu zdjęcie",
            "zrób teraz zdjęcie", "zrób szybko zdjęcie", "zrób jeszcze jedno zdjęcie",
            "zrób kolejne zdjęcie", "zrób fotkę", "zrób mi fotkę", "zrób nam fotkę", "zrób foto",
            "zrób fotografię", "zróbmy zdjęcie", "zróbmy sobie zdjęcie", "pstryknij zdjęcie",
            "pstryknij fotkę", "pstryknij mi fotkę", "cyknij zdjęcie", "cyknij fotkę", "cyknij mi fotkę",
            "strzel zdjęcie", "strzel fotkę", "sfotografuj", "proszę zrobić zdjęcie",
            "możesz zrobić zdjęcie", "możesz mi zrobić zdjęcie", "możesz zrobić mi zdjęcie",
            "możesz temu zrobić zdjęcie", "możesz zrobić fotkę", "mógłbyś zrobić zdjęcie",
            "mogłabyś zrobić zdjęcie", "zrób poziome zdjęcie", "zrób mi poziome zdjęcie",
            "możesz zrobić poziome zdjęcie",
        ],
        whole: [
            "zrobić zdjęcie", "zrobić fotkę", "zdjęcie proszę", "poproszę zdjęcie", "zrobisz zdjęcie",
            "zrobisz mi zdjęcie",
        ],
        notBefore: ["ekranu", "wyświetlacza", "pulpitu"])

    private static let photoLandscape = PhraseSet(
        phrases: [
            "poziome zdjęcie", "zdjęcie poziome", "w poziomie", "w orientacji poziomej",
        ])

    private static let photoSave = PhraseSet(
        phrases: [
            "zapisz je", "zapisz to", "zapisz ją", "zapisz", "zapisz zdjęcie", "zapisz fotkę",
            "zapisać je", "zapisać", "zachowaj je", "zachowaj",
        ],
        around: [
            "i", "a potem", "potem", "a następnie", "następnie", "tylko", "po prostu", "okularami",
            "moimi okularami", "za pomocą okularów", "używając okularów", "lokalnie", "w telefonie",
            "na telefonie", "w moim telefonie", "na moim telefonie", "w zdjęciach", "w galerii",
            "do galerii", "mi", "dla mnie",
        ])

    private static let newTopic = PhraseSet(
        phrases: [
            "nowy temat", "inny temat", "zmień temat", "zmieńmy temat", "zmieniamy temat", "zmienić temat",
            "nowa rozmowa", "nową rozmowę", "nowy czat", "nowa konwersacja", "nową konwersację",
            "zacznij od nowa", "zacznijmy od nowa", "zaczynamy od nowa", "zacząć od nowa",
            "zacznij od początku", "zacznijmy od początku", "zacząć od początku", "wyczyść rozmowę",
            "wyczyścić rozmowę", "wyczyść czat", "wymaż rozmowę", "zresetuj rozmowę",
            "zapomnij o tej rozmowie", "zapomnij tę rozmowę", "zapomnij o tym",
        ],
        around: [
            "proszę", "teraz", "już", "więc", "dobra", "dobra to", "dobrze", "dobrze to", "ok", "ok to",
            "okej", "okej to", "no", "no to", "a", "hej", "słuchaj", "chcę", "chciałbym", "chciałabym",
            "możemy", "możesz", "czy możemy", "czy możesz", "zacznij", "zacznijmy", "zaczynamy", "zacząć",
            "rozpocznij", "rozpocznijmy", "rozpocząć", "otwórz", "włącz", "poproszę", "na", "całkiem",
            "zupełnie", "po prostu", "mam", "dzięki", "dziękuję",
        ])

    private static let narrationStopNarrating = PhraseSet(
        phrases: [
            "przestań opisywać", "przestań to opisywać", "przestań mi opisywać", "przestań mi to opisywać",
            "skończ opisywać", "nie opisuj", "przestań komentować", "nie komentuj",
            "przestań mówić co widzisz", "przestań mi mówić co widzisz", "przestań opowiadać co widzisz",
            "nie mów co widzisz", "nie mów mi co widzisz", "nie opowiadaj co widzisz", "zakończ opis",
            "zakończ opisywanie", "zatrzymaj opis", "zatrzymaj opisywanie", "koniec opisywania",
            "dość opisywania", "stop opisywanie",
        ])

    private static let narrationStop = PhraseSet(
        phrases: [
            "przestań obserwować", "przestań patrzeć", "przestań się rozglądać", "przestań się przyglądać",
            "nie obserwuj otoczenia", "zakończ obserwację", "zakończ obserwowanie", "zatrzymaj obserwację",
            "wyłącz obserwację", "wyłącz obserwowanie", "wyłącz opis", "wyłącz opisywanie",
            "wyłączyć opis", "wyłącz komentarz",
        ],
        whole: [
            "nie obserwuj", "nie obserwuj już", "już nie obserwuj", "nie patrz", "nie patrz już",
            "już nie patrz", "nie rozglądaj się",
        ])

    private static let narrationStartNarrating = PhraseSet(
        phrases: [
            "zacznij opisywać", "zacznij mi opisywać", "opisuj co widzisz", "opisuj mi co widzisz",
            "opisuj wszystko co widzisz", "opisuj mi wszystko co widzisz", "opisuj co jest",
            "opisuj mi co jest", "opisuj otoczenie", "opisuj mi otoczenie", "opisuj okolicę",
            "opisuj drogę", "opisuj mi drogę", "opisuj na bieżąco", "opisuj mi na bieżąco",
            "mów co widzisz", "mów mi co widzisz", "mów mi na bieżąco co widzisz",
            "zacznij mówić co widzisz", "opowiadaj co widzisz", "opowiadaj mi co widzisz",
            "relacjonuj co widzisz", "komentuj co widzisz", "zacznij komentować", "włącz opis",
            "włącz opisywanie", "włączyć opis", "włącz komentarz", "wznów opis", "wznów opisywanie",
            "kontynuuj opisywanie",
        ],
        whole: ["opisuj", "opisuj dalej", "opisuj mi", "opisuj mi to", "opisuj to"])

    private static let narrationStart = PhraseSet(
        phrases: [
            "obserwuj otoczenie", "obserwuj okolicę", "obserwuj co się dzieje", "obserwuj to co widzę",
            "zacznij obserwować otoczenie", "zacznij obserwować okolicę", "miej oko na otoczenie",
            "miej oko na wszystko",
        ],
        whole: [
            "zacznij obserwować", "zacznij patrzeć", "zacznij się rozglądać", "obserwuj", "obserwuj dalej",
            "patrz dalej", "rozglądaj się", "miej oczy otwarte", "włącz obserwację", "włącz obserwowanie",
            "wznów obserwację", "kontynuuj obserwację",
        ])

    private static let cameraQuestion = PhraseSet(
        phrases: [
            "co widzisz", "co tu widzisz", "co tutaj widzisz", "co tam widzisz", "co widać", "co tu widać",
            "co tam widać", "widzisz to", "widzisz tu", "widzisz tutaj", "widzisz tam", "widzisz gdzieś",
            "widzisz jakiś", "widzisz jakąś", "widzisz jakieś", "czy widzisz", "co widzę", "na co patrzę",
            "co trzymam", "co ja trzymam", "co mam w ręce", "co mam w ręku", "co mam w dłoni",
            "co mam przed sobą", "przede mną", "wokół mnie", "dookoła mnie", "na lewo ode mnie",
            "na prawo ode mnie", "po mojej lewej", "po mojej prawej", "co to za", "co to jest za",
            "co to są za", "co to może być", "co jest na tym", "co jest na tej", "co jest w środku",
            "spójrz na to", "spójrz na ten", "spójrz na tę", "spójrz na tą", "spójrz na te",
            "spójrz tutaj", "spójrz tu", "spójrz tam", "popatrz na to", "popatrz na ten", "popatrz na tę",
            "popatrz na tą", "popatrz na te", "popatrz tutaj", "popatrz tu", "popatrz tam", "patrz na to",
            "zerknij na to", "zerknij na ten", "zerknij na tę", "zerknij na tą", "rzuć okiem",
            "rzuć na to okiem", "zobacz to", "zobacz tutaj", "zobacz co to", "opisz to", "opisz mi to",
            "opisz ten", "opisz tę", "opisz tą", "opisz mi ten", "opisz mi tę", "opisz mi tą",
            "opisz co widzisz", "opisz co jest", "opisz mi co jest", "opisz co się dzieje",
            "opisz otoczenie", "opisz mi otoczenie", "opisz okolicę", "opisz pokój", "opisz mi pokój",
            "opisz pomieszczenie", "opisz mi pomieszczenie", "przeczytaj to", "przeczytaj mi to",
            "przeczytaj ten", "przeczytaj tę", "przeczytaj tą", "przeczytaj te", "przeczytaj mi ten",
            "przeczytaj mi tę", "przeczytaj mi tą", "przeczytaj mi te", "możesz to przeczytać",
            "możesz mi to przeczytać", "przeczytaj co jest", "przeczytaj mi co jest", "przeczytaj napis",
            "przeczytaj mi napis", "przeczytaj znak", "przeczytaj mi znak", "przeczytaj tabliczkę",
            "przeczytaj mi tabliczkę", "przeczytaj szyld", "przeczytaj menu", "przeczytaj mi menu",
            "przeczytaj kartę dań", "przeczytaj mi kartę dań", "przeczytaj etykietę",
            "przeczytaj mi etykietę", "przeczytaj ulotkę", "przeczytaj mi ulotkę", "przeczytaj tekst",
            "przeczytaj mi tekst", "przeczytaj skład", "przeczytaj mi skład", "przeczytaj cenę",
            "przeczytaj mi cenę", "odczytaj to", "odczytaj mi to", "odczytaj napis", "co jest napisane",
            "co tu jest napisane", "co tutaj jest napisane", "co tam jest napisane", "co jest tu napisane",
            "co jest tutaj napisane", "co jest tam napisane", "co tu pisze", "co tutaj pisze",
            "co tam pisze", "co pisze na", "jest napisane na", "rozpoznaj to", "rozpoznaj ten",
            "rozpoznaj tę", "rozpoznaj tą", "rozpoznajesz to", "zidentyfikuj to", "sprawdź co to",
            "jaka to marka", "jaka to jest marka", "jakiej to marki", "jakiej to jest marki",
            "jakiej marki jest", "jaki to model", "jaki to jest model", "kto to namalował",
            "kto namalował ten", "kto jest autorem tego", "kto to wyprodukował",
            "kto jest producentem tego", "gdzie ja jestem", "gdzie jestem teraz", "gdzie teraz jestem",
            "gdzie się znajduję", "gdzie my jesteśmy", "gdzie jesteśmy teraz", "na jakiej jestem ulicy",
            "na jakiej ulicy jestem", "w którą stronę", "w którym kierunku", "którędy", "jak dojść",
            "jak trafić", "jak się dostać", "jak daleko", "gdzie tu jest", "gdzie tutaj jest",
            "gdzie tu są", "gdzie jest tutaj", "gdzie są drzwi", "gdzie jest wyjście",
            "gdzie jest wejście", "gdzie są schody", "gdzie są moje klucze", "gdzie są moje okulary",
            "gdzie jest mój telefon", "ile to ma kalorii", "ile kalorii ma to", "ile kalorii ma ten",
            "ile kalorii ma ta", "ile to kalorii", "ile kalorii jest w tym", "jaki to ma skład",
            "jaki jest skład tego", "jakie to ma składniki", "jakie są w tym składniki", "z czego to jest",
            "co jest w tym", "czy to zawiera", "ile to kosztuje", "ile kosztuje to", "ile kosztuje ten",
            "ile kosztuje ta", "po ile to jest", "po ile są te", "jaka tu jest cena", "zeskanuj to",
            "zeskanuj ten", "zeskanuj kod", "zeskanuj qr", "skanuj to", "skanuj kod", "skanuj qr",
            "odczytaj kod", "odczytaj qr", "przetłumacz to", "przetłumacz mi to", "przetłumacz ten",
            "przetłumacz tę", "przetłumacz tą", "przetłumacz mi ten", "przetłumacz mi tę",
            "przetłumacz mi tą", "przetłumacz napis", "przetłumacz mi napis", "przetłumacz znak",
            "przetłumacz tabliczkę", "przetłumacz menu", "przetłumacz mi menu", "w jakim to języku",
            "w jakim to jest języku", "w jakim języku jest", "jaki to język", "jaki to jest język",
            "jakiego koloru", "jakiego to koloru", "jakiego to jest koloru", "jaki kolor ma",
            "jaki kolor mają", "jaki to kolor", "jaki to jest kolor", "jaki to kwiat",
            "jaki to jest kwiat", "jaka to roślina", "jaka to jest roślina", "jakie to drzewo",
            "jakie to jest drzewo", "jaki to ptak", "jaki to jest ptak", "jakie to zwierzę",
            "jakie to jest zwierzę", "jaki to owad", "jaki to obraz", "jaki to jest obraz",
            "jaki to budynek", "jaki to jest budynek", "jaka to ulica", "jaka to jest ulica",
            "jaki to sklep", "jaki to jest sklep", "jakie to danie", "jakie to jest danie",
            "jaki to samochód", "jaki to jest samochód", "jaki to autobus", "jaki to jest autobus",
            "jaki to banknot", "jaki to jest banknot", "jaka to moneta", "jaka to jest moneta",
            "jakie to miejsce", "jakie to jest miejsce",
        ])

    private static let cameraPointing = PhraseSet(
        phrases: [
            "to tutaj", "ten tutaj", "ta tutaj", "te tutaj", "o tutaj", "o tego tutaj", "tamten tam",
            "tamto tam", "dokładnie tutaj", "dokładnie tam", "mam w ręce", "mam w ręku", "mam w dłoni",
            "trzymam w ręce", "trzymam w ręku", "trzymam w dłoni",
        ])

    private static let cameraShort = PhraseSet(
        phrases: [
            "co to jest", "co to są", "co tu jest", "co tutaj jest", "co tam jest", "co jest tu",
            "co jest tutaj", "co jest tam", "co tu mamy", "zeskanuj", "skanuj",
        ],
        whole: [
            "co to", "a co to", "a co to jest", "co to jest proszę", "co to takiego", "co to jest takiego",
            "powiedz co to jest", "powiedz mi co to jest", "powiedz co to", "wiesz co to jest",
            "nie wiem co to jest", "opisz", "opisz proszę", "przeczytaj", "przeczytaj proszę", "odczytaj",
            "czytaj", "spójrz", "popatrz", "patrz", "zobacz", "zerknij", "widzisz", "gdzie jestem",
            "a gdzie jestem", "gdzie jesteśmy", "to", "a to", "to tu", "a to tutaj", "ten", "a ten",
            "a ta", "a tamto", "a tutaj", "a tu", "a tam",
        ],
        longestUtterance: 3)

    private static let captionsStart = PhraseSet(
        phrases: [
            "włącz napisy", "włączyć napisy", "napisy włącz", "włącz mi napisy", "włącz te napisy",
            "uruchom napisy", "uruchomić napisy", "odpal napisy", "pokaż napisy", "pokaż mi napisy",
            "pokazuj napisy", "pokazać napisy", "wyświetl napisy", "wyświetlaj napisy",
            "wyświetlić napisy", "daj napisy", "zacznij napisy", "poproszę napisy", "chcę napisy",
            "włącz napisy na żywo", "włączyć napisy na żywo", "napisy na żywo włącz",
            "uruchom napisy na żywo", "pokaż napisy na żywo", "pokazuj napisy na żywo",
            "wyświetl napisy na żywo",
        ])

    private static let captionsStop = PhraseSet(
        phrases: [
            "wyłącz napisy", "wyłączyć napisy", "napisy wyłącz", "wyłącz te napisy", "zatrzymaj napisy",
            "zatrzymać napisy", "zakończ napisy", "zakończyć napisy", "stop napisy", "ukryj napisy",
            "ukryć napisy", "schowaj napisy", "zabierz napisy", "nie pokazuj napisów",
            "nie pokazuj już napisów", "nie wyświetlaj napisów", "bez napisów", "koniec napisów",
            "dość napisów", "wyłącz napisy na żywo", "wyłączyć napisy na żywo", "napisy na żywo wyłącz",
            "zatrzymaj napisy na żywo", "zakończ napisy na żywo",
        ])

    private static let hintsStart = PhraseSet(
        phrases: [
            "włącz podpowiedzi", "włączyć podpowiedzi", "podpowiedzi włącz", "uruchom podpowiedzi",
            "uruchomić podpowiedzi", "daj podpowiedzi", "zacznij podpowiedzi", "włącz podpowiedzi na żywo",
            "włączyć podpowiedzi na żywo", "podpowiedzi na żywo włącz", "uruchom podpowiedzi na żywo",
            "uruchomić podpowiedzi na żywo", "zacznij podpowiedzi na żywo", "zacznij podpowiadać",
            "zacznij mi podpowiadać", "podpowiadaj mi", "podpowiadaj mi na tym spotkaniu",
            "podpowiadaj mi na spotkaniu", "podpowiadaj mi podczas spotkania",
            "podpowiadaj mi w trakcie spotkania", "podpowiadaj mi w tej rozmowie",
            "podpowiadaj mi podczas rozmowy",
        ])

    private static let hintsStop = PhraseSet(
        phrases: [
            "wyłącz podpowiedzi", "wyłączyć podpowiedzi", "podpowiedzi wyłącz", "zatrzymaj podpowiedzi",
            "zatrzymać podpowiedzi", "zakończ podpowiedzi", "zakończyć podpowiedzi", "ukryj podpowiedzi",
            "stop podpowiedzi", "wyłącz podpowiedzi na żywo", "wyłączyć podpowiedzi na żywo",
            "podpowiedzi na żywo wyłącz", "zatrzymaj podpowiedzi na żywo", "zakończ podpowiedzi na żywo",
            "przestań podpowiadać", "przestań mi podpowiadać", "nie podpowiadaj", "nie podpowiadaj mi",
            "nie podpowiadaj już", "nie podpowiadaj mi już", "koniec podpowiedzi", "dość podpowiedzi",
        ])

    private static let hintsShow = PhraseSet(
        phrases: [
            "pokaż podpowiedź", "pokaż mi podpowiedź", "pokaż podpowiedź jeszcze raz",
            "pokaż jeszcze raz podpowiedź", "pokaż mi jeszcze raz podpowiedź", "pokaż podpowiedź ponownie",
            "pokaż ponownie podpowiedź", "pokaż znowu podpowiedź", "pokaż ostatnią podpowiedź",
            "wyświetl podpowiedź", "przywróć podpowiedź", "wróć do podpowiedzi", "pokaż podpowiedzi",
            "pokaż mi podpowiedzi", "pokaż podpowiedzi jeszcze raz", "pokaż jeszcze raz podpowiedzi",
            "wyświetl podpowiedzi", "przywróć podpowiedzi",
        ])

    private static let hintsAbout = PhraseSet(
        phrases: [
            "uważaj na słowo …", "zwracaj uwagę na słowo …", "zwróć uwagę na słowo …", "wyłapuj słowo …",
            "śledź słowo …", "nasłuchuj słowa …", "podpowiadaj na słowo …", "podpowiadaj mi na słowo …",
            "podpowiadaj na hasło …", "podpowiadaj mi na hasło …", "dodaj słowo kluczowe …",
        ])

    private static let talkThroughStart = PhraseSet(
        phrases: [
            "poprowadź mnie krok po kroku", "prowadź mnie krok po kroku", "przeprowadź mnie krok po kroku",
            "poprowadź mnie", "prowadź mnie", "poprowadź mnie przez to", "przeprowadź mnie przez to",
            "poprowadź mnie przez to krok po kroku", "przeprowadź mnie przez to krok po kroku",
            "poprowadź mnie przez procedurę", "prowadź mnie przez procedurę",
            "przeprowadź mnie przez procedurę", "przeprowadź mnie przez tę procedurę",
            "przeprowadź mnie przez procedurę krok po kroku", "poprowadź mnie przez zlecenie",
            "przeprowadź mnie przez zlecenie", "przeprowadź mnie przez to zlecenie",
            "przeprowadź mnie przez tę pracę", "zacznij mnie prowadzić", "mów mi krok po kroku co robić",
            "mów mi co robić krok po kroku", "włącz prowadzenie", "włącz prowadzenie krok po kroku",
            "uruchom prowadzenie krok po kroku",
        ])

    private static let talkThroughStop = PhraseSet(
        phrases: [
            "przestań mnie prowadzić", "przestań mnie prowadzić krok po kroku",
            "przestań mnie prowadzić przez to", "skończ mnie prowadzić", "nie prowadź mnie",
            "nie prowadź mnie już", "nie prowadź mnie dalej", "już mnie nie prowadź", "wyłącz prowadzenie",
            "wyłącz prowadzenie krok po kroku", "wyłączyć prowadzenie", "zakończ prowadzenie",
            "zakończ prowadzenie krok po kroku", "zatrzymaj prowadzenie", "koniec prowadzenia",
        ])

    private static let talkThroughJustGo = PhraseSet(
        phrases: [
            "idź dalej bez pytania", "przechodź dalej bez pytania",
            "przechodź do następnego kroku bez pytania", "prowadź dalej bez pytania",
            "kontynuuj bez pytania", "jedź dalej bez pytania", "dalej bez pytania",
            "idź dalej i nie pytaj", "przechodź dalej i nie pytaj", "nie pytaj za każdym razem",
            "nie pytaj mnie za każdym razem", "nie pytaj przy każdym kroku",
            "nie pytaj mnie przy każdym kroku", "nie musisz pytać za każdym razem",
        ])

    private static let liveStart = PhraseSet(
        phrases: [
            "rozpocznij rozmowę na żywo", "rozpocząć rozmowę na żywo", "rozpocznijmy rozmowę na żywo",
            "zacznij rozmowę na żywo", "zacząć rozmowę na żywo", "zacznijmy rozmowę na żywo",
            "uruchom rozmowę na żywo", "uruchomić rozmowę na żywo", "włącz rozmowę na żywo",
            "włączyć rozmowę na żywo", "rozpocznij sesję na żywo", "uruchom sesję na żywo",
            "włącz sesję na żywo", "uruchom tryb na żywo", "włącz tryb na żywo",
        ])

    private static let liveStartMode = PhraseSet(
        phrases: [
            "uruchom …", "uruchomić …", "włącz …", "włączyć …", "uruchom tryb …", "włącz tryb …",
            "włączyć tryb …",
        ])

    private static let stepNext = PhraseSet(
        phrases: [
            "dalej", "następny", "następna", "następne", "kolejny", "kolejna", "kolejne", "następny krok",
            "kolejny krok", "do następnego kroku", "przejdź dalej", "przejść dalej",
            "przejdź do następnego kroku", "idź dalej", "idziemy dalej", "jedź dalej", "jedziemy dalej",
            "lecimy dalej", "kontynuuj", "kontynuować", "kontynuujemy", "co dalej", "i co dalej",
        ],
        wordsBefore: [
            "ok", "okej", "dobra", "dobrze", "no", "no to", "to", "a", "i", "hej", "ej", "słuchaj", "więc",
            "teraz", "już", "proszę", "możesz", "czy możesz", "mógłbyś", "mogłabyś", "czy mógłbyś",
            "czy mogłabyś",
        ])

    private static let stepRepeat = PhraseSet(
        phrases: [
            "powtórz", "powtórz to", "powtórz krok", "powtórz ten krok", "powtórzyć", "powtórzyć to",
            "jeszcze raz", "ponownie", "od nowa", "powiedz to jeszcze raz", "powiedz jeszcze raz",
            "przeczytaj to jeszcze raz", "przeczytaj jeszcze raz", "przeczytaj krok jeszcze raz",
            "przeczytaj ten krok jeszcze raz", "co to było", "nie usłyszałem", "nie usłyszałam",
            "nie dosłyszałem", "nie dosłyszałam",
        ],
        wordsBefore: [
            "ok", "okej", "dobra", "dobrze", "no", "no to", "to", "a", "i", "hej", "ej", "słuchaj", "więc",
            "teraz", "już", "proszę", "możesz", "czy możesz", "mógłbyś", "mogłabyś", "czy mógłbyś",
            "czy mogłabyś",
        ])

    private static let whatWasThat = PhraseSet(
        phrases: [
            "co to było", "co to teraz było", "co powiedziałeś", "co powiedziałaś", "co mówiłeś",
            "co mówiłaś", "co zrobiłeś", "co zrobiłaś", "co właśnie zrobiłeś", "co właśnie zrobiłaś",
            "co się stało", "co się wydarzyło", "powiedz to", "powiedz to jeszcze raz",
            "powiedz jeszcze raz", "powtórz", "powtórz to", "powtórzyć", "możesz to powtórzyć",
        ])

    private static let replyNod = PhraseSet(
        phrases: [
            "tak", "no tak", "mhm", "hmm", "aha", "ok", "okej", "dobra", "dobrze", "jasne", "rozumiem",
            "zrozumiałem", "zrozumiałam", "racja", "dokładnie", "oczywiście", "super", "świetnie",
            "fajnie", "ciekawe", "pewnie", "zgadza się", "w porządku",
        ],
        around: ["o", "oh", "ach", "no", "a", "to"])

    private static let replyWait = PhraseSet(
        phrases: [
            "czekaj", "poczekaj", "zaczekaj", "niech pan poczeka", "niech pani poczeka", "czekaj chwilę",
            "poczekaj chwilę", "poczekaj chwilkę", "chwila", "chwilę", "chwilkę", "chwileczkę",
            "chwileczka", "moment", "momencik", "sekunda", "sekundę", "sekundkę", "jedną sekundę",
            "minutę", "minutkę", "jedną minutę", "daj mi chwilę", "daj mi sekundę", "daj mi minutę",
            "pauza",
        ],
        around: ["nie", "o", "no", "przepraszam", "sorry", "proszę", "jeszcze"])

    private static let replyGoOn = PhraseSet(
        phrases: [
            "dalej", "mów dalej", "proszę mówić dalej", "kontynuuj", "proszę kontynuować",
            "możesz kontynuować", "możesz mówić dalej", "czytaj dalej", "wznów", "słucham", "słucham cię",
            "już jestem", "wróciłem", "wróciłam",
        ],
        around: ["proszę", "przepraszam", "teraz", "już", "no"])
}
