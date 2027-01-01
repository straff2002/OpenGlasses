import XCTest
@testable import OpenGlasses

/// The lens's commands in the wearer's language (Plan OV P5): what a speaker of each language says to
/// a page, a card, the teleprompter and the menu, and what stays an ordinary sentence. The English of
/// each is held by its own parser's tests.
@MainActor
final class LensPhraseTests: XCTestCase {

    private typealias Group = CommandPhrases.Group
    private typealias LensView = CommandPhrases.LensView

    private let table = CommandPhrases.shipped
    private var languages: [String] {
        table.rows.filter { $0.key != "en" && $0.value.groups[.pageNext] != nil }.keys.sorted()
    }

    // MARK: - What people say

    private struct LensSpeech {
        let language: String
        let page: [String: HUDPageCommand]
        let task: [String: HUDVoiceCommand]
        let answer: [String: HUDAnswerVoiceCommand]
        let cards: [String: PreparedCardVoiceCommand]
        let prompter: [String: TeleprompterCommand]
        let reopen: String
        let menu: String
        /// Ordinary sentences, and commands with more said about them.
        let neither: [String]
    }

    private static let speechNl = LensSpeech(
        language: "nl-NL",
        page: ["Oké, inzoomen alsjeblieft": .zoomIn, "zoom in op de tabel": .zoomIntoTable,
               "zoom in op linksboven": .zoomInto(.topLeft), "de tweede tekening": .diagram(.second),
               "volgende pagina": .nextPage, "toon rij E7": .showRow("e7")],
        task: ["klaar": .complete, "sla deze stap over": .skip, "ga terug": .back],
        answer: ["Volgende.": .next, "haal dat weg": .close],
        cards: ["niet nu": .later, "lees het bericht voor, alsjeblieft": .readIt],
        prompter: ["sneller": .faster, "begin opnieuw": .restart, "stop": .stop],
        reopen: "laat dat nog eens zien", menu: "open het menu",
        neither: ["zoom in op de bedrading", "de volgende keer dat we elkaar zien", "terug naar kantoor",
                  "laat me het bedradingsschema van de buitenunit zien", "wat staat er op het menu vanavond"])

    private static let speechEs = LensSpeech(
        language: "es-MX",
        page: ["amplía, por favor": .zoomIn, "amplía la tabla": .zoomIntoTable,
               "acércate a la esquina superior izquierda": .zoomInto(.topLeft),
               "el segundo diagrama": .diagram(.second), "el de abajo": .diagram(.bottom),
               "página siguiente": .nextPage, "muéstrame la fila E7": .showRow("e7")],
        task: ["Listo.": .complete, "salta este paso": .skip, "atrás": .back],
        answer: ["siguiente": .next, "quítalo": .close],
        cards: ["ahora no": .later, "léeme el mensaje": .readIt],
        prompter: ["más despacio": .slower, "desde el principio": .restart, "para": .stop],
        reopen: "muéstrame la respuesta", menu: "abre el menú",
        neither: ["amplía el cableado", "la siguiente vez que nos veamos", "para la casa",
                  "muéstrame el diagrama de cableado de la unidad exterior", "qué hay en el menú de hoy"])

    private static let speechPt = LensSpeech(
        language: "pt-BR",
        page: ["amplia, por favor": .zoomIn, "amplia a tabela": .zoomIntoTable,
               "dá zoom no canto superior esquerdo": .zoomInto(.topLeft),
               "o segundo diagrama": .diagram(.second), "a de baixo": .diagram(.bottom),
               "próxima página": .nextPage, "mostra a linha E7": .showRow("e7")],
        task: ["pronto": .complete, "pula essa etapa": .skip, "volta": .back],
        answer: ["próximo": .next, "esconde isso": .close],
        cards: ["agora não": .later, "lê a mensagem": .readIt],
        prompter: ["mais devagar": .slower, "do início": .restart, "para": .stop],
        reopen: "mostra a resposta", menu: "abre o menu",
        neither: ["amplia a fiação", "na próxima vez que a gente se encontrar", "para a casa",
                  "me mostra o diagrama elétrico da unidade externa", "o que tem no menu hoje"])

    private static let speechPtPT = LensSpeech(
        language: "pt-PT",
        page: ["amplia, por favor": .zoomIn, "amplia a tabela": .zoomIntoTable,
               "canto superior esquerdo": .corner(.topLeft), "em baixo à direita": .corner(.bottomRight),
               "o segundo diagrama": .diagram(.second), "página seguinte": .nextPage,
               "mostra a linha E7": .showRow("e7")],
        task: ["concluído": .complete, "salta este passo": .skip, "voltar": .back],
        answer: ["seguinte": .next, "fecha isso": .close],
        cards: ["lembra-me mais tarde": .later, "lê a mensagem": .readIt],
        prompter: ["mais depressa": .faster, "fecha o teleponto": .stop],
        reopen: "mostra isso outra vez", menu: "abre o menu",
        neither: ["da próxima vez que nos virmos", "salta à vista", "o que há no menu de hoje"])

    private static let speechFr = LensSpeech(
        language: "fr-CA",
        page: ["Ok, agrandis": .zoomIn, "zoome sur le tableau": .zoomIntoTable,
               "zoome sur le coin supérieur gauche": .zoomInto(.topLeft),
               "le deuxième schéma": .diagram(.second), "celui du bas": .diagram(.bottom),
               "page suivante": .nextPage, "montre-moi la ligne E7": .showRow("e7")],
        task: ["c\u{2019}est fait": .complete, "saute cette étape": .skip, "reviens": .back],
        answer: ["suivant": .next, "enlève ça": .close],
        cards: ["pas maintenant": .later, "lis-moi le message": .readIt],
        prompter: ["plus vite": .faster, "depuis le début": .restart, "arrête": .stop],
        reopen: "montre-moi la réponse", menu: "ouvre le menu",
        neither: ["zoome sur le câblage", "la page suivante du manuel parle de quoi", "retour à la maison",
                  "montre-moi le schéma électrique de l\u{2019}unité extérieure", "il y a quoi au menu ce soir"])

    private static let speechIt = LensSpeech(
        language: "it-IT",
        page: ["ingrandisci, per favore": .zoomIn, "ingrandisci la tabella": .zoomIntoTable,
               "zoom sull\u{2019}angolo in alto a sinistra": .zoomInto(.topLeft),
               "il secondo schema": .diagram(.second), "quello in basso": .diagram(.bottom),
               "l\u{2019}ultimo schema": .diagram(.last),
               "pagina successiva": .nextPage, "mostrami la riga E7": .showRow("e7")],
        task: ["Fatto!": .complete, "salta questo passaggio": .skip, "torna indietro": .back],
        answer: ["avanti": .next, "mettilo via": .close],
        cards: ["non ora": .later, "leggimi il messaggio": .readIt],
        prompter: ["più veloce": .faster, "da capo": .restart, "ferma": .stop],
        reopen: "mostrami la risposta", menu: "apri il menu",
        neither: ["ingrandisci il cablaggio", "la prossima volta che ci vediamo", "torna indietro alla stazione",
                  "mostrami lo schema elettrico dell\u{2019}unità esterna", "cosa c\u{2019}è nel menu stasera"])

    private static let speechHu = LensSpeech(
        language: "hu-HU",
        page: ["nagyíts": .zoomIn, "nagyítsd a táblázatot": .zoomIntoTable,
               "nagyíts a bal felső sarokra": .zoomInto(.topLeft),
               "a második ábra": .diagram(.second), "az alsó ábra": .diagram(.bottom),
               "következő oldal": .nextPage, "mutasd a E7 sort": .showRow("e7")],
        task: ["Kész.": .complete, "hagyd ki ezt a lépést": .skip, "vissza": .back],
        answer: ["tovább": .next, "tüntesd el": .close],
        cards: ["most nem": .later, "olvasd fel az üzenetet": .readIt],
        prompter: ["gyorsabban": .faster, "az elejéről": .restart, "állj": .stop],
        reopen: "mutasd meg a választ", menu: "nyisd meg a menüt",
        neither: ["nagyítsd a kábelezést", "a következő alkalommal találkozunk", "vissza az irodába",
                  "mutasd meg a kültéri egység kapcsolási rajzát", "mi van ma a menün"])

    private static let speechDe = LensSpeech(
        language: "de-DE",
        page: ["Okay, zoom rein, bitte": .zoomIn, "zoom auf die Tabelle": .zoomIntoTable,
               "zoom auf die linke obere Ecke": .zoomInto(.topLeft), "das zweite Diagramm": .diagram(.second),
               "das unten": .diagram(.bottom), "nächste Seite": .nextPage, "zeig Zeile E7": .showRow("e7")],
        task: ["Fertig.": .complete, "überspring den Schritt": .skip, "zurück": .back],
        answer: ["weiter": .next, "blende das aus": .close],
        cards: ["nicht jetzt": .later, "lies mir die Nachricht vor, bitte": .readIt],
        prompter: ["schneller": .faster, "von vorne": .restart, "halt an": .stop],
        reopen: "zeig das noch mal", menu: "öffne das Menü",
        neither: ["zoom auf die Verkabelung", "wann sehen wir uns das nächste Mal", "zurück ins Büro",
                  "zeig mir den Schaltplan vom Außengerät", "was steht heute auf der Speisekarte"])

    private static let speechPl = LensSpeech(
        language: "pl-PL",
        page: ["Dobra, przybliż, proszę": .zoomIn, "przybliż tabelę": .zoomIntoTable,
               "powiększ lewy górny róg": .zoomInto(.topLeft), "drugi rysunek": .diagram(.second),
               "ten na dole": .diagram(.bottom), "następna strona": .nextPage, "pokaż wiersz E7": .showRow("e7")],
        task: ["Gotowe.": .complete, "pomiń ten krok": .skip, "wróć": .back],
        answer: ["dalej": .next, "schowaj to": .close],
        cards: ["nie teraz": .later, "przeczytaj mi wiadomość, proszę": .readIt],
        prompter: ["szybciej": .faster, "od początku": .restart, "zatrzymaj": .stop],
        reopen: "pokaż to jeszcze raz", menu: "otwórz menu",
        neither: ["przybliż okablowanie", "kiedy następny raz się widzimy", "wróć do biura",
                  "pokaż mi schemat okablowania jednostki zewnętrznej", "co jest dziś w menu"])

    private static let speechCs = LensSpeech(
        language: "cs-CZ",
        page: ["Dobře, přibliž, prosím": .zoomIn, "přibliž tabulku": .zoomIntoTable,
               "přibliž na levý horní roh": .zoomInto(.topLeft), "druhý nákres": .diagram(.second),
               "ten dole": .diagram(.bottom), "další stránka": .nextPage, "ukaž řádek E7": .showRow("e7")],
        task: ["Hotovo.": .complete, "přeskoč tenhle krok": .skip, "vrať se": .back],
        answer: ["další": .next, "skryj to": .close],
        cards: ["teď ne": .later, "přečti mi zprávu, prosím": .readIt],
        prompter: ["rychleji": .faster, "od začátku": .restart, "zastav": .stop],
        reopen: "ukaž to znovu", menu: "otevři nabídku",
        neither: ["přibliž zapojení", "až se příště uvidíme", "vrať se do kanceláře",
                  "ukaž mi schéma zapojení venkovní jednotky", "co je dnes na jídelním lístku"])

    private static let speechMi = LensSpeech(
        language: "mi-NZ",
        page: ["Ka pai, whakanuia, tēnā koa": .zoomIn, "whakanuia te tūtohi": .zoomIntoTable,
               "whakanuia te kokonga runga mauī": .zoomInto(.topLeft), "te hoahoa tuarua": .diagram(.second),
               "te mea o raro": .diagram(.bottom), "whārangi e whai ake": .nextPage,
               "whakaaturia te haupae E7": .showRow("e7")],
        task: ["Kua oti.": .complete, "pekea tēnei tūāoma": .skip, "hoki": .back],
        answer: ["panuku": .next, "hunaia tēnā": .close],
        cards: ["kaua ināianei": .later, "pānuitia mai te karere, tēnā koa": .readIt],
        prompter: ["kia tere ake": .faster, "mai i te tīmatanga": .restart, "kāti": .stop],
        reopen: "whakaaturia anō", menu: "whakaaturia te tahua",
        neither: ["whakanuia ngā waea", "āhea tāua ka tūtaki anō", "hoki ki te tari",
                  "whakaaturia mai te hoahoa waea o te waeine o waho", "he aha kei te rārangi kai i tēnei rā"])
    private static let speechSv = LensSpeech(
        language: "sv-SE",
        page: ["zooma in": .zoomIn,
               "zooma in på tabellen": .zoomIntoTable,
               "zooma in på övre vänstra hörnet": .zoomInto(.topLeft),
               "det andra diagrammet": .diagram(.second),
               "det nedre diagrammet": .diagram(.bottom),
               "nästa sida": .nextPage,
               "visa rad e7": .showRow("e7")],
        task: ["klart": .complete,
               "hoppa över": .skip,
               "gå tillbaka": .back],
        answer: ["nästa": .next,
                 "stäng": .close],
        cards: ["inte nu": .later,
                "läs meddelandet": .readIt],
        prompter: ["snabbare": .faster,
                   "börja om": .restart,
                   "stoppa telepromptern": .stop],
        reopen: "visa svaret igen", menu: "öppna menyn",
        neither: ["nästa vecka åker vi till stockholm", "jag måste stänga fönstret i köket",
                  "det var klart väder igår", "till höger om kyrkan ligger ett kafé", "vi tar det senare i veckan"])

    private static let speechDa = LensSpeech(
        language: "da-DK",
        page: ["zoom ind": .zoomIn,
               "zoom ind på tabellen": .zoomIntoTable,
               "zoom ind på øverste venstre hjørne": .zoomInto(.topLeft),
               "det andet diagram": .diagram(.second),
               "det nederste diagram": .diagram(.bottom),
               "næste side": .nextPage,
               "vis række E7": .showRow("e7")],
        task: ["færdig": .complete,
               "spring over": .skip,
               "tilbage": .back],
        answer: ["næste side": .next,
                 "luk": .close],
        cards: ["senere": .later,
                "læs den": .readIt],
        prompter: ["hurtigere": .faster,
                   "forfra": .restart,
                   "stop teleprompteren": .stop],
        reopen: "vis det igen", menu: "åbn menuen",
        neither: ["jeg er færdig med arbejdet klokken fem", "husk at lukke vinduet i aften",
                  "den næste bus kører om ti minutter", "drej til venstre ved kirken og så ligeud",
                  "vi kan tage den diskussion senere på ugen"])

    private static let speechNb = LensSpeech(
        language: "nb-NO",
        page: ["zoom inn": .zoomIn,
               "zoom inn på tabellen": .zoomIntoTable,
               "zoom inn på øverste venstre hjørne": .zoomInto(.topLeft),
               "det andre diagrammet": .diagram(.second),
               "den nederste tegningen": .diagram(.bottom),
               "neste side": .nextPage,
               "vis rad e7": .showRow("e7")],
        task: ["ferdig": .complete,
               "hopp over": .skip,
               "tilbake": .back],
        answer: ["neste side": .next,
                 "lukk": .close],
        cards: ["senere": .later,
                "les meldingen": .readIt],
        prompter: ["raskere": .faster,
                   "start på nytt": .restart,
                   "stopp teleprompteren": .stop],
        reopen: "vis det igjen", menu: "åpne menyen",
        neither: ["neste møte er klokka tre", "lukk døren etter deg når du går", "jeg kommer tilbake senere i kveld",
                  "kan du vise meg veien til venstre bygning", "vi kan hoppe over til naboen"])

    private static let speechFi = LensSpeech(
        language: "fi-FI",
        page: ["lähennä": .zoomIn,
               "lähennä taulukkoa": .zoomIntoTable,
               "zoomaa vasempaan yläkulmaan": .zoomInto(.topLeft),
               "toinen kaavio": .diagram(.second),
               "alempi kaavio": .diagram(.bottom),
               "seuraava sivu": .nextPage,
               "näytä rivi e7": .showRow("e7")],
        task: ["valmis": .complete,
               "ohita tämä vaihe": .skip,
               "edellinen vaihe": .back],
        answer: ["seuraava sivu": .next,
                 "sulje": .close],
        cards: ["myöhemmin": .later,
                "lue viesti": .readIt],
        prompter: ["nopeammin": .faster,
                   "aloita alusta": .restart,
                   "sulje teleprompteri": .stop],
        reopen: "näytä vastaus uudelleen", menu: "avaa valikko",
        neither: ["milloin seuraava juna lähtee", "olen jo valmis lähtemään huomenna", "voitko sulkea ikkunan",
                  "ravintolan valikko oli todella pitkä", "luin sen kirjan loppuun eilen illalla"])

    private static let speechTh = LensSpeech(
        language: "th-TH",
        page: ["ซูมเข้าหน่อย": .zoomIn,
               "ซูมที่ตาราง": .zoomIntoTable,
               "ซูมไปที่มุมซ้ายบน": .zoomInto(.topLeft),
               "แผนภาพที่สอง": .diagram(.second),
               "รูปด้านล่าง": .diagram(.bottom),
               "หน้าถัดไป": .nextPage,
               "แสดงแถว e7": .showRow("e7")],
        task: ["เสร็จแล้วครับ": .complete,
               "ข้ามขั้นตอนนี้": .skip,
               "ย้อนกลับ": .back],
        answer: ["หน้าต่อไป": .next,
                 "ปิดเลย": .close],
        cards: ["ไว้ทีหลัง": .later,
                "อ่านข้อความให้ฟัง": .readIt],
        prompter: ["เร็วขึ้นหน่อย": .faster,
                   "เริ่มจากต้น": .restart,
                   "หยุดเครื่องบอกบท": .stop],
        reopen: "ขอดูอีกที", menu: "เปิดเมนู",
        neither: ["บ้านหลังต่อไปอยู่ซอยไหน", "ร้านนี้ปิดกี่โมง", "ลูกทำการบ้านเสร็จแล้วหรือยัง",
                  "เลี้ยวซ้ายตรงแยกข้างหน้า", "เดี๋ยวฉันกลับบ้านก่อนนะ"])

    private static let speechId = LensSpeech(
        language: "id-ID",
        page: ["perbesar": .zoomIn,
               "perbesar tabel": .zoomIntoTable,
               "perbesar kiri atas": .zoomInto(.topLeft),
               "diagram kedua": .diagram(.second),
               "diagram yang di bawah": .diagram(.bottom),
               "halaman berikutnya": .nextPage,
               "tampilkan baris e7": .showRow("e7")],
        task: ["selesai": .complete,
               "lewati langkah ini": .skip,
               "langkah sebelumnya": .back],
        answer: ["berikutnya": .next,
                 "tutup": .close],
        cards: ["nanti saja": .later,
                "bacakan pesannya": .readIt],
        prompter: ["lebih cepat": .faster,
                   "mulai dari awal": .restart,
                   "hentikan teleprompter": .stop],
        reopen: "tampilkan jawabannya lagi", menu: "buka menu",
        neither: ["tutup toko itu jam berapa", "aku mau belok kiri di depan", "sudah selesai belum pekerjaan rumahmu",
                  "bagaimana cara memperbesar foto di ponsel", "nanti malam kita makan di mana"])

    private static let speechMs = LensSpeech(
        language: "ms-MY",
        page: ["zum masuk": .zoomIn,
               "zum ke jadual": .zoomIntoTable,
               "zum ke penjuru atas kiri": .zoomInto(.topLeft),
               "rajah kedua": .diagram(.second),
               "rajah di bawah": .diagram(.bottom),
               "halaman seterusnya": .nextPage,
               "tunjukkan baris E7": .showRow("e7")],
        task: ["dah siap": .complete,
               "langkau langkah ini": .skip,
               "langkah sebelumnya": .back],
        answer: ["seterusnya": .next,
                 "tutup": .close],
        cards: ["nanti": .later,
                "baca mesej": .readIt],
        prompter: ["laju sikit": .faster,
                   "mula semula": .restart,
                   "berhenti": .stop],
        reopen: "tunjukkan semula", menu: "buka menu",
        neither: ["lepas ni saya nak balik rumah", "tolong tutup pintu bilik", "kedai itu di sebelah kiri jalan",
                  "halaman rumah saya perlu disapu", "harga minyak naik lagi minggu ini"])

    private static let speechRu = LensSpeech(
        language: "ru-RU",
        page: ["Приблизь, пожалуйста": .zoomIn, "увеличь таблицу": .zoomIntoTable,
               "увеличь левый верхний угол": .zoomInto(.topLeft), "вторая схема": .diagram(.second),
               "нижний рисунок": .diagram(.bottom), "следующая страница": .nextPage,
               "покажи строку E7": .showRow("e7")],
        task: ["готово": .complete, "пропусти этот шаг": .skip, "назад": .back],
        answer: ["дальше": .next, "убери это": .close],
        cards: ["не сейчас": .later, "прочитай сообщение": .readIt],
        prompter: ["быстрее": .faster, "начни сначала": .restart, "стоп": .stop],
        reopen: "покажи ещё раз", menu: "открой меню",
        neither: ["приблизь проводку", "в следующий раз увидимся", "назад в офис",
                  "покажи электрическую схему наружного блока", "что сегодня в меню"])

    private static let speechUk = LensSpeech(
        language: "uk-UA",
        page: ["Наблизь, будь ласка": .zoomIn, "збільш таблицю": .zoomIntoTable,
               "збільш лівий верхній кут": .zoomInto(.topLeft), "друга схема": .diagram(.second),
               "нижній малюнок": .diagram(.bottom), "наступна сторінка": .nextPage,
               "покажи рядок E7": .showRow("e7")],
        task: ["готово": .complete, "пропусти цей крок": .skip, "назад": .back],
        answer: ["далі": .next, "прибери це": .close],
        cards: ["не зараз": .later, "прочитай повідомлення": .readIt],
        prompter: ["швидше": .faster, "почни спочатку": .restart, "стоп": .stop],
        reopen: "покажи ще раз", menu: "відкрий меню",
        neither: ["наблизь проводку", "наступного разу побачимося", "назад в офіс",
                  "покажи електричну схему зовнішнього блока", "що сьогодні в меню"])

    private static let speechAr = LensSpeech(
        language: "ar-SA",
        page: ["كبر من فضلك": .zoomIn, "كبر الجدول": .zoomIntoTable,
               "كبر الزاوية العلوية اليسرى": .zoomInto(.topLeft), "الرسم الثاني": .diagram(.second),
               "المخطط السفلي": .diagram(.bottom), "الصفحة التالية": .nextPage, "اعرض الصف E7": .showRow("e7")],
        task: ["انتهيت": .complete, "تجاوز هذه الخطوة": .skip, "ارجع": .back],
        answer: ["التالي": .next, "أخف هذا": .close],
        cards: ["ليس الآن": .later, "اقرأ لي الرسالة": .readIt],
        prompter: ["أسرع": .faster, "ابدأ من جديد": .restart, "توقف": .stop],
        reopen: "أرني الإجابة", menu: "افتح القائمة",
        neither: ["كبر الأسلاك", "في المرة التالية سنلتقي", "ارجع إلى المكتب الرئيسي",
                  "أرني مخطط الأسلاك للوحدة الخارجية", "ماذا يوجد في قائمة الطعام"])

    private static let speechUr = LensSpeech(
        language: "ur-PK",
        page: ["زوم ان کرو پلیز": .zoomIn, "ٹیبل پر زوم کرو": .zoomIntoTable,
               "اوپر بائیں کونے پر زوم کریں": .zoomInto(.topLeft), "دوسرا ڈایاگرام": .diagram(.second),
               "نیچے والا": .diagram(.bottom), "اگلا صفحہ": .nextPage, "قطار E7 دکھاؤ": .showRow("e7")],
        task: ["ہو گیا": .complete, "یہ قدم چھوڑ دو": .skip, "واپس جاؤ": .back],
        answer: ["اگلا": .next, "اسے ہٹا دو": .close],
        cards: ["ابھی نہیں": .later, "پیغام پڑھ کر سناؤ": .readIt],
        prompter: ["اور تیز": .faster, "شروع سے": .restart, "رکو": .stop],
        reopen: "جواب دکھاؤ", menu: "مینو کھولو",
        neither: ["تاروں پر زوم کرو", "اگلی بار ملیں گے", "دفتر واپس جاؤ",
                  "باہر والے یونٹ کی وائرنگ کا ڈایاگرام دکھاؤ", "آج مینو میں کیا ہے"])

    private static let speechHi = LensSpeech(
        language: "hi-IN",
        page: ["ज़ूम इन करो प्लीज़": .zoomIn, "टेबल पर ज़ूम करो": .zoomIntoTable,
               "ऊपर बाएँ कोने पर ज़ूम करें": .zoomInto(.topLeft), "दूसरा डायग्राम": .diagram(.second),
               "नीचे वाला": .diagram(.bottom), "अगला पेज": .nextPage, "पंक्ति E7 दिखाओ": .showRow("e7")],
        task: ["हो गया": .complete, "यह स्टेप छोड़ दो": .skip, "वापस जाओ": .back],
        answer: ["अगला": .next, "इसे हटा दो": .close],
        cards: ["अभी नहीं": .later, "मैसेज पढ़कर सुनाओ": .readIt],
        prompter: ["और तेज़": .faster, "शुरू से": .restart, "रुको": .stop],
        reopen: "जवाब दिखाओ", menu: "मेनू खोलो",
        neither: ["तारों पर ज़ूम करो", "अगली बार मिलेंगे", "दफ़्तर वापस जाओ",
                  "बाहर वाली यूनिट की वायरिंग का डायग्राम दिखाओ", "आज मेनू में क्या है"])

    private static let speechHe = LensSpeech(
        language: "he-IL",
        page: ["תגדיל בבקשה": .zoomIn, "תגדילי את הטבלה": .zoomIntoTable,
               "תגדיל את הפינה השמאלית העליונה": .zoomInto(.topLeft), "התרשים השני": .diagram(.second),
               "השרטוט התחתון": .diagram(.bottom), "העמוד הבא": .nextPage, "תראה לי את שורה E7": .showRow("e7")],
        task: ["סיימתי": .complete, "תדלגי על השלב הזה": .skip, "תחזור": .back],
        answer: ["הבא": .next, "תסתיר את זה": .close],
        cards: ["לא עכשיו": .later, "תקריא לי את ההודעה": .readIt],
        prompter: ["יותר מהר": .faster, "תתחיל מההתחלה": .restart, "עצור": .stop],
        reopen: "תראי לי את התשובה", menu: "תפתחי תפריט",
        neither: ["תגדיל את החיווט", "בפעם הבאה שניפגש", "תחזור למשרד",
                  "תראה לי את תרשים החיווט של היחידה החיצונית", "מה יש היום בתפריט"])

    private static let speechKo = LensSpeech(
        language: "ko-KR",
        page: ["확대해 줘": .zoomIn, "표를 확대해 줘": .zoomIntoTable, "왼쪽 위 확대해 줘": .zoomInto(.topLeft),
               "두 번째 그림": .diagram(.second), "맨 아래 그림": .diagram(.bottom),
               "다음 페이지": .nextPage, "E7 행 보여 줘": .showRow("e7")],
        task: ["다 했어": .complete, "이 단계 건너뛰어 줘": .skip, "뒤로": .back],
        answer: ["다음": .next, "치워 줘": .close],
        cards: ["나중에": .later, "메시지 읽어 줘": .readIt],
        prompter: ["더 빨리": .faster, "처음부터 다시": .restart, "그만": .stop],
        reopen: "답변 다시 보여 줘", menu: "메뉴 열어 줘",
        neither: ["배선 확대해 줘", "다음에 또 만나", "사무실로 뒤로 가",
                  "실외기 배선도를 찾아서 보여 줄래", "오늘 메뉴가 뭐야"])

    private static let speechJa = LensSpeech(
        language: "ja-JP",
        page: ["拡大してください": .zoomIn, "表を拡大して": .zoomIntoTable, "左上にズームして": .zoomInto(.topLeft),
               "二番目の図": .diagram(.second), "下の図面": .diagram(.bottom), "次のページ": .nextPage,
               "E7の行を見せて": .showRow("e7")],
        task: ["終わりました。": .complete, "この手順を飛ばして": .skip, "戻って": .back],
        answer: ["次へ": .next, "それを消して": .close],
        cards: ["あとで": .later, "メッセージを読み上げて": .readIt],
        prompter: ["もっと速く": .faster, "最初から": .restart, "止めて": .stop],
        reopen: "答えをもう一度見せて", menu: "メニューを開いて",
        neither: ["配線を拡大して", "次に会うのはいつですか", "事務所に戻って電話して",
                  "室外機の配線図のある説明書を見せて", "今日のメニューは何ですか"])

    private static let speechZhCn = LensSpeech(
        language: "zh-CN",
        page: ["请放大": .zoomIn, "放大表格": .zoomIntoTable, "把左上角放大": .zoomInto(.topLeft),
               "第二张图": .diagram(.second), "下面的图": .diagram(.bottom), "下一页": .nextPage,
               "显示E7行": .showRow("e7")],
        task: ["做完了": .complete, "跳过这一步": .skip, "返回": .back],
        answer: ["下一个": .next, "收起来": .close],
        cards: ["稍后": .later, "把消息念给我听": .readIt],
        prompter: ["快一点": .faster, "从头开始": .restart, "停": .stop],
        reopen: "再给我看一次", menu: "打开菜单",
        neither: ["放大接线部分看看", "下一次见面是什么时候", "回去办公室",
                  "给我看室外机的接线图在说明书哪一页", "今天菜单上有什么"])

    private static let speechZhTw = LensSpeech(
        language: "zh-TW",
        page: ["請放大": .zoomIn, "放大表格": .zoomIntoTable, "把左上角放大": .zoomInto(.topLeft),
               "第二張圖": .diagram(.second), "下一頁": .nextPage, "顯示E7行": .showRow("e7")],
        task: ["完成了": .complete, "跳過這一步": .skip, "返回": .back],
        answer: ["下一個": .next, "收起來": .close],
        cards: ["稍後": .later, "把消息念給我聽": .readIt],
        prompter: ["快一點": .faster, "從頭開始": .restart, "停": .stop],
        reopen: "再給我看一次", menu: "打開選單",
        neither: ["放大接線部分看看", "下一次見面是什麼時候", "今天菜單上有什麼"])

    private static let speechYue = LensSpeech(
        language: "zh-HK",
        page: ["唔該放大": .zoomIn, "放大個表": .zoomIntoTable, "將左上角放大": .zoomInto(.topLeft),
               "第二幅圖": .diagram(.second), "最下面嗰幅": .diagram(.bottom), "下一頁": .nextPage,
               "顯示E7嗰行": .showRow("e7")],
        task: ["搞掂": .complete, "跳過呢步": .skip, "返去": .back],
        answer: ["下一個": .next, "收埋佢": .close],
        cards: ["遲啲先": .later, "將訊息讀俾我聽": .readIt],
        prompter: ["快啲": .faster, "由頭開始": .restart, "停": .stop],
        reopen: "再俾我睇一次", menu: "打開選單",
        neither: ["放大接線嗰度睇吓", "下一次幾時見面", "返去公司",
                  "俾我睇室外機嘅接線圖喺說明書邊一頁", "今日餐牌有咩食"])

    private static let speech = [
        speechNl, speechEs, speechPt, speechPtPT, speechFr, speechIt, speechHu, speechDe, speechPl, speechCs, speechMi,
        speechSv, speechDa, speechNb, speechFi, speechTh, speechId, speechMs,
        speechRu, speechUk, speechAr, speechUr, speechHi, speechHe, speechKo, speechJa, speechZhCn, speechZhTw, speechYue,
    ]

    /// "zh-TW" and "zh-CN" are read from one row, in both scripts.
    func testEveryLanguageWithASheetIsHere() {
        XCTAssertEqual(Set(Self.speech.map {
            CommandPhrases.writesCantonese($0.language) ? CommandPhrases.cantoneseRow : CommandPhrases.languageCode($0.language)
        }), Set(languages))
        XCTAssertEqual(languages.count, 27)
    }

    func testTheLensInEachLanguage() {
        for speech in Self.speech {
            let language = speech.language
            for (said, command) in speech.page {
                XCTAssertEqual(HUDPageCommand.parse(said, language: language), command, "\(language): \(said)")
            }
            for (said, command) in speech.task {
                XCTAssertEqual(HUDVoiceCommand.parse(said, language: language), command, "\(language): \(said)")
            }
            for (said, command) in speech.answer {
                XCTAssertEqual(HUDAnswerVoiceCommand.parse(said, language: language), command, "\(language): \(said)")
            }
            for (said, command) in speech.cards {
                XCTAssertEqual(PreparedCardVoiceCommand.parse(said, language: language), command, "\(language): \(said)")
            }
            for (said, command) in speech.prompter {
                XCTAssertEqual(TeleprompterCommand.parse(said, language: language), command, "\(language): \(said)")
            }
            XCTAssertTrue(HUDReopenCommand.matches(speech.reopen, language: language), "\(language): \(speech.reopen)")
            XCTAssertTrue(HUDLauncher.isOpenCommand(speech.menu, language: language), "\(language): \(speech.menu)")
        }
    }

    func testAnOrdinarySentenceIsNoLensCommand() {
        for speech in Self.speech {
            for text in speech.neither { assertNothing(text, speech.language) }
        }
    }

    /// Another language's words are nobody's here, and English is heard beside every language.
    func testOnlyTheRecognisersLanguageAndEnglishAreHeard() {
        for speech in Self.speech {
            for text in [speech.reopen, speech.menu] + Array(speech.page.keys) + Array(speech.cards.keys) {
                assertNothing(text, "en-US")
            }
            XCTAssertEqual(HUDPageCommand.parse("okay, zoom in on the bottom right please", language: speech.language),
                           .zoomInto(.bottomRight), speech.language)
            XCTAssertEqual(HUDVoiceCommand.parse("skip this step", language: speech.language), .skip, speech.language)
            XCTAssertEqual(TeleprompterCommand.parse("from the top", language: speech.language), .restart, speech.language)
            XCTAssertTrue(HUDReopenCommand.matches("show that again", language: speech.language), speech.language)
        }
        for language in ["zh-HK", "yue-HK"] {
            assertNothing("給我看我的一天", language)  // the Mandarin row's
            XCTAssertTrue(HUDLauncher.isOpenCommand("open the menu", language: language), language)
        }
    }

    private func assertNothing(_ text: String, _ language: String, line: UInt = #line) {
        let place = "\(language): \(text)"
        XCTAssertNil(HUDPageCommand.parse(text, language: language), place, line: line)
        XCTAssertNil(HUDVoiceCommand.parse(text, language: language), place, line: line)
        XCTAssertNil(HUDAnswerVoiceCommand.parse(text, language: language), place, line: line)
        XCTAssertNil(PreparedCardVoiceCommand.parse(text, language: language), place, line: line)
        XCTAssertNil(TeleprompterCommand.parse(text, language: language), place, line: line)
        XCTAssertNil(HUDReadingCommand.parse(text, language: language), place, line: line)
        XCTAssertNil(HUDMenuVoiceCommand.parse(text, language: language), place, line: line)
        XCTAssertFalse(HUDReopenCommand.matches(text, language: language), place, line: line)
        XCTAssertFalse(HUDLauncher.isOpenCommand(text, language: language), place, line: line)
        XCTAssertFalse(HUDLauncher.isTodayCommand(text, language: language), place, line: line)
        XCTAssertFalse(HUDRouter.isStopClipCommand(text, language: language), place, line: line)
    }

    // MARK: - What can be named

    /// Every way to ask for a place works with a place, and every place with a way to ask.
    func testEveryPlaceAndPositionCanBeNamed() throws {
        let places: [Group: HUDPageCommand] = [
            .placeTable: .zoomIntoTable, .placeDiagram: .zoomIntoDiagram, .placeTopLeft: .zoomInto(.topLeft),
            .placeTop: .zoomInto(.top), .placeTopRight: .zoomInto(.topRight), .placeLeft: .zoomInto(.left),
            .placeMiddle: .zoomInto(.centre), .placeRight: .zoomInto(.right), .placeBottomLeft: .zoomInto(.bottomLeft),
            .placeBottom: .zoomInto(.bottom), .placeBottomRight: .zoomInto(.bottomRight),
        ]
        let positions: [Group: HUDPageCommand] = [
            .positionTop: .diagram(.top), .positionBottom: .diagram(.bottom), .positionLeft: .diagram(.left),
            .positionRight: .diagram(.right), .positionFirst: .diagram(.first), .positionSecond: .diagram(.second),
            .positionThird: .diagram(.third), .positionLast: .diagram(.last),
        ]
        for language in languages + ["en"] {
            let groups = try XCTUnwrap(table.rows[language]).groups
            for (gap, names) in [(Group.pageZoomInto, places), (.pageDiagramAt, positions)] {
                let ways = try XCTUnwrap(groups[gap]).phrases, way = try XCTUnwrap(ways.first)
                for (group, command) in names {
                    for name in try XCTUnwrap(groups[group]).phrases {
                        let said = way.replacingOccurrences(of: "…", with: name)
                        XCTAssertEqual(HUDPageCommand.parse(said, language: language), command, "\(language): \(said)")
                    }
                }
                let (group, command) = try XCTUnwrap(names.first { $0.key == .placeTable || $0.key == .positionBottom })
                let name = try XCTUnwrap(groups[group]?.phrases.first)
                for way in ways {
                    let said = way.replacingOccurrences(of: "…", with: name)
                    XCTAssertEqual(HUDPageCommand.parse(said, language: language), command, "\(language): \(said)")
                }
            }
        }
    }

    /// The page's positions are said in the words a request for a drawing is read in.
    func testTheEnglishPositionsAreTheOnesARequestIsReadIn() {
        let english = table.rows["en"]?.groups ?? [:]
        let groups: [Group: PageFigurePosition] = [
            .positionTop: .top, .positionBottom: .bottom, .positionLeft: .left, .positionRight: .right,
            .positionFirst: .first, .positionSecond: .second, .positionThird: .third, .positionLast: .last,
        ]
        for (group, position) in groups {
            for word in english[group]?.phrases ?? [] where !word.contains(" ") {
                XCTAssertEqual(PageFigurePosition(word: word), position, word)
            }
        }
    }

    /// The menu's and the day's words are the launcher's, though they begin as a row's name does.
    func testARowsNameIsNoOtherCommand() {
        for language in languages {
            for group in [Group.menuOpen, .showToday, .briefing, .showAnswerAgain, .readEarlier, .readLatest] {
                for phrase in table.rows[language]?.groups[group]?.phrases ?? [] {
                    XCTAssertNil(HUDPageCommand.parse(phrase, language: language), "\(language): \(phrase)")
                }
            }
        }
        XCTAssertNil(HUDPageCommand.parse("E7とE8とE9とE10の全部の行を見せて", language: "ja-JP"), "too long for a name")
    }

    // MARK: - The table

    func testEveryLensGroupIsInEveryRowWithASheet() {
        let groups = Set(CommandPhrases.lensRecipe.keys)
        XCTAssertEqual(groups, Set(CommandPhrases.englishLensGroups.keys))
        XCTAssertFalse(groups.contains { $0.view == nil })
        XCTAssertEqual(Set(groups.compactMap(\.view)), Set(LensView.allCases))
        XCTAssertEqual(Set(CommandPhrases.lensRecipe.values.joined()), Set(CommandPhrases.LensWord.allCases))
        for language in languages + ["en"] {
            for group in groups {
                XCTAssertEqual(table.rows[language]?.groups[group]?.phrases.isEmpty, false, "\(language): \(group.name)")
            }
        }
    }

    /// Two commands may share a phrase only when they are never listened for at once. A phrase with a
    /// gap is not the same as one without. A procedure's step words and "what was that" are the lens's
    /// own on purpose: they are read first only while a procedure runs or just after a quiet turn.
    func testNoTwoCommandsOfAViewShareAPhrase() {
        struct Said: Hashable { let units: [String]; let hasGap: Bool }
        for (language, row) in table.rows {
            var commands: [LensView: [Said: Group]] = [:]
            var features: [Said: Group] = [:]
            for groups in language == "en" ? [row.groups] : [row.groups, CommandPhrases.shipped.rows["en"]?.groups ?? [:]] {
                for (group, set) in groups {
                    for phrase in set.phrases {
                        let said = Said(units: PhraseMatcher.units(phrase, unspaced: row.isUnspaced), hasGap: phrase.contains("…"))
                        if let view = group.view {
                            let other = commands[view, default: [:]].updateValue(group, forKey: said)
                            XCTAssertTrue(other == nil || other == group, "\(language): \(phrase), \(group.name) and \(other?.name ?? "")")
                        } else if group.tier == .feature, ![.stepNext, .stepRepeat, .whatWasThat].contains(group) {
                            features[said] = group
                        }
                    }
                }
            }
            for view in LensView.allCases where view != .places && view != .positions {
                for (said, group) in commands[view] ?? [:] {
                    XCTAssertNil(features[said], "\(language): \(said.units), read before \(group.name)")
                    if view != .anywhere {
                        XCTAssertNil(commands[.anywhere]?[said], "\(language): \(said.units), \(group.name)")
                    }
                }
            }
        }
    }

    /// Narration is read first, anywhere in what was said.
    func testNoLensPhraseHoldsANarrationCommand() {
        for language in languages + ["en"] {
            let phrases = CommandPhrases.lensRecipe.keys.flatMap { table.rows[language]?.groups[$0]?.phrases ?? [] }
            for phrase in Set(phrases) {
                XCTAssertNil(AssistiveRouter.narrationCommand(in: phrase, language: language), "\(language): \(phrase)")
            }
        }
    }

    // MARK: - Left in English

    /// The cards read aloud take English only (Plan OV, tier 3), so a lens word in another language is
    /// not one of theirs. So do a procedure's yes and no (`ProcedureStepPhraseTests`).
    func testTheAnswersThatNeedConsentStayEnglish() {
        XCTAssertEqual(PreparedCardSpokenStack.Answer.parse("send it on my phone"), .yes)
        XCTAssertNil(PreparedCardSpokenStack.Answer.parse("envíalo desde mi teléfono"))
    }
}
