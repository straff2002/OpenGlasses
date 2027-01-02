// Written from docs/plans/OV-phrase-sheets/id.json by write-rows.py. Change the sheet, not this.

/// What a Indonesian speaker says for the everyday commands and the features (Plan OV).
enum IndonesianPhrases {
    typealias PhraseSet = CommandPhrases.PhraseSet

    static let row = CommandPhrases.Row(
        questionLeadIns: [
            "bagaimana", "bagaimana cara", "bagaimana caranya", "gimana", "gimana cara", "gimana caranya",
            "caranya", "cara untuk", "kalau aku bilang", "kalau saya bilang", "apa yang terjadi kalau",
            "apa yang terjadi jika", "apa yang terjadi saat", "apa artinya", "apa fungsi", "apa gunanya",
            "kenapa", "mengapa", "apakah mungkin", "apakah kamu tahu cara", "kamu tahu cara",
            "tahu nggak cara", "jangan", "tolong jangan", "tadi", "tadi aku", "tadi saya", "aku tadi",
            "saya tadi", "kemarin", "aku sudah", "saya sudah", "kapan",
        ],
        wordsBefore: [
            "oke", "ok", "okay", "hei", "hey", "hai", "halo", "eh", "em", "nah", "jadi", "sekarang",
            "tolong", "coba", "ayo", "yuk", "baik", "baiklah", "sip", "mohon",
        ],
        wordsAfter: [
            "ya", "dong", "deh", "tolong", "sekarang", "dulu", "nih", "lah", "terima kasih", "makasih",
            "ya tolong",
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
        ]).adding(CommandPhrases.lens(lens, articles: ["di", "yang", "sebelah", "bagian", "ke"]))

    /// The lens's words. `CommandPhrases.lensRecipe` says which commands each is part of.
    private static let lens: [CommandPhrases.LensWord: [String]] = [
        .next: [
            "berikutnya", "selanjutnya", "lanjut", "yang berikutnya", "yang selanjutnya",
        ],
        .nextPage: [
            "halaman berikutnya", "halaman selanjutnya", "ke halaman berikutnya", "ke halaman selanjutnya",
            "lanjut halaman",
        ],
        .nextLine: [
            "baris berikutnya", "baris selanjutnya", "maju satu baris", "ke baris berikutnya",
        ],
        .nextCard: [
            "kartu berikutnya", "kartu selanjutnya", "lanjut kartu", "ke kartu berikutnya",
        ],
        .done: [
            "selesai", "sudah selesai", "udah selesai", "beres", "sudah beres", "sudah",
            "langkah berikutnya", "langkah selanjutnya", "tandai selesai", "yang ini selesai",
        ],
        .skip: [
            "lewati", "lewati saja", "lewati ini", "lewati langkah ini", "lewati langkahnya",
            "lewati langkah", "lewatin", "skip",
        ],
        .back: [
            "kembali", "balik", "mundur", "sebelumnya", "yang sebelumnya", "kembali lagi",
        ],
        .previousPage: [
            "halaman sebelumnya", "ke halaman sebelumnya", "kembali satu halaman", "mundur satu halaman",
        ],
        .previousLine: ["baris sebelumnya", "kembali satu baris", "mundur satu baris"],
        .previousCard: ["kartu sebelumnya", "ke kartu sebelumnya", "kembali ke kartu sebelumnya"],
        .previousStep: [
            "langkah sebelumnya", "kembali satu langkah", "mundur satu langkah", "ke langkah sebelumnya",
        ],
        .briefing: [
            "apa yang baru", "ada yang baru", "ada apa saja", "ada kabar apa", "ada kabar baru",
            "beri saya kabar", "kasih aku kabar", "ada sesuatu untuk saya", "ada sesuatu buat aku",
            "apa yang sudah siap", "briefing", "briefing saya", "tampilkan briefing", "apa selanjutnya",
        ],
        .close: [
            "tutup", "tutup ini", "tutup itu", "tutup saja", "tutup aja", "ditutup saja",
        ],
        .hide: [
            "sembunyikan", "sembunyikan ini", "sembunyikan itu", "singkirkan", "singkirkan itu", "umpetin",
        ],
        .clear: [
            "bersihkan", "bersihkan layar", "kosongkan layar", "bersihkan tampilan", "hapus tampilan",
        ],
        .closePage: ["tutup halaman", "tutup halamannya", "tutup halaman ini"],
        .exit: ["keluar", "keluar dari menu", "batal", "batalkan", "akhiri"],
        .showAnswerAgain: [
            "tampilkan lagi", "tunjukkan lagi", "perlihatkan lagi", "tampilkan itu lagi",
            "tampilkan jawabannya", "tampilkan jawaban", "tampilkan jawabannya lagi",
            "tunjukkan jawabannya", "tampilkan jawaban terakhir", "kembali ke jawaban", "balik ke jawaban",
            "tampilkan percakapan", "tampilkan obrolan",
        ],
        .earlierAnswer: [
            "jawaban sebelumnya", "tampilkan jawaban sebelumnya", "lihat jawaban sebelumnya",
            "jawaban yang tadi",
        ],
        .latestAnswer: [
            "jawaban terbaru", "tampilkan jawaban terbaru", "terbaru", "yang terbaru",
            "kembali ke yang terbaru",
        ],
        .sayAgain: [
            "ulangi jawabannya", "katakan lagi", "bilang lagi", "ucapkan lagi", "sebutkan lagi", "ulangi",
            "ulangi lagi",
        ],
        .openMenu: [
            "buka menu", "menu", "tampilkan menu", "tunjukkan menu", "buka menunya", "lihat menu",
        ],
        .showToday: [
            "tampilkan hari saya", "tampilkan hari ku", "tunjukkan hari saya", "lihat hari saya",
            "tampilkan hari ini", "tunjukkan hari ini", "tampilkan agenda hari ini",
        ],
        .stop: ["berhenti", "stop", "setop", "hentikan"],
        .stopVideo: [
            "hentikan video", "stop video", "hentikan videonya", "matikan video", "berhentikan video",
        ],
        .stopTeleprompter: [
            "hentikan teleprompter", "tutup teleprompter", "matikan teleprompter", "stop teleprompter",
            "berhenti teleprompter", "keluar dari teleprompter",
        ],
        .dismiss: [
            "abaikan", "abaikan ini", "abaikan saja", "tidak perlu", "nggak perlu", "buang kartu ini",
            "singkirkan kartu ini",
        ],
        .later: [
            "nanti", "nanti saja", "nanti aja", "jangan sekarang", "ingatkan saya nanti",
            "ingatkan aku nanti", "tunda dulu",
        ],
        .notUseful: [
            "tidak berguna", "nggak berguna", "tidak membantu", "nggak membantu", "itu tidak berguna",
            "ini tidak berguna", "kurang berguna",
        ],
        .readMessage: [
            "bacakan", "bacakan pesannya", "bacakan pesan", "bacakan itu", "bacakan untuk saya",
            "bacain pesannya", "baca pesannya",
        ],
        .sendOnPhone: [
            "kirim dari ponsel", "kirim dari ponsel saya", "kirim dari hp saya", "kirim lewat ponsel",
            "kirim dari iphone", "kirim di ponsel saya", "pindahkan ke ponsel saya",
            "taruh di ponsel saya",
        ],
        .pause: [
            "jeda", "jeda dulu", "tunggu", "tunggu sebentar", "tunggu dulu", "pause", "tahan dulu",
        ],
        .resume: [
            "lanjutkan", "teruskan", "lanjutkan lagi", "lanjutkan membaca", "jalan lagi", "putar lagi",
            "terus saja",
        ],
        .restart: [
            "mulai dari awal", "ulangi dari awal", "dari awal", "mulai lagi dari awal", "kembali ke awal",
            "balik ke awal", "kembali ke atas",
        ],
        .faster: ["lebih cepat", "percepat", "lebih cepat lagi", "cepatkan", "kurang cepat"],
        .slower: [
            "lebih lambat", "lebih pelan", "perlambat", "pelan pelan", "terlalu cepat",
            "kecepatan dikurangi", "lambatkan",
        ],
        .zoomIn: [
            "perbesar", "perbesar ini", "besarkan", "zoom in", "dekatkan", "lebih dekat",
        ],
        .zoomOut: ["perkecil", "kecilkan", "zoom keluar", "zoom out", "jauhkan", "lebih jauh"],
        .wholePage: [
            "seluruh halaman", "satu halaman penuh", "halaman penuh", "tampilkan seluruh halaman",
            "tampilkan satu halaman",
        ],
        .up: ["naik", "ke atas", "geser ke atas", "naikkan", "geser atas"],
        .down: ["turun", "ke bawah", "geser ke bawah", "turunkan", "geser bawah"],
        .left: ["kiri", "ke kiri", "geser ke kiri", "geser kiri"],
        .right: ["kanan", "ke kanan", "geser ke kanan", "geser kanan"],
        .topLeft: ["kiri atas", "pojok kiri atas", "sudut kiri atas", "atas kiri"],
        .topRight: ["kanan atas", "pojok kanan atas", "sudut kanan atas", "atas kanan"],
        .bottomLeft: ["kiri bawah", "pojok kiri bawah", "sudut kiri bawah", "bawah kiri"],
        .bottomRight: ["kanan bawah", "pojok kanan bawah", "sudut kanan bawah", "bawah kanan"],
        .nextDiagram: [
            "diagram berikutnya", "diagram selanjutnya", "gambar berikutnya", "gambar selanjutnya",
            "skema berikutnya", "diagram lain", "diagram yang lain", "gambar yang lain",
        ],
        .showPage: [
            "tampilkan halaman", "tampilkan halamannya", "tunjukkan halaman", "halaman",
            "tampilkan gambar", "tunjukkan gambar", "tampilkan gambarnya", "gambar",
        ],
        .readPage: [
            "bacakan", "bacakan teksnya", "bacakan itu", "tampilkan teks", "tampilkan teksnya",
            "tunjukkan teks", "teks", "baca",
        ],
        .closeUp: [
            "tampilan dekat", "lihat lebih dekat", "lihat dari dekat", "tampilkan dari dekat", "detail",
            "tampilkan detail", "lihat detailnya",
        ],
        .rightHalf: [
            "separuh kanan", "setengah kanan", "bagian kanan halaman", "tampilkan separuh kanan",
            "tampilkan bagian kanan",
        ],
        .leftHalf: [
            "separuh kiri", "setengah kiri", "bagian kiri halaman", "tampilkan separuh kiri",
            "tampilkan bagian kiri",
        ],
        .goToBottom: [
            "paling bawah", "ke paling bawah", "ke bagian bawah halaman", "bagian bawah halaman",
            "gulir ke bawah", "akhir halaman", "ke akhir halaman",
        ],
        .rows: [
            "baris", "tampilkan baris", "tampilkan barisnya", "bacakan tabel", "bacakan tabelnya",
            "tabel per baris",
        ],
        .showRow: [
            "tampilkan baris …", "tunjukkan baris …", "lihat baris …", "tampilkan …", "tunjukkan …",
        ],
        .zoomInto: [
            "perbesar …", "perbesar bagian …", "zoom ke …", "zoom in ke …", "dekatkan ke …", "besarkan …",
        ],
        .diagramAt: [
            "diagram …", "gambar …", "skema …", "diagram yang …", "gambar yang …", "skema yang …",
            "yang …",
        ],
        .placeTable: ["tabel", "tabelnya"],
        .placeDiagram: ["diagram", "diagramnya", "gambar", "gambarnya", "skema", "denah"],
        .placeTop: ["atas", "bagian atas", "atas tengah", "paling atas"],
        .placeLeft: ["kiri", "sisi kiri", "bagian kiri", "sebelah kiri"],
        .placeMiddle: ["tengah", "bagian tengah", "tengah tengah", "pusat"],
        .placeRight: ["kanan", "sisi kanan", "bagian kanan", "sebelah kanan"],
        .placeBottom: ["bawah", "bagian bawah", "bawah tengah"],
        .positionTop: ["atas", "paling atas", "yang atas"],
        .positionBottom: ["bawah", "paling bawah", "yang bawah"],
        .positionLeft: ["kiri", "paling kiri"],
        .positionRight: ["kanan", "paling kanan"],
        .positionFirst: ["pertama", "kesatu", "nomor satu", "1"],
        .positionSecond: ["kedua", "nomor dua", "2"],
        .positionThird: ["ketiga", "nomor tiga", "3"],
        .positionLast: ["terakhir", "paling akhir"],
    ]

    private static let stop = PhraseSet(
        phrases: [
            "berhenti", "stop", "setop", "berhentilah", "hentikan itu", "hentikan bicara",
            "hentikan bicaranya", "berhenti bicara", "berhenti berbicara", "berhenti ngomong",
            "stop ngomong", "stop bicara", "jangan bicara", "jangan ngomong", "jangan bicara lagi",
            "diamlah", "diam dulu", "diam saja", "diam sebentar", "tolong diam", "bisa diam", "kamu diam",
            "harap diam", "berhenti membaca", "stop baca", "hentikan bacaan", "tidak usah diteruskan",
            "nggak usah diteruskan",
        ],
        whole: [
            "diam", "cukup", "sudah cukup", "cukup sudah", "udah cukup", "cukup ya", "sudah ya",
            "hentikan", "batal", "batalkan", "batalin", "gak jadi", "nggak jadi", "ga jadi", "tidak jadi",
            "nggak usah", "tidak usah", "lupakan saja", "lupakan aja", "biarkan saja", "biarin aja",
            "ssst", "sst", "hening", "tenang", "setop dulu", "cukup sampai di situ",
        ],
        questionOpenings: [
            "bagaimana cara berhenti", "bagaimana caranya berhenti", "gimana cara berhenti",
            "gimana caranya berhenti", "cara berhenti",
        ])

    private static let interrupt = PhraseSet(
        phrases: ["berhenti", "stop", "setop", "stop stop", "berhenti berhenti"],
        whole: ["diam", "cukup", "sudah cukup"])

    private static let goodbye = PhraseSet(
        phrases: [
            "sampai jumpa", "sampai jumpa lagi", "sampai jumpa besok", "sampai ketemu lagi",
            "sampai ketemu besok", "selamat tinggal", "bye bye", "dadah", "da dah", "sudah dulu ya",
            "udah dulu ya", "sekian dulu", "sekian dari saya", "sekian dari aku", "cukup sekian",
            "itu saja untuk hari ini", "sekian untuk hari ini", "akhiri percakapan", "akhiri obrolan",
            "tutup percakapan", "selesaikan percakapan", "aku pergi dulu", "saya pergi dulu", "aku pamit",
            "saya pamit", "saya permisi", "aku harus pergi", "saya harus pergi", "aku mau pergi dulu",
            "saya mau pergi dulu", "sampai lain waktu", "sampai lain kali",
        ],
        whole: [
            "sampai nanti", "sampai besok", "sampai ketemu", "sampai malam", "dah", "daa", "itu saja",
            "itu aja", "segitu saja", "segitu aja", "itu saja terima kasih", "itu aja makasih",
            "sudah itu saja", "udah itu aja", "itu saja dulu", "itu aja dulu", "sudah dulu", "udah dulu",
            "selamat malam", "selamat tidur", "aku sudah selesai", "saya sudah selesai",
            "sudah selesai semua", "pamit dulu", "permisi",
        ],
        around: [
            "ya", "deh", "dong", "dulu", "lah", "nih", "sih", "kok", "saja", "aja", "terima kasih",
            "makasih", "trims", "banyak", "sekali", "oke", "ok", "okay", "baik", "baiklah", "sip", "sudah",
            "udah", "kalau begitu", "kalau gitu", "bye", "dadah", "da", "dah", "sampai jumpa",
            "sampai nanti", "selamat malam", "selamat tidur", "selamat siang", "selamat sore",
            "selamat pagi", "selamat jalan", "semoga harimu menyenangkan", "atas bantuannya", "bantuannya",
            "untuk bantuannya", "sekarang", "lagi", "hari ini", "untuk", "kamu", "anda",
        ],
        thanks: [
            "terima kasih", "terima kasih banyak", "makasih", "makasih ya", "makasih banyak",
            "terima kasih ya", "trims", "thank you",
        ],
        ambiguous: [
            "aku harus pergi", "saya harus pergi", "aku pamit", "saya pamit", "aku pergi dulu",
            "saya pergi dulu",
        ],
        questionWords: [
            "apa", "apakah", "siapa", "kapan", "di mana", "ke mana", "kenapa", "mengapa", "bagaimana",
            "gimana", "berapa", "haruskah", "kalau", "jika",
        ])

    private static let photo = PhraseSet(
        phrases: [
            "ambil foto", "ambil sebuah foto", "ambilkan foto", "ambil gambar", "ambilkan gambar",
            "ambil satu foto", "ambil foto ini", "ambil gambar ini", "foto kan", "fotokan", "fotoin",
            "potret ini", "potretkan", "tolong potret", "jepret foto", "jepretkan", "buat foto",
            "buatkan foto", "bikin foto", "foto dong", "foto sekarang", "tolong foto ini", "ambil potret",
            "ambil foto mendatar", "ambil foto horizontal", "ambil foto lanskap", "ambil foto landscape",
        ],
        whole: [
            "foto", "foto ini", "foto itu", "foto in", "cekrek", "jepret", "potret", "memotret",
            "tolong foto",
        ],
        notBefore: ["layar", "dari layar"])

    private static let photoLandscape = PhraseSet(
        phrases: [
            "mode lanskap", "foto lanskap", "mode landscape", "foto landscape", "orientasi lanskap",
            "format lanskap", "orientasi mendatar", "posisi mendatar", "secara mendatar", "foto mendatar",
            "foto horizontal", "secara horizontal", "posisi horizontal", "dalam lanskap",
        ])

    private static let photoSave = PhraseSet(
        phrases: [
            "simpan", "simpan fotonya", "simpan foto itu", "simpan foto ini", "simpan saja", "simpan aja",
            "simpankan", "simpan ini", "simpan itu", "simpan gambarnya", "simpan hasilnya",
            "disimpan saja", "disimpan aja",
        ],
        around: [
            "dan", "lalu", "terus", "kemudian", "habis itu", "setelah itu", "saja", "aja", "hanya", "cuma",
            "tolong", "bisa", "bisakah", "kamu", "anda", "ya", "dong", "deh", "dengan kacamata saya",
            "dengan kacamataku", "dengan kacamata", "pakai kacamata saya", "pakai kacamata",
            "pakai kamera", "dengan kamera", "di ponsel", "di ponsel saya", "ke ponsel", "ke ponsel saya",
            "di hp", "ke hp", "di hp saya", "ke hp saya", "di iphone", "ke iphone", "di galeri",
            "ke galeri", "di foto", "ke foto", "ke album", "di album", "untuk saya", "buat aku",
            "untuk nanti", "buat nanti", "fotonya",
        ])

    private static let newTopic = PhraseSet(
        phrases: [
            "topik baru", "ganti topik", "ganti topiknya", "obrolan baru", "percakapan baru",
            "mulai percakapan baru", "mulai obrolan baru", "chat baru", "mulai dari awal",
            "mulai lagi dari awal", "mulai dari nol", "hapus percakapan", "hapus obrolan",
            "hapus percakapan ini", "bersihkan percakapan", "lupakan percakapan ini",
            "lupakan obrolan ini", "lupakan itu", "lupakan yang tadi", "reset percakapan",
            "atur ulang percakapan", "bicara hal lain",
        ],
        around: [
            "tolong", "sekarang", "ya", "dong", "deh", "nih", "aja", "saja", "oke", "ok", "baik",
            "baiklah", "ayo", "yuk", "kita", "mari", "mulai", "buka", "aku", "saya", "mau", "ingin",
            "bisa", "bisakah", "kamu", "dengan", "lagi", "sebuah", "terima kasih", "makasih",
        ])

    private static let narrationStopNarrating = PhraseSet(
        phrases: [
            "berhenti mendeskripsikan", "stop mendeskripsikan", "berhenti deskripsi", "stop deskripsi",
            "hentikan deskripsi", "jangan deskripsikan", "jangan mendeskripsikan",
            "berhenti menggambarkan", "jangan gambarkan", "berhenti menceritakan", "stop ceritakan",
            "jangan ceritakan yang kamu lihat", "berhenti narasi", "stop narasi", "hentikan narasi",
            "berhenti menarasikan", "berhenti berkomentar", "jangan berkomentar", "hentikan komentar",
            "berhenti menyebutkan yang kamu lihat", "jangan sebutkan yang kamu lihat",
        ])

    private static let narrationStop = PhraseSet(
        phrases: [
            "berhenti mengawasi", "stop mengawasi", "berhenti memantau", "stop memantau",
            "hentikan pemantauan", "matikan pemantauan", "matikan pengawasan", "matikan narasi",
            "matikan deskripsi", "matikan komentar", "berhenti memperhatikan sekitar",
            "berhenti melihat sekitar", "jangan awasi sekitar", "jangan pantau sekitar",
            "tidak usah mengawasi", "nggak usah mengawasi",
        ],
        whole: [
            "berhenti melihat", "jangan lihat lagi", "tidak usah dilihat lagi", "nggak usah dilihat lagi",
            "berhenti menonton",
        ])

    private static let narrationStartNarrating = PhraseSet(
        phrases: [
            "mulai mendeskripsikan", "mulai deskripsikan", "mulai menggambarkan", "mulai menceritakan",
            "terus deskripsikan", "terus gambarkan", "terus ceritakan", "deskripsikan terus",
            "ceritakan terus", "gambarkan terus", "ceritakan sambil aku berjalan",
            "deskripsikan sambil saya berjalan", "deskripsikan sambil aku jalan", "mulai narasi",
            "mulai menarasikan", "nyalakan narasi", "aktifkan narasi", "nyalakan deskripsi",
            "aktifkan deskripsi", "mulai berkomentar", "sebutkan terus yang kamu lihat",
            "lanjutkan mendeskripsikan", "mulai narasi lagi",
        ],
        whole: ["deskripsikan terus ya", "ceritakan terus ya", "narasikan"])

    private static let narrationStart = PhraseSet(
        phrases: [
            "awasi sekitar", "awasi sekitarku", "awasi sekitar saya", "mulai mengawasi sekitar",
            "pantau sekitar", "pantau sekitarku", "pantau sekitar saya", "mulai memantau sekitar",
            "perhatikan sekitar", "perhatikan sekitarku", "perhatikan sekitar saya",
            "lihat terus sekitarku", "awasi apa yang saya lihat", "awasi yang aku lihat",
            "pantau apa yang terjadi", "terus awasi", "tetap awasi", "nyalakan pemantauan",
            "aktifkan pemantauan",
        ],
        whole: [
            "mulai mengawasi", "mulai memantau", "awasi", "pantau terus", "terus pantau", "terus lihat",
        ])

    private static let cameraQuestion = PhraseSet(
        phrases: [
            "apa yang kamu lihat", "apa yang anda lihat", "kamu lihat apa", "bisa kamu lihat",
            "bisakah kamu melihat", "apakah kamu melihat", "kamu melihat apa",
            "apa yang sedang saya lihat", "apa yang sedang aku lihat", "apa yang saya lihat",
            "apa yang aku lihat", "apa yang saya pegang", "apa yang aku pegang", "apa yang kelihatan",
            "apa yang terlihat", "apa yang ada di sini", "ada apa di sini", "ada apa di sana",
            "apa itu di sana", "benda apa ini", "benda apa itu", "barang apa ini", "apa nama benda ini",
            "lihat ini", "lihat itu", "coba lihat ini", "coba lihat itu", "lihat ke sini",
            "deskripsikan ini", "deskripsikan itu", "deskripsikan apa", "deskripsikan sekitar",
            "deskripsikan ruangan", "deskripsikan pemandangan", "deskripsikan gambar ini",
            "jelaskan apa yang", "jelaskan ini gambar apa", "gambarkan ini", "gambarkan itu",
            "gambarkan apa", "gambarkan sekitar", "ceritakan apa yang kamu lihat",
            "beri tahu apa yang kamu lihat", "di depan saya", "di depanku", "di hadapan saya",
            "di sekitar saya", "di sekitarku", "di sekeliling saya", "di sebelah kiri saya",
            "di sebelah kanan saya", "di belakang saya", "bacakan ini", "bacakan itu", "baca ini",
            "baca itu", "bacakan tulisan", "bacakan tulisannya", "bacakan tulisan ini", "baca tulisan ini",
            "bacakan papan", "bacakan tanda itu", "bacakan plang", "bacakan spanduk", "bacakan menu",
            "bacakan menunya", "bacakan label", "bacakan teks", "bacakan surat ini", "bacakan kemasan ini",
            "bisa baca ini", "bisakah kamu membaca", "apa tulisannya", "apa tulisan ini", "tertulis apa",
            "apa yang tertulis", "di sini tertulis apa", "kenali ini", "identifikasi ini", "apa merek ini",
            "merek apa ini", "apa mereknya", "model apa ini", "tipe apa ini", "jenis apa ini",
            "tanaman apa ini", "bunga apa ini", "pohon apa ini", "burung apa ini", "hewan apa ini",
            "binatang apa itu", "serangga apa ini", "lukisan apa ini", "siapa yang melukis",
            "siapa pembuatnya", "siapa yang membuat ini", "saya ada di mana", "aku ada di mana",
            "saya di mana sekarang", "aku di mana sekarang", "di mana posisi saya", "gedung apa ini",
            "gedung apa itu", "jalan apa ini", "toko apa ini", "toko apa itu", "lewat mana",
            "ke arah mana", "seberapa jauh", "bagaimana cara ke", "di mana pintunya",
            "di mana pintu keluar", "di mana pintu masuk", "di mana tangga", "di mana toilet",
            "di mana kunci saya", "di mana kunciku", "di mana ponsel saya", "di mana kacamata saya",
            "makanan apa ini", "berapa kalori", "apa bahan bahannya", "apa kandungannya",
            "komposisinya apa", "bacakan komposisi", "apakah ini mengandung", "ini mengandung apa",
            "berapa harganya", "harganya berapa", "bacakan harganya", "pindai ini", "pindai itu",
            "scan ini", "scan itu", "pindai kode", "pindai barcode", "scan barcode", "scan qr",
            "pindai qr", "pindai kode qr", "terjemahkan ini", "terjemahkan itu", "terjemahkan tulisan ini",
            "terjemahkan papan itu", "terjemahkan menu ini", "bahasa apa ini", "warna apa",
            "warna apa ini", "ini warna apa", "apa warnanya", "warnanya apa", "uang berapa ini",
            "ini uang berapa", "uang kertas berapa", "pecahan berapa ini", "koin berapa ini",
            "apakah lampunya menyala", "ada tangga di depan", "ada anak tangga", "apakah jalannya aman",
            "ada yang menghalangi",
        ])

    private static let cameraPointing = PhraseSet(
        phrases: [
            "yang ini", "yang itu di sana", "ini apa ya", "benda ini", "barang ini", "tulisan ini",
            "tulisan itu", "yang saya pegang", "yang aku pegang", "di tangan saya", "di tanganku",
            "yang di depan itu", "yang di sana itu", "di sebelah sini", "di sana itu", "itu yang di",
            "ini yang di",
        ])

    private static let cameraShort = PhraseSet(
        phrases: [
            "apa ini", "ini apa", "itu apa", "apaan ini", "ini apaan", "itu apaan", "apa nih", "pindai",
            "scan", "deskripsikan", "gambarkan", "lihat ini",
        ],
        whole: [
            "apa itu", "lihat", "lihat deh", "coba lihat", "baca", "bacakan", "tolong baca", "kelihatan",
            "lihat nggak", "saya di mana", "aku di mana", "ini", "itu", "yang ini", "yang itu", "ini dong",
            "kalau ini", "kalau itu", "terus ini", "nah ini",
        ],
        longestUtterance: 3)

    private static let captionsStart = PhraseSet(
        phrases: [
            "nyalakan teks langsung", "nyalakan subtitle", "aktifkan teks langsung", "aktifkan subtitle",
            "tampilkan teks langsung", "tampilkan subtitle", "mulai teks langsung", "mulai subtitle",
            "nyalakan takarir", "nyalakan caption", "hidupkan teks langsung", "teks langsung nyala",
            "subtitle nyala", "nyalain teks langsung", "nyalain subtitle", "munculkan teks langsung",
            "munculkan subtitle", "pasang subtitle",
        ])

    private static let captionsStop = PhraseSet(
        phrases: [
            "matikan teks langsung", "matikan subtitle", "sembunyikan teks langsung",
            "sembunyikan subtitle", "hentikan teks langsung", "hentikan subtitle", "matikan takarir",
            "matikan caption", "nonaktifkan teks langsung", "stop subtitle", "teks langsung mati",
            "subtitle mati", "matiin teks langsung", "matiin subtitle", "berhenti teks langsung",
            "hilangkan subtitle", "tutup teks langsung",
        ])

    private static let hintsStart = PhraseSet(
        phrases: [
            "nyalakan petunjuk langsung", "nyalakan petunjuk", "aktifkan petunjuk langsung",
            "aktifkan petunjuk", "mulai petunjuk langsung", "mulai petunjuk", "nyalain petunjuk langsung",
            "petunjuk langsung nyala", "beri saya petunjuk di rapat ini", "beri aku petunjuk di rapat ini",
            "bantu saya di rapat ini", "kasih petunjuk di rapat ini", "mulai memberi petunjuk",
        ])

    private static let hintsStop = PhraseSet(
        phrases: [
            "matikan petunjuk langsung", "matikan petunjuk", "hentikan petunjuk langsung",
            "hentikan petunjuk", "stop petunjuk langsung", "stop petunjuk", "matiin petunjuk langsung",
            "petunjuk langsung mati", "berhenti memberi petunjuk", "berhenti kasih petunjuk",
            "jangan beri petunjuk lagi", "tidak usah kasih petunjuk lagi",
        ])

    private static let hintsShow = PhraseSet(
        phrases: [
            "tampilkan petunjuknya", "tampilkan petunjuk lagi", "tunjukkan petunjuk",
            "tunjukkan petunjuknya", "tunjukkan petunjuk lagi", "perlihatkan petunjuk",
            "perlihatkan petunjuknya", "lihat petunjuk", "lihat petunjuknya", "tampilkan petunjuk",
            "tampilkan petunjuk terakhir", "tampilkan lagi petunjuknya", "munculkan petunjuk lagi",
            "petunjuk tadi apa",
        ])

    private static let hintsAbout = PhraseSet(
        phrases: [
            "beri petunjuk tentang …", "beri petunjuk soal …", "beri saya petunjuk tentang …",
            "beri aku petunjuk tentang …", "kasih petunjuk soal …", "kasih aku petunjuk soal …",
            "beri petunjuk untuk kata …", "pantau kata …", "dengarkan kata …", "perhatikan kata …",
            "tambahkan kata kunci …",
        ])

    private static let talkThroughStart = PhraseSet(
        phrases: [
            "pandu saya", "pandu aku", "pandu saya melakukannya", "pandu saya mengerjakan ini",
            "pandu saya untuk ini", "pandu saya lewat prosedurnya", "pandu saya langkah demi langkah",
            "pandu aku langkah demi langkah", "pandu saya pekerjaan ini", "tuntun saya", "tuntun aku",
            "tuntun saya langkah demi langkah", "bimbing saya", "bimbing aku",
            "bimbing saya langkah demi langkah", "mulai panduan suara", "nyalakan panduan suara",
            "aktifkan panduan suara",
        ])

    private static let talkThroughStop = PhraseSet(
        phrases: [
            "berhenti memandu", "berhenti memandu saya", "berhenti memandu aku", "stop memandu",
            "hentikan panduan suara", "matikan panduan suara", "akhiri panduan suara",
            "stop panduan suara", "jangan pandu saya lagi", "tidak usah pandu saya lagi",
            "berhenti menuntun saya", "berhenti membimbing saya",
        ])

    private static let talkThroughJustGo = PhraseSet(
        phrases: [
            "lanjut tanpa tanya", "lanjut tanpa bertanya", "lanjutkan tanpa tanya",
            "lanjutkan saja tanpa bertanya", "terus saja tanpa tanya", "jalan terus tanpa tanya",
            "tidak usah tanya langsung lanjut", "nggak usah tanya langsung lanjut",
            "lanjut saja jangan tanya", "jangan tanya tiap langkah", "tidak usah tanya tiap langkah",
            "langsung pindahkan saja", "langsung lanjut saja",
        ])

    private static let liveStart = PhraseSet(
        phrases: [
            "mulai percakapan langsung", "mulai obrolan langsung", "mulai sesi langsung",
            "buka percakapan langsung", "buka obrolan langsung", "buka sesi langsung",
            "nyalakan percakapan langsung", "nyalakan obrolan langsung", "nyalakan sesi langsung",
            "mulai mode langsung", "mulai ngobrol langsung", "aktifkan mode langsung",
            "aktifkan percakapan langsung",
        ])

    private static let liveStartMode = PhraseSet(
        phrases: [
            "mulai …", "mulai mode …", "nyalakan mode …", "aktifkan mode …", "jalankan …",
            "jalankan mode …",
        ])

    private static let stepNext = PhraseSet(
        phrases: [
            "lanjut", "lanjutkan", "berikutnya", "selanjutnya", "langkah berikutnya",
            "langkah selanjutnya", "lanjut ke langkah berikutnya", "ke langkah berikutnya", "ayo lanjut",
            "lanjut saja", "lanjut aja", "terus", "teruskan", "yang berikutnya",
        ])

    private static let stepRepeat = PhraseSet(
        phrases: [
            "ulangi", "ulangi lagi", "ulang", "ulang lagi", "ulangi langkahnya", "ulangi langkah ini",
            "ulangi langkah", "sekali lagi", "bacakan lagi", "baca lagi", "bacakan langkahnya lagi",
            "katakan lagi", "bilang lagi", "apa tadi", "tadi apa",
        ])

    private static let whatWasThat = PhraseSet(
        phrases: [
            "apa tadi", "tadi apa", "apa itu tadi", "kamu bilang apa", "tadi kamu bilang apa",
            "kamu tadi bilang apa", "anda bilang apa", "bilang apa tadi", "kamu ngomong apa",
            "apa yang kamu katakan", "apa yang kamu lakukan", "tadi kamu ngapain", "apa yang terjadi",
            "katakan", "bacakan jawabannya", "sebutkan", "ulangi", "ulangi lagi", "katakan lagi",
            "bilang lagi",
        ])

    private static let replyNod = PhraseSet(
        phrases: [
            "ya", "iya", "yap", "mhm", "hmm", "mm", "oke", "ok", "okay", "baik", "baiklah", "paham",
            "saya paham", "aku paham", "mengerti", "saya mengerti", "aku mengerti", "benar", "betul",
            "tentu", "tentu saja", "bagus", "keren", "menarik", "sip", "siap", "begitu", "masuk akal",
        ],
        around: ["oh", "ah", "nah", "ya"])

    private static let replyWait = PhraseSet(
        phrases: [
            "tunggu", "tunggu dulu", "tunggu sebentar", "tunggu bentar", "sebentar", "bentar",
            "sebentar ya", "sebentar lagi", "satu menit", "satu detik", "semenit", "sedetik",
            "beri saya waktu sebentar", "kasih saya waktu sebentar", "jeda",
        ],
        around: ["tidak", "nggak", "eh", "oh", "maaf", "tolong", "ya", "dulu"])

    private static let replyGoOn = PhraseSet(
        phrases: [
            "lanjut", "lanjutkan", "lanjut saja", "lanjutkan saja", "teruskan", "terus", "terus saja",
            "silakan lanjut", "silakan lanjutkan", "silakan teruskan", "kamu bisa lanjut", "saya dengar",
            "saya mendengarkan", "aku dengar", "saya sudah kembali", "aku sudah kembali",
        ],
        around: ["tolong", "maaf", "ya", "sekarang", "silakan"])
}
