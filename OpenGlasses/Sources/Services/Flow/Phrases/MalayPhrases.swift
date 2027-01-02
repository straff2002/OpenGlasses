// Written from docs/plans/OV-phrase-sheets/ms.json by write-rows.py. Change the sheet, not this.

/// What a Malay speaker says for the everyday commands and the features (Plan OV).
enum MalayPhrases {
    typealias PhraseSet = CommandPhrases.PhraseSet

    static let row = CommandPhrases.Row(
        questionLeadIns: [
            "macam mana", "bagaimana", "kenapa", "mengapa", "apa jadi kalau", "apa akan jadi kalau",
            "apa berlaku kalau", "apa maksud", "apa fungsi", "boleh ke kalau", "adakah", "tahu tak cara",
            "awak tahu macam mana", "apa cara terbaik", "cara nak", "jangan",
        ],
        wordsBefore: [
            "ok", "okey", "okay", "hey", "hei", "hai", "ya", "baik", "baiklah", "jadi", "sekarang",
            "tolong", "sila", "cuba", "jom", "um", "boleh", "boleh tak", "boleh awak", "awak", "eh",
        ],
        wordsAfter: ["tolong", "ya", "sekarang", "lah", "dulu", "terima kasih", "boleh tak"],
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
        .next: ["seterusnya", "yang seterusnya", "berikutnya", "lepas ni"],
        .nextPage: [
            "halaman seterusnya", "muka surat seterusnya", "halaman berikutnya", "muka surat berikutnya",
        ],
        .nextLine: ["baris seterusnya", "baris berikutnya", "ayat seterusnya"],
        .nextCard: ["kad seterusnya", "kad berikutnya", "tunjuk kad seterusnya"],
        .done: [
            "selesai", "dah selesai", "sudah selesai", "dah siap", "sudah siap", "siap",
            "tandakan selesai", "langkah seterusnya",
        ],
        .skip: [
            "langkau", "langkau ini", "langkau langkah ini", "langkau yang ini", "skip yang ni",
        ],
        .back: ["balik", "kembali", "pergi balik", "sebelumnya", "undur"],
        .previousPage: [
            "halaman sebelumnya", "muka surat sebelumnya", "halaman sebelum", "muka surat sebelum",
        ],
        .previousLine: ["baris sebelumnya", "baris sebelum", "ayat sebelumnya"],
        .previousCard: ["kad sebelumnya", "kad sebelum"],
        .previousStep: ["langkah sebelumnya", "langkah sebelum", "balik satu langkah"],
        .briefing: [
            "apa yang baharu", "apa yang baru", "ada apa yang baru", "ada apa apa yang baru",
            "beri saya taklimat", "taklimat saya", "ada apa apa untuk saya", "apa yang dah sedia",
            "apa seterusnya",
        ],
        .close: ["tutup", "tutup ini", "tutup itu", "tutup ni", "tutup tu"],
        .hide: ["sembunyikan", "sembunyikan itu", "sorokkan", "alihkan itu"],
        .clear: ["kosongkan", "kosongkan paparan", "bersihkan paparan"],
        .closePage: ["tutup halaman", "tutup muka surat"],
        .exit: ["keluar", "batal", "batalkan", "keluar dari menu"],
        .showAnswerAgain: [
            "tunjukkan semula", "tunjuk semula", "tunjukkan lagi sekali", "tunjukkan jawapan",
            "tunjukkan jawapan itu", "tunjukkan jawapan semula", "tunjukkan jawapan terakhir",
            "balik ke jawapan", "kembali ke jawapan", "tunjukkan perbualan", "bawa balik jawapan",
        ],
        .earlierAnswer: [
            "jawapan sebelumnya", "jawapan sebelum", "jawapan yang lebih awal",
            "tunjukkan jawapan sebelumnya", "jawapan sebelum itu",
        ],
        .latestAnswer: [
            "jawapan terkini", "jawapan terbaharu", "jawapan terbaru", "tunjukkan jawapan terkini",
            "yang terkini",
        ],
        .sayAgain: [
            "cakap sekali lagi", "cakap lagi sekali", "ulang jawapan", "sebut sekali lagi",
            "ulang apa awak cakap",
        ],
        .openMenu: ["buka menu", "menu", "tunjukkan menu", "tunjuk menu", "bukakan menu"],
        .showToday: [
            "tunjukkan hari saya", "tunjuk hari saya", "tunjukkan hari ini", "tunjuk jadual hari ini",
        ],
        .stop: ["berhenti", "henti", "hentikan"],
        .stopVideo: [
            "hentikan video", "berhenti video", "henti video", "stop video tu", "tutup video",
        ],
        .stopTeleprompter: [
            "hentikan teleprompter", "tutup teleprompter", "henti teleprompter", "keluar teleprompter",
        ],
        .dismiss: ["abaikan", "abaikan ini", "abaikan itu", "ketepikan"],
        .later: ["nanti", "kemudian", "bukan sekarang", "ingatkan saya nanti", "lain kali"],
        .notUseful: [
            "tidak berguna", "tak berguna", "tak membantu", "tidak membantu", "yang ini tak berguna",
        ],
        .readMessage: [
            "baca mesej", "baca", "bacakan", "baca mesej itu", "bacakan mesej", "bacakan kepada saya",
        ],
        .sendOnPhone: [
            "hantar pada telefon", "hantar di telefon saya", "hantar guna telefon saya",
            "letak pada telefon saya", "sediakan pada telefon saya",
        ],
        .pause: ["jeda", "tunggu", "tunggu sekejap", "berhenti sekejap", "pause dulu"],
        .resume: ["sambung", "teruskan", "sambung semula", "jalan terus"],
        .restart: [
            "mula semula", "dari mula", "dari awal", "mulakan semula", "balik ke permulaan",
        ],
        .faster: ["laju sikit", "lebih laju", "cepat sikit", "lebih cepat", "lajukan"],
        .slower: [
            "perlahan sikit", "lebih perlahan", "perlahankan", "slow sikit", "terlalu laju",
        ],
        .zoomIn: ["zum masuk", "zum dekat", "dekatkan", "besarkan", "zum in"],
        .zoomOut: ["zum keluar", "jauhkan", "kecilkan", "zum out"],
        .wholePage: [
            "seluruh halaman", "halaman penuh", "muka surat penuh", "tunjukkan seluruh halaman",
            "seluruh muka surat",
        ],
        .up: ["atas", "naik", "ke atas"],
        .down: ["bawah", "turun", "ke bawah"],
        .left: ["kiri", "ke kiri"],
        .right: ["kanan", "ke kanan"],
        .topLeft: ["atas kiri", "kiri atas", "penjuru atas kiri", "sudut atas kiri"],
        .topRight: ["atas kanan", "kanan atas", "penjuru atas kanan", "sudut atas kanan"],
        .bottomLeft: ["bawah kiri", "kiri bawah", "penjuru bawah kiri", "sudut bawah kiri"],
        .bottomRight: ["bawah kanan", "kanan bawah", "penjuru bawah kanan", "sudut bawah kanan"],
        .nextDiagram: [
            "rajah seterusnya", "rajah berikutnya", "rajah lain", "rajah yang lain", "lukisan seterusnya",
            "gambar rajah seterusnya",
        ],
        .showPage: [
            "tunjukkan halaman", "halaman", "tunjukkan muka surat", "muka surat", "tunjukkan gambar",
            "gambar",
        ],
        .readPage: ["baca", "baca ini", "baca teks", "baca teks itu", "tunjukkan teks", "teks"],
        .closeUp: [
            "tengok dekat", "lihat dekat", "pandangan dekat", "tengok lebih dekat",
            "lihat dengan lebih dekat",
        ],
        .rightHalf: ["separuh kanan", "bahagian kanan", "tunjukkan separuh kanan"],
        .leftHalf: ["separuh kiri", "bahagian kiri", "tunjukkan separuh kiri"],
        .goToBottom: [
            "pergi ke bawah", "ke bahagian bawah", "bahagian bawah halaman", "hujung halaman",
            "pergi ke hujung halaman", "paling bawah",
        ],
        .rows: [
            "tunjukkan baris", "baris jadual", "tunjukkan baris jadual", "baca jadual",
            "tunjukkan jadual sebagai baris",
        ],
        .showRow: ["tunjukkan baris …", "tunjuk baris …", "tunjukkan …", "tunjuk …"],
        .zoomInto: ["zum ke …", "zum masuk ke …", "zum dekat ke …", "besarkan …", "dekatkan …"],
        .diagramAt: ["rajah …", "rajah di …", "rajah yang …", "lukisan …", "yang di …"],
        .placeTable: ["jadual"],
        .placeDiagram: ["rajah", "gambar rajah", "lukisan", "gambar"],
        .placeTop: ["atas", "bahagian atas", "tengah atas"],
        .placeLeft: ["kiri", "sebelah kiri"],
        .placeMiddle: ["tengah", "bahagian tengah"],
        .placeRight: ["kanan", "sebelah kanan"],
        .placeBottom: ["bawah", "bahagian bawah", "tengah bawah"],
        .positionTop: ["atas", "paling atas", "sebelah atas"],
        .positionBottom: ["bawah", "paling bawah", "sebelah bawah"],
        .positionLeft: ["kiri", "sebelah kiri", "paling kiri"],
        .positionRight: ["kanan", "sebelah kanan", "paling kanan"],
        .positionFirst: ["pertama", "yang pertama", "1"],
        .positionSecond: ["kedua", "yang kedua", "ke 2"],
        .positionThird: ["ketiga", "yang ketiga", "ke 3"],
        .positionLast: ["terakhir", "yang terakhir", "paling akhir"],
    ]

    private static let stop = PhraseSet(
        phrases: [
            "berhenti", "henti", "hentikan", "berhenti bercakap", "stop cakap", "diam", "senyap sekejap",
            "diam sekejap", "tutup mulut", "jangan cakap lagi", "tak payah cakap lagi", "lupakan sahaja",
            "lupakan saja", "lupakan je", "batalkan itu", "batalkan tu", "batalkan saja", "boleh berhenti",
            "tolong senyap", "cukuplah tu", "sudahlah tu", "stop dulu",
        ],
        whole: [
            "senyap", "cukup", "cukuplah", "sudahlah", "dahlah", "batal", "batalkan", "takpe", "takpelah",
            "tak apa", "tak apalah", "tak payah", "biarlah",
        ],
        joinedEndings: ["lah", "la"],
        questionOpenings: ["macam mana", "bagaimana", "bila", "di mana", "apa jadi kalau", "jangan"])

    private static let interrupt = PhraseSet(
        phrases: ["berhenti", "berhenti berhenti", "berhentilah"],
        whole: ["diam", "senyap", "cukup"])

    private static let goodbye = PhraseSet(
        phrases: [
            "selamat tinggal", "bye", "bai bai", "babai", "jumpa lagi", "kita jumpa lagi", "jumpa nanti",
            "jumpa kemudian", "sampai jumpa", "sampai jumpa lagi", "itu sahaja", "itu saja", "itu aje",
            "itu je", "itu sahaja untuk hari ini", "setakat ini sahaja", "setakat itu sahaja",
            "setakat ni je", "saya dah siap", "saya sudah selesai", "saya dah selesai",
            "tamatkan perbualan", "tamatkan sembang", "saya kena pergi", "saya nak pergi dulu",
            "saya pergi dulu", "saya perlu pergi", "saya nak chow dulu", "kita sembang lagi nanti",
            "kita bual lagi nanti", "cakap lagi nanti",
        ],
        whole: ["dah", "jumpa esok"],
        around: [
            "sekarang", "ok", "okey", "okay", "baik", "baiklah", "ya", "lah", "dah", "sudah", "terima",
            "kasih", "terima kasih", "awak", "anda", "semua", "untuk", "bantuan", "itu", "tu", "banyak",
            "bye", "dulu", "nanti", "lagi", "hari", "ini", "ni", "selamat", "malam", "tinggal", "jumpa",
            "kita", "esok", "sahaja", "saja", "je", "dan", "semoga", "ceria", "thanks",
        ],
        thanks: ["terima kasih", "ribuan terima kasih"],
        ambiguous: [
            "saya kena pergi", "saya perlu pergi", "saya dah siap", "saya sudah selesai",
        ],
        questionWords: [
            "macam mana", "bagaimana", "di mana", "ke mana", "bila", "apa", "kenapa", "mengapa", "siapa",
            "yang mana", "berapa", "adakah", "perlukah", "patutkah",
        ])

    private static let photo = PhraseSet(
        phrases: [
            "ambil gambar", "ambil foto", "ambik gambar", "ambik foto", "tangkap gambar", "tangkap foto",
            "snap gambar", "snap foto", "petik gambar", "petik foto", "ambilkan gambar", "ambilkan foto",
            "ambil satu gambar", "ambil sekeping gambar", "ambil sekeping foto", "ambik satu gambar",
            "ambik sekeping gambar", "ambik sekeping foto", "tangkap satu gambar",
            "tangkap sekeping gambar", "tangkap sekeping foto", "snap satu gambar", "snap sekeping gambar",
            "snap sekeping foto", "ambil gambar landskap", "ambil foto landskap",
            "tangkap gambar landskap", "tangkap foto landskap", "ambilkan saya gambar",
            "tolong gambarkan ini dalam foto", "boleh ambilkan sekeping gambar",
        ],
        whole: ["gambar sekarang", "snap sikit"],
        notBefore: ["semalam", "tadi"])

    private static let photoLandscape = PhraseSet(
        phrases: [
            "gambar landskap", "foto landskap", "gambar melintang", "foto melintang", "mod landskap",
            "secara landskap", "secara melintang", "dalam landskap",
        ])

    private static let photoSave = PhraseSet(
        phrases: [
            "simpan", "simpan gambar", "simpan gambar itu", "simpan gambar tu", "simpan gambar tersebut",
            "simpan foto", "simpan foto itu", "simpan ia", "simpan itu", "simpan ini", "simpankan",
            "simpankan gambar", "simpankan gambar itu", "simpan je",
        ],
        around: [
            "dan", "lepas itu", "lepas tu", "kemudian", "sahaja", "saja", "je", "aje", "hanya", "tolong",
            "boleh", "boleh awak", "boleh tak", "dengan cermin mata saya", "dengan cermin mata",
            "guna cermin mata saya", "guna cermin mata", "guna kamera", "dari cermin mata saya",
            "untuk saya", "untuk nanti", "ini", "itu", "ni", "tu", "lah", "pada telefon saya",
            "di telefon saya", "dalam telefon saya", "ke telefon saya", "dalam telefon",
            "pada telefon ini", "dalam foto", "dalam galeri", "ke galeri", "dalam galeri saya",
            "secara setempat",
        ])

    private static let newTopic = PhraseSet(
        phrases: [
            "topik baharu", "topik baru", "tukar topik", "perbualan baharu", "perbualan baru",
            "bual baharu", "sembang baru", "mula semula", "mulakan semula", "mula dari awal",
            "kosongkan perbualan", "kosongkan sembang", "lupakan perbualan ini", "lupakan perbualan tadi",
            "lupakan itu", "reset perbualan", "set semula perbualan",
        ],
        around: [
            "satu", "tolong", "sila", "ya", "lah", "ok", "okey", "okay", "baik", "baiklah", "sekarang",
            "jom", "mari", "kita", "saya", "nak", "mahu", "boleh", "mulakan", "mula", "buka", "buat",
            "dengan", "awak", "anda", "terima kasih", "dulu", "tukar", "kepada",
        ])

    private static let narrationStopNarrating = PhraseSet(
        phrases: [
            "berhenti menghuraikan", "berhenti huraikan", "berhenti bercerita", "berhenti ceritakan",
            "stop menghuraikan", "stop huraikan", "stop bercerita", "stop ceritakan", "hentikan huraian",
            "matikan huraian", "tutup huraian", "henti huraian", "hentikan penceritaan",
            "tak payah huraikan lagi", "jangan huraikan lagi", "berhenti cakap apa awak nampak",
            "berhenti beritahu apa awak nampak",
        ])

    private static let narrationStop = PhraseSet(
        phrases: [
            "berhenti memerhati", "berhenti perhati", "berhenti perhatikan", "berhenti tengok",
            "berhenti melihat", "berhenti pantau", "berhenti memantau", "berhenti pemerhatian",
            "hentikan pemerhatian", "matikan pemerhatian", "tutup pemerhatian",
            "tak payah perhatikan lagi", "jangan tengok lagi", "matikan mod perhati",
        ],
        whole: ["cukup tengok", "dah tak payah tengok"])

    private static let narrationStartNarrating = PhraseSet(
        phrases: [
            "mula huraikan", "mula menghuraikan", "mulakan penghuraian", "mula bercerita",
            "mula ceritakan", "hidupkan huraian", "sambung huraian", "teruskan huraikan", "terus huraikan",
            "huraikan apa awak nampak", "huraikan apa yang awak nampak", "huraikan apa yang anda lihat",
            "ceritakan apa awak nampak", "ceritakan apa yang awak nampak",
            "beritahu apa awak nampak sambil saya jalan", "huraikan sambil saya berjalan",
            "huraikan sambil saya jalan", "ceritakan sambil saya jalan", "mula huraian semula",
            "huraikan suasana sekeliling secara berterusan",
        ],
        whole: ["huraikan terus"])

    private static let narrationStart = PhraseSet(
        phrases: [
            "mula perhatikan", "mula memerhati", "mula perhati", "tolong perhatikan sekeliling",
            "perhatikan sekeliling", "perhatikan keadaan sekeliling", "tolong awasi sekeliling",
            "jadi mata saya", "jadilah mata saya", "tengok sama sama dengan saya", "terus perhatikan",
            "terus tengok", "sambung pemerhatian", "perhatikan apa saya nampak", "awasi depan saya",
        ],
        whole: ["perhatikan", "awasi"])

    private static let cameraQuestion = PhraseSet(
        phrases: [
            "apa awak nampak", "apa yang awak nampak", "apa anda nampak", "apa yang anda nampak",
            "apa yang awak lihat", "apa yang anda lihat", "apa kau nampak", "nampak apa",
            "apa saya tengok ni", "apa yang saya pandang", "apa yang saya pegang", "apa saya pegang",
            "apa ini", "apa ni", "apa benda ni", "apa benda ini", "apa benda tu", "benda apa ni",
            "benda apa tu", "ini apa", "ni apa", "apa dia ni", "apakah ini", "apakah itu", "tengok ni",
            "tengok ini", "cuba tengok", "cuba lihat", "lihat ini", "awak nampak tak", "boleh awak nampak",
            "nampak tak ni", "tunjukkan saya apa", "huraikan apa", "huraikan ini", "huraikan ni",
            "terangkan apa yang ada", "ceritakan apa yang ada", "di depan saya", "di hadapan saya",
            "kat depan saya", "depan saya ni", "di sekeliling saya", "sekeliling saya",
            "kat sekeliling saya", "baca ini", "baca ni", "baca papan tanda", "baca tanda itu",
            "baca menu ini", "baca menu ni", "baca label ini", "baca label ni", "baca teks ini",
            "baca surat ini", "baca resit ini", "baca bungkusan ini", "baca yang ni", "bacakan ini",
            "bacakan ni", "bacakan papan tanda", "bacakan tanda itu", "bacakan menu ini",
            "bacakan menu ni", "bacakan label ini", "bacakan label ni", "bacakan teks ini",
            "bacakan surat ini", "bacakan resit ini", "bacakan bungkusan ini", "bacakan yang ni",
            "apa tertulis", "apa yang tertulis", "apa yang ditulis", "apa ditulis kat situ", "tulisan apa",
            "apa tulisan", "kenal pasti ini", "kenal pasti benda ni", "cam benda ni",
            "awak kenal tak benda ni", "jenis apa", "jenama apa", "apa jenama", "model apa", "apa model",
            "warna apa", "apa warna", "warnanya apa", "pokok apa", "tumbuhan apa", "bunga apa",
            "burung apa", "haiwan apa", "binatang apa", "serangga apa", "lukisan siapa", "karya siapa",
            "siapa lukis", "siapa yang lukis", "siapa buat", "saya di mana", "saya kat mana",
            "di mana saya sekarang", "bangunan apa", "jalan apa ni", "kedai apa", "arah mana",
            "jalan mana", "berapa jauh", "macam mana nak pergi", "makanan apa", "hidangan apa",
            "masakan apa", "berapa kalori", "apa bahan", "bahan apa", "berapa harga", "harga berapa",
            "harganya berapa", "imbas ini", "imbas ni", "imbas kod", "imbas kod bar", "imbas kod qr",
            "scan ni", "terjemah ini", "terjemahkan ini", "terjemah ni", "terjemahkan papan tanda",
            "terjemahkan menu", "bahasa apa", "duit apa", "berapa duit ni", "wang kertas apa", "ubat apa",
            "apa yang saya sedang tengok", "apa yang sedang saya tengok", "apa yang saya tengah tengok",
            "apa yang saya tengok", "apa saya sedang tengok", "apa saya tengah tengok",
            "apa yang saya sedang lihat", "apa yang sedang saya lihat", "apa yang saya lihat",
            "apa yang saya nampak", "apa yang saya sedang pandang",
        ])

    private static let cameraPointing = PhraseSet(
        phrases: [
            "ini ialah", "benda ini", "benda ni", "benda itu", "benda tu", "yang ini", "yang ni",
            "yang itu", "yang tu", "pasal ini", "pasal ni", "tentang ini", "kat sini", "kat situ",
            "sebelah sini", "sebelah sana", "adakah ini", "adakah itu", "betul ke ni", "ke bukan ni",
        ])

    private static let cameraShort = PhraseSet(
        phrases: [
            "tengok", "lihat", "imbas", "scan", "baca", "bacakan", "huraikan", "tengok ni", "baca ni",
            "tengok sini",
        ],
        whole: [
            "ini", "itu", "ni", "tu", "apa itu", "apa tu", "itu apa", "tu apa", "dan ini", "yang ini pula",
            "ini pula",
        ],
        longestUtterance: 3)

    private static let captionsStart = PhraseSet(
        phrases: [
            "hidupkan kapsyen", "hidupkan sari kata", "hidupkan kapsyen langsung", "pasang kapsyen",
            "pasang sari kata", "pasang kapsyen langsung", "buka kapsyen", "buka sari kata",
            "buka kapsyen langsung", "aktifkan kapsyen", "aktifkan sari kata", "aktifkan kapsyen langsung",
            "mulakan kapsyen", "mulakan sari kata", "mulakan kapsyen langsung", "mula kapsyen",
            "mula sari kata", "mula kapsyen langsung", "tunjukkan kapsyen", "tunjukkan sari kata",
            "tunjukkan kapsyen langsung", "tunjuk kapsyen", "tunjuk sari kata", "tunjuk kapsyen langsung",
            "on kapsyen", "on sari kata", "on kapsyen langsung", "kapsyen on", "sari kata on",
            "kapsyen hidup",
        ])

    private static let captionsStop = PhraseSet(
        phrases: [
            "matikan kapsyen", "matikan sari kata", "matikan kapsyen langsung", "tutup kapsyen",
            "tutup sari kata", "tutup kapsyen langsung", "hentikan kapsyen", "hentikan sari kata",
            "hentikan kapsyen langsung", "berhenti kapsyen", "berhenti sari kata",
            "berhenti kapsyen langsung", "sembunyikan kapsyen", "sembunyikan sari kata",
            "sembunyikan kapsyen langsung", "nyahaktifkan kapsyen", "nyahaktifkan sari kata",
            "nyahaktifkan kapsyen langsung", "off kapsyen", "off sari kata", "off kapsyen langsung",
            "kapsyen off", "sari kata off", "kapsyen mati",
        ])

    private static let hintsStart = PhraseSet(
        phrases: [
            "mulakan petunjuk langsung", "mulakan petunjuk", "mula petunjuk langsung", "mula petunjuk",
            "hidupkan petunjuk langsung", "hidupkan petunjuk", "pasang petunjuk langsung",
            "pasang petunjuk", "aktifkan petunjuk langsung", "aktifkan petunjuk", "on petunjuk langsung",
            "on petunjuk", "petunjuk langsung on", "beri saya petunjuk dalam mesyuarat ini",
            "bagi saya petunjuk dalam mesyuarat ni", "beri petunjuk semasa mesyuarat ini",
        ])

    private static let hintsStop = PhraseSet(
        phrases: [
            "hentikan petunjuk langsung", "hentikan petunjuk", "henti petunjuk langsung", "henti petunjuk",
            "berhenti petunjuk langsung", "berhenti petunjuk", "matikan petunjuk langsung",
            "matikan petunjuk", "tutup petunjuk langsung", "tutup petunjuk", "tamatkan petunjuk langsung",
            "tamatkan petunjuk", "nyahaktifkan petunjuk langsung", "nyahaktifkan petunjuk",
            "off petunjuk langsung", "off petunjuk", "petunjuk langsung off", "tak payah beri petunjuk",
            "jangan beri petunjuk lagi", "berhenti beri petunjuk",
        ])

    private static let hintsShow = PhraseSet(
        phrases: [
            "tunjukkan petunjuk", "tunjuk petunjuk", "tunjukkan petunjuk itu", "tunjukkan petunjuk semula",
            "tunjukkan semula petunjuk", "tunjukkan petunjuk tadi", "tunjuk petunjuk tadi",
            "tunjukkan saya petunjuk", "tunjukkan petunjuk sekali lagi", "paparkan petunjuk",
            "paparkan petunjuk semula", "bawa balik petunjuk", "keluarkan balik petunjuk",
        ])

    private static let hintsAbout = PhraseSet(
        phrases: [
            "beri saya petunjuk tentang …", "beri petunjuk tentang …", "bagi saya petunjuk pasal …",
            "bagi petunjuk pasal …", "beri saya petunjuk mengenai …", "petunjuk tentang …",
            "dengar perkataan …", "perhatikan perkataan …",
        ])

    private static let talkThroughStart = PhraseSet(
        phrases: [
            "pandu saya", "pandu saya langkah demi langkah", "pandu saya buat ini",
            "pandu saya buat kerja ini", "pandu saya sepanjang kerja ini", "pandu saya ikut prosedur",
            "bimbing saya", "bimbing saya langkah demi langkah", "bimbing saya buat kerja ni",
            "tunjuk ajar saya langkah demi langkah", "pimpin saya langkah demi langkah",
            "ajar saya satu satu langkah", "mulakan panduan suara", "hidupkan panduan suara",
        ])

    private static let talkThroughStop = PhraseSet(
        phrases: [
            "berhenti pandu saya", "berhenti memandu saya", "berhenti bimbing saya",
            "berhenti membimbing saya", "hentikan panduan suara", "matikan panduan suara",
            "tutup panduan suara", "henti panduan suara", "tak payah pandu saya lagi",
            "jangan pandu saya lagi", "berhenti panduan suara",
        ])

    private static let talkThroughJustGo = PhraseSet(
        phrases: [
            "teruskan tanpa tanya", "teruskan saja tanpa tanya", "terus je tanpa tanya",
            "sambung tanpa tanya", "jalan terus tanpa tanya", "teruskan tanpa bertanya",
            "tak payah tanya teruskan saja", "tak payah tanya setiap kali",
            "tak perlu tanya setiap langkah",
        ])

    private static let liveStart = PhraseSet(
        phrases: [
            "mulakan perbualan langsung", "mula perbualan langsung", "buka perbualan langsung",
            "mulakan sesi langsung", "mula sesi langsung", "buka sesi langsung",
            "mulakan sembang langsung", "mula sembang langsung", "mulakan mod langsung",
            "hidupkan mod langsung", "mulakan bual langsung",
        ])

    private static let liveStartMode = PhraseSet(
        phrases: ["mulakan …", "mulakan mod …", "mula …", "mula mod …", "mulakan sesi …"])

    private static let stepNext = PhraseSet(
        phrases: [
            "seterusnya", "langkah seterusnya", "yang seterusnya", "langkah berikutnya", "teruskan",
            "sambung", "terus", "pergi ke langkah seterusnya", "lepas ni", "lepas ni apa", "apa lepas ni",
        ])

    private static let stepRepeat = PhraseSet(
        phrases: [
            "ulang", "ulang balik", "ulang semula", "ulang langkah", "ulang langkah itu",
            "ulang langkah ini", "sekali lagi", "lagi sekali", "cakap sekali lagi", "cakap lagi sekali",
            "sebut semula", "baca sekali lagi", "baca semula langkah", "apa tadi", "apa dia tadi",
        ])

    private static let whatWasThat = PhraseSet(
        phrases: [
            "apa tadi", "apa awak cakap", "apa awak cakap tadi", "awak cakap apa", "apa yang awak buat",
            "apa awak baru buat", "apa jadi", "apa yang berlaku", "cakaplah", "sebutkan", "ulang balik",
            "cakap sekali lagi", "cakap lagi sekali", "sebut semula", "apa dia",
        ])

    private static let replyNod = PhraseSet(
        phrases: [
            "ya", "ye", "yup", "mhm", "hmm", "mm", "ok", "okey", "okay", "baik", "baiklah", "faham",
            "saya faham", "saya mengerti", "betul", "benar", "tentu", "sudah tentu", "bagus", "hebat",
            "menarik", "begitu", "begitu rupanya", "masuk akal",
        ],
        around: ["oh", "ah", "lah", "ya"])

    private static let replyWait = PhraseSet(
        phrases: [
            "tunggu", "tunggu dulu", "tunggu sekejap", "tunggu sebentar", "nanti dulu", "sekejap", "kejap",
            "sebentar", "nanti sekejap", "satu minit", "seminit", "satu saat", "sesaat",
            "beri saya sekejap", "bagi saya sekejap", "bagi saya seminit", "jeda",
        ],
        around: ["tidak", "tak", "eh", "oh", "maaf", "tolong", "ya", "dulu"])

    private static let replyGoOn = PhraseSet(
        phrases: [
            "teruskan", "terus", "sambung", "sambunglah", "teruskan saja", "sila teruskan", "sila sambung",
            "boleh teruskan", "awak boleh teruskan", "saya dengar", "saya mendengar", "saya sudah kembali",
            "saya dah balik",
        ],
        around: ["tolong", "maaf", "ya", "sekarang", "lah"])
}
