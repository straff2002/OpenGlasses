import XCTest
@testable import OpenGlasses

/// Plan NH (owner 2026-12-26): quick help seeing is free for everyone; everything else counts.
final class QuickHelpTurnRecognizerTests: XCTestCase {

    func testQuickHelpIsRecognised() {
        for said in ["Read this.", "What does this label say?", "What do you see?", "What\u{2019}s in front of me?",
                     "Hey, what's this?", "What colour is my shirt?", "What color is it", "Which banknote is this?",
                     "Find my keys", "Where are my glasses?", "What's around me?", "Is there a step?"] {
            XCTAssertTrue(QuickHelpTurnRecognizer.isQuickHelp(said), said)
        }
    }

    func testQuickHelpIsRecognisedInTheAppsLanguages() {
        for said in ["¿Qué ves?", "¿Qué dice esto?", "Que vois-tu ?", "Di che colore è?", "Was siehst du?",
                     "Welche Farbe hat das?", "Wo sind meine Schlüssel?", "Lies mir das bitte vor", "Was steht hier?", "Was ist das?",
                     "Co widzisz?", "Jakiego to jest koloru?", "Gdzie mam klucze?", "Przeczytaj mi to.", "Co tu jest napisane?", "Co to jest?",
                     "Wat zie je?", "Lees dit voor", "O que você vê?", "Mit látsz?", "Какого цвета это?",
                     "Якого кольору це?",
                     "Vad är det här?", "vad ser du", "vad kan du se", "vad tittar jag på",
                     "Hvad er det?", "hvad ser du", "hvad kan du se", "hvad kigger jeg på",
                     "Hva er dette?", "hva ser du", "hva kan du se", "hva ser jeg på",
                     "Mikä tämä on?", "mitä näet", "mitä sinä näet", "mitä sä näet",
                     "นี่คืออะไร?", "คุณเห็นอะไร", "ตอนนี้เห็นอะไร", "มองเห็นอะไรบ้าง",
                     "Apa ini?", "apa yang kamu lihat", "apa yang anda lihat", "kamu lihat apa",
                     "Apa ini?", "apa awak nampak", "apa yang awak nampak", "apa anda nampak",
                     "Co vidíš?", "Jakou to má barvu?",
                     "Kde mám klíče?", "Přečti mi tohle.", "Co je tady napsáno?", "Co to je?", "ماذا ترى؟", "کیا لکھا ہے؟", "यहाँ क्या लिखा है।", "यह किस रंग का है?",
                     "मेरी चाबी कहां है?", "यह क्या है।", "מה כתוב כאן?", "これは何色ですか？",
                     "이거 읽어 줘", "这是什么？", "這是什麼顏色？",
                     "He aha tēnei?", "He aha tau e kite ana?", "Kei hea aku kī?", "Pānuitia mai tēnei.", "He aha te tae o taku hāte?"] {
            XCTAssertTrue(QuickHelpTurnRecognizer.isQuickHelp(said), said)
        }
    }

    func testEverythingElseCounts() {
        for said in ["", "What's the weather tomorrow?", "What's this week's weather?", "Read my messages",
                     "Read my email", "Help me find a hotel in Rome", "Tell me a story", "Describe the French Revolution",
                     "Plan my week", "Zoek een restaurant voor mij", "Прочитай мои сообщения", "Přečti mi zprávy",
                     "Lies meine Nachrichten vor", "Such mir ein Hotel in Rom", "Wie wird morgen das Wetter?",
                     "Przeczytaj moje wiadomości", "Znajdź mi hotel w Rzymie", "Jaka będzie jutro pogoda?",
                     "hur blir vädret imorgon", "läs mina mejl", "vad står det i min kalender",
                     "hvad er klokken", "hvordan bliver vejret i morgen", "læs mine beskeder",
                     "hva blir været i morgen", "sett en nedtelling på ti minutter", "ring mamma",
                     "mitä kello on", "lue minulle uutiset", "mikä on suomen pääkaupunki",
                     "ตั้งปลุกเจ็ดโมงเช้า", "พรุ่งนี้ฝนจะตกไหม", "ส่งข้อความหาแม่ว่าจะกลับช้า",
                     "ingatkan aku minum obat jam delapan", "berapa hasil dua belas kali tujuh", "ceritakan sebuah lelucon tentang kucing",
                     "pukul berapa sekarang", "ingatkan saya telefon emak petang esok", "apa itu inflasi dalam ekonomi",
                     "Najdi mi hotel v Římě", "Jaké bude zítra počasí?",
                     "मेरे संदेश पढ़ो", "कल मौसम कैसा रहेगा?", "रोम में होटल ढूँढो", "帮我找一家餐厅",
                     "レストランを探して", "Pānuitia aku karere", "He aha te huarere āpōpō?", "Kimihia he wharekai"] {
            XCTAssertFalse(QuickHelpTurnRecognizer.isQuickHelp(said), said)
        }
    }
}
