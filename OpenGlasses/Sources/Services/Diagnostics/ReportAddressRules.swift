import Foundation

/// Who a support, crash or pilot report from this phone can be addressed to, and what it may carry
/// when it is (Plan NO P0). Plain values, so every combination is a test.
///
/// A report keeps the `Delivery` it was built for. Before it's emailed or shared, `allows` checks it
/// against the phone as it is then: a company profile, a licence, the saved addresses or Medical
/// Compliance can all change while the report is on screen.
struct ReportAddressRules: Equatable {
    var companyPhone = false
    var medicalCompliance = false
    /// As saved in Settings, or set by an organisation's profile.
    var supportEmail = ""
    /// Who the company's job reports go to.
    var officeRecipients: [String] = []

    /// How the report was opened.
    enum Route: Equatable {
        case support
        case crash
        /// With the contacts the report may still go to. One that was removed stays removed.
        case pilot(contacts: [String])
    }

    struct Delivery: Equatable {
        /// Empty means share only.
        var recipients: [String]
        var contents: CrashReportRoute.Contents
    }

    var supportRecipient: String? {
        SupportReportRecipient.resolve(configured: supportEmail, organisationPhone: companyPhone,
                                       organisationRecipients: officeRecipients,
                                       medicalCompliance: medicalCompliance)
    }

    var crashRoute: CrashReportRoute {
        CrashReportRoute.resolve(configured: supportEmail, organisationPhone: companyPhone,
                                 medicalCompliance: medicalCompliance)
    }

    /// Where a report opened this way goes now. Nothing is ever added to a report that was made
    /// with technical details only.
    func delivery(for route: Route, technicalOnly: Bool) -> Delivery {
        switch route {
        case .support:
            return Delivery(recipients: supportRecipient.map { [$0] } ?? [],
                            contents: technicalOnly ? .technicalOnly : .normal)
        case .crash:
            return Delivery(recipients: [crashRoute.recipient],
                            contents: technicalOnly ? .technicalOnly : crashRoute.contents)
        case .pilot(let contacts):
            return Delivery(recipients: PilotReportRecipients.allowed(contacts, medicalCompliance: medicalCompliance),
                            contents: technicalOnly ? .technicalOnly : .normal)
        }
    }

    /// Whether a report built for `built` can still be sent that way.
    func allows(_ built: Delivery, for route: Route) -> Bool {
        if built.contents == .normal, built.recipients.contains(where: DeveloperContact.isDeveloper),
           !mayAddressDeveloperNormally(route) { return false }
        return built == delivery(for: route, technicalOnly: built.contents == .technicalOnly)
    }

    /// Whether the developer may be addressed with conversations and jobs. On a company phone only
    /// pilot contacts may (decision 3); in Medical Compliance nothing may (decision 10).
    private func mayAddressDeveloperNormally(_ route: Route) -> Bool {
        if medicalCompliance { return false }
        if case .pilot = route { return true }
        return !companyPhone
    }

    // MARK: - Words

    /// Said on the sheet whenever it's true.
    func pilotDeveloperNote(for route: Route, recipients: [String]) -> String? {
        guard case .pilot = route, companyPhone, !medicalCompliance,
              recipients.contains(where: DeveloperContact.isDeveloper) else { return nil }
        return String(localized: "This includes Avenkin's developer, who will receive that day's conversations and jobs.")
    }

    /// Why a report has no address, and what to do about it.
    func noAddressNote(for route: Route) -> String {
        if case .pilot = route {
            return String(localized: "While Medical Compliance is on, pilot reports can't be emailed to the developer from here, and there are no other pilot contacts. Add one in Settings → Advanced & Support, or share the file below.")
        }
        return companyPhone
            ? String(localized: "This phone has no company address to send this report to. Ask your manager for one and add it in Settings → Advanced & Support, or share the file below.")
            : String(localized: "Add a support address in Settings → Advanced & Support, or share the file below. While Medical Compliance is on, reports with conversations can't be emailed to the developer from here.")
    }

    /// What Settings says under the support email. Nil when the address saved there is the one used.
    struct SupportEmailNote: Equatable {
        var text: String
        var isWarning: Bool
    }

    var supportEmailNote: SupportEmailNote? {
        let saved = supportEmail.trimmingCharacters(in: .whitespacesAndNewlines)
        let recipient = supportRecipient
        if let recipient, recipient == saved { return nil }

        var sentences: [String]
        let isWarning: Bool
        if saved.isEmpty {
            isWarning = false
            if let recipient {
                sentences = [String(localized: "Empty: reports go to \(recipient).")]
            } else if companyPhone {
                sentences = [String(localized: "Empty: this is a company phone, so reports can only be shared until its support address is added.")]
            } else {
                sentences = [String(localized: "Empty: while Medical Compliance is on, reports can only be shared until a support address is added.")]
            }
        } else if !SupportReportRecipient.isPlausible(saved) {
            isWarning = true
            sentences = [recipient.map { String(localized: "That doesn't look like an email address, so reports will go to \($0) until it's fixed.") }
                ?? String(localized: "That doesn't look like an email address. Reports can only be shared until it's fixed.")]
        } else {
            // Only the developer's own address is plausible and not used.
            isWarning = true
            sentences = [companyPhone
                ? String(localized: "That's an address of Avenkin's developer. A company phone doesn't use it for reports with conversations or jobs.")
                : String(localized: "That's an address of Avenkin's developer. While Medical Compliance is on, it isn't used for reports with conversations or jobs.")]
            sentences.append(recipient.map { String(localized: "Those reports go to \($0).") }
                ?? String(localized: "Those reports can only be shared until another address is added."))
        }
        if crashRoute.contents == .technicalOnly {
            sentences.append(String(localized: "After a crash, a report can still go to the developer, with technical details only."))
        }
        return SupportEmailNote(text: sentences.joined(separator: " "), isWarning: isWarning)
    }
}
