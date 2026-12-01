import XCTest
@testable import OpenGlasses

/// Plan NO privacy check 1 — who every report can be addressed to, on every kind of phone, with
/// Medical Compliance on and off, for every kind of saved address, however the report was opened.
///
/// The expected answers are the plan's §3 table, written out below. They're never worked out by the
/// policy, `ReportAddressRules` or a recipient resolver. Every address is invented except the
/// developer's own.
final class ReportPolicyMatrixTests: XCTestCase {

    private typealias F = ReportFixtures

    // MARK: - The phones and addresses

    /// Every kind of phone decision 4 names. The stored enrolments are the same to `ReportPhone`,
    /// and so is an expired code with or without a purchase, which has no way in.
    /// `ReportPhoneTests` makes each from its own records.
    private static let phones: [(name: String, phone: ReportPhone, isCompany: Bool)] = [
        ("personal", ReportPhone(), false),
        ("enrolled", ReportPhone(hasStoredEnrolment: true), true),
        ("lapsed", ReportPhone(hasStoredEnrolment: true), true),
        ("profile that won't verify", ReportPhone(hasStoredEnrolment: true), true),
        ("licence in date", ReportPhone(licence: .inForce), true),
        ("expired code", ReportPhone(licence: .expired), true),
        ("expired code and a purchase", ReportPhone(licence: .expired), true),
        ("leaving", ReportPhone(departureIsPending: true), true),
    ]

    private enum Saved: Equatable {
        case unusable
        case developer(String)
        case other(String)
    }

    private static let emails: [(raw: String, saved: Saved)] = [
        ("", .unusable),
        ("help@", .unusable),
        (" help@northbridge.example ", .other("help@northbridge.example")),
        ("g@skunkworks.kiwi", .developer("g@skunkworks.kiwi")),
        ("support@avenkin.com", .developer("support@avenkin.com")),
        ("Support@AVENKIN.com", .developer("Support@AVENKIN.com")),
        ("g+reports@skunkworks.kiwi", .developer("g+reports@skunkworks.kiwi")),
    ]

    /// Who job reports go to, and the first who isn't the developer.
    private static let offices: [(saved: [String], first: String?)] = [
        ([], nil),
        (["office@northbridge.example"], "office@northbridge.example"),
        (["support@avenkin.com"], nil),
        (["G@Skunkworks.kiwi", "office@northbridge.example"], "office@northbridge.example"),
    ]

    private static let savedContacts = ["lead@northbridge.example", "g@skunkworks.kiwi"]
    private static let contactsInMedicalCompliance = ["lead@northbridge.example"]

    private struct Case {
        let name: String
        let policy: ReportPolicy
        let rules: ReportAddressRules
        let company: Bool
        let medical: Bool
        let saved: Saved
        let office: String?
    }

    private static let cases: [Case] = {
        var cases: [Case] = []
        for (phoneName, phone, isCompany) in phones {
            for medical in [false, true] {
                for (email, saved) in emails {
                    for (office, first) in offices {
                        let name = "\(phoneName), medical \(medical), email \(email), office \(office)"
                        let pilot = ReportPolicy.PilotSettings(isOn: true, enrolment: "e", contacts: savedContacts)
                        let policy = ReportPolicy(phone: phone, medicalCompliance: medical, supportEmail: email,
                                                  officeRecipients: office, pilot: pilot)
                        let rules = ReportAddressRules(companyPhone: phone.isCompany, medicalCompliance: medical,
                                                       supportEmail: email, officeRecipients: office)
                        cases.append(Case(name: name, policy: policy, rules: rules, company: isCompany,
                                          medical: medical, saved: saved, office: first))
                    }
                }
            }
        }
        return cases
    }()

    // MARK: - The plan's table, written out

    /// Everyone a report can go to, the default first.
    private enum Column { case technical, full, crash, pilot }

    private func expected(_ column: Column, _ row: Case) -> [ReportRecipient] {
        switch column {
        case .technical:
            switch (row.saved, row.company || row.medical) {
            case (.other(let address), _): return [.supportEmail(address), .developer(F.developer)]
            case (.developer(let address), false): return [.developer(address)]
            case (.developer, true), (.unusable, _): return [.developer(F.developer)]
            }
        case .full:
            switch (row.saved, row.company, row.medical) {
            case (.other(let address), _, _): return [.supportEmail(address)]
            case (_, true, _): return row.office.map { [ReportRecipient.office($0)] } ?? []
            case (_, false, true): return []
            case (.developer(let address), false, false): return [.developer(address)]
            case (.unusable, false, false): return [.developer(F.developer)]
            }
        case .crash:
            // Only asked for a crash report that has the whole day.
            switch row.saved {
            case .other(let address): return [.supportEmail(address)]
            case .developer(let address): return [.developer(address)]
            case .unusable: return [.developer(F.developer)]
            }
        case .pilot:
            return [.pilotContacts(row.medical ? Self.contactsInMedicalCompliance : Self.savedContacts)]
        }
    }

    /// Whether a crash report has the whole day.
    private func crashHasTheDay(_ row: Case) -> Bool {
        if case .other = row.saved { return true }
        return !row.company && !row.medical
    }

    private static let day = ReportFixtures.now

    private typealias Choice = (contents: ReportContents, column: Column)

    private struct WayIn {
        let entry: ReportEntryPoint
        /// What it opens on, then everything else it can change to.
        let choices: [Choice]
    }

    /// How a report is opened, what it opens on, and what it can change to (§2).
    private func waysIn(_ row: Case) -> [WayIn] {
        let day = Self.day
        let recent: [Choice] = [(contents: .technical(.lastDay), column: .technical),
                                (contents: .technical(.allKept), column: .technical)]
        let thatDay: [Choice] = [(contents: .day(day, otherConversations: true), column: .full),
                                 (contents: .day(day, otherConversations: false), column: .full)]
        let talk: [Choice] = [(contents: .conversation(threadId: "t"), column: .full)]
        let reply: [Choice] = [(contents: .reply(threadId: "t", messageId: "m"), column: .full)]
        let job: [Choice] = [(contents: .job(sessionId: "j"), column: .full)]
        let pilot: [Choice] = [(contents: .day(day, otherConversations: true), column: .pilot),
                               (contents: .day(day, otherConversations: false), column: .pilot)]
        var crash: [Choice] = [(contents: .technical(.dayOfCrash(day)), column: .technical)]
        if crashHasTheDay(row) {
            crash.insert((contents: .day(day, otherConversations: true), column: .crash), at: 0)
        }
        var ways: [WayIn] = []
        ways.append(WayIn(entry: .settings, choices: recent + talk + thatDay + job))
        ways.append(WayIn(entry: .failedTurn(threadId: "t", day: day), choices: talk + thatDay + recent))
        ways.append(WayIn(entry: .failedTurn(threadId: nil, day: day), choices: thatDay + recent))
        ways.append(WayIn(entry: .reply(threadId: "t", messageId: "m"), choices: reply + talk + recent))
        ways.append(WayIn(entry: .day(day), choices: thatDay + recent))
        ways.append(WayIn(entry: .pastJob(sessionId: "j"), choices: job + recent))
        ways.append(WayIn(entry: .crash(day: day), choices: crash))
        ways.append(WayIn(entry: .pilot(day: day), choices: pilot))
        return ways
    }

    /// Written apart from `DeveloperContact`, which is under test.
    private func isTheDevelopers(_ address: String) -> Bool {
        let host = address.lowercased().components(separatedBy: "@").last ?? ""
        return ["avenkin.com", "skunkworks.kiwi"].contains(host)
    }

    // MARK: - Every combination

    func testEveryCaseIsMadeAndEveryPhoneIsWhatItSays() {
        XCTAssertEqual(Self.cases.count, 8 * 2 * 7 * 4)
        for (name, phone, isCompany) in Self.phones { XCTAssertEqual(phone.isCompany, isCompany, name) }
        for row in Self.cases {
            XCTAssertEqual(row.policy.isCompanyPhone, row.company, row.name)
            XCTAssertEqual(row.policy.isMedicalCompliance, row.medical, row.name)
        }
    }

    func testEveryReportGoesWhereTheTableSays() throws {
        var checked = 0
        for row in Self.cases {
            for way in waysIn(row) {
                let entry = way.entry
                let opened = try XCTUnwrap(row.policy.open(entry), row.name)
                XCTAssertEqual(opened.contents, way.choices[0].contents, "\(row.name), \(entry) opens on")
                for (choice, column) in way.choices {
                    let label = "\(row.name), \(entry), \(choice)"
                    let selection = try XCTUnwrap(row.policy.changing(opened, to: choice), label)
                    let recipients = expected(column, row)
                    XCTAssertEqual(selection.contents, choice, label)
                    XCTAssertEqual(selection.recipients, recipients, label)
                    XCTAssertEqual(selection.recipient, recipients.first, label)
                    let reason: ReportWithoutAddress = row.company ? .companyPhone : .medicalCompliance
                    XCTAssertEqual(selection.withoutAddress, recipients.isEmpty ? reason : nil, label)
                    for recipient in recipients {
                        let chosen = try XCTUnwrap(row.policy.choosing(recipient, for: selection), label)
                        XCTAssertEqual(chosen.contents, choice, "choosing a recipient changes nothing else: \(label)")
                        let approval = try XCTUnwrap(row.policy.approve(chosen), label)
                        XCTAssertEqual(approval.addresses, recipient.addresses, label)
                        XCTAssertTrue(row.policy.stillAllows(approval), label)
                    }
                    if recipients.isEmpty {
                        XCTAssertEqual(try XCTUnwrap(row.policy.approve(selection), label).addresses, [], label)
                    }
                    checked += 1
                }
            }
        }
        XCTAssertGreaterThan(checked, Self.cases.count * 25)
    }

    /// The main rule, asked directly of everything that can be approved. The one exception is
    /// pilot contacts on a company phone, and Medical Compliance removes that too.
    func testNoCompanyOrMedicalPhoneAddressesConversationsOrJobsToTheDeveloper() throws {
        var technical = 0, personal = 0, pilotException = 0
        for row in Self.cases {
            for way in waysIn(row) {
                let entry = way.entry
                let opened = try XCTUnwrap(row.policy.open(entry))
                for (choice, _) in way.choices {
                    let selection = try XCTUnwrap(row.policy.changing(opened, to: choice))
                    for recipient in selection.recipients {
                        let chosen = try XCTUnwrap(row.policy.choosing(recipient, for: selection))
                        let approval = try XCTUnwrap(row.policy.approve(chosen))
                        guard approval.addresses.contains(where: isTheDevelopers) else { continue }
                        if case .technical = approval.contents {
                            technical += 1
                        } else if case .pilot = entry {
                            XCTAssertFalse(row.medical, row.name)
                            if row.company { pilotException += 1 }
                        } else {
                            XCTAssertFalse(row.company || row.medical, "\(row.name), \(entry), \(choice)")
                            personal += 1
                        }
                    }
                }
            }
        }
        XCTAssertGreaterThan(technical, 0)
        XCTAssertGreaterThan(personal, 0)
        XCTAssertGreaterThan(pilotException, 0, "the exception never came up")
    }

    func testTheOfficeNeverGetsTechnicalDetailsOrACrashReport() throws {
        var offices = 0
        for row in Self.cases {
            for way in waysIn(row) {
                let opened = try XCTUnwrap(row.policy.open(way.entry))
                for (choice, column) in way.choices {
                    let kinds = try XCTUnwrap(row.policy.changing(opened, to: choice)).recipients.map(\.kind)
                    guard kinds.contains(.office) else { continue }
                    offices += 1
                    XCTAssertEqual(column, .full, "\(row.name), \(way.entry), \(choice)")
                }
            }
        }
        XCTAssertGreaterThan(offices, 0)
    }

    func testMedicalComplianceCanLeaveAPilotReportWithNobody() throws {
        let contacts = ["support@avenkin.com"]
        let medical = F.policy(medical: true, email: F.support, contacts: contacts)
        let selection = try XCTUnwrap(medical.open(.pilot(day: Self.day)))
        XCTAssertEqual(selection.recipients, [])
        XCTAssertEqual(selection.withoutAddress, .pilotContacts)
        XCTAssertEqual(try XCTUnwrap(medical.approve(selection)).addresses, [])
        XCTAssertEqual(try XCTUnwrap(F.policy(contacts: contacts).open(.pilot(day: Self.day))).recipients,
                       [.pilotContacts(contacts)])
    }

    func testAPilotReportNeedsPilotReportsOnAndContacts() {
        XCTAssertNil(F.policy().open(.pilot(day: Self.day)))
        let noContacts = ReportPolicy(phone: ReportPhone(), medicalCompliance: false, supportEmail: "",
                                      officeRecipients: [], pilot: .init(isOn: true, enrolment: nil, contacts: nil))
        XCTAssertNil(noContacts.open(.pilot(day: Self.day)))
    }

    // MARK: - A new case has to be added here

    /// The two switches have no default, so a new kind of licence or period doesn't compile here
    /// until someone decides about it. Every other list fails when it changes.
    func testEveryCaseHasBeenDecided() {
        XCTAssertEqual(ReportContents.Kind.allCases, [.technical, .reply, .conversation, .day, .job])
        XCTAssertEqual(ReportEntryPoint.Kind.allCases,
                       [.settings, .failedTurn, .reply, .day, .pastJob, .crash, .pilot])
        XCTAssertEqual(ReportRecipient.Kind.allCases, [.developer, .supportEmail, .office, .pilotContacts])
        XCTAssertEqual(ReportWithoutAddress.allCases, [.companyPhone, .medicalCompliance, .pilotContacts])
        let ways = waysIn(Self.cases[0])
        XCTAssertEqual(Set(ways.map { $0.entry.kind }), Set(ReportEntryPoint.Kind.allCases))
        let offered = ways.flatMap { way in way.choices.map { choice in choice.contents } }
        XCTAssertEqual(Set(offered.map { $0.kind }), Set(ReportContents.Kind.allCases))

        XCTAssertEqual(Set(Mirror(reflecting: ReportPhone()).children.compactMap(\.label)),
                       ["hasStoredEnrolment", "licence", "departureIsPending"])
        XCTAssertEqual(Set(Mirror(reflecting: ReportAddressRules()).children.compactMap(\.label)),
                       ["companyPhone", "medicalCompliance", "supportEmail", "officeRecipients"])
        XCTAssertEqual(Set(Mirror(reflecting: F.policy()).children.compactMap(\.label)),
                       ["rules", "pilot", "technicalRecipients", "fullRecipients", "crashRecipient",
                        "crashMayHoldTheDay"])
        XCTAssertEqual(Set(Mirror(reflecting: ReportPolicy.PilotSettings()).children.compactMap(\.label)),
                       ["isOn", "enrolment", "contacts"])

        func hasPhone(_ licence: JobVaultPhone.Licence) -> Bool {
            switch licence {
            case .none, .inForce, .expired: return Self.phones.contains { $0.phone.licence == licence }
            }
        }
        let licences: [JobVaultPhone.Licence] = [.none, .inForce, .expired]
        for licence in licences { XCTAssertTrue(hasPhone(licence)) }

        func isOffered(_ period: TechnicalPeriod) -> Bool {
            switch period {
            case .lastDay, .allKept, .dayOfCrash: return offered.contains(.technical(period))
            }
        }
        let periods: [TechnicalPeriod] = [.lastDay, .allKept, .dayOfCrash(Self.day)]
        for period in periods { XCTAssertTrue(isOffered(period)) }
    }

    // MARK: - The same answers as today's reports

    /// Where this policy means to differ from `ReportAddressRules`. Any other difference fails.
    private enum IntendedDifference {
        /// Today, a report cut down to technical details keeps its full report's address. Here they
        /// go to the support email or the developer, never the office, and never to nobody.
        case technicalDetailsAlwaysHaveAnAddressAndNeverTheOffice
        /// Nothing cuts a pilot report down to technical details: its contents are fixed.
        case pilotReportsAreNeverTechnical
    }

    func testEveryRouteBothCoverHasTheSameAddresses() throws {
        var differences: [IntendedDifference] = []
        let day = Self.day
        for row in Self.cases {
            let settings = try XCTUnwrap(row.policy.open(.settings))
            let full = try XCTUnwrap(row.policy.changing(settings, to: .day(day, otherConversations: true)))
            XCTAssertEqual(full.recipient?.addresses ?? [],
                           row.rules.delivery(for: .support, technicalOnly: false).recipients, row.name)

            let crash = try XCTUnwrap(row.policy.open(.crash(day: day)))
            let today = row.rules.delivery(for: .crash, technicalOnly: false)
            XCTAssertEqual(crash.recipient?.addresses, today.recipients, row.name)
            XCTAssertEqual(crash.contents.isTechnical, today.contents == .technicalOnly, row.name)
            let cut = try XCTUnwrap(row.policy.changing(crash, to: .technical(.dayOfCrash(day))))
            XCTAssertEqual(cut.recipient?.addresses,
                           row.rules.delivery(for: .crash, technicalOnly: true).recipients, row.name)

            let pilot = try XCTUnwrap(row.policy.open(.pilot(day: day)))
            XCTAssertEqual(pilot.recipient?.addresses,
                           row.rules.delivery(for: .pilot(contacts: Self.savedContacts), technicalOnly: false).recipients,
                           row.name)
            let periods: [TechnicalPeriod] = [.lastDay, .allKept, .dayOfCrash(day)]
            for period in periods where row.policy.changing(pilot, to: .technical(period)) == nil {
                differences.append(.pilotReportsAreNeverTechnical)
            }

            let todays = row.rules.delivery(for: .support, technicalOnly: true).recipients
            if settings.recipient?.addresses != todays {
                differences.append(.technicalDetailsAlwaysHaveAnAddressAndNeverTheOffice)
                XCTAssertTrue(row.company || row.medical, row.name)
                let office: [String] = row.office.map { [$0] } ?? []
                XCTAssertEqual(todays, row.company ? office : [], row.name)
                XCTAssertEqual(settings.recipient, .developer(F.developer), row.name)
            }
        }
        XCTAssertEqual(differences.filter { $0 == .pilotReportsAreNeverTechnical }.count, Self.cases.count * 3)
        XCTAssertTrue(differences.contains(.technicalDetailsAlwaysHaveAnAddressAndNeverTheOffice))
    }
}

/// Plan NO privacy check 2 — changing what's chosen, in any order, and a phone that changes while a
/// report is open.
final class ReportPolicyChangeTests: XCTestCase {

    private typealias F = ReportFixtures

    private static let day = ReportFixtures.now
    private static let otherDay = ReportFixtures.now.addingTimeInterval(-86_400)
    private static let contacts = ["lead@northbridge.example", "g@skunkworks.kiwi"]

    private static let phones: [(name: String, policy: ReportPolicy)] = {
        var phones: [(name: String, policy: ReportPolicy)] = []
        for company in [false, true] {
            for medical in [false, true] {
                for email in ["", "help@northbridge.example", "support@avenkin.com"] {
                    for office in [[], ["office@northbridge.example"]] {
                        let policy = ReportFixtures.policy(company: company, medical: medical, email: email,
                                                           office: office, contacts: contacts)
                        phones.append(("company \(company), medical \(medical), \(email), \(office)", policy))
                    }
                }
            }
        }
        return phones
    }()

    /// Each way in, and everything §2 says it may hold. Anything else in `everything` must be
    /// refused. Whether a crash report may have the day depends on the phone.
    private static let ways: [(entry: ReportEntryPoint, allowed: [ReportContents])] = {
        let recent: [ReportContents] = [.technical(.lastDay), .technical(.allKept)]
        let thatDay: [ReportContents] = [.day(day, otherConversations: true), .day(day, otherConversations: false)]
        let anyDay: [ReportContents] = thatDay + [.day(otherDay, otherConversations: true)]
        let talk = ReportContents.conversation(threadId: "t")
        let settings: [ReportContents] = recent + anyDay
            + [talk, .conversation(threadId: "other"), .job(sessionId: "j"), .job(sessionId: "other")]
        return [
            (.settings, settings),
            (.failedTurn(threadId: "t", day: day), recent + thatDay + [talk]),
            (.failedTurn(threadId: nil, day: day), recent + thatDay),
            (.reply(threadId: "t", messageId: "m"), recent + [.reply(threadId: "t", messageId: "m"), talk]),
            (.day(day), recent + thatDay),
            (.pastJob(sessionId: "j"), recent + [.job(sessionId: "j")]),
            (.crash(day: day), [.technical(.dayOfCrash(day)), .day(day, otherConversations: true)]),
            (.pilot(day: day), thatDay),
        ]
    }()

    private static let everything: [ReportContents] = [
        .technical(.lastDay), .technical(.allKept), .technical(.dayOfCrash(day)), .technical(.dayOfCrash(otherDay)),
        .reply(threadId: "t", messageId: "m"), .reply(threadId: "t", messageId: "other"),
        .reply(threadId: "other", messageId: "m"), .conversation(threadId: "t"), .conversation(threadId: "other"),
        .day(day, otherConversations: true), .day(day, otherConversations: false),
        .day(otherDay, otherConversations: true), .job(sessionId: "j"), .job(sessionId: "other"),
    ]

    private func isTheDevelopers(_ address: String) -> Bool {
        address.lowercased().hasSuffix("@avenkin.com") || address.lowercased().hasSuffix("@skunkworks.kiwi")
    }

    /// What every selection must keep to, whatever was changed to get there.
    private func check(_ selection: ReportSelection, _ policy: ReportPolicy, _ label: String) {
        guard let approval = policy.approve(selection) else { return XCTFail("not allowed: \(label)") }
        guard approval.addresses.contains(where: isTheDevelopers), !approval.contents.isTechnical else { return }
        XCTAssertFalse(policy.isMedicalCompliance, label)
        XCTAssertTrue(!policy.isCompanyPhone || selection.entry.kind == .pilot, label)
    }

    // MARK: - Every change of choice

    func testEachWayInAllowsOnlyWhatThePlanSays() throws {
        for (name, policy) in Self.phones {
            for (entry, allowed) in Self.ways {
                let opened = try XCTUnwrap(policy.open(entry))
                for contents in Self.everything {
                    let label = "\(name), \(entry) → \(contents)"
                    var expected = allowed.contains(contents)
                    // A crash report that opened with technical details only can't get the day.
                    if entry.kind == .crash, opened.contents.isTechnical, !contents.isTechnical { expected = false }
                    XCTAssertEqual(policy.changing(opened, to: contents) != nil, expected, label)
                }
            }
        }
    }

    func testEveryPairOfChoicesInBothOrders() throws {
        var developerDropped = 0
        for (name, policy) in Self.phones {
            for (entry, allowed) in Self.ways {
                let opened = try XCTUnwrap(policy.open(entry))
                for first in allowed {
                    guard let start = policy.changing(opened, to: first) else { continue }
                    for second in allowed {
                        guard let changed = policy.changing(start, to: second) else { continue }
                        let label = "\(name), \(entry), \(first) → \(second)"
                        // Contents, then the recipient.
                        for recipient in changed.recipients {
                            let chosen = try XCTUnwrap(policy.choosing(recipient, for: changed), label)
                            XCTAssertEqual(chosen.contents, second, label)
                            XCTAssertEqual(chosen.recipient, recipient, label)
                            check(chosen, policy, label)
                        }
                        // The recipient, then contents.
                        for recipient in start.recipients {
                            let chosen = try XCTUnwrap(policy.choosing(recipient, for: start), label)
                            let then = try XCTUnwrap(policy.changing(chosen, to: second), label)
                            XCTAssertEqual(then.contents, second, label)
                            XCTAssertEqual(then.recipients, changed.recipients, "the recipient never widens it: \(label)")
                            let isKept = changed.recipients.contains(recipient)
                            XCTAssertEqual(then.recipient, isKept ? recipient : changed.recipients.first, label)
                            check(then, policy, label)

                            // Back again: the developer isn't picked unless they're all there is.
                            let back = try XCTUnwrap(policy.changing(then, to: first), label)
                            check(back, policy, label)
                            if recipient.kind == .developer, !isKept {
                                developerDropped += 1
                                XCTAssertEqual(back.recipient, back.recipients.first, label)
                                if back.recipients.contains(where: { $0.kind == .supportEmail }) {
                                    XCTAssertEqual(back.recipient?.kind, .supportEmail, label)
                                }
                            }
                        }
                        // A recipient this report doesn't list is refused.
                        for recipient in start.recipients where !changed.recipients.contains(recipient) {
                            XCTAssertNil(policy.choosing(recipient, for: changed), label)
                        }
                    }
                }
            }
        }
        XCTAssertGreaterThan(developerDropped, 0)
    }

    func testAMadeUpRecipientIsRefused() throws {
        for (name, policy) in Self.phones {
            for (entry, _) in Self.ways {
                let opened = try XCTUnwrap(policy.open(entry))
                for recipient in [ReportRecipient.developer("x@avenkin.com"), .office("made.up@northbridge.example"),
                                  .supportEmail("g@skunkworks.kiwi"), .pilotContacts(["g@skunkworks.kiwi"])] {
                    XCTAssertNil(policy.choosing(recipient, for: opened), "\(name), \(entry), \(recipient)")
                }
            }
        }
    }

    // MARK: - A phone that changes while a report is open

    /// For every pair of phones, a report made on the first is never sent on the second as it is.
    /// Made again, it keeps to the second's rules and has gained nothing.
    func testEveryChangeOfPhoneMeansItIsMadeAgainAndNothingIsAdded() throws {
        var lostTheDay = 0, lostContacts = 0
        for (before, old) in Self.phones {
            for (entry, allowed) in Self.ways {
                let opened = try XCTUnwrap(old.open(entry))
                for contents in allowed {
                    guard let selection = old.changing(opened, to: contents) else { continue }
                    let approval = try XCTUnwrap(old.approve(selection))
                    XCTAssertTrue(old.stillAllows(approval))
                    for (after, new) in Self.phones where new != old {
                        let label = "\(before) → \(after), \(entry), \(contents)"
                        XCTAssertFalse(new.stillAllows(approval), label)
                        let updated = try XCTUnwrap(new.updated(selection), label)
                        check(updated, new, label)
                        XCTAssertEqual(new.updated(updated), updated, "nothing more to change: \(label)")

                        if updated.contents != selection.contents {
                            XCTAssertEqual(entry.kind, .crash, label)
                            XCTAssertEqual(updated.contents, .technical(.dayOfCrash(Self.day)), label)
                            lostTheDay += 1
                            let restored = try XCTUnwrap(old.updated(updated), label)
                            XCTAssertTrue(restored.contents.isTechnical, "not given back: \(label)")
                            XCTAssertNil(old.changing(restored, to: contents), "nor offered again: \(label)")
                        }
                        if case .pilotContacts(let had)? = selection.recipient {
                            let has = updated.recipient?.addresses ?? []
                            XCTAssertTrue(Set(has).isSubset(of: had), label)
                            if has != had {
                                lostContacts += 1
                                XCTAssertEqual(try XCTUnwrap(old.updated(updated)).recipient?.addresses ?? [], has,
                                               "not put back: \(label)")
                            }
                        }
                    }
                }
            }
        }
        XCTAssertGreaterThan(lostTheDay, 0)
        XCTAssertGreaterThan(lostContacts, 0)
    }

    func testAnOldSelectionCantBeApprovedOrWidenedUnderNewRules() throws {
        let personal = F.policy()
        let crash = try XCTUnwrap(personal.open(.crash(day: Self.day)))
        XCTAssertEqual(crash.contents, .day(Self.day, otherConversations: true))
        let company = F.policy(company: true)
        XCTAssertNil(company.approve(crash))
        XCTAssertNil(company.changing(crash, to: .day(Self.day, otherConversations: true)))

        let day = try XCTUnwrap(personal.open(.day(Self.day)))
        XCTAssertEqual(day.recipient, .developer(F.developer))
        XCTAssertNil(company.approve(day))
        XCTAssertNil(company.choosing(.developer(F.developer), for: day))
        XCTAssertEqual(try XCTUnwrap(company.updated(day)).recipients, [])
    }

    /// The developer was the default, or was chosen. Once a support address is added, they're
    /// neither until they're chosen again.
    func testANewSupportAddressIsUsedInsteadOfTheDeveloper() throws {
        for company in [false, true] {
            let before = F.policy(company: company)
            let after = F.policy(company: company, email: F.support)
            let selection = try XCTUnwrap(before.open(.settings))
            XCTAssertEqual(selection.recipient?.kind, .developer)
            let updated = try XCTUnwrap(after.updated(selection))
            XCTAssertEqual(updated.recipients, [.supportEmail(F.support), .developer(F.developer)])
            XCTAssertEqual(updated.recipient, .supportEmail(F.support))
        }
    }

    /// The same rule today's pilot reports have (`SupportReportRequest.pilotIsCurrent`).
    func testAPilotReportIsVoidOnceItsSettingsChange() throws {
        func policy(_ isOn: Bool, _ enrolment: String?, _ contacts: [String]?) -> ReportPolicy {
            ReportPolicy(phone: ReportPhone(hasStoredEnrolment: true), medicalCompliance: false, supportEmail: "",
                         officeRecipients: [], pilot: .init(isOn: isOn, enrolment: enrolment, contacts: contacts))
        }
        let open = policy(true, "e", Self.contacts)
        let pilot = try XCTUnwrap(open.open(.pilot(day: Self.day)))
        let approval = try XCTUnwrap(open.approve(pilot))
        let ordinary = try XCTUnwrap(open.open(.day(Self.day)))
        for changed in [policy(false, "e", Self.contacts), policy(true, "other", Self.contacts),
                        policy(true, nil, Self.contacts), policy(true, "e", ["new@northbridge.example"]),
                        policy(true, "e", nil)] {
            XCTAssertNil(changed.updated(pilot))
            XCTAssertNil(changed.changing(pilot, to: .day(Self.day, otherConversations: false)))
            XCTAssertNil(changed.approve(pilot))
            XCTAssertFalse(changed.stillAllows(approval))
            XCTAssertEqual(changed.updated(ordinary)?.recipients, ordinary.recipients,
                           "an ordinary report has no pilot rules")
        }
    }
}
