import Foundation

/// The `0x40` time-sync request (`docs/heycyan-protocol.md` §4.6, SDK layout), nine payload bytes:
///
/// | Offset | Content |
/// |---|---|
/// | 0–5 | year − 2000, month, day, hour, minute, second — each BCD (tens high nibble) |
/// | 6 | language code |
/// | 7 | time-zone byte |
/// | 8 | `01` |
///
/// The vendor SDK takes local time **plus one second** when it builds the request, to cover the
/// delay to the glasses; so does this. A field report ties correctly dated media filenames to a
/// sync on every connection, which is why the session sends it on every connection.
///
/// What the glasses do with the language code is not established (voice prompts, presumably), and
/// how they decode the time-zone byte is unknown; both are sent exactly as the SDK builds them.
struct HeyCyanTimeSync: Equatable, Sendable {
    let year: UInt8
    let month: UInt8
    let day: UInt8
    let hour: UInt8
    let minute: UInt8
    let second: UInt8
    let languageByte: UInt8
    let timeZoneByte: UInt8

    /// - Parameters:
    ///   - date: the moment the request is built; one second is added.
    ///   - timeZone: the phone's zone, daylight saving included at `date`.
    ///   - languageCode / regionCode: the phone's, as `Locale` reports them (`"id"`, `"he"`, `"zh"`…).
    init(date: Date, timeZone: TimeZone, languageCode: String?, regionCode: String?) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let sent = date.addingTimeInterval(1)
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: sent)
        // Years outside 2000–2099 do not fit two BCD digits. Clamped rather than wrapped, so a
        // wrong phone clock cannot turn 2100 into 2000.
        year = Self.bcd(min(max((parts.year ?? 2000) - 2000, 0), 99))
        month = Self.bcd(parts.month ?? 1)
        day = Self.bcd(parts.day ?? 1)
        hour = Self.bcd(parts.hour ?? 0)
        minute = Self.bcd(parts.minute ?? 0)
        second = Self.bcd(parts.second ?? 0)
        languageByte = Self.languageCode(language: languageCode, region: regionCode)
        timeZoneByte = Self.timeZoneByte(offsetSeconds: timeZone.secondsFromGMT(for: sent))
    }

    var payload: [UInt8] {
        [year, month, day, hour, minute, second, languageByte, timeZoneByte, 0x01]
    }

    /// The phone's current clock, zone and language.
    static func now(_ date: Date = Date()) -> HeyCyanTimeSync {
        let locale = Locale.current
        return HeyCyanTimeSync(date: date, timeZone: .current,
                               languageCode: locale.language.languageCode?.identifier,
                               regionCode: locale.region?.identifier)
    }

    // MARK: - Encodings

    /// Two-digit BCD: tens in the high nibble, units in the low (`59` → `0x59`).
    static func bcd(_ value: Int) -> UInt8 {
        let clamped = min(max(value, 0), 99)
        return UInt8((clamped / 10) << 4 | (clamped % 10))
    }

    /// `2 × ((24 + offset hours) mod 24) + 1`, truncated. Quarter hours are lost (+5:45 sends what
    /// +5:30 sends), and the encoding is not one-to-one beyond ±12 h: +12 and −12 both give `0x19`,
    /// +13 and −11 `0x1B`, +14 and −10 `0x1D`. Sent exactly so; the glasses' decoding is unknown.
    static func timeZoneByte(offsetSeconds: Int) -> UInt8 {
        let hours = Double(offsetSeconds) / 3600
        let wrapped = (24 + hours).truncatingRemainder(dividingBy: 24)
        let positive = wrapped < 0 ? wrapped + 24 : wrapped
        return UInt8(Int(positive * 2 + 1))
    }

    /// The SDK's language table. It uses the old two-letter codes for Indonesian (`in`) and Hebrew
    /// (`iw`), where iOS reports `id` and `he`, so both spellings map. Chinese depends on the
    /// region: `CN` simplified, `HK`/`TW` traditional, any other region English, as the SDK does.
    /// Unlisted languages send English (`01`).
    static func languageCode(language: String?, region: String?) -> UInt8 {
        guard let language = language?.lowercased() else { return english }
        if language == "zh" {
            switch region?.uppercased() {
            case "CN": return 0x00
            case "HK", "TW": return 0x02
            default: return english
            }
        }
        return table[language] ?? english
    }

    static let english: UInt8 = 0x01

    private static let table: [String: UInt8] = [
        "en": 0x01, "el": 0x03, "fr": 0x04, "de": 0x05, "it": 0x06, "es": 0x07, "nl": 0x08,
        "pt": 0x09, "ru": 0x0A, "tr": 0x0B, "ja": 0x0C, "ko": 0x0D, "pl": 0x0E, "ro": 0x0F,
        "ar": 0x10, "th": 0x11, "vi": 0x12, "in": 0x13, "id": 0x13, "hi": 0x14, "cs": 0x15,
        "sk": 0x16, "hu": 0x17, "iw": 0x18, "he": 0x18, "hr": 0x19, "sl": 0x1A,
    ]
}
