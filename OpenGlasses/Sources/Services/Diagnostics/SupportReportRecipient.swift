import Foundation

/// Where a support report is emailed. Pure, so each rule is a test.
///
/// 1. The address set in Diagnostics & Support (or by an organisation profile), when it is shaped
///    like one.
/// 2. **On a company phone (`ReportPhone`), never the developer.** A technician who taps *Send to
///    support* means their own office, and a support report carries customers' names and addresses
///    the developer has no business receiving. A saved address that is the developer's counts as
///    not set. The phone then uses the first office that already receives its job reports, and with
///    neither there is no address at all — the sheet says so and offers the share sheet instead.
/// 3. **In Medical Compliance, never the developer either.** A personal phone uses a saved address
///    that isn't the developer's, or none.
/// 4. Any other personal phone falls back to the developer's support address, so a typo never sends
///    a report nowhere.
enum SupportReportRecipient {
    static func resolve(configured: String, organisationPhone: Bool = false,
                        organisationRecipients: [String] = [],
                        medicalCompliance: Bool = false) -> String? {
        let trimmed = configured.trimmingCharacters(in: .whitespacesAndNewlines)
        let keepsFromDeveloper = organisationPhone || medicalCompliance
        func isUsable(_ address: String) -> Bool {
            isPlausible(address) && !(keepsFromDeveloper && DeveloperContact.isDeveloper(address))
        }
        if isUsable(trimmed) { return trimmed }
        if organisationPhone {
            return organisationRecipients
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first(where: isUsable)
        }
        return medicalCompliance ? nil : DeveloperContact.supportEmail
    }

    /// Characters that separate, quote or group addresses in a mail header. None is in an ordinary
    /// address, and any could make one field hold two. An apostrophe is allowed: names have them.
    private static let headerCharacters = CharacterSet(charactersIn: ",;:<>()[]\\\"\u{201C}\u{201D}\u{201E}\u{3001}")
        .union(.controlCharacters)
    private static let domainCharacters = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-."))

    /// One address: one `@`, something before it, a dotted domain after it, no spaces, and nothing
    /// a mail header reads as a list or a second address. Otherwise loose: Mail is the real check,
    /// and this only has to stop an obvious typo, or a second recipient, getting through.
    static func isPlausible(_ address: String) -> Bool {
        // A full-width comma or @ counts as the ordinary one it can be read as.
        let read = address.precomposedStringWithCompatibilityMapping
        guard !address.isEmpty, address.count <= 254,
              read.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              read.rangeOfCharacter(from: headerCharacters) == nil,
              read.filter({ $0 == "@" }).count == 1 else { return false }
        let parts = address.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty else { return false }
        let domain = parts[1]
        return domain.unicodeScalars.allSatisfy(domainCharacters.contains)
            && domain.contains(".") && !domain.hasPrefix(".") && !domain.hasSuffix(".")
    }
}
