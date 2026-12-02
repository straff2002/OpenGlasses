import Foundation

/// The report screen's words (Plan NO §6). `ReportWordingTests` holds them to the plan's, and pairs
/// each one that says something isn't included with the test that proves it.
enum ReportWording {

    // MARK: - What to send

    static func name(of kind: ReportContents.Kind, from entry: ReportEntryPoint.Kind) -> String {
        switch kind {
        case .technical: return String(localized: "Technical details only")
        case .reply: return String(localized: "This reply")
        case .conversation:
            return entry == .settings ? String(localized: "Last conversation") : String(localized: "This conversation")
        case .day: return String(localized: "A day")
        case .job: return String(localized: "A job")
        }
    }

    /// What's included, under the choice's name. Every choice but technical details also has
    /// `fullReport`.
    static func includes(_ kind: ReportContents.Kind) -> String {
        switch kind {
        case .technical:
            return GlassesSupportPolicy.isSupported
                ? String(localized: "The app version, this phone, your glasses' connection, battery and feature results, the app's events, self-test results, crash notes, some settings (such as your AI provider) and counts (such as how many documents you have). No conversations, jobs, documents, photos or names. It includes your language, region, App Store country and time zone, but not your location.")
                : String(localized: "The app version, this phone, the app's events, self-test results, crash notes, some settings (such as your AI provider) and counts (such as how many documents you have). No conversations, jobs, documents, photos or names. It includes your language, region, App Store country and time zone, but not your location.")
        case .reply:
            return String(localized: "Your question and this reply, how the AI answered, and the app's events from a minute before to a minute after. For web searches, Field Assist lookups and rule chains, what was asked and what came back.")
        case .conversation:
            return String(localized: "Everything said in it, how the AI answered, and the app's events from five minutes before to five minutes after. For web searches, Field Assist lookups and rule chains, what was asked and what came back.")
        case .day:
            return String(localized: "That day's conversations, jobs and job logs, how the AI answered, the activity trail, the app's events and recent debug messages. For web searches, Field Assist lookups and rule chains, what was asked and what came back.")
        case .job:
            return String(localized: "Everything said on the job, its job log, how the AI answered, the app's events from five minutes before it started to five minutes after it ended, and recent debug messages. For web searches, Field Assist lookups and rule chains, what was asked and what came back.")
        }
    }

    static var fullReport: String {
        GlassesSupportPolicy.isSupported
            ? String(localized: "It also includes details about this phone and your glasses, and crash notes from that time. Your company, name, technician ID, licence and enrolment are included if they're set. It can contain customers' names, addresses and anything else that was said. Text from your manuals' tables and pages is left out of lookup results, but answers and rule chains can still quote it.")
            : String(localized: "It also includes details about this phone, and crash notes from that time. Your company, name, technician ID, licence and enrolment are included if they're set. It can contain customers' names, addresses and anything else that was said. Text from your manuals' tables and pages is left out of lookup results, but answers and rule chains can still quote it.")
    }

    static var customNames: String {
        String(localized: "Tools and models you named yourself are shown as \"custom\".")
    }

    static var otherConversations: String { String(localized: "Include conversations outside jobs") }
    static var otherConversationsNote: String {
        String(localized: "Turn off to leave out conversations that weren't part of a job. The activity trail is still included, and can mention things from outside jobs.")
    }

    static var when: String { String(localized: "When") }
    static var lastDay: String { String(localized: "Last 24 hours") }
    static var allKept: String { String(localized: "Up to 7 days") }
    static var whenNote: String { String(localized: "Includes earlier times the app was open.") }

    // MARK: - Send to

    /// Who a report goes to. The contents decide what's said about the developer.
    static func recipient(_ recipient: ReportRecipient, contents: ReportContents.Kind,
                          policy: ReportPolicy) -> String {
        switch recipient {
        case .developer(let address):
            guard contents == .technical else {
                return String(localized: "Avenkin's developer, at \(address). This report includes what was said.")
            }
            return policy.isCompanyPhone
                ? String(localized: "Avenkin's developer, at \(address). On a company phone, you can't choose the developer for reports with conversations or jobs.")
                : String(localized: "Avenkin's developer, at \(address).")
        case .supportEmail(let address):
            return policy.isCompanyPhone
                ? String(localized: "Your company's support address, \(address).")
                : String(localized: "Your support address, \(address). Change it in Settings › Advanced & Support.")
        case .office(let address):
            return String(localized: "The office that receives your job reports, at \(address).")
        case .pilotContacts(let contacts):
            let addresses = contacts.joined(separator: ", ")
            let who = String(localized: "Your pilot contacts: \(addresses). Change them in Settings › Advanced & Support.")
            guard policy.isCompanyPhone, contacts.contains(where: DeveloperContact.isDeveloper) else { return who }
            return who + " " + String(localized: "This includes Avenkin's developer, who will receive that day's conversations and jobs.")
        }
    }

    static func withoutAddress(_ reason: ReportWithoutAddress) -> String {
        switch reason {
        case .companyPhone:
            return String(localized: "Your company hasn't added a support address. Ask your manager for it, or share the file with someone at your company.")
        case .medicalCompliance:
            return String(localized: "Add a support address in Settings › Advanced & Support, or share the file. While Medical Compliance is on, reports with conversations can't be emailed to the developer from here.")
        case .pilotContacts:
            return String(localized: "While Medical Compliance is on, pilot reports can't be emailed to the developer from here, and there are no other pilot contacts. Add one in Settings → Advanced & Support, or share the file.")
        }
    }

    /// Said when changing the contents took the developer off a report, or nil when it didn't.
    static func developerRemoved(from before: ReportSelection, to after: ReportSelection) -> String? {
        guard before.recipient?.kind == .developer, after.recipient?.kind != .developer,
              before.contents != after.contents else { return nil }
        guard let address = after.recipient?.addresses.joined(separator: ", ") else {
            return String(localized: "This report can't go to the developer, so it can't be emailed.")
        }
        return String(localized: "This report can't go to the developer, so it now goes to \(address).")
    }

    // MARK: - Buttons and messages

    static func emailNote(addresses: [String]) -> String {
        let address = addresses.joined(separator: ", ")
        return String(localized: "Opens an email to \(address) with the report attached. Nothing is sent until you tap Send, and you can add to the email first.")
    }

    static var shareNote: String { String(localized: "Only share it with people who should see it.") }
    static var saveNote: String { String(localized: "The copy you save stays in Files until you delete it.") }
    static var copied: String { String(localized: "Copied. It can be pasted on this phone for 10 minutes.") }

    static func preview(_ kind: ReportContents.Kind) -> String {
        kind == .technical
            ? String(localized: "This is the whole file. Email, share, save and copy all use this file.")
            : String(localized: "This is the whole file. Email, share and save all use this file.")
    }

    static func masking(_ masked: [String]) -> String {
        guard !masked.isEmpty else { return String(localized: "Nothing in this report looked like a key or token.") }
        let hits = masked.joined(separator: ", ")
        return String(localized: "Masked before you saw it: \(hits).")
    }

    static func afterMail(_ outcome: DiagnosticsEmailOutcome) -> String {
        switch outcome {
        case .sent: return String(localized: "Mail accepted the report. Thank you.")
        case .saved: return String(localized: "Saved to your Mail drafts. It hasn't been sent yet.")
        case .cancelled: return String(localized: "Not sent.")
        case .failed: return String(localized: "Mail couldn't send the report. Share or save it instead.")
        }
    }

    static func noMailAccount(addresses: [String], policy: ReportPolicy) -> String {
        guard addresses.isEmpty else {
            let address = addresses.joined(separator: ", ")
            return String(localized: "This phone has no Mail account, so the share sheet opened. Send the file to \(address).")
        }
        return policy.isCompanyPhone
            ? String(localized: "This phone has no Mail account, so the share sheet opened. Share it with someone at your company.")
            : String(localized: "This phone has no Mail account, so the share sheet opened. Share it with someone who should see it.")
    }

    static var madeAgain: String {
        String(localized: "Your report settings changed, so the report was made again. Check it, then send it.")
    }

    static var saved: String { String(localized: "Saved to Files.") }
    static var auditNotSaved: String {
        String(localized: "Nothing was opened, because the audit record couldn't be saved. While Medical Compliance is on, reports with conversations need one. You can still send technical details from Settings › Advanced & Support › Send a Report.")
    }
    static var fileNotWritten: String { String(localized: "The file could not be written on this phone. Try again.") }

    static var bannerButton: String { String(localized: "Send a Report") }

    // MARK: - Nothing to show

    static var locked: String { String(localized: "Conversations are locked. Unlock them to make this report.") }
    static var lockedChoice: String { String(localized: "Conversations are locked. Unlock them to choose that.") }
    static var noConversation: String { String(localized: "There's no conversation on this phone yet.") }
    static var noJobs: String { String(localized: "There are no saved jobs on this phone.") }
    static var nothing: String { String(localized: "There's nothing on this phone for that.") }
    static var pilotSettingsChanged: String { String(localized: "Your pilot report settings changed. Close this report, then open it again.") }
}
