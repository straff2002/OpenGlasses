import XCTest
@testable import OpenGlasses

/// What each language's row matches, said the way a wearer would say it, and what it leaves alone
/// (Plan OV P2). No native speaker has read these sentences, or the phrases.
final class CommandPhraseRowsTests: XCTestCase {

    private typealias Group = CommandPhrases.Group

    /// A recogniser language, and what is said to it.
    private struct Speech {
        let language: String
        /// A finished turn that stops, one that is something else, and both while the assistant speaks.
        let stops: [String], notStops: [String], interrupts: [String], notInterrupts: [String]
        let goodbyes: [String], notGoodbyes: [String]
        let photos: [String], notPhotos: [String]
        let topics: [String], notTopics: [String]
        let startsNarrating: [String], stopsNarrating: [String]
        let looks: [String], notLooks: [String]
    }

    private static let speech: [Speech] = [
        Speech(
            language: "es-MX",
            stops: ["Para.", "para, para", "para ya", "Juno, para", "¡basta!", "detente", "deja de hablar", "cancela"],
            notStops: ["para mañana quiero una alarma", "basta con dos huevos", "más alto", "cancela la reunión"],
            interrupts: ["para", "no no detente"], notInterrupts: ["una mesa para dos", "basta con eso"],
            goodbyes: ["adiós", "eso es todo, muchas gracias", "gracias Juno", "hasta mañana"],
            notGoodbyes: ["pospón la alarma hasta mañana", "a qué hora me tengo que ir", "cómo se dice adiós"],
            photos: ["toma una foto", "¿puedes sacar una foto?"], notPhotos: ["cómo hago una foto", "la foto de ayer"],
            topics: ["nuevo tema", "vamos a empezar de nuevo, por favor"], notTopics: ["escribe sobre un nuevo tema de física"],
            startsNarrating: ["describe lo que ves"], stopsNarrating: ["deja de describir"],
            looks: ["¿qué es esto?", "¿Qué dice el letrero de la puerta?", "¿de qué color es, qué color tiene la camisa?",
                    "léelo", "¿y eso?", "eso"],
            notLooks: ["¿qué tiempo hará mañana?", "pon una alarma a las siete", "cuéntame un chiste de gatos", "eso me gusta mucho"]),
        Speech(
            language: "pt-BR",
            stops: ["Para.", "para, para", "chega", "Juno, para", "pare de falar", "pode parar", "pode parar de falar",
                    "deixa pra lá"],
            notStops: ["para onde vai este ônibus", "a que horas ele chega", "pode parar a música", "cancela a reunião"],
            interrupts: ["para", "não não pare"], notInterrupts: ["um bilhete para São Paulo", "quando ele chega"],
            goodbyes: ["tchau", "é só isso, obrigado", "valeu Juno", "até amanhã", "falou"],
            notGoodbyes: ["adia o alarme até amanhã", "o que ele falou", "que horas tenho que ir", "como se diz tchau"],
            photos: ["tira uma foto", "Pode tirar uma foto?", "tire uma foto da praia"],
            notPhotos: ["como tira uma foto com esses óculos", "aqui pode tirar uma foto"],
            topics: ["novo assunto", "vamos começar uma nova conversa"], notTopics: ["escreve sobre um novo assunto de ciência"],
            startsNarrating: ["descreve o que você vê"], stopsNarrating: ["para de descrever", "para a narração"],
            looks: ["o que é isso?", "O que está escrito na placa?", "que cor é essa blusa", "olha isso", "lê pra mim",
                    "pode ler isso", "o que é esse prédio"],
            notLooks: ["como vai estar o tempo amanhã", "coloca um alarme às sete", "me conta uma piada de gato"]),
        Speech(
            language: "fr-CA",
            stops: ["arrête", "Silence !", "laisse faire", "Juno, arrête", "tais-toi", "ça suffit"],
            notStops: ["mets le téléphone en mode silence complet", "où l'autobus arrête", "il a plu"],
            interrupts: ["arrête", "non non arrête ça"], notInterrupts: ["l'autobus s'arrête ici", "en silence"],
            goodbyes: ["au revoir", "c'est tout, merci beaucoup", "merci Juno", "à plus tard"],
            notGoodbyes: ["remets ça à plus tard", "quand est-ce que je dois partir", "comment dire au revoir"],
            photos: ["prends une photo", "Prends ça en photo"], notPhotos: ["comment prendre une photo", "la photo d'hier"],
            topics: ["nouveau sujet", "on commence une nouvelle conversation, s\u{2019}il te plaît"],
            notTopics: ["écris sur un nouveau sujet de science"],
            startsNarrating: ["décris ce que tu vois"], stopsNarrating: ["arrête de décrire"],
            looks: ["qu\u{2019}est-ce que c\u{2019}est ?", "c'est quoi ça", "lis-moi ça", "quelle couleur a ce chandail",
                    "qu'est-ce qui est écrit sur la porte", "ça"],
            notLooks: ["quel temps va-t-il faire demain", "mets une alarme à sept heures", "raconte une blague de chat",
                       "ça me plaît beaucoup"]),
        Speech(
            language: "it-IT",
            stops: ["basta", "Basta così.", "stai zitto", "Juno, basta", "silenzio", "lascia stare"],
            notStops: ["basta un minuto di cottura", "metti il telefono in silenzio totale", "l'autobus ferma qui davanti"],
            interrupts: ["basta", "no no stop"], notInterrupts: ["basta un minuto", "la fermata del bus"],
            goodbyes: ["arrivederci", "è tutto, grazie mille", "grazie Juno", "a dopo"],
            notGoodbyes: ["rimanda la riunione a dopo", "quando devo andare", "come si dice arrivederci"],
            photos: ["fai una foto", "scatta una foto al tramonto"], notPhotos: ["come faccio a fare una foto", "la foto di ieri"],
            topics: ["nuovo argomento", "iniziamo una nuova conversazione"], notTopics: ["scrivi di un nuovo argomento di scienze"],
            startsNarrating: ["descrivi quello che vedi"], stopsNarrating: ["smetti di descrivere"],
            looks: ["cos\u{2019}è questo?", "cosa c'è scritto sul cartello", "di che colore è la maglia", "leggi", "in che via siamo"],
            notLooks: ["che tempo farà domani", "metti una sveglia alle sette", "raccontami una barzelletta sui gatti"]),
        Speech(
            language: "nl-NL",
            stops: ["stop", "hou op", "laat maar", "genoeg", "Juno, stil", "kun je stoppen", "wil je stoppen met praten",
                    "stopnu"],
            notStops: ["kun je stoppen met roken in een week", "Wil je stoppen met koffie?", "is er genoeg melk in huis",
                       "laat maar zien wat je hebt"],
            interrupts: ["stop", "nee nee stop even"], notInterrupts: ["de bus stopt hier", "genoeg"],
            goodbyes: ["tot ziens", "dat was het, bedankt voor de hulp", "dankjewel Juno", "tot morgen"],
            notGoodbyes: ["zet de wekker tot morgen", "hoe laat moet ik weg", "wat een mooie dag"],
            photos: ["maak een foto", "Kun je een foto maken?", "foto maken"],
            notPhotos: ["hoe maak een foto met deze bril", "waar kan ik een foto maken"],
            topics: ["nieuw onderwerp", "laten we een nieuw gesprek beginnen"], notTopics: ["schrijf over een nieuw onderwerp"],
            startsNarrating: ["beschrijf wat je ziet"], stopsNarrating: ["stop met beschrijven"],
            looks: ["wat is dit?", "Wat staat er op het bord?", "welke kleur heeft die trui", "lees dit eens voor", "dat", "kijk daar"],
            notLooks: ["wat voor weer wordt het morgen", "zet een wekker om zeven uur", "ik denk dat het regent", "vertel een mop over katten"]),
        Speech(
            language: "hu-HU",
            stops: ["állj", "elég", "Csend!", "Juno, elég", "hagyd abba", "mégse"],
            notStops: ["elég meleg van ma odakint", "a csend nagyon jó volt"],
            interrupts: ["állj", "ne ne állj"], notInterrupts: ["elég meleg van", "megállj a sarkon"],
            goodbyes: ["viszlát", "ennyi volt, köszönöm szépen", "köszönöm Juno"],
            notGoodbyes: ["mikor kell elmennem", "hogyan mondják hogy viszlát"],
            photos: ["készíts egy képet", "Csinálj egy fotót a házról"], notPhotos: ["hogyan kell képet készíteni", "a tegnapi kép"],
            topics: ["új téma", "kezdjünk új beszélgetést, kérlek"], notTopics: ["írj egy új téma alapján"],
            startsNarrating: ["írd le, mit látsz"], stopsNarrating: ["hagyd abba a leírást"],
            looks: ["Mi ez?", "mi van ráírva az ajtóra", "milyen színű a pulóver", "olvasd fel ezt", "mi az ott", "melyik utcában vagyunk"],
            notLooks: ["milyen idő lesz holnap", "állíts be ébresztőt hétre", "mesélj egy viccet a macskákról"]),
        Speech(
            language: "ru-RU",
            stops: ["стоп", "Хватит!", "Juno, хватит", "замолчи", "перестань", "неважно"],
            notStops: ["хватит ли мне денег", "ну хватит ли нам времени", "двух литров хватит", "отмени встречу", "почему так тихо",
                       "стоп-сигнал не горит"],
            interrupts: ["стоп", "нет нет стоп"], notInterrupts: ["хватит ли денег", "стопка книг"],
            goodbyes: ["пока", "это всё, спасибо", "спасибо, Juno", "до завтра"],
            notGoodbyes: ["отложи до завтра", "что мне делать пока", "когда мне пора идти"],
            photos: ["сделай фото", "Можешь сделать фото?"], notPhotos: ["как сделать фото", "где можно сделать фото на паспорт"],
            topics: ["новая тема", "давай новый разговор"], notTopics: ["напиши про новая тема в физике"],
            startsNarrating: ["описывай, что видишь"], stopsNarrating: ["хватит описывать", "не следи"],
            looks: ["что это такое?", "Скажи, что написано на двери", "какого цвета свитер", "прочитай это", "это", "отсканируй код"],
            notLooks: ["какая завтра погода", "поставь будильник на семь", "расскажи анекдот про котов", "это было давно и неправда"]),
        Speech(
            language: "uk-UA",
            stops: ["стоп", "Досить!", "Juno, досить", "замовкни", "припини", "неважливо"],
            notStops: ["досить тепло сьогодні", "скасуй зустріч", "чому так тихо", "стоп-сигнал не горить"],
            interrupts: ["стоп", "ні ні стоп"], notInterrupts: ["досить тепло", "стопка книжок"],
            goodbyes: ["бувай", "це все, дякую", "дякую, Juno", "до завтра"],
            notGoodbyes: ["відклади до завтра", "коли мені треба йти"],
            photos: ["зроби фото", "сфотографуй будинок"], notPhotos: ["як зробити фото", "де можна зробити фото на паспорт"],
            topics: ["нова тема", "давай нова розмова"], notTopics: ["напиши про нова тема у фізиці"],
            startsNarrating: ["описуй, що бачиш"], stopsNarrating: ["досить описувати"],
            looks: ["що це таке?", "Скажи, що написано на дверях", "якого кольору светр", "прочитай це", "он там стоїть", "проскануй код"],
            notLooks: ["яка завтра погода", "постав будильник на сьому", "розкажи анекдот про котів"]),
        Speech(
            language: "de-DE",
            stops: ["Stopp.", "Hör bitte auf!", "Stopp, das reicht mir.", "Okay, jetzt sei still", "Juno, halt", "genug",
                    "vergiss es", "abbrechen"],
            notStops: ["Wo ist der nächste Stopp?", "Das ist halt so", "Ich habe genug Milch gekauft",
                       "brich das Meeting morgen ab", "warum ist es hier so ruhig"],
            interrupts: ["stopp", "nein nein stopp", "hör auf"], notInterrupts: ["das ist halt so", "die Stoppuhr läuft"],
            goodbyes: ["tschüss", "Okay, tschüss dann", "Danke, das war alles für heute", "danke, Juno",
                       "Ich muss jetzt los, vielen Dank für deine Hilfe"],
            notGoodbyes: ["Wie sagt man tschüss auf Italienisch?", "Das war alles super", "Schreib Anna, ich muss los"],
            photos: ["mach ein Foto", "Mach bitte ein Foto von der Speisekarte", "Kannst du mal ein Foto machen?",
                     "Hey, knips das!"],
            notPhotos: ["Wie kann ich ein Foto machen?", "Zeig mir das Foto von gestern", "Darf man hier ein Foto machen?"],
            topics: ["Okay, neues Thema bitte", "Lass uns noch mal von vorne anfangen",
                     "Ich möchte ein neues Gespräch beginnen"],
            notTopics: ["Was ist das neue Thema im Unterricht?", "Such mir einen Artikel über ein neues Thema in der Physik",
                        "Wie fange ich ein neues Gespräch mit Fremden an?"],
            startsNarrating: ["beschreib, was du siehst", "fang an zu beschreiben"],
            stopsNarrating: ["hör auf zu beschreiben", "nicht mehr beschreiben", "Hör auf zu beobachten"],
            looks: ["Was ist das?", "Was steht auf dem Schild?", "welche Farbe hat der Pullover", "lies das vor",
                    "was ist das für ein Baum", "scann den Code"],
            notLooks: ["wie wird das Wetter morgen", "stell den Wecker auf sieben", "erzähl mir einen Witz über Katzen"]),
        Speech(
            language: "pl-PL",
            stops: ["stop", "Przestań!", "Juno, dość", "bądź cicho", "to wystarczy", "anuluj to",
                    "no dobra, przestań już mówić", "cicho, proszę"],
            notStops: ["dość ciepło było cały dzień", "anuluj spotkanie w piątek", "wystarczy mi pół godziny",
                       "dlaczego jest tu tak cicho"],
            interrupts: ["stop", "nie nie stop", "Przestań!"],
            notInterrupts: ["dość ciepło było wczoraj", "stoper w telefonie"],
            goodbyes: ["do widzenia", "to już wszystko, dziękuję", "dzięki, Juno", "no to cześć", "muszę już lecieć",
                       "to już wszystko, dziękuję za pomoc", "super, do zobaczenia jutro"],
            notGoodbyes: ["o której muszę iść", "jak powiedzieć do widzenia", "przeczytaj to wszystko",
                          "napisz Ani, że muszę już iść", "powiedz babci do widzenia"],
            photos: ["zrób zdjęcie", "zrób mi zdjęcie tego domu", "czy możesz zrobić zdjęcie?",
                     "hej, zrób fotkę zachodu słońca"],
            notPhotos: ["jak zrobić zdjęcie", "to zdjęcie z wczoraj", "zrób zdjęcie ekranu", "nie rób zdjęcia",
                        "wczoraj zrobiłem zdjęcie zamku", "gdzie można zrobić zdjęcie do paszportu"],
            topics: ["nowy temat", "dobra, zacznijmy od nowa", "chciałbym zmienić temat"],
            notTopics: ["napisz coś na nowy temat z fizyki", "to był zupełnie inny temat rozmowy",
                        "jak zmienić temat w rozmowie z szefem"],
            startsNarrating: ["opisuj, co widzisz", "zacznij opisywać otoczenie"],
            stopsNarrating: ["przestań opisywać", "nie mów, co widzisz", "wyłącz opis"],
            looks: ["Co to jest?", "Przeczytaj mi, co jest napisane na drzwiach", "jakiego koloru jest ten sweter",
                    "przeczytaj to", "co to za drzewo", "zeskanuj kod"],
            notLooks: ["jaka będzie jutro pogoda", "ustaw budzik na siódmą", "opowiedz mi dowcip o kotach"]),
        Speech(
            language: "cs-CZ",
            stops: ["stop", "Přestaň!", "Juno, dost", "mlč", "to stačí", "zruš to"],
            notStops: ["dost bylo teplo celý den", "zruš schůzku v pátek", "stačí mi dva rohlíky", "proč je tu takové ticho"],
            interrupts: ["stop", "ne ne stop"], notInterrupts: ["dost bylo teplo", "stopky na telefonu"],
            goodbyes: ["na shledanou", "to je všechno, děkuju", "díky, Juno", "tak ahoj"],
            notGoodbyes: ["kdy musím jít", "jak se řekne na shledanou"],
            photos: ["vyfoť to", "udělej fotku domu"], notPhotos: ["jak udělat fotku", "ta fotka ze včerejška"],
            topics: ["nové téma", "tak začněme znovu"], notTopics: ["napiš něco na nové téma z fyziky"],
            startsNarrating: ["popisuj, co vidíš"], stopsNarrating: ["přestaň popisovat", "nepopisuj co vidíš"],
            looks: ["co to je?", "Přečti mi, co je napsáno na dveřích", "jakou barvu má ten svetr", "přečti to",
                    "co je to za strom", "naskenuj kód"],
            notLooks: ["jaké bude zítra počasí", "nastav budík na sedm", "řekni mi vtip o kočkách"]),
        Speech(
            language: "sv-SE",
            stops: ["stopp", "sluta", "tack det räcker", "stopp nu räcker det", "var tyst"],
            notStops: ["hur skriver man stopp på engelska", "jag tänker sluta röka nästa år",
                       "det var så tyst i skogen igår", "kan du avbryta mötet på fredag"],
            interrupts: ["stopp", "men stopp det där stämmer inte", "tyst"], notInterrupts: ["jag tänkte sluta jobba tidigt",
                            "det var tyst i huset"],
            goodbyes: ["hej då", "tack så mycket hej då", "okej jag måste gå nu", "det var allt för idag tack",
                       "ha det bra"],
            notGoodbyes: ["vi ses på stationen klockan fem", "hur säger man hej då på franska",
                          "jag måste gå till banken imorgon", "det var allt jag visste om saken"],
            photos: ["ta en bild", "kan du ta ett foto", "fota det här är du snäll"],
            notPhotos: ["vet du hur man kan ta en bild i mörker", "jag tog en bild igår", "ta en skärmbild",
                        "jag gillar att fota"],
            topics: ["nytt ämne tack", "okej vi börjar om"], notTopics: ["det var ett nytt ämne för mig"],
            startsNarrating: ["börja beskriva vad du ser", "beskriv vägen medan vi går"],
            stopsNarrating: ["sluta beskriva nu", "du kan sluta titta", "stäng av bevakningen"],
            looks: ["vad ser du framför mig", "snälla läs skylten där borta", "vilken färg har den här tröjan",
                    "vad är det", "kan du se mina nycklar", "vad kostar den här"],
            notLooks: ["hur blir vädret imorgon", "läs mina mejl", "vad står det i min kalender"]),
        Speech(
            language: "da-DK",
            stops: ["stop", "stop så", "hold op med at snakke", "vær nu stille", "glem det"],
            notStops: ["hvor ligger det nærmeste stoppested", "er der meget stop i trafikken i dag",
                       "kan du stoppe med at ryge", "mind mig om at annullere mit abonnement"],
            interrupts: ["stop", "nej stop det er forkert", "hold op"], notInterrupts: ["hold op med at bekymre dig",
                            "her er så stille i huset"],
            goodbyes: ["farvel", "okay vi ses i morgen", "det var alt tak for hjælpen", "hej hej og god weekend",
                       "jeg smutter nu"],
            notGoodbyes: ["hvordan siger man farvel på spansk", "skriv til mette at jeg skal gå",
                          "det var alt jeg ville spørge om", "jeg skal gå en tur med hunden"],
            photos: ["tag et billede", "kan du lige tage et billede", "okay knips et billede for mig"],
            notPhotos: ["hvordan tager jeg et godt billede", "jeg tog et billede i går",
                        "tag et billede ned fra væggen", "kan man tage et billede herinde"],
            topics: ["nyt emne", "lad os starte forfra"], notTopics: ["skriv et afsnit om et nyt emne til min opgave"],
            startsNarrating: ["begynd at beskrive", "beskriv hvad du ser"],
            stopsNarrating: ["stop med at beskrive", "hold op med at holde øje", "slå beskrivelsen fra"],
            looks: ["hvad ser du", "læs skiltet for mig", "hvilken farve har min trøje", "hvad står der på pakken",
                    "er der noget foran mig", "hvad er det"],
            notLooks: ["hvad er klokken", "hvordan bliver vejret i morgen", "læs mine beskeder"]),
        Speech(
            language: "nb-NO",
            stops: ["stopp", "stopp nå", "vær stille", "slutt å snakke", "det holder"],
            notStops: ["hva er neste stopp på bussen", "når er det slutt på filmen",
                       "jeg trenger litt stillhet i kveld", "kan du avbryte abonnementet mitt"],
            interrupts: ["stopp", "nei stopp litt", "okei stopp det holder"], notInterrupts: ["stoppeklokken viser to minutter",
                            "filmen tar slutt klokka ni"],
            goodbyes: ["ha det bra", "okei takk for hjelpen ha det bra", "det var alt for nå takk",
                       "vi snakkes senere", "jeg må stikke nå"],
            notGoodbyes: ["jeg vil ha det bra", "jeg må gå til tannlegen i morgen",
                          "hvordan sier man farvel på fransk", "det var alt for dyrt"],
            photos: ["ta et bilde", "kan du ta et bilde av huset", "hei knips et bilde nå"],
            notPhotos: ["hvordan kan jeg ta et bilde med disse brillene", "jeg tok et fint bilde i går",
                        "hva betyr ta et bilde", "vis meg bildene fra ferien"],
            topics: ["nytt tema", "kan vi starte en ny samtale"], notTopics: ["jeg trenger et nytt tema til oppgaven"],
            startsNarrating: ["beskriv det du ser mens jeg går", "start beskrivelsen nå"],
            stopsNarrating: ["slutt å beskrive nå", "okei stopp beskrivelsen", "ikke si hva du ser"],
            looks: ["hva ser du", "hva er dette", "kan du lese dette for meg", "hvilken farge har genseren",
                    "hva står det på skiltet", "hva er det som er foran meg"],
            notLooks: ["hva blir været i morgen", "sett en nedtelling på ti minutter", "ring mamma"]),
        Speech(
            language: "fi-FI",
            stops: ["lopeta", "hei lopeta jo", "voisitko lopettaa", "ole hiljaa", "se riittää"],
            notStops: ["milloin kauppa lopettaa tänään", "peruuta huominen hammaslääkäriaika",
                       "riittääkö tämä maali koko seinään", "puhuiko hän hiljaa koko illan"],
            interrupts: ["lopeta", "ei kun lopeta", "hiljaa"], notInterrupts: ["voit lopettaa harjoittelun milloin vain",
                            "bussi pysähtyy seuraavalla pysäkillä"],
            goodbyes: ["näkemiin", "no hei hei", "kiitos avusta siinä kaikki", "mun pitää nyt mennä", "moikka"],
            notGoodbyes: ["miten sanotaan näkemiin ruotsiksi", "mihin mun pitää mennä",
                          "siinä kaikki mitä halusin kysyä", "milloin nähdään seuraava auringonpimennys"],
            photos: ["ota kuva", "voitko ottaa kuvan", "nappaa valokuva tuosta rakennuksesta"],
            notPhotos: ["miten otan kuvan näillä laseilla", "otin kuvan eilen illalla", "ota kuva näytöstä",
                        "näytä minulle se eilinen kuva"],
            topics: ["uusi aihe", "no niin vaihdetaan aihetta"], notTopics: ["uusi aihe esitelmään pitäisi keksiä"],
            startsNarrating: ["aloita kuvailu", "kuvaile mitä näet kun kävelen"],
            stopsNarrating: ["lopeta kuvailu", "älä selosta enää", "lakkaa kuvailemasta"],
            looks: ["mitä näet", "mikä tämä on", "lue tämä kyltti", "minkä värinen tämä paita on", "mitä tässä lukee",
                    "missä olen"],
            notLooks: ["mitä kello on", "lue minulle uutiset", "mikä on suomen pääkaupunki"]),
        Speech(
            language: "th-TH",
            stops: ["หยุด", "หยุดพูดได้แล้ว", "เงียบหน่อย", "พอแล้ว", "โอเคหยุดพูด"],
            notStops: ["พรุ่งนี้เป็นวันหยุดหรือเปล่า", "รถไฟขบวนนี้หยุดที่สถานีไหน", "ยกเลิกนัดหมอพรุ่งนี้ให้หน่อย",
                       "ข้าวเท่านี้พอสำหรับสี่คนไหม"],
            interrupts: ["หยุด", "หยุดพูดก่อน", "เดี๋ยวก่อนหยุดก่อน"], notInterrupts: ["พรุ่งนี้เป็นวันหยุด", "ที่นี่เงียบสงบมาก"],
            goodbyes: ["บ๊ายบายนะ", "โอเคแค่นี้ก่อนนะครับ", "ลาก่อน", "แค่นี้แหละขอบคุณมาก", "จบการสนทนา"],
            notGoodbyes: ["ช่วงเวลาก่อนนอนควรทำอะไร", "สบายดีไหมวันนี้", "แค่นี้พอสำหรับสี่คนไหม", "เปิดการสนทนาสด"],
            photos: ["ช่วยถ่ายรูปให้หน่อย", "ถ่ายรูปหน่อยครับ", "ถ่ายภาพให้หน่อยได้ไหม"],
            notPhotos: ["ถ่ายรูปยังไง", "ที่นี่ถ่ายรูปได้ไหม", "เมื่อวานฉันถ่ายรูปไว้เยอะเลย",
                        "รูปที่ถ่ายเมื่อวานอยู่ไหน"],
            topics: ["เปลี่ยนเรื่องกันดีกว่า", "ขอเริ่มการสนทนาใหม่หน่อยครับ"], notTopics: ["วันนี้มีเรื่องใหม่อะไรในข่าว"],
            startsNarrating: ["ช่วยเริ่มบรรยายหน่อย", "บอกสิ่งที่เห็นไปเรื่อยๆนะ"],
            stopsNarrating: ["หยุดบรรยายได้แล้ว", "เลิกบรรยายเถอะ", "โอเคไม่ต้องบรรยายแล้ว"],
            looks: ["ช่วยดูหน่อยว่านี่คืออะไร", "ตรงหน้ามีอะไรบ้าง", "ป้ายนี้เขียนว่าอะไร", "เสื้อตัวนี้สีอะไร",
                    "อันนี้ราคาเท่าไหร่", "บันไดอยู่ไหน"],
            notLooks: ["ตั้งปลุกเจ็ดโมงเช้า", "พรุ่งนี้ฝนจะตกไหม", "ส่งข้อความหาแม่ว่าจะกลับช้า"]),
        Speech(
            language: "id-ID",
            stops: ["berhenti", "avenkin berhenti", "tolong berhenti bicara", "sudah cukup", "oke stop"],
            notStops: ["apakah bus ini berhenti di dekat kampus", "bagaimana cara berhenti merokok dengan cepat",
                       "aku tidak mau diam saja di rumah", "apakah uang segini cukup untuk beli tiket"],
            interrupts: ["berhenti", "oke stop itu salah", "tunggu berhenti dulu"], notInterrupts: ["lanjutkan ceritanya",
                            "menurutku itu cukup menarik"],
            goodbyes: ["sampai jumpa", "sekian dulu terima kasih", "itu saja terima kasih",
                       "dadah sampai jumpa besok", "aku harus pergi sekarang"],
            notGoodbyes: ["kapan paketnya sampai besok", "aku mau pesan yang itu saja", "kenapa aku harus pergi",
                          "sampai jumpa itu bahasa inggrisnya apa"],
            photos: ["ambil foto", "tolong ambil gambar pemandangan ini", "oke jepret foto sekarang"],
            notPhotos: ["bagaimana cara ambil foto dengan kacamata ini", "jangan ambil foto",
                        "apa yang ada di foto ini", "tadi aku ambil foto di pantai"],
            topics: ["ganti topik", "oke kita mulai percakapan baru ya"], notTopics: ["menurutmu topik baru untuk skripsiku apa"],
            startsNarrating: ["mulai mendeskripsikan", "tolong terus ceritakan apa yang ada"],
            stopsNarrating: ["berhenti mendeskripsikan", "matikan narasi", "berhenti mengawasi"],
            looks: ["apa yang kamu lihat", "apa yang ada di depan saya", "warna apa baju ini",
                    "tolong bacakan papan itu", "ini uang berapa", "apa ini"],
            notLooks: ["ingatkan aku minum obat jam delapan", "berapa hasil dua belas kali tujuh",
                       "ceritakan sebuah lelucon tentang kucing"]),
        Speech(
            language: "ms-MY",
            stops: ["berhenti", "tolong berhenti", "okey diam", "berhentilah", "senyap"],
            notStops: ["macam mana nak berhenti merokok", "bas itu berhenti di mana selepas ini",
                       "telefon saya dalam mod senyap", "saya perlukan tempat yang diam untuk belajar"],
            interrupts: ["berhenti", "okey berhenti itu salah", "tunggu berhentilah dahulu"], notInterrupts: ["saya rasa sudah cukup makan hari ini",
                            "bilik itu sangat senyap"],
            goodbyes: ["okey selamat tinggal", "terima kasih jumpa lagi", "itu sahaja terima kasih",
                       "saya kena pergi sekarang", "baiklah bai bai"],
            notGoodbyes: ["itu sahaja yang saya nak tanya pasal cuaca", "berapa jauh lagi saya kena pergi",
                          "macam mana nak cakap selamat tinggal dalam bahasa jepun",
                          "saya sudah selesai makan tengah hari tadi"],
            photos: ["tolong ambil gambar", "boleh awak snap satu gambar", "ambil foto sekarang"],
            notPhotos: ["macam mana nak ambil gambar dengan cermin mata ini", "jangan ambil gambar",
                        "saya ambil gambar semalam", "kenapa telefon ini tak boleh tangkap gambar"],
            topics: ["jom mula semula", "tolong kosongkan perbualan"], notTopics: ["saya nak mula semula diet saya minggu depan"],
            startsNarrating: ["tolong mula huraikan", "huraikan apa yang awak nampak"],
            stopsNarrating: ["berhenti huraikan", "boleh hentikan huraian", "berhenti bercerita sekarang"],
            looks: ["Apa yang saya sedang tengok?", "apa yang saya tengah tengok ni",
                    "apa yang awak nampak", "apa benda ni", "warna apa baju saya ni", "boleh baca ini untuk saya",
                    "ada apa di depan saya", "berapa harga barang ni"],
            notLooks: ["filem apa yang bagus malam ini",
                    "pukul berapa sekarang", "ingatkan saya telefon emak petang esok",
                       "apa itu inflasi dalam ekonomi"]),
        Speech(
            language: "mi-NZ",
            stops: ["Kāti!", "kati", "Juno, kāti", "kāti te kōrero", "whakamutua", "turituri", "whakakorea tēnā"],
            notStops: ["kāti he aha te huarere", "waiho te rama kia kā ana", "kua kati te toa", "whakamutua te mahi āpōpō"],
            interrupts: ["kāti", "kāo kāo kāti"], notInterrupts: ["kua kati te toa", "i tū te motukā"],
            goodbyes: ["ka kite anō", "haere rā", "heoi anō tāku, ngā mihi", "ngā mihi, Juno"],
            notGoodbyes: ["āhea au me haere", "me pēhea te kī ka kite anō"],
            photos: ["tangohia he whakaahua", "tango whakaahua o te whare"],
            notPhotos: ["me pēhea te tango whakaahua", "te whakaahua nō nanahi"],
            topics: ["kaupapa hou", "ka pai, tīmata anō"], notTopics: ["tuhia he kōrero mō te kaupapa hou i te kura"],
            startsNarrating: ["whakamāramatia mai tāu e kite ana"],
            stopsNarrating: ["kāti te whakamārama", "kaua e whakamārama mai"],
            looks: ["He aha tāku e titiro atu nei?", "e titiro ana au ki te aha",
                    "He aha tēnei?", "he aha kua tuhia ki te tatau", "he aha te tae o tēnei hāte", "pānuitia tēnei",
                    "he rākau aha tērā", "matawaihia te waehere"],
            notLooks: ["he aha te huarere āpōpō",
                    "ka pēhea te huarere āpōpō", "whakaritea te pūoho mō te whitu", "kōrerotia mai he kata mō te ngeru"]),
        Speech(
            language: "ar-SA",
            stops: ["توقف", "بس", "خلاص", "اسكت", "إلغاء"],
            notStops: ["بس أريد أسأل عن الطقس", "متى توقف المطر", "خلاص الدرس بعد ساعة"],
            interrupts: ["توقف", "لا لا توقف"], notInterrupts: ["التوقف ممنوع هنا", "بس كيف"],
            goodbyes: ["مع السلامة", "هذا كل شيء، شكرا جزيلا"], notGoodbyes: ["متى لازم أروح", "كيف أقول مع السلامة"],
            photos: ["التقط صورة", "خذ صورة للبيت"], notPhotos: ["كيف التقط صورة", "صورة الأمس"],
            topics: ["موضوع جديد", "طيب نبدأ محادثة جديدة"], notTopics: ["اكتب عن موضوع جديد في العلوم"],
            startsNarrating: ["صف لي ما تراه", "صف المشهد"], stopsNarrating: ["أوقف الوصف", "توقف عن الوصف"],
            looks: ["ما الذي أنظر إليه؟", "صف لي ما أراه",
                    "ما هذا؟", "ماذا مكتوب على الباب", "ما لون القميص", "اقرأ هذا من فضلك", "ماذا يوجد أمامي", "هذا"],
            notLooks: ["ما رأيك في هذا الفيلم",
                    "كيف الطقس غدا", "اضبط المنبه على السابعة", "احك لي نكتة عن القطط"]),
        Speech(
            language: "ur-PK",
            stops: ["رکو", "بس", "چپ کرو", "بند کرو", "رہنے دو"],
            notStops: ["قریب ترین بس اسٹاپ", "بس کتنے بجے آئے گی", "لائٹ بند کرو", "چپ چاپ بیٹھنے کا کیا فائدہ"],
            interrupts: ["رکو", "نہیں نہیں رکو"], notInterrupts: ["بس کتنے بجے آئے گی", "رکاوٹ ہے"],
            goodbyes: ["خدا حافظ", "بس اتنا ہی، بہت شکریہ"], notGoodbyes: ["کب مجھے جانا ہے", "کیسے کہوں خدا حافظ"],
            photos: ["تصویر لو", "ایک فوٹو کھینچو"], notPhotos: ["کیسے تصویر لیں", "کل کی تصویر"],
            topics: ["نیا موضوع", "چلو نئی گفتگو شروع کرتے ہیں"], notTopics: ["سائنس کا نیا موضوع لکھو"],
            startsNarrating: ["منظر بیان کرو", "بیان کرنا شروع کرو"], stopsNarrating: ["بیان کرنا بند کرو"],
            looks: ["یہ کیا ہے؟", "دروازے پر کیا لکھا ہے", "اس کا کون سا رنگ ہے", "یہ پڑھو", "اسکین کرو", "یہ"],
            notLooks: ["کل موسم کیسا ہوگا", "سات بجے کا الارم لگاؤ", "بلیوں کا ایک لطیفہ سناؤ"]),
        Speech(
            language: "hi-IN",
            stops: ["रुको", "रुक जाओ", "बस", "चुप हो जाओ", "Juno, बस", "बंद करो", "रहने दो"],
            notStops: ["सबसे नज़दीकी बस स्टॉप", "बस कितने बजे आएगी", "लाइट बंद करो", "अलार्म रद्द करो"],
            interrupts: ["रुको", "नहीं नहीं रुको"], notInterrupts: ["बस कितने बजे आएगी", "लाइट बंद करो"],
            goodbyes: ["अलविदा", "बस इतना ही, बहुत धन्यवाद", "धन्यवाद Juno"], notGoodbyes: ["मुझे कब जाना है", "अलविदा कैसे कहते हैं"],
            photos: ["फ़ोटो लो", "फोटो खींचो", "घर की एक फ़ोटो लो"], notPhotos: ["फ़ोटो कैसे लूँ", "कल की फ़ोटो"],
            topics: ["नया विषय", "चलो नई बातचीत शुरू करते हैं"], notTopics: ["विज्ञान के नए विषय पर लिखो"],
            startsNarrating: ["वर्णन करना शुरू करो", "जो दिखे वो बताओ"], stopsNarrating: ["वर्णन करना बंद करो"],
            looks: ["यह क्या है?", "दरवाज़े पर क्या लिखा है", "इस शर्ट का कौन सा रंग है", "इसे पढ़ो", "कोड स्कैन करो", "यह"],
            notLooks: ["कल मौसम कैसा रहेगा", "सात बजे का अलार्म लगाओ", "बिल्लियों पर एक चुटकुला सुनाओ"]),
        Speech(
            language: "he-IL",
            stops: ["תפסיק", "די", "מספיק", "Juno, די", "שקט", "לא משנה"],
            notStops: ["לא משנה מה תגיד", "די חם היום בחוץ", "יש מספיק חלב בבית"],
            interrupts: ["תפסיק", "לא לא עצור"], notInterrupts: ["די חם היום", "מספיק"],
            goodbyes: ["להתראות", "זה הכל, תודה רבה", "זהו"], notGoodbyes: ["מתי אני צריך ללכת", "איך אומרים להתראות"],
            photos: ["צלם תמונה", "צלם", "תצלמי לי את הבית"], notPhotos: ["איך לצלם תמונה", "צלם לי סרטון", "התמונה מאתמול"],
            topics: ["נושא חדש", "בוא נתחיל שיחה חדשה"], notTopics: ["תכתוב על נושא חדש במדע"],
            startsNarrating: ["תתאר מה אתה רואה"], stopsNarrating: ["תפסיק לתאר"],
            looks: ["מה זה?", "מה כתוב על הדלת", "איזה צבע החולצה", "תקרא את זה בבקשה", "זה"],
            notLooks: ["איך מזג האוויר מחר", "תכוון שעון מעורר לשבע", "ספר לי בדיחה על חתולים"]),
        Speech(
            language: "ko-KR",
            stops: ["그만", "그만해 줘", "멈춰줘", "조용히", "됐어", "취소해 줘"],
            notStops: ["그만두고 싶은 일이 있어", "알람 취소해 줘", "조용히 쉬고 싶어"],
            interrupts: ["그만", "아니 그만해", "스톱"], notInterrupts: ["조용히 쉬고 싶어", "그만두고 싶어"],
            goodbyes: ["잘 가", "그게 다야, 고마워", "주노 고마워", "고마워 Juno", "가야 돼"],
            notGoodbyes: ["언제 이제 가야 돼", "어떻게 가야 돼"],
            photos: ["사진 찍어 줘", "사진 좀 찍어줘"],
            notPhotos: ["어떻게 사진 찍어", "사진 찍어 봤어", "사진 찍어 줘서 고마워", "어제 찍은 사진"],
            topics: ["새 주제", "그럼 새로운 대화 시작하자"], notTopics: ["과학의 새 주제 알려줘"],
            startsNarrating: ["설명 시작해줘", "보이는 대로 말해줘"], stopsNarrating: ["설명 그만해", "해설 중지해줘"],
            looks: ["지금 내가 보이는 거 뭐야", "지금 내가 보고 있는 게 뭐지", "지금 내가 보고 있는 게 뭔지 설명해줄래", "지금 내가 보고 있는 것 좀 설명해줄래", "지금 보는 거 무엇인지 나에게 말로 설명해 줄래", "지금 내가 보고 있는 거 말로 설명해줘", "카메라로 찍은 후에 말로 설명해 줘",
                    "이게 뭐야?", "이게 뭐예요", "문에 뭐라고 써 있어", "이거 무슨 색이야", "이거 읽어줘", "내 앞에 뭐가 있어", "바코드를 읽어"],
            notLooks: ["어제 본 영화 제목이 뭐였지", "너는 어떤 AI야",
                    "내일 날씨 어때", "일곱 시에 알람 맞춰 줘", "고양이 농담 하나 해 줘"]),
        Speech(
            language: "ja-JP",
            stops: ["ストップ", "止めて", "黙って", "もういい", "うるさい", "キャンセルして"],
            notStops: ["ストップウォッチを始めたい", "キャンセル料はいくら", "黙っていた理由を知りたい", "外がうるさいですね"],
            interrupts: ["ストップ", "ちょっと止めて"], notInterrupts: ["もういい時間ですね", "明日の天気です"],
            goodbyes: ["さようなら", "それだけです、ありがとう", "Junoありがとう", "以上です"],
            notGoodbyes: ["何時にもう行かなきゃ", "どうやってさようならと言うの"],
            photos: ["写真を撮って", "写真を撮ってください", "写真を撮ってもらえますか", "写真を撮っていただけますか", "撮影して",
                     "写真を撮っておいて"],
            notPhotos: ["写真を撮っていた", "写真を撮ってもいいですか", "写真を撮ってはいけない", "昨日写真を撮ってきた",
                        "写真を撮ってくれてありがとう", "どうやって写真を撮って"],
            topics: ["新しい話題", "新しい会話をお願いします"], notTopics: ["科学の新しい話題を教えて"],
            startsNarrating: ["説明を始めて", "実況して"], stopsNarrating: ["説明をやめて"],
            looks: ["今見ているものは何？", "見てるものを説明して",
                    "これは何？", "ドアに何て書いてありますか", "これは何色ですか", "これを読んで", "スキャンして", "ここはどこ"],
            notLooks: ["昨日見た映画の名前は",
                    "明日の天気はどう", "七時にアラームをかけて", "猫の冗談を言って"]),
        Speech(
            language: "zh-Hans-CN",
            stops: ["停", "停停停", "停下", "取消", "安静", "够了", "算了"],
            notStops: ["公交车在哪里停", "取消明天的会议", "算了一下一共三百块", "安静一点的餐厅有哪些"],
            interrupts: ["停", "等等停下"], notInterrupts: ["公交车在哪里停靠", "安静"],
            goodbyes: ["再见", "先这样，谢谢", "就这样", "谢谢Juno"], notGoodbyes: ["怎么说再见", "是不是我该走了"],
            photos: ["拍张照", "拍照", "帮我拍照"], notPhotos: ["怎么拍张照", "这里可以拍照吗"],
            topics: ["新话题", "我们开始一个新话题吧"], notTopics: ["给我讲一个科学新话题"],
            startsNarrating: ["开始描述", "描述你看到的"], stopsNarrating: ["停止描述"],
            looks: ["这是什么？", "门上面写了什么", "这件衣服什么颜色", "帮我读一下", "看看", "扫描这个"],
            notLooks: ["明天天气怎么样", "七点叫我起床", "讲个猫的笑话"]),
        Speech(
            language: "zh-TW",
            stops: ["停", "停下來", "安靜", "夠了", "算了"], notStops: ["公車在哪裡停", "取消明天的會議", "安靜一點的餐廳有哪些"],
            interrupts: ["停", "等等停一下"], notInterrupts: ["公車在哪裡停靠", "安靜"],
            goodbyes: ["再見", "先這樣，謝謝", "就這樣"], notGoodbyes: ["怎麼說再見"],
            photos: ["拍張照", "幫我拍照"], notPhotos: ["怎麼拍張照", "這裡可以拍照嗎"],
            topics: ["新話題", "我們開始一個新話題吧"], notTopics: ["給我講一個科學新話題"],
            startsNarrating: ["開始描述"], stopsNarrating: ["停止描述"],
            looks: ["這是什麼？", "門上面寫了什麼", "這件衣服什麼顏色", "幫我讀一下"],
            notLooks: ["明天天氣怎麼樣", "七點叫我起床", "講個貓的笑話"]),
        Speech(
            language: "zh-HK",
            stops: ["停低", "停", "停啦", "唔好講嘢啦", "收聲", "Juno，停", "算啦", "取消"],
            notStops: ["停車場喺邊", "取消聽日嘅鬧鐘", "唔好講俾佢知", "安靜嘅餐廳"],
            interrupts: ["停", "唔好講嘢", "唔係唔係停低"], notInterrupts: ["停車場喺邊", "取消聽日嘅鬧鐘"],
            goodbyes: ["拜拜", "就咁先啦，唔該晒", "唔該晒 Juno", "我走先啦"], notGoodbyes: ["幾時我要走啦", "點樣講再見"],
            photos: ["影張相", "幫我影張相吖", "影相"], notPhotos: ["點影張相", "呢度可唔可以影相", "尋日嗰張相"],
            topics: ["新話題", "不如我哋開始新對話啦"], notTopics: ["寫一個科學嘅新話題"],
            startsNarrating: ["開始描述", "將你見到嘅講出嚟"], stopsNarrating: ["停止描述", "唔好再旁述啦"],
            looks: ["呢個係咩？", "道門上面寫住咩", "件衫係咩色", "讀俾我聽", "掃描呢個碼", "呢個"],
            notLooks: ["聽日天氣點", "七點叫我起身", "講個貓嘅笑話"]),
    ]

    // MARK: - Each language

    func testEveryLanguageWithASheetIsHere() {
        let own = CommandPhrases.shipped.rows.filter { $0.key != "en" && $0.value.groups[.stop] != nil }.keys
        XCTAssertEqual(Set(own), Set(Self.speech.map {
            CommandPhrases.writesCantonese($0.language) ? CommandPhrases.cantoneseRow : CommandPhrases.languageCode($0.language)
        }))
        XCTAssertEqual(own.count, 27)
    }

    func testStop() {
        for speech in Self.speech {
            let parser = VoiceCommandParser(language: speech.language).named("Juno")
            for text in speech.stops { XCTAssertTrue(parser.isStop(text), "\(speech.language): \(text)") }
            for text in speech.notStops { XCTAssertFalse(parser.isStop(text), "\(speech.language): \(text)") }
        }
    }

    func testStopWhileTheAssistantSpeaks() {
        for speech in Self.speech {
            func interrupts(_ text: String) -> Bool {
                VoiceCommandParser.interrupts(text, language: speech.language, wakePhrases: ["hey juno"])
            }
            for text in speech.interrupts { XCTAssertTrue(interrupts(text), "\(speech.language): \(text)") }
            for text in speech.notInterrupts { XCTAssertFalse(interrupts(text), "\(speech.language): \(text)") }
        }
    }

    func testGoodbye() {
        for speech in Self.speech {
            let parser = VoiceCommandParser(language: speech.language).named("Juno")
            for text in speech.goodbyes { XCTAssertTrue(parser.isGoodbye(text), "\(speech.language): \(text)") }
            for text in speech.notGoodbyes { XCTAssertFalse(parser.isGoodbye(text), "\(speech.language): \(text)") }
        }
    }

    func testPhoto() {
        for speech in Self.speech {
            let parser = VoiceCommandParser(language: speech.language)
            for text in speech.photos { XCTAssertTrue(parser.isPhoto(text), "\(speech.language): \(text)") }
            for text in speech.notPhotos { XCTAssertFalse(parser.isPhoto(text), "\(speech.language): \(text)") }
        }
    }

    func testNewTopic() {
        for speech in Self.speech {
            func resets(_ text: String) -> Bool {
                ConversationClassifier.isBareNewTopicCommand(text, language: speech.language)
            }
            for text in speech.topics { XCTAssertTrue(resets(text), "\(speech.language): \(text)") }
            for text in speech.notTopics + speech.looks + speech.stops {
                XCTAssertFalse(resets(text), "\(speech.language): \(text)")
            }
        }
    }

    func testNarration() {
        for speech in Self.speech {
            func command(_ text: String) -> AssistiveRouter.NarrationCommand? {
                AssistiveRouter.narrationCommand(in: text, language: speech.language)
            }
            for text in speech.startsNarrating {
                XCTAssertEqual(command(text), .startNarrating, "\(speech.language): \(text)")
            }
            for text in speech.stopsNarrating {
                XCTAssertTrue([.stopNarrating, .stop].contains(command(text)), "\(speech.language): \(text)")
            }
            for text in speech.looks + speech.notLooks + speech.stops + speech.goodbyes + speech.photos {
                XCTAssertNil(command(text), "\(speech.language): \(text)")
            }
        }
    }

    /// A question about something in view brings the camera; ordinary talk doesn't.
    func testCameraQuestions() {
        for speech in Self.speech {
            func looks(_ text: String) -> Bool {
                VisionIntentDetector.classify(text, language: speech.language) == .vision
            }
            for text in speech.looks { XCTAssertTrue(looks(text), "\(speech.language): \(text)") }
            for text in speech.notLooks { XCTAssertFalse(looks(text), "\(speech.language): \(text)") }
        }
    }

    /// None of it is a command to an English recogniser.
    func testARowServesItsOwnRecogniserAlone() {
        let english = VoiceCommandParser(language: "en-US")
        for speech in Self.speech {
            for text in speech.stops where !text.lowercased().contains("stop") {
                XCTAssertFalse(english.isStop(text), "\(speech.language): \(text)")
            }
            for text in speech.photos { XCTAssertFalse(english.isPhoto(text), "\(speech.language): \(text)") }
        }
    }

    // MARK: - Every phrase of every row

    /// Each phrase, said alone, is heard as its own command by its own recogniser: no question
    /// opening, tense, length limit or neighbour in the table takes it away.
    func testEveryPhraseSaidAloneIsItsCommand() {
        for (language, row) in CommandPhrases.shipped.rows {
            for (group, set) in row.groups {
                for phrase in set.phrases + set.whole {
                    XCTAssertTrue(isHeard(phrase, as: group, language: language), "\(language), \(group.name): \(phrase)")
                }
            }
        }
    }

    /// The narration stops are read before the starts, and all four before stop, as the app does.
    private func isHeard(_ phrase: String, as group: Group, language: String) -> Bool {
        let parser = VoiceCommandParser(language: language).hearingSleep(language: language, names: [])
        var narration: AssistiveRouter.NarrationCommand? {
            AssistiveRouter.narrationCommand(in: phrase, language: language)
        }
        switch group {
        case .stop: return parser.isStop(phrase) && narration == nil
        case .interrupt: return VoiceCommandParser.interrupts(phrase, language: language, wakePhrases: [])
        case .goodbye: return parser.isGoodbye(phrase) && !parser.isStop(phrase) && narration == nil
        case .photo: return parser.isPhoto(phrase) && !parser.isStop(phrase) && narration == nil
        case .photoLandscape, .photoSave:
            // Said with a photo command, never alone.
            return CommandPhrases.shipped.heard(group, language: language).contains { $0.isSaid(in: phrase) }
                && !parser.isStop(phrase) && !parser.isGoodbye(phrase) && narration == nil
        case .newTopic:
            return ConversationClassifier.isBareNewTopicCommand(phrase, language: language)
                && !parser.isStop(phrase) && !parser.isGoodbye(phrase) && narration == nil
        case .narrationStopNarrating: return narration == .stopNarrating
        case .narrationStop: return narration == .stop
        case .narrationStartNarrating: return narration == .startNarrating
        case .narrationStart: return narration == .start
        case .cameraQuestion, .cameraPointing, .cameraShort:
            return VisionIntentDetector.classify(phrase, language: language) == .vision
                && !parser.isStop(phrase) && !parser.isGoodbye(phrase) && !parser.isPhoto(phrase)
        case .sleep: return parser.isSleep(phrase)
        case .captionsStart, .captionsStop:
            return CaptionsVoiceCommand.parse(phrase, language: language) == (group == .captionsStart ? .start : .stop)
                && narration == nil
        case .hintsStart, .hintsStop, .hintsShow, .hintsAbout:
            let commands: [Group: LiveHintsVoiceCommand] = [
                .hintsStart: .start, .hintsStop: .stop, .hintsShow: .show, .hintsAbout: .addKeyword("Tecumseh"),
            ]
            let said = phrase.replacingOccurrences(of: "…", with: "Tecumseh")
            return LiveHintsVoiceCommand.parse(said, language: language) == commands[group] && narration == nil
        case .talkThroughStart, .talkThroughStop, .talkThroughJustGo:
            let commands: [Group: TalkThroughVoiceCommand] = [
                .talkThroughStart: .start, .talkThroughStop: .stop, .talkThroughJustGo: .justGo,
            ]
            return TalkThroughVoiceCommand.parse(phrase, language: language) == commands[group] && narration == nil
        case .liveStart:
            return LiveStartVoiceCommand.parse(phrase, language: language) == .start && narration == nil
        case .liveStartMode:
            // Some mode can be started with it. Where narration already has the phrase for one of them
            // ("start the audio description" in Japanese), that one is narration's and is not looked for.
            return (LiveModeNames.byLanguage[language] ?? [:]).contains { id, names in
                names.contains { name in
                    let said = phrase.replacingOccurrences(of: "…", with: name)
                    return LiveStartVoiceCommand.parse(said, language: language) == .startMode(id)
                        && AssistiveRouter.narrationCommand(in: said, language: language) == nil
                }
            }
        case .stepNext: return ProcedureVoiceDecider.command(phrase, language: language) == .next && narration == nil
        case .stepRepeat:
            return ProcedureVoiceDecider.command(phrase, language: language) == .repeatStep && narration == nil
        case .whatWasThat: return QuietReplayWindow.asksForReplay(phrase, language: language) && narration == nil
        default: return true
        }
    }

    /// A word listed as whole is there because it also sits in ordinary sentences.
    func testAWholeWordIsNoCommandInsideASentence() {
        for (language, row) in CommandPhrases.shipped.rows {
            let parser = VoiceCommandParser(language: language)
            for word in row.groups[.stop]?.whole ?? [] {
                XCTAssertFalse(parser.isStop("juno \(word) juno"), "\(language): \(word)")
            }
            for word in row.groups[.interrupt]?.whole ?? [] {
                XCTAssertFalse(VoiceCommandParser.interrupts("juno \(word) juno", language: language, wakePhrases: []),
                               "\(language): \(word)")
            }
        }
    }

    /// Consent phrases are not in the table in any language but English until a native speaker has
    /// read them (Plan OV P6), and nothing waiting for a read is shipped as an everyday one.
    func testNothingThatNeedsConsentIsInAnUnreadLanguage() {
        for (language, row) in CommandPhrases.shipped.rows where language != "en" {
            XCTAssertNil(row.nativeReadOn, language)
            for group in row.groups.keys { XCTAssertNotEqual(group.tier, .consent, "\(language): \(group.name)") }
        }
    }

    // MARK: - Hong Kong Chinese

    func testEveryCantoneseRecogniserHasTheCantoneseRow() {
        for language in ["zh-HK", "yue-HK", "zh-Hant-MO", "yue-CN"] {
            let parser = VoiceCommandParser(language: language).hearingSleep(language: language, names: [])
            for text in ["停低", "唔好講嘢", "唔好讲嘢", "stop"] { XCTAssertTrue(parser.isStop(text), "\(language): \(text)") }
            for text in ["影張相", "影张相", "take a photo"] { XCTAssertTrue(parser.isPhoto(text), "\(language): \(text)") }
            for text in ["去瞓覺", "去睡覺", "唔該去瞓覺啦"] { XCTAssertTrue(parser.isSleep(text), "\(language): \(text)") }
            XCTAssertEqual(VisionIntentDetector.classify("呢個係咩", language: language), .vision, language)
        }
        // And a Mandarin one doesn't.
        XCTAssertFalse(VoiceCommandParser(language: "zh-TW").isPhoto("影張相"))
    }

    // MARK: - The rules these languages added

    func testAWordMayRunOnOnlyWhereItsLanguageSaysSo() {
        let said = PhraseMatcher.tokenize("이게 뭐예요")
        XCTAssertEqual(PhraseMatcher.ranges(of: "이게 뭐", in: said, lastWordMayGoOn: true), [0..<2])
        XCTAssertEqual(PhraseMatcher.ranges(of: "이게 뭐", in: said), [])
        XCTAssertEqual(PhraseMatcher.ranges(of: "이 뭐", in: said, lastWordMayGoOn: true), [], "the last word alone")
        for (language, row) in CommandPhrases.shipped.rows where language != "ko" {
            XCTAssertFalse(row.groups.values.contains(where: \.lastWordMayGoOn), language)
        }
    }

    /// Urdu recognisers and keyboards put an invisible joiner inside some words.
    func testInvisibleJoinersAreNoPartOfAWord() {
        XCTAssertEqual(PhraseMatcher.tokenize("رک\u{200C}و"), PhraseMatcher.tokenize("رکو"))
        XCTAssertEqual(PhraseMatcher.tokenize("رک\u{200D}و"), ["رکو"])
    }

    /// A Korean recogniser writes "Avenkin" in Hangul, and the wearer thanks it by that name.
    func testTheAssistantsNameIsHeardInTheRecognisersScript() throws {
        for (name, language) in [("Avenkin", "ko-KR"), ("Avenkin", "ja-JP"), ("Avenkin", "ru-RU"), ("Juno", "he-IL")] {
            let spelled = try XCTUnwrap(WakePhraseScript.transliterations(
                of: name, scriptCode: SpeechLocaleResolver.scriptCode(of: language)).first, language)
            let row = try XCTUnwrap(CommandPhrases.shipped.rows[CommandPhrases.languageCode(language)])
            let thanks = try XCTUnwrap(row.groups[.goodbye]?.thanks.first), stop = try XCTUnwrap(row.groups[.stop]?.whole.first)
            let parser = VoiceCommandParser(language: language).named(name)
            for said in [name, spelled] {
                XCTAssertTrue(parser.isGoodbye("\(thanks) \(said)"), "\(language): \(said)")
                XCTAssertTrue(parser.isStop("\(said) \(stop)"), "\(language): \(said)")
            }
            XCTAssertFalse(VoiceCommandParser(language: language).isGoodbye("\(thanks) \(spelled)"), language)
        }
    }

    // MARK: - The end of a live session

    /// A sentence with no spaces is one word however long it is, so the backstop counts characters.
    func testTheLiveBackstopMeasuresATurnWithoutSpaces() {
        func ends(_ text: String, _ language: String) -> Bool {
            LiveVoiceEndPolicy.backstopApplies(transcript: text, modelReplied: true, jobActive: false,
                                               parser: VoiceCommandParser(language: language).named("Juno"))
        }
        for (text, language) in [("再见", "zh-CN"), ("好的谢谢你，再见", "zh-CN"), ("今日はありがとう、さようなら", "ja-JP"),
                                 ("tchau, obrigado", "pt-BR"), ("bye", "zh-CN"), ("talk to you later", "ja-JP")] {
            XCTAssertTrue(ends(text, language), text)
        }
        for (text, language) in [("我想问的关于明天天气的问题就是这些了，再见", "zh-CN"),
                                 ("明日の天気について聞きたかったのはそれだけです", "ja-JP"),
                                 ("isso era o que eu queria saber sobre o tempo, tchau", "pt-BR")] {
            XCTAssertTrue(VoiceCommandParser(language: language).isGoodbye(text), text)
            XCTAssertFalse(ends(text, language), text)
        }
    }
}
