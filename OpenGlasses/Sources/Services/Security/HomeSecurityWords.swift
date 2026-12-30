import Foundation

/// Whether words name a lock, a door, a gate, a garage or an alarm.
///
/// A standing yes never covers one of those. An id or a HomeKit action says so outright, but a
/// device, a Shortcut or a free-text command only has its name to go by, in whichever language the
/// home was set up in. A miss here would act on a door without asking and a false match only asks
/// once more, so a word that could be either is in the list.
enum HomeSecurityWords {

    static func names(_ text: String) -> Bool {
        guard !text.isEmpty else { return false }
        let lowered = split(text).lowercased()
        if stems.contains(where: lowered.contains) { return true }
        return lowered.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .contains { words.contains(String($0)) }
    }

    /// Any text inside a call's arguments, nested ones included.
    static func names(in value: Any) -> Bool {
        switch value {
        case let text as String: return names(text)
        case let list as [Any]: return list.contains { names(in: $0) }
        case let object as [String: Any]: return object.contains { names($0.key) || names(in: $0.value) }
        default: return false
        }
    }

    /// "HassOpenCover" is three words.
    private static func split(_ text: String) -> String {
        var out = ""
        var previousWasLower = false
        for character in text.precomposedStringWithCanonicalMapping {
            if character.isUppercase, previousWasLower { out.append(" ") }
            out.append(character)
            previousWasLower = character.isLowercase
        }
        return out
    }

    /// Matched as whole words: inside a longer word they mean something else ("clock", "outdoor").
    private static let words: Set<String> = [
        // English
        "lock", "locks", "locked", "unlock", "unlocks", "unlocked", "door", "doors", "gate", "gates",
        "deadbolt", "latch", "arm", "disarm", "security", "burglar", "siren", "intercom", "buzzer", "shutter", "shutters",
        // Spanish, Portuguese, Italian
        "puerta", "puertas", "portón", "porton", "reja", "seguridad", "porta", "portas", "porte", "portão",
        "portao", "fechadura", "tranca", "segurança", "portone", "cancello", "sicurezza", "antifurto",
        // French
        "portes", "portail", "portillon", "verrou", "verrous", "sécurité",
        // German, Dutch
        "tür", "türen", "tor", "tore", "deur", "deuren", "poort", "slot", "sloten", "hek",
        // Polish, Czech, Hungarian
        "drzwi", "brama", "bramka", "zamek", "furtka", "dveře", "dvere", "vrata", "brána", "zámek",
        "ajtó", "kapu", "zár",
        // Russian, Ukrainian
        "дверь", "двери", "дверью", "замок", "замки", "ворота", "калитка", "двері", "хвіртка", "брама",
        // Arabic, Urdu, Hebrew, Hindi
        "باب", "الباب", "بوابة", "البوابة", "قفل", "القفل", "دروازہ", "دروازے", "تالا",
        "דלת", "הדלת", "שער", "השער", "מנעול", "המנעול", "दरवाज़ा", "दरवाजा", "दरवाज़े", "दरवाजे", "ताला", "गेट",
    ]

    /// Matched anywhere: long enough to mean only this, or in a script written without spaces.
    private static let stems: [String] = [
        "garag", "alarm", "allarme", "cerradura", "cerrojo", "serrure", "serratura", "schloss",
        "haustür", "eingangstür", "wohnungstür", "kellertür", "terrassentür", "balkontür", "hoftor",
        "voordeur", "achterdeur", "riaszt", "гараж", "сигнализац", "сигналізац", "جراج", "كراج", "إنذار", "الارم",
        "גראז", "אזעק", "गैराज", "अलार्म",
        "ドア", "玄関", "鍵", "ガレージ", "門", "警報", "アラーム", "シャッター",
        "도어", "현관", "문 열", "문을", "대문", "자물쇠", "차고", "경보",
        "门", "門鎖", "锁", "鎖", "车库", "車庫", "警报",
    ]
}
