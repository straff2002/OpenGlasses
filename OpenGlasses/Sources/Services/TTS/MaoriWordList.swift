import Foundation

/// The te reo Māori words `MaoriPronunciation` knows without their macrons, written as they should
/// be. One list does two jobs: "Whangarei" is recognised as Māori, and its missing macron is put back.
///
/// A word here must not also be an English word or a common name from elsewhere, or English replies
/// would change. Left out for that reason: Mere, Hone, Tame, Pita, Rata, Maui (the island), Kia (the
/// car), Kai, Manu, Ana, Ora, kiwi, mana, kina, pipi. Most are still said as Māori with their macrons
/// or in a phrase ("Hōne", "Kia ora").
///
/// `·` keeps two vowels apart where two words were joined ("Roto·iti"), and puts the stress on the
/// part after it.
enum MaoriWordList {

    /// Recognised with or without a capital.
    static let words = """
        Māori Pākehā whānau whanaunga whanaungatanga iwi hapū marae wharenui aroha mahi mihi mihimihi karakia \
        waiata haka hāngī hongi hīkoi tikanga kaupapa kōrero whakapapa whakataukī tamariki mokopuna kaumātua kuia \
        rangatahi rangatira rangatiratanga tangata whenua moana maunga wairua hauora kōhanga wānanga pounamu taonga \
        koha kete piupiu kererū kākāpō pūkeko tuatara takahē wētā huhu pāua kūmara toheroa kauri rimu tōtara \
        pōhutukawa mānuka kānuka harakeke kōwhai nīkau ponga koru karanga pōwhiri Matariki Kīngitanga rāhui \
        kaitiaki kaitiakitanga manaaki manaakitanga kotahitanga rohe rūnanga papakāinga wāhine tamaiti \
        kaiako ākonga mōrena taihoa puku waka tangi tangihanga urupā kaimoana rongoā whāngai hinengaro tinana \
        pīwakawaka kāinga tūrangawaewae kawanatanga mātauranga kaiwhakahaere koutou mahinga Aotearoa
        """

    /// Recognised without a capital only: the capitalised form is a name from elsewhere.
    static let lowercaseWords = "hui moko kura tūī"

    /// Places, people, iwi and figures of story. Recognised only with a capital.
    static let names = """
        Whangārei Kaitāia Kerikeri Paihia Waitangi Ōpononi Kaikohe Kawakawa Moerewa Hokianga Maungatūroto \
        Maungatapere Ruakākā Whangaroa Mangōnui Ahipara Ōmāpere Matakana Ōrewa Whangaparāoa Waiheke Takapuna \
        Manukau Manurewa Pakuranga Papakura Papatoetoe Ōtāhuhu Ōtara Māngere Onehunga Waitākere Waitematā Kaipara \
        Piha Karekare Titirangi Remuera Ōrākei Kohimarama Waiuku Pukekohe Tuakau Waikato Kirikiriroa Ngāruawāhia \
        Whaingaroa Kāwhia Ōtorohanga Waitomo Putāruru Tokoroa Matamata Paeroa Waihī Whangamatā Tairua Pāuanui \
        Whitianga Hauraki Tauranga Katikati Maketū Pāpāmoa Mauao Maunganui Whakatāne Ōhope Kawerau Ōpōtiki Rotorua \
        Ngongotahā Roto·iti Rotomā Tarawera Waimangu Waiōtapu Mokoia Taupō Tūrangi Tongariro Ruapehu Ngāuruhoe \
        Ohakune Raetihi Taumarunui Tūranga Ruatoria Tokomaru Wairoa Māhia Waikaremoana Ahuriri Heretaunga Waipawa \
        Waipukurau Taranaki Waitara Hāwera Ōpunake Ōakura Pātea Whanganui Rangitīkei Manawatū Horowhenua Ōtaki \
        Waikanae Paraparaumu Paekākāriki Kāpiti Porirua Pukerua Wainuiomata Remutaka Wairarapa Pōneke Ōtautahi \
        Ōtepoti Tāmaki Makaurau Aoraki Kaikōura Waipara Waimakariri Rangiora Kaiapoi Akaroa Hokitika Punakaiki \
        Karamea Motueka Tākaka Tāhunanui Waimea Temuka Timaru Ōamaru Waitaki Waimate Wānaka Hāwea Wakatipu \
        Whakatipu Manapōuri Tekapo Takapō Pūkaki Ōmarama Moeraki Waikouaiti Maniototo Rakiura Mataura Ōtatara \
        Waihōpai Waiau Rakaia Rangitata Waiouru Eketāhuna Pahiatua Ruamāhanga Whakaari Rangitoto Karāpiro Arapuni \
        Mangakino Ātiamuri Waiwera Pūhoi Waipū Mangawhai Muriwai Kumeū Huapai Waimauku Ōhakea Ōhau Ōwairaka \
        Whātua Pāoa Māmoe Hemi Wiremu Rāwiri Mereana Ngaio Ngaire Anahera Marama Hinemoa Tūtānekai Tāmati Pāora Rewi Rongomai \
        Tamihana Āpirana Ngata Pōmare Hēnare Mihaka Matiu Hohepa Piripi Tīmoti Wikitōria Kahurangi Rangimārie \
        Rangi Tāwhiao Tūheitia Mahuta Waititi Ihaia Tipene Ngārimu Kahungunu Porou Tūhoe Tainui Maniapoto \
        Tūwharetoa Raukawa Ngāpuhi Ngāti Rangitāne Muaūpoko Waitaha Papatūānuku Ranginui Tangaroa Tāwhirimātea \
        Tūmatauenga Hawaiki
        """

    /// Said as Māori together, though some of the words alone are left as they are.
    static let phrases = [
        "Kia ora", "Kia kaha", "Ka pai", "Ka kite", "Ka kite anō", "Kei te pai", "Haere mai", "Haere rā", "Nau mai",
        "Ata mārie", "Pō mārie", "Ngā mihi", "Ngā mihi nui", "Aroha nui", "Tēnā koe", "Tēnā koutou", "te reo",
        "Kapa haka", "Tā moko", "Hei tiki", "Kōhanga reo", "Kura kaupapa", "Tangata whenua", "Mana whenua",
        "Tāmaki Makaurau", "Te Whanga·nui-a-Tara", "Te Ika-a-Māui", "Te Waipounamu", "Te Tai Tokerau", "Te Moana-nui-a-Kiwa",
        "Te Awamutu", "Te Kūiti", "Te Aroha", "Te Puke", "Te Anau", "Te Atatū", "Te Urewera", "Te Kauwhata", "Te Araroa",
        "Te Papa", "Te Papa Tongarewa", "Te Ara", "Waka Kotahi", "Kāinga Ora", "Oranga Tamariki", "Te Whatu Ora",
        "Te Puni Kōkiri", "Te Tiriti", "Te Tiriti o Waitangi", "Te Pāti Māori", "Te Pūkenga",
        "Ngāi Tahu", "Kāi Tahu", "Ngāi Tūhoe", "Ngāi Te Rangi", "Te Arawa", "Te Rarawa", "Te Aupōuri", "Te Whakatōhea",
        "Te Whānau-ā-Apanui", "Te Āti Awa", "Ngā Rauru", "Tāne Mahuta", "Hine-nui-te-pō",
        "Te Rauparaha", "Te Kooti", "Te Puea", "Te Kanawa", "Taika Waititi", "Hone Heke",
    ]

    /// Said another way than the spelling rules give. In the town and river of Whanganui "wh" is
    /// closer to "w" than to "f"; Wellington's harbour, in the phrases, keeps its "f".
    static let respelled = ["whanganui": "wanganui", "aotearoa": "aotea·roa"]

    /// Letters for two words the rules leave sounding like "merry" and the English "puke".
    static let spokenLetters = ["marae": "ma-rye", "puke": "poo-kay"]
}
