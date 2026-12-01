import XCTest
@testable import OpenGlasses

/// Plan NO P0 — who a report is addressed to, and what it carries, for every kind of phone, with
/// Medical Compliance on and off, and for every kind of saved address.
///
/// The expected answers are written out below from the plan's table. They're never worked out by
/// the code under test. Every address is invented except the developer's own.
final class ReportAddressRulesTests: XCTestCase {

    private typealias Rules = ReportAddressRules

    private static let developer = DiagnosticsReportBuilder.supportEmail

    // MARK: - The cases

    /// Each kind of phone, and whether it's a company's.
    private static let phones: [(name: String, phone: ReportPhone, isCompany: Bool)] = [
        ("personal", .init(), false),
        // Current, lapsed, one that won't verify and one that can't be decoded are all a stored
        // enrolment: `ReportPhoneTests` reads each from a manager.
        ("stored enrolment", .init(hasStoredEnrolment: true), true),
        ("licence in date", .init(licence: .inForce), true),
        ("expired licence, with or without a purchase", .init(licence: .expired), true),
        ("leaving", .init(departureIsPending: true), true),
        ("enrolled and licensed", .init(hasStoredEnrolment: true, licence: .inForce), true),
    ]

    /// What a saved address amounts to. `.other` is one that can be used anywhere.
    private enum Saved: Equatable {
        case unusable
        case developer(String)
        case other(String)
    }

    private static let emails: [(raw: String, saved: Saved)] = [
        ("", .unusable),
        ("   ", .unusable),
        ("support@", .unusable),
        ("help@northbridge.example", .other("help@northbridge.example")),
        ("  help@northbridge.example \n", .other("help@northbridge.example")),
        ("o'brien@northbridge.example", .other("o'brien@northbridge.example")),
        // Close to the developer's, and not.
        ("me@notavenkin.com", .other("me@notavenkin.com")),
        ("me@avenkin.com.example", .other("me@avenkin.com.example")),
        ("avenkin.com@northbridge.example", .other("avenkin.com@northbridge.example")),
        ("g@skunkworks.kiwi", .developer("g@skunkworks.kiwi")),
        ("support@avenkin.com", .developer("support@avenkin.com")),
        (" Support@AVENKIN.com ", .developer("Support@AVENKIN.com")),
        ("G+Reports@SkunkWorks.Kiwi", .developer("G+Reports@SkunkWorks.Kiwi")),
        ("team@mail.avenkin.com", .developer("team@mail.avenkin.com")),
        ("x@eu.skunkworks.kiwi", .developer("x@eu.skunkworks.kiwi")),
        // Two addresses in one field.
        ("help@northbridge.example,g@skunkworks.kiwi", .unusable),
        ("help@northbridge.example;support@avenkin.com", .unusable),
        ("\"help\"<g@skunkworks.kiwi>", .unusable),
        ("help@northbridge.example\r\nBcc:g@skunkworks.kiwi", .unusable),
        ("help@northbridge.example\u{FF0C}g\u{FF20}skunkworks.kiwi", .unusable),
    ]

    /// Who job reports go to, and the first of them that isn't the developer's.
    private static let offices: [(recipients: [String], first: String?)] = [
        ([], nil),
        (["office@northbridge.example"], "office@northbridge.example"),
        (["support@avenkin.com"], nil),
        (["G@Skunkworks.kiwi", " office@northbridge.example ", "two@northbridge.example"], "office@northbridge.example"),
        (["office@northbridge.example,g@skunkworks.kiwi", "two@northbridge.example"], "two@northbridge.example"),
    ]

    // MARK: - The plan's table, written out

    private func expectedOrdinary(company: Bool, medical: Bool, saved: Saved, office: String?) -> [String] {
        switch (company, medical, saved) {
        case (_, _, .other(let address)): return [address]
        case (false, false, .developer(let address)): return [address]
        case (false, false, .unusable): return [Self.developer]
        case (false, true, _): return []
        case (true, _, _): return office.map { [$0] } ?? []
        }
    }

    private func expectedCrash(company: Bool, medical: Bool, saved: Saved) -> Rules.Delivery {
        switch (company || medical, saved) {
        case (_, .other(let address)): return .init(recipients: [address], contents: .normal)
        case (false, .developer(let address)): return .init(recipients: [address], contents: .normal)
        case (false, .unusable): return .init(recipients: [Self.developer], contents: .normal)
        case (true, _): return .init(recipients: [Self.developer], contents: .technicalOnly)
        }
    }

    /// Written apart from `DeveloperContact`, which is under test.
    private func isTheDevelopers(_ address: String) -> Bool {
        let host = address.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: "@").last ?? ""
        return ["avenkin.com", "skunkworks.kiwi"].contains { host == $0 || host.hasSuffix("." + $0) }
    }

    private func everyCase(_ body: (_ name: String, _ rules: Rules, _ company: Bool, _ medical: Bool,
                                    _ saved: Saved, _ office: String?) -> Void) {
        var count = 0
        for (phoneName, phone, isCompany) in Self.phones {
            XCTAssertEqual(phone.isCompany, isCompany, phoneName)
            for medical in [false, true] {
                for (raw, saved) in Self.emails {
                    for (recipients, first) in Self.offices {
                        count += 1
                        body("\(phoneName), medical \(medical), \(raw.debugDescription), office \(recipients)",
                             Rules(companyPhone: phone.isCompany, medicalCompliance: medical,
                                   supportEmail: raw, officeRecipients: recipients),
                             isCompany, medical, saved, first)
                    }
                }
            }
        }
        XCTAssertEqual(count, Self.phones.count * 2 * Self.emails.count * Self.offices.count)
    }

    // MARK: - Every combination

    func testEveryOrdinaryReportGoesWhereTheTableSays() {
        everyCase { name, rules, company, medical, saved, office in
            let delivery = rules.delivery(for: .support, technicalOnly: false)
            XCTAssertEqual(delivery, .init(
                recipients: expectedOrdinary(company: company, medical: medical, saved: saved, office: office),
                contents: .normal), name)
            XCTAssertEqual(rules.supportRecipient.map { [$0] } ?? [], delivery.recipients, name)
        }
    }

    func testEveryCrashReportGoesWhereTheTableSays() {
        everyCase { name, rules, company, medical, saved, office in
            let expected = expectedCrash(company: company, medical: medical, saved: saved)
            XCTAssertEqual(rules.delivery(for: .crash, technicalOnly: false), expected, name)
            XCTAssertEqual(rules.crashRoute, .send(to: expected.recipients[0], contents: expected.contents), name)
            if let office { XCTAssertFalse(expected.recipients.contains(office), name) }
        }
    }

    /// The saved contacts are never changed. Medical Compliance takes the developer out, and
    /// nothing is put in their place.
    func testEveryPilotReportGoesToTheSavedContacts() {
        let contacts: [(saved: [String], inMedical: [String])] = [
            (["lead@northbridge.example"], ["lead@northbridge.example"]),
            (["G+pilot@SkunkWorks.kiwi", "lead@northbridge.example"], ["lead@northbridge.example"]),
            (["support@avenkin.com"], []),
            (["support@avenkin.com", "x@mail.avenkin.com", "g@skunkworks.kiwi"], []),
        ]
        everyCase { name, rules, company, medical, _, _ in
            for (saved, inMedical) in contacts {
                XCTAssertEqual(rules.delivery(for: .pilot(contacts: saved), technicalOnly: false),
                               .init(recipients: medical ? inMedical : saved, contents: .normal),
                               "\(name), contacts \(saved)")
            }
        }
    }

    /// The main rule, asked directly. From a company phone or in Medical Compliance, the developer
    /// is never addressed with anything but technical details. The one exception is pilot contacts
    /// on a company phone outside Medical Compliance.
    func testNoCompanyOrMedicalPhoneAddressesNormalContentsToTheDeveloper() {
        var developerGotTechnical = 0, pilotException = 0
        everyCase { name, rules, company, medical, _, _ in
            for route in [Rules.Route.support, .crash, .pilot(contacts: ["lead@northbridge.example", Self.developer])] {
                let delivery = rules.delivery(for: route, technicalOnly: false)
                guard delivery.recipients.contains(where: isTheDevelopers) else { continue }
                if delivery.contents == .technicalOnly { developerGotTechnical += 1; continue }
                if case .pilot = route {
                    XCTAssertFalse(medical, name)
                    if company { pilotException += 1 }
                } else {
                    XCTAssertFalse(company || medical, "\(name), \(route)")
                }
            }
        }
        XCTAssertGreaterThan(developerGotTechnical, 0, "nothing was technical, so nothing was checked")
        XCTAssertGreaterThan(pilotException, 0, "the exception never came up")
    }

    // MARK: - The developer's addresses

    func testTheDevelopersAddressesAreRecognisedHoweverTheyAreWritten() {
        for address in ["g@skunkworks.kiwi", "support@avenkin.com", "anyone@AVENKIN.COM", "  g@skunkworks.kiwi\t",
                        "g+tag+more@skunkworks.kiwi", "x@a.b.avenkin.com", "g@skunkworks.kiwi.",
                        "g@skunk\u{200B}works.kiwi", "g@\u{FF41}venkin.com", "g@avenkin\u{3002}com"] {
            XCTAssertTrue(DeveloperContact.isDeveloper(address), address.debugDescription)
        }
        for address in ["", "avenkin.com", "@", "g@notskunkworks.kiwi", "g@skunkworks.kiwi.example",
                        "g@avenkin.co", "skunkworks.kiwi@northbridge.example"] {
            XCTAssertFalse(DeveloperContact.isDeveloper(address), address.debugDescription)
        }
        XCTAssertTrue(DeveloperContact.isDeveloper(DiagnosticsReportBuilder.supportEmail),
                      "the published address is always one of them")
    }

    func testOneFieldCannotHoldASecondAddress() {
        for character in [",", ";", ":", "<", ">", "\"", "\u{201C}", "\u{201D}", "(", ")", "[", "]", "\\", "\n", "\r",
                          "\t", "\0", "\u{7F}", "\u{200B}", "\u{FF0C}", "\u{FF1B}", "\u{FF1C}", "\u{3001}", " ", "\u{A0}"] {
            for address in ["he\(character)lp@northbridge.example", "help@north\(character)bridge.example",
                            "\(character)help@northbridge.example", "help@northbridge.example\(character)"] {
                XCTAssertFalse(SupportReportRecipient.isPlausible(address), address.debugDescription)
            }
        }
        for address in ["a@b.example", "first.last+tag@mail.northbridge.example", "o'brien@northbridge.example",
                        "x_y%z@north-bridge.example", "büro@müller.example"] {
            XCTAssertTrue(SupportReportRecipient.isPlausible(address), address)
        }
        // The other users of the same check.
        XCTAssertNil(PilotReportRecipients.validated(["a@northbridge.example;g@skunkworks.kiwi"]))
        XCTAssertNotNil(SettingKey.supportReportEmail.contentProblem(
            .string("a@northbridge.example,b@northbridge.example"), resolvableVaultIds: []))
    }

    // MARK: - A report on screen when the phone changes

    private static func states() -> [Rules] {
        [false, true].flatMap { company in
            [false, true].flatMap { medical in
                ["", "help@northbridge.example", "support@avenkin.com"].flatMap { email in
                    [[], ["office@northbridge.example"]].map { office in
                        Rules(companyPhone: company, medicalCompliance: medical, supportEmail: email,
                              officeRecipients: office)
                    }
                }
            }
        }
    }

    private func requests(opened rules: Rules) -> [SupportReportRequest] {
        let day = Date(timeIntervalSince1970: 1_800_000_000)
        return [
            .named(.day(day)),
            .afterFailedTurn(at: day, threadId: "t", reason: "The AI turn failed."),
            .afterCrash(at: day, route: rules.crashRoute),
            .pilot(day: day, enrolment: nil, contacts: ["lead@northbridge.example", Self.developer], rules: rules),
            .pilot(day: day, enrolment: nil, contacts: [Self.developer], rules: rules),
        ]
    }

    private func delivery(of request: SupportReportRequest, _ rules: Rules) -> Rules.Delivery {
        rules.delivery(for: request.route, technicalOnly: request.options.technicalOnly)
    }

    /// For every pair of states, a report made in the first is checked in the second. Either it may
    /// still go exactly as it was made, which the second state's own rules must allow, or it's made
    /// again as they say. Both must keep the main rule, and nothing may be added.
    func testEveryChangeIsCaughtBeforeAReportIsSent() {
        var stillAllowed = 0, madeAgain = 0
        for before in Self.states() {
            for request in requests(opened: before) {
                let built = delivery(of: request, before)
                XCTAssertTrue(before.allows(built, for: request.route), "nothing changed: \(before)")
                for after in Self.states() {
                    let name = "\(before) → \(after), \(request.route)"
                    let sent: Rules.Delivery
                    if after.allows(built, for: request.route) {
                        stillAllowed += 1
                        sent = built
                    } else {
                        madeAgain += 1
                        let again = request.under(after)
                        sent = delivery(of: again, after)
                        XCTAssertEqual(sent.contents == .technicalOnly, again.options.technicalOnly, name)
                        XCTAssertTrue(after.allows(sent, for: again.route), name)
                        if request.options.technicalOnly { XCTAssertTrue(again.options.technicalOnly, name) }
                        if case .pilot(let contacts) = request.route {
                            XCTAssertTrue(Set(sent.recipients).isSubset(of: contacts), name)
                        }
                    }
                    if sent.contents == .normal, sent.recipients.contains(where: isTheDevelopers) {
                        XCTAssertFalse(after.medicalCompliance, name)
                        if case .pilot = request.route {} else { XCTAssertFalse(after.companyPhone, name) }
                    }
                }
            }
        }
        XCTAssertGreaterThan(stillAllowed, 0)
        XCTAssertGreaterThan(madeAgain, 0)
    }

    func testACrashReportOpenBeforeThePhoneBecameACompanysIsMadeAgainWithTechnicalDetails() {
        let day = Date(timeIntervalSince1970: 1_800_000_000)
        let request = SupportReportRequest.afterCrash(at: day, route: Rules().crashRoute)
        XCTAssertFalse(request.options.technicalOnly)
        let built = delivery(of: request, Rules())
        XCTAssertEqual(built, .init(recipients: [Self.developer], contents: .normal))

        for changed in [Rules(companyPhone: true), Rules(medicalCompliance: true)] {
            XCTAssertFalse(changed.allows(built, for: request.route))
            let again = request.under(changed)
            XCTAssertTrue(again.options.technicalOnly)
            XCTAssertFalse(again.options.otherConversations)
            XCTAssertEqual(again.recipients, [Self.developer])
            // Back to a personal phone, or to one with its own address: still technical only.
            XCTAssertTrue(again.under(Rules()).options.technicalOnly)
            let addressed = again.under(Rules(companyPhone: true, supportEmail: "help@northbridge.example"))
            XCTAssertEqual(addressed.recipients, ["help@northbridge.example"])
            XCTAssertTrue(addressed.options.technicalOnly, "nothing is added to a report made for the developer")
        }
    }

    func testMedicalComplianceTurnedOnUnderAPilotReportTakesTheDeveloperOutForGood() {
        let day = Date(timeIntervalSince1970: 1_800_000_000)
        let contacts = [Self.developer, "lead@northbridge.example"]
        let request = SupportReportRequest.pilot(day: day, enrolment: "e", contacts: contacts, rules: Rules())
        XCTAssertEqual(request.recipients, contacts)
        let built = delivery(of: request, Rules())

        let medical = Rules(medicalCompliance: true)
        XCTAssertFalse(medical.allows(built, for: request.route))
        let again = request.under(medical)
        XCTAssertEqual(again.recipients, ["lead@northbridge.example"])
        XCTAssertEqual(again.under(Rules()).recipients, ["lead@northbridge.example"], "not put back")
        XCTAssertEqual(again.pilotContacts, contacts, "the saved contacts haven't changed")
        XCTAssertTrue(again.pilotIsCurrent(enabled: true, enrolment: "e", contacts: contacts))

        // Nobody left: no address, and never the support address or the developer.
        let alone = SupportReportRequest.pilot(day: day, enrolment: nil, contacts: [Self.developer], rules:
            Rules(medicalCompliance: true, supportEmail: "help@northbridge.example"))
        XCTAssertEqual(alone.recipients, [])
        XCTAssertEqual(delivery(of: alone, medical), .init(recipients: [], contents: .normal))
    }

    func testAPilotReportIsStillHeldToItsDayEnrolmentAndContacts() {
        let day = Date(timeIntervalSince1970: 1_800_000_000)
        let contacts = ["lead@northbridge.example"]
        let request = SupportReportRequest.pilot(day: day, enrolment: "e", contacts: contacts, rules: Rules())
        XCTAssertEqual(request.pilotDay, day)
        XCTAssertEqual(request.scope, .day(day))
        XCTAssertNil(request.widerDay)
        XCTAssertTrue(request.options.otherConversations)
        XCTAssertTrue(request.pilotIsCurrent(enabled: true, enrolment: "e", contacts: contacts))
        XCTAssertFalse(request.pilotIsCurrent(enabled: false, enrolment: "e", contacts: contacts))
        XCTAssertFalse(request.pilotIsCurrent(enabled: true, enrolment: "other", contacts: contacts))
        XCTAssertFalse(request.pilotIsCurrent(enabled: true, enrolment: nil, contacts: contacts))
        XCTAssertFalse(request.pilotIsCurrent(enabled: true, enrolment: "e", contacts: ["new@northbridge.example"]))
        XCTAssertFalse(request.pilotIsCurrent(enabled: true, enrolment: "e", contacts: nil))
        XCTAssertTrue(SupportReportRequest.named(.day(day)).pilotIsCurrent(enabled: false, enrolment: "e", contacts: nil),
                      "an ordinary report has no pilot rules")
    }

    // MARK: - Words

    func testTheSheetSaysWhenPilotContactsIncludeTheDeveloper() {
        let route = Rules.Route.pilot(contacts: [])
        let with = ["lead@northbridge.example", "G@skunkworks.kiwi"]
        XCTAssertEqual(Rules(companyPhone: true).pilotDeveloperNote(for: route, recipients: with),
                       "This includes Avenkin's developer, who will receive that day's conversations and jobs.")
        XCTAssertNil(Rules(companyPhone: true).pilotDeveloperNote(for: route, recipients: ["lead@northbridge.example"]))
        XCTAssertNil(Rules().pilotDeveloperNote(for: route, recipients: with))
        XCTAssertNil(Rules(companyPhone: true, medicalCompliance: true).pilotDeveloperNote(for: route, recipients: with))
        XCTAssertNil(Rules(companyPhone: true).pilotDeveloperNote(for: .crash, recipients: with))
    }

    func testNoAddressSaysWhyOnEachKindOfPhone() {
        let personal = Rules(medicalCompliance: true).noAddressNote(for: .support)
        XCTAssertTrue(personal.contains("Medical Compliance"))
        XCTAssertFalse(personal.lowercased().contains("organisation") || personal.contains("manager"))
        for medical in [false, true] {
            let company = Rules(companyPhone: true, medicalCompliance: medical).noAddressNote(for: .support)
            XCTAssertTrue(company.contains("manager"))
            XCTAssertFalse(company.contains("hasn't set"), "its address might be set, and be the developer's")
        }
        let pilot = Rules(companyPhone: true, medicalCompliance: true).noAddressNote(for: .pilot(contacts: []))
        XCTAssertTrue(pilot.contains("pilot contacts"))
        XCTAssertFalse(pilot.contains("manager"))
    }

    /// Under the support email, Settings names the address reports go to or says there's none, says
    /// when a saved one isn't used, and never leaves out where a crash report goes.
    func testTheSettingsNoteIsTrueInEveryCase() {
        everyCase { name, rules, company, medical, saved, office in
            let recipients = expectedOrdinary(company: company, medical: medical, saved: saved, office: office)
            let isUsed: Bool
            switch saved {
            case .other: isUsed = true
            case .developer: isUsed = !company && !medical
            case .unusable: isUsed = false
            }
            guard !isUsed else {
                XCTAssertNil(rules.supportEmailNote, name)
                return
            }
            guard let note = rules.supportEmailNote else { return XCTFail("no note: \(name)") }
            if let recipient = recipients.first {
                XCTAssertTrue(note.text.contains(recipient), "\(name): \(note.text)")
                XCTAssertFalse(note.text.contains("only be shared"), "\(name): \(note.text)")
            } else {
                XCTAssertTrue(note.text.contains("only be shared"), "\(name): \(note.text)")
            }
            if case .developer = saved {
                XCTAssertTrue(note.text.contains("Avenkin's developer"), name)
                XCTAssertTrue(note.text.contains(company ? "company phone" : "Medical Compliance"), name)
            }
            XCTAssertEqual(note.text.contains("After a crash"), company || medical, "\(name): \(note.text)")
            XCTAssertEqual(note.isWarning, !rules.supportEmail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, name)
        }
    }
}
