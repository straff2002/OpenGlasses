import Foundation

/// Who a full, crash or pilot report from this phone can be addressed to, and what it may carry
/// when it is (Plan NO P0). Plain values, so every combination is a test.
///
/// `ReportPolicy` gets its addresses here, and asks `allows` before it approves a full report. It's
/// made again from the phone as it is then for every check: a company profile, a licence, the saved
/// addresses or Medical Compliance can all change while a report is on screen.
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

    /// What Settings says under the support email. Nil when the address saved there is the one used.
    struct SupportEmailNote: Equatable {
        var text: String
        var isWarning: Bool
    }

    /// `pilotReportsAreOn` is the pilot switch, whoever the contacts are. It adds a sentence, and
    /// nothing else here reads it: pilot reports never use these addresses, and can't be saved.
    func supportEmailNote(pilotReportsAreOn: Bool) -> SupportEmailNote? {
        let saved = supportEmail.trimmingCharacters(in: .whitespacesAndNewlines)
        let recipient = supportRecipient
        if let recipient, recipient == saved { return nil }
        // It's the office or the developer. Technical details never go to the office, so its
        // sentences say which reports do.
        let isOffice = recipient.map { !DeveloperContact.isDeveloper($0) } ?? false

        var sentences: [String]
        let isWarning: Bool
        if saved.isEmpty {
            isWarning = false
            if let recipient {
                sentences = [isOffice
                    ? String(localized: "Empty: reports with conversations or jobs go to \(recipient).")
                    : String(localized: "Empty: reports go to \(recipient).")]
            } else if companyPhone {
                sentences = [String(localized: "Empty: this is a company phone, so reports with conversations or jobs can only be shared or saved until its support address is added.")]
            } else {
                sentences = [String(localized: "Empty: while Medical Compliance is on, reports with conversations or jobs can only be shared or saved until a support address is added.")]
            }
        } else if !SupportReportRecipient.isPlausible(saved) {
            isWarning = true
            if let recipient {
                sentences = [isOffice
                    ? String(localized: "That doesn't look like an email address, so reports with conversations or jobs will go to \(recipient) until it's fixed.")
                    : String(localized: "That doesn't look like an email address, so reports will go to \(recipient) until it's fixed.")]
            } else {
                sentences = [String(localized: "That doesn't look like an email address. Reports with conversations or jobs can only be shared or saved until it's fixed.")]
            }
        } else {
            // Only the developer's own address is plausible and not used.
            isWarning = true
            sentences = [companyPhone
                ? String(localized: "That's an address of Avenkin's developer. A company phone doesn't use it for reports with conversations or jobs.")
                : String(localized: "That's an address of Avenkin's developer. While Medical Compliance is on, it isn't used for reports with conversations or jobs.")]
            sentences.append(recipient.map { String(localized: "Those reports go to \($0).") }
                ?? String(localized: "Those reports can only be shared or saved until another address is added."))
        }
        // Then the developer is the only one technical details can go to.
        if crashRoute.contents == .technicalOnly {
            sentences.append(String(localized: "Technical details go to Avenkin's developer, including after a crash."))
        }
        if pilotReportsAreOn {
            sentences.append(String(localized: "Pilot reports follow their own settings instead."))
        }
        return SupportEmailNote(text: sentences.joined(separator: " "), isWarning: isWarning)
    }
}
