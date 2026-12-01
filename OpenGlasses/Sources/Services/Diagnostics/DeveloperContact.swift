import Foundation

/// Which email addresses reach Avenkin's developer (Plan NO decision 2).
///
/// By domain, not by `supportEmail`: the published address changes (Plan FZ), and a check against
/// only today's would miss the old one or the new one. A personal address, or one that forwards its
/// mail, can't be recognised.
enum DeveloperContact {

    /// Where a report to the developer goes — the published support and privacy address. Defined
    /// once so the rules, Settings and the tests cannot drift apart. Whether an address is the
    /// developer's is `isDeveloper`'s question, never a comparison with this one.
    static let supportEmail = "g@skunkworks.kiwi"

    static let domains = ["avenkin.com", "skunkworks.kiwi"]

    /// True for any address at one of `domains` or a subdomain of one. The part before the `@`
    /// never matters, so capitals and `+tags` don't either.
    static func isDeveloper(_ address: String) -> Bool {
        let folded = plain(address).lowercased()
        guard let at = folded.lastIndex(of: "@") else { return false }
        let domain = folded[folded.index(after: at)...]
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return domains.contains { domain == $0 || domain.hasSuffix("." + $0) }
    }

    /// `address` without spaces or invisible characters, and with full-width letters and
    /// punctuation written the ordinary way, as a mail server would read it.
    static func plain(_ address: String) -> String {
        let compatible = address.precomposedStringWithCompatibilityMapping
            .replacingOccurrences(of: "\u{3002}", with: ".")   // the ideographic full stop
        return String(String.UnicodeScalarView(compatible.unicodeScalars.filter {
            !CharacterSet.whitespacesAndNewlines.contains($0) && !CharacterSet.controlCharacters.contains($0)
        }))
    }
}
