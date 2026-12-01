import Foundation

/// What a report holds (Plan NO §1). Only `ReportFileBuilder` turns one into a file.
enum ReportContents: Equatable {
    case technical(TechnicalPeriod)
    case reply(threadId: String, messageId: String)
    case conversation(threadId: String)
    case day(Date, otherConversations: Bool)
    case job(sessionId: String)

    enum Kind: CaseIterable {
        case technical, reply, conversation, day, job
    }

    var kind: Kind {
        switch self {
        case .technical: return .technical
        case .reply: return .reply
        case .conversation: return .conversation
        case .day: return .day
        case .job: return .job
        }
    }

    var isTechnical: Bool { kind == .technical }
}

/// How far back technical details go (decision 8).
enum TechnicalPeriod: Equatable {
    case lastDay
    /// As far back as the app keeps its events: up to 7 days.
    case allKept
    /// A crash report covers the day of the crash, and nothing else.
    case dayOfCrash(Date)
}

/// How the report screen was opened (Plan NO §2).
enum ReportEntryPoint: Equatable {
    case settings
    /// The conversation the turn belonged to, or nil when it had none.
    case failedTurn(threadId: String?, day: Date)
    case reply(threadId: String, messageId: String)
    /// The Job tab, or an open job.
    case day(Date)
    case pastJob(sessionId: String)
    case crash(day: Date)
    case pilot(day: Date)

    enum Kind: CaseIterable {
        case settings, failedTurn, reply, day, pastJob, crash, pilot
    }

    var kind: Kind {
        switch self {
        case .settings: return .settings
        case .failedTurn: return .failedTurn
        case .reply: return .reply
        case .day: return .day
        case .pastJob: return .pastJob
        case .crash: return .crash
        case .pilot: return .pilot
        }
    }
}

/// Who a report is addressed to, as the screen names them.
enum ReportRecipient: Equatable {
    case developer(String)
    case supportEmail(String)
    case office(String)
    case pilotContacts([String])

    enum Kind: CaseIterable {
        case developer, supportEmail, office, pilotContacts
    }

    var kind: Kind {
        switch self {
        case .developer: return .developer
        case .supportEmail: return .supportEmail
        case .office: return .office
        case .pilotContacts: return .pilotContacts
        }
    }

    var addresses: [String] {
        switch self {
        case .developer(let address), .supportEmail(let address), .office(let address): return [address]
        case .pilotContacts(let contacts): return contacts
        }
    }
}

/// Why a report has no address, so it can only be shared or saved.
enum ReportWithoutAddress: CaseIterable {
    case companyPhone
    case medicalCompliance
    /// Medical Compliance took the developer out of the pilot contacts, and nobody was left.
    case pilotContacts
}

/// What's chosen on the report screen. Only `ReportPolicy` makes one, so its contents and its
/// recipient are always allowed together.
struct ReportSelection: Equatable {

    /// How the report was opened, and what it may still become. Both limits only ever shrink, so a
    /// report that has lost its full day or a pilot contact doesn't get them back.
    fileprivate struct Opened: Equatable {
        let entry: ReportEntryPoint
        /// A crash report may hold the whole day. False from the moment the phone's rules don't
        /// allow it.
        var allowsCrashDay = false
        var pilotContacts: [String] = []
        /// What the pilot settings were. If they change, the report can't be made.
        var pilot = ReportPolicy.PilotSettings()
    }

    fileprivate let opened: Opened
    let contents: ReportContents
    /// Everyone this report can be addressed to, the default first. Empty means share or save only.
    let recipients: [ReportRecipient]
    let recipient: ReportRecipient?
    let withoutAddress: ReportWithoutAddress?

    var entry: ReportEntryPoint { opened.entry }

    fileprivate init(opened: Opened, contents: ReportContents, recipients: [ReportRecipient],
                     recipient: ReportRecipient?, withoutAddress: ReportWithoutAddress?) {
        self.opened = opened
        self.contents = contents
        self.recipients = recipients
        self.recipient = recipient
        self.withoutAddress = withoutAddress
    }
}

/// Leave to make one report: these contents, for this recipient, under the rules it was given for.
/// `ReportFileBuilder` makes nothing without one, and only `ReportPolicy.approve` makes one.
struct ReportApproval: Equatable {
    let selection: ReportSelection
    fileprivate let policy: ReportPolicy

    var contents: ReportContents { selection.contents }
    var isCrashReport: Bool { selection.entry.kind == .crash }
    /// Who it's addressed to. Empty means share or save only.
    var addresses: [String] { selection.recipient?.addresses ?? [] }

    fileprivate init(selection: ReportSelection, policy: ReportPolicy) {
        self.selection = selection
        self.policy = policy
    }
}

/// Who a report can be addressed to, and what it can hold, on this phone (Plan NO §2 and §3).
///
/// **What's sent decides who it can go to**, never the other way round. Changing the contents drops
/// a recipient they don't allow, and choosing a recipient changes nothing else.
///
/// The addresses come from `ReportAddressRules`, which today's reports use, so the two can't
/// disagree about one (`ReportPolicyMatrixTests` compares every route they share). This adds what
/// the report screen needs: technical details as their own choice, with the developer always on
/// their list and the office never on it, and what each way in may change to. Plain values, so
/// every combination is a test.
struct ReportPolicy: Equatable {

    struct PilotSettings: Equatable {
        var isOn = false
        var enrolment: String?
        /// The saved contacts, as `PilotReportRecipients.validated` returns them.
        var contacts: [String]?
    }

    private let rules: ReportAddressRules
    private let pilot: PilotSettings
    // Worked out from `rules` once. Each list has its default first.
    private let technicalRecipients: [ReportRecipient]
    private let fullRecipients: [ReportRecipient]
    private let crashRecipient: ReportRecipient
    private let crashMayHoldTheDay: Bool

    init(phone: ReportPhone, medicalCompliance: Bool, supportEmail: String, officeRecipients: [String],
         pilot: PilotSettings = PilotSettings()) {
        let rules = ReportAddressRules(companyPhone: phone.isCompany, medicalCompliance: medicalCompliance,
                                       supportEmail: supportEmail, officeRecipients: officeRecipients)
        // A crash report goes to the support email if there's a usable one, and otherwise to the
        // developer. Technical details do too, and can always go to the developer instead. Neither
        // ever goes to the office.
        let crashRoute = rules.crashRoute
        let usual = Self.named(crashRoute.recipient, supportEmail: crashRoute.recipient)
        self.rules = rules
        self.pilot = pilot
        crashRecipient = usual
        crashMayHoldTheDay = crashRoute.contents == .normal
        technicalRecipients = usual.kind == .developer
            ? [usual] : [usual, .developer(DiagnosticsReportBuilder.supportEmail)]
        fullRecipients = rules.supportRecipient.map {
            [Self.named($0, supportEmail: crashRoute.recipient)]
        } ?? []
    }

    /// Who an address from `rules` belongs to. A personal phone's support email can be the
    /// developer's, and then it's the developer who's named.
    private static func named(_ address: String, supportEmail: String) -> ReportRecipient {
        if DeveloperContact.isDeveloper(address) { return .developer(address) }
        return address == supportEmail ? .supportEmail(address) : .office(address)
    }

    var isCompanyPhone: Bool { rules.companyPhone }
    var isMedicalCompliance: Bool { rules.medicalCompliance }

    // MARK: - What's chosen

    /// What the screen opens on. Nil only for a pilot report while pilot reports are off, or have
    /// nobody to go to.
    func open(_ entry: ReportEntryPoint) -> ReportSelection? {
        var opened = ReportSelection.Opened(entry: entry)
        let contents: ReportContents
        switch entry {
        case .settings:
            contents = .technical(.lastDay)
        case .failedTurn(let threadId?, _):
            contents = .conversation(threadId: threadId)
        case .failedTurn(nil, let day):
            contents = .day(day, otherConversations: true)
        case .reply(let threadId, let messageId):
            contents = .reply(threadId: threadId, messageId: messageId)
        case .day(let day):
            contents = .day(day, otherConversations: true)
        case .pastJob(let sessionId):
            contents = .job(sessionId: sessionId)
        case .crash(let day):
            opened.allowsCrashDay = crashMayHoldTheDay
            contents = opened.allowsCrashDay ? .day(day, otherConversations: true) : .technical(.dayOfCrash(day))
        case .pilot(let day):
            guard pilot.isOn, let contacts = pilot.contacts else { return nil }
            opened.pilot = pilot
            opened.pilotContacts = PilotReportRecipients.allowed(contacts, medicalCompliance: isMedicalCompliance)
            contents = .day(day, otherConversations: true)
        }
        return selection(opened, contents, keeping: nil)
    }

    /// The same report with other contents, or nil when this report can't change to them. Its
    /// recipient stays if the new contents allow it. Otherwise it goes back to the default, so the
    /// developer, once dropped, isn't picked again unless they're the default.
    func changing(_ selection: ReportSelection, to contents: ReportContents) -> ReportSelection? {
        guard let now = updated(selection), allows(contents, in: now.opened) else { return nil }
        return self.selection(now.opened, contents, keeping: now.recipient)
    }

    /// The same report for another recipient, or nil when it can't go to them.
    func choosing(_ recipient: ReportRecipient, for selection: ReportSelection) -> ReportSelection? {
        guard let now = updated(selection), now.recipients.contains(recipient) else { return nil }
        return self.selection(now.opened, now.contents, keeping: recipient)
    }

    /// The same report under today's rules, for when the phone has changed since. It can lose its
    /// contents or pilot contacts, and never gains any. A changed list of recipients goes back to
    /// its default. Nil for a pilot report whose settings have changed.
    func updated(_ selection: ReportSelection) -> ReportSelection? {
        var opened = selection.opened
        if opened.entry.kind == .pilot {
            guard pilot == opened.pilot, pilot.isOn else { return nil }
            opened.pilotContacts = PilotReportRecipients.allowed(opened.pilotContacts,
                                                                 medicalCompliance: isMedicalCompliance)
        }
        if !crashMayHoldTheDay { opened.allowsCrashDay = false }

        var contents = selection.contents
        if case .crash(let day) = opened.entry, !allows(contents, in: opened) {
            contents = .technical(.dayOfCrash(day))
        }
        let isSameList = recipients(for: contents, in: opened) == selection.recipients
        return self.selection(opened, contents, keeping: isSameList ? selection.recipient : nil)
    }

    // MARK: - Making and sending

    /// Leave to make this report, or nil if it isn't exactly what today's rules allow.
    func approve(_ selection: ReportSelection) -> ReportApproval? {
        guard updated(selection) == selection, allows(selection.contents, in: selection.opened),
              selection.recipient.map({ selection.recipients.contains($0) }) ?? selection.recipients.isEmpty,
              keepsToAddressRules(selection) else { return nil }
        return ReportApproval(selection: selection, policy: self)
    }

    /// Whether a report made with `approval` can still be sent. Any change to the kind of phone,
    /// Medical Compliance, a saved address or the pilot settings means it's made again first.
    func stillAllows(_ approval: ReportApproval) -> Bool {
        approval.policy == self && approve(approval.selection) == approval
    }

    /// Anything but technical details must also be what `ReportAddressRules` allows today's reports,
    /// so a mistake above can't address the developer.
    private func keepsToAddressRules(_ selection: ReportSelection) -> Bool {
        guard !selection.contents.isTechnical else { return true }
        let route: ReportAddressRules.Route
        switch selection.entry.kind {
        case .crash: route = .crash
        case .pilot: route = .pilot(contacts: selection.opened.pilotContacts)
        case .settings, .failedTurn, .reply, .day, .pastJob: route = .support
        }
        let addresses = selection.recipient?.addresses ?? []
        return rules.allows(.init(recipients: addresses, contents: .normal), for: route)
    }

    // MARK: - The rules

    /// Whether a report opened this way may hold `contents` (§2). Which conversation, day or job
    /// *Settings* offers is the screen's choice; everywhere else it's fixed by how it was opened.
    private func allows(_ contents: ReportContents, in opened: ReportSelection.Opened) -> Bool {
        switch opened.entry {
        case .settings:
            switch contents {
            case .technical(let period): return Self.isRecent(period)
            case .conversation, .day, .job: return true
            case .reply: return false
            }
        case .failedTurn(let threadId, let day):
            switch contents {
            case .technical(let period): return Self.isRecent(period)
            case .conversation(let other): return other == threadId
            case .day(let other, _): return other == day
            case .reply, .job: return false
            }
        case .reply(let threadId, let messageId):
            switch contents {
            case .technical(let period): return Self.isRecent(period)
            case .reply(let thread, let message): return thread == threadId && message == messageId
            case .conversation(let other): return other == threadId
            case .day, .job: return false
            }
        case .day(let day):
            switch contents {
            case .technical(let period): return Self.isRecent(period)
            case .day(let other, _): return other == day
            case .reply, .conversation, .job: return false
            }
        case .pastJob(let sessionId):
            switch contents {
            case .technical(let period): return Self.isRecent(period)
            case .job(let other): return other == sessionId
            case .reply, .conversation, .day: return false
            }
        case .crash(let day):
            switch contents {
            case .technical(let period): return period == .dayOfCrash(day)
            case .day(let other, let otherConversations):
                return opened.allowsCrashDay && other == day && otherConversations
            case .reply, .conversation, .job: return false
            }
        case .pilot(let day):
            switch contents {
            case .day(let other, _): return other == day
            case .technical, .reply, .conversation, .job: return false
            }
        }
    }

    private static func isRecent(_ period: TechnicalPeriod) -> Bool {
        switch period {
        case .lastDay, .allKept: return true
        case .dayOfCrash: return false
        }
    }

    /// Everyone `contents` can go to, the default first (§3).
    private func recipients(for contents: ReportContents, in opened: ReportSelection.Opened) -> [ReportRecipient] {
        if opened.entry.kind == .pilot {
            return opened.pilotContacts.isEmpty ? [] : [.pilotContacts(opened.pilotContacts)]
        }
        if contents.isTechnical { return technicalRecipients }
        return opened.entry.kind == .crash ? [crashRecipient] : fullRecipients
    }

    private func selection(_ opened: ReportSelection.Opened, _ contents: ReportContents,
                           keeping recipient: ReportRecipient?) -> ReportSelection {
        let list = recipients(for: contents, in: opened)
        let kept = recipient.flatMap { list.contains($0) ? $0 : nil }
        var reason: ReportWithoutAddress?
        if list.isEmpty {
            if opened.entry.kind == .pilot {
                reason = .pilotContacts
            } else {
                reason = isCompanyPhone ? .companyPhone : .medicalCompliance
            }
        }
        return ReportSelection(opened: opened, contents: contents, recipients: list,
                               recipient: kept ?? list.first, withoutAddress: reason)
    }
}
