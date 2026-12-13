import Foundation

/// Discovery rules for HeyCyan-family glasses (`docs/heycyan-protocol.md` §1). Pure.
///
/// **A name is a hint, never proof.** Scans are not filtered by service UUID: the vendor's own demo
/// scans unfiltered, and which two UUIDs its "server UUID" constants hold is unknown. A device is
/// this family only if, after connecting, it has the serial service ``serialService``; anything
/// else is reported as "not this family" whatever it was called. Lookalike families that frame
/// differently (`AB 55 …` or `A5 …` frames) or use another chipset entirely share names and
/// marketing with these; the service check is what tells them apart.
enum HeyCyanDiscovery {

    /// The serial ("large data") service every command uses (Wire).
    static let serialService = "DE5BF728-D711-4E47-AF26-65E3012A5DC7"
    /// Write characteristic (write-without-response on known units).
    static let writeCharacteristic = "DE5BF72A-D711-4E47-AF26-65E3012A5DC7"
    /// Notify characteristic. Subscribed before anything is written.
    static let notifyCharacteristic = "DE5BF729-D711-4E47-AF26-65E3012A5DC7"
    /// Standard Device Information: firmware `2A26`, hardware `2A27`, software `2A28` revision.
    static let deviceInformationService = "180A"
    static let firmwareRevision = "2A26"
    static let hardwareRevision = "2A27"
    static let softwareRevision = "2A28"

    /// Prefixes seen on this family (source lists and field reports). The list changes as models
    /// launch; a match only suggests trying the protocol.
    static let namePrefixes = [
        "O_", "Q_", "M02_", "M02S_", "A02S_", "L801", "W610", "W600", "AM01", "AM02", "AIMB-",
        "BV100", "BV200", "BV300", "BV400", "BV500", "A2C_", "YJ02", "G02", "G03", "Q01", "Q02",
        "QC0", "AQC",
    ]

    /// Names that are known **not** to be this family despite matching something above.
    static let excludedSubstrings = ["dpvr"]

    /// Whether an advertised name suggests this family.
    static func nameSuggestsFamily(_ name: String?) -> Bool {
        guard let name = name?.trimmingCharacters(in: .whitespaces), !name.isEmpty else { return false }
        let lower = name.lowercased()
        if excludedSubstrings.contains(where: lower.contains) { return false }
        if lower.contains("heycyan") || lower.contains("cyan") { return true }
        let upper = name.uppercased()
        if namePrefixes.contains(where: upper.hasPrefix) { return true }
        return matchesCYStyle(upper) || matchesMModel(upper) || matchesW6xxT(upper)
    }

    /// `CY` + space + two digits + `_`, e.g. `CY 01_A1B2`.
    private static func matchesCYStyle(_ name: String) -> Bool {
        let chars = Array(name)
        guard chars.count >= 6, chars[0] == "C", chars[1] == "Y", chars[2] == " " else { return false }
        return chars[3].isNumber && chars[4].isNumber && chars[5] == "_"
    }

    /// `M01`…`M23` (optionally a letter), e.g. `M08T_…`.
    private static func matchesMModel(_ name: String) -> Bool {
        let chars = Array(name)
        guard chars.count >= 3, chars[0] == "M", chars[1].isNumber, chars[2].isNumber,
              let number = Int(String(chars[1...2])) else { return false }
        return (1...23).contains(number)
    }

    /// `W6xxT`.
    private static func matchesW6xxT(_ name: String) -> Bool {
        let chars = Array(name)
        guard chars.count >= 5, chars[0] == "W", chars[1] == "6" else { return false }
        return chars[2].isNumber && chars[3].isNumber && chars[4] == "T"
    }
}
