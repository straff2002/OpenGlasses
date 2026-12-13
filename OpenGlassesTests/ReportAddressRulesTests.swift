import XCTest
@testable import OpenGlasses

/// Plan NO P0 — who a report is addressed to, and what it carries, for every kind of phone, with
/// Medical Compliance on and off, and for every kind of saved address.
///
/// The expected answers are written out below from the plan's table. They're never worked out by
/// the code under test. Every address is invented except the developer's own.
final class ReportAddressRulesTests: XCTestCase {

    private typealias Rules = ReportAddressRules

    private static let developer = DeveloperContact.supportEmail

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
        XCTAssertTrue(DeveloperContact.isDeveloper(DeveloperContact.supportEmail),
                      "the published address is always one of them")
        XCTAssertEqual(DeveloperContact.supportEmail, "g@skunkworks.kiwi")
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

    // MARK: - When the phone changes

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

    /// For every pair of states, an answer worked out in the first is checked in the second. It's
    /// allowed only if it's exactly the second state's own. Otherwise the second state's answer is
    /// used instead. Both must keep the main rule, and nothing may be added. `ReportPolicy` asks
    /// this for every full report, and `ReportPolicyChangeTests` checks what it makes of it.
    func testOnlyTheStatesOwnAnswerIsAllowed() {
        let contacts = ["lead@northbridge.example", Self.developer]
        var stillAllowed = 0, replaced = 0
        for before in Self.states() {
            let kept = PilotReportRecipients.allowed(contacts, medicalCompliance: before.medicalCompliance)
            for route in [Rules.Route.support, .crash, .pilot(contacts: kept), .pilot(contacts: [Self.developer])] {
                for technicalOnly in [false, true] {
                    let built = before.delivery(for: route, technicalOnly: technicalOnly)
                    XCTAssertTrue(before.allows(built, for: route), "nothing changed: \(before)")
                    for after in Self.states() {
                        let name = "\(before) → \(after), \(route), technical \(technicalOnly)"
                        let isTechnical = built.contents == .technicalOnly
                        let own = after.delivery(for: route, technicalOnly: isTechnical)
                        XCTAssertTrue(after.allows(own, for: route), name)
                        XCTAssertEqual(after.allows(built, for: route), built == own, name)
                        if built == own { stillAllowed += 1 } else { replaced += 1 }
                        if isTechnical { XCTAssertEqual(own.contents, .technicalOnly, name) }
                        if case .pilot(let saved) = route {
                            XCTAssertTrue(Set(own.recipients).isSubset(of: saved), name)
                        }
                        if own.contents == .normal, own.recipients.contains(where: isTheDevelopers) {
                            XCTAssertFalse(after.medicalCompliance, name)
                            if case .pilot = route {} else { XCTAssertFalse(after.companyPhone, name) }
                        }
                    }
                }
            }
        }
        XCTAssertGreaterThan(stillAllowed, 0)
        XCTAssertGreaterThan(replaced, 0)
    }

    /// Whatever else matches, an answer with someone added isn't allowed.
    func testAnAnswerWithSomeoneAddedIsRefused() {
        for rules in Self.states() {
            for route in [Rules.Route.support, .crash, .pilot(contacts: ["lead@northbridge.example"])] {
                var changed = rules.delivery(for: route, technicalOnly: false)
                changed.recipients.append("other@northbridge.example")
                XCTAssertFalse(rules.allows(changed, for: route), "\(rules), \(route)")
                let toDeveloper = Rules.Delivery(recipients: [Self.developer], contents: .normal)
                if rules.companyPhone || rules.medicalCompliance {
                    XCTAssertFalse(rules.allows(toDeveloper, for: route), "\(rules), \(route)")
                }
            }
        }
    }

    // MARK: - Words

    /// Under the support email, Settings names the address reports go to or says there's none, says
    /// when a saved one isn't used, never leaves out where technical details and crash reports go,
    /// and says pilot reports are different while they're on. `SupportEmailNoteTests` has every
    /// note's exact words.
    func testTheSettingsNoteIsTrueInEveryCase() {
        for pilotReportsAreOn in [false, true] { checkTheSettingsNote(pilotReportsAreOn) }
    }

    private func checkTheSettingsNote(_ pilotReportsAreOn: Bool) {
        everyCase { phone, rules, company, medical, saved, office in
            let name = "\(phone), pilot reports \(pilotReportsAreOn)"
            let recipients = expectedOrdinary(company: company, medical: medical, saved: saved, office: office)
            let isUsed: Bool
            switch saved {
            case .other: isUsed = true
            case .developer: isUsed = !company && !medical
            case .unusable: isUsed = false
            }
            guard !isUsed else {
                XCTAssertNil(rules.supportEmailNote(pilotReportsAreOn: pilotReportsAreOn), name)
                return
            }
            guard let note = rules.supportEmailNote(pilotReportsAreOn: pilotReportsAreOn) else {
                return XCTFail("no note: \(name)")
            }
            if let recipient = recipients.first {
                XCTAssertTrue(note.text.contains(recipient), "\(name): \(note.text)")
                XCTAssertFalse(note.text.contains("only be shared"), "\(name): \(note.text)")
            } else {
                XCTAssertTrue(note.text.contains("can only be shared or saved until"), "\(name): \(note.text)")
            }
            if case .developer = saved {
                XCTAssertTrue(note.text.hasPrefix("That's an address of Avenkin's developer. "), name)
                XCTAssertTrue(note.text.contains(company ? "company phone" : "Medical Compliance"), name)
            }
            XCTAssertEqual(note.text.contains("Technical details go to Avenkin's developer, including after a crash."),
                           company || medical, "\(name): \(note.text)")
            XCTAssertEqual(note.text.hasSuffix(" Pilot reports follow their own settings instead."),
                           pilotReportsAreOn, "\(name): \(note.text)")
            XCTAssertEqual(note.isWarning, !rules.supportEmail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, name)
        }
    }
}
