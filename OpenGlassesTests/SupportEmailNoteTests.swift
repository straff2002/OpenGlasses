import XCTest
@testable import OpenGlasses

/// Plan NO P4 — the note under the support email, on a personal and a company phone, with Medical
/// Compliance on and off, for every kind of saved address, office address and pilot setting. Each
/// note is also compared with who `ReportPolicy` sends reports to, so the two can't disagree.
///
/// The notes and the recipients are written out below, row by row. They're never worked out by the
/// code under test. Every address is invented except the developer's own.
final class SupportEmailNoteTests: XCTestCase {

    private typealias F = ReportFixtures
    private typealias Note = ReportAddressRules.SupportEmailNote

    // MARK: - The cases

    private enum Saved: CaseIterable {
        case empty, mistyped, developers, usable

        var address: String {
            switch self {
            case .empty: return ""
            case .mistyped: return "help@"
            case .developers: return "support@avenkin.com"
            case .usable: return "help@northbridge.example"
            }
        }
    }

    /// Who the company's job reports go to.
    private enum Office: CaseIterable {
        case companys, developers, nobody

        var addresses: [String] {
            switch self {
            case .companys: return ["office@northbridge.example"]
            case .developers: return ["support@avenkin.com"]
            case .nobody: return []
            }
        }
    }

    /// The pilot switch and the saved contacts. Only the switch changes the note.
    private enum Pilot: CaseIterable {
        case off, offWithContacts, onWithoutContacts, ownContact, developerOnly, both

        var isOn: Bool {
            switch self {
            case .off, .offWithContacts: return false
            case .onWithoutContacts, .ownContact, .developerOnly, .both: return true
            }
        }

        var contacts: [String]? {
            switch self {
            case .off, .onWithoutContacts: return nil
            case .offWithContacts, .ownContact: return ["lead@northbridge.example"]
            case .developerOnly: return ["g@skunkworks.kiwi"]
            case .both: return ["lead@northbridge.example", "g@skunkworks.kiwi"]
            }
        }

        /// Who a pilot report goes to, whatever the support email and the office are. Nil when
        /// there can't be one. With nobody left, it can only be shared.
        func recipients(medical: Bool) -> [ReportRecipient]? {
            switch (self, medical) {
            case (.off, _), (.offWithContacts, _), (.onWithoutContacts, _): return nil
            case (.ownContact, _), (.both, true): return [.pilotContacts(["lead@northbridge.example"])]
            case (.developerOnly, false): return [.pilotContacts(["g@skunkworks.kiwi"])]
            case (.developerOnly, true): return []
            case (.both, false): return [.pilotContacts(["lead@northbridge.example", "g@skunkworks.kiwi"])]
            }
        }
    }

    private struct State {
        let company: Bool
        let medical: Bool
        let saved: Saved
        let office: Office
        let pilot: Pilot

        var name: String {
            "company \(company), medical \(medical), saved \(saved), office \(office), pilot \(pilot)"
        }

        var rules: ReportAddressRules {
            ReportAddressRules(companyPhone: company, medicalCompliance: medical,
                               supportEmail: saved.address, officeRecipients: office.addresses)
        }

        func policyWith(_ pilot: Pilot) -> ReportPolicy {
            ReportPolicy(phone: ReportPhone(hasStoredEnrolment: company), medicalCompliance: medical,
                         supportEmail: saved.address, officeRecipients: office.addresses,
                         pilot: .init(isOn: pilot.isOn, enrolment: "enrol123", contacts: pilot.contacts))
        }

        var policy: ReportPolicy { policyWith(pilot) }

        var note: Note? { rules.supportEmailNote(pilotReportsAreOn: pilot.isOn) }
    }

    private static let states: [State] = {
        var states: [State] = []
        for company in [false, true] {
            for medical in [false, true] {
                for saved in Saved.allCases {
                    for office in Office.allCases {
                        for pilot in Pilot.allCases {
                            states.append(State(company: company, medical: medical, saved: saved,
                                                office: office, pilot: pilot))
                        }
                    }
                }
            }
        }
        return states
    }()

    // MARK: - The owner's words

    private static let emptyDeveloper = "Empty: reports go to g@skunkworks.kiwi."
    private static let emptyOffice = "Empty: reports with conversations or jobs go to office@northbridge.example."
    private static let emptyCompany = "Empty: this is a company phone, so reports with conversations or jobs can only be shared or saved until its support address is added."
    private static let emptyMedical = "Empty: while Medical Compliance is on, reports with conversations or jobs can only be shared or saved until a support address is added."
    private static let mistypedDeveloper = "That doesn't look like an email address, so reports will go to g@skunkworks.kiwi until it's fixed."
    private static let mistypedOffice = "That doesn't look like an email address, so reports with conversations or jobs will go to office@northbridge.example until it's fixed."
    private static let mistypedNobody = "That doesn't look like an email address. Reports with conversations or jobs can only be shared or saved until it's fixed."
    private static let developersCompany = "That's an address of Avenkin's developer. A company phone doesn't use it for reports with conversations or jobs."
    private static let developersMedical = "That's an address of Avenkin's developer. While Medical Compliance is on, it isn't used for reports with conversations or jobs."
    private static let thoseToOffice = "Those reports go to office@northbridge.example."
    private static let thoseToNobody = "Those reports can only be shared or saved until another address is added."
    private static let technicalDetails = "Technical details go to Avenkin's developer, including after a crash."
    private static let pilotReports = "Pilot reports follow their own settings instead."

    // MARK: - What each one says, written out

    private struct Row {
        let company: Bool
        let medical: Bool
        let saved: Saved
        let offices: [Office]
        /// The note while pilot reports are off. Empty means there's no note.
        let note: [String]
        /// Who reports with conversations or jobs go to, other than pilot and crash reports. Empty
        /// means they can only be shared or saved.
        let full: [ReportRecipient]
        /// Who technical details can go to, the default first.
        let technical: [ReportRecipient]
    }

    private static let developer = ReportRecipient.developer("g@skunkworks.kiwi")
    private static let developersOther = ReportRecipient.developer("support@avenkin.com")
    private static let support = ReportRecipient.supportEmail("help@northbridge.example")
    private static let office = ReportRecipient.office("office@northbridge.example")
    private static let noOffice: [Office] = [.developers, .nobody]

    private static let personal: [Row] = [
        Row(company: false, medical: false, saved: .empty, offices: Office.allCases,
            note: [emptyDeveloper], full: [developer], technical: [developer]),
        Row(company: false, medical: false, saved: .mistyped, offices: Office.allCases,
            note: [mistypedDeveloper], full: [developer], technical: [developer]),
        Row(company: false, medical: false, saved: .developers, offices: Office.allCases,
            note: [], full: [developersOther], technical: [developersOther]),
        Row(company: false, medical: false, saved: .usable, offices: Office.allCases,
            note: [], full: [support], technical: [support, developer]),
    ]

    private static let personalMedical: [Row] = [
        Row(company: false, medical: true, saved: .empty, offices: Office.allCases,
            note: [emptyMedical, technicalDetails], full: [], technical: [developer]),
        Row(company: false, medical: true, saved: .mistyped, offices: Office.allCases,
            note: [mistypedNobody, technicalDetails], full: [], technical: [developer]),
        Row(company: false, medical: true, saved: .developers, offices: Office.allCases,
            note: [developersMedical, thoseToNobody, technicalDetails], full: [], technical: [developer]),
        Row(company: false, medical: true, saved: .usable, offices: Office.allCases,
            note: [], full: [support], technical: [support, developer]),
    ]

    private static let company: [Row] = [
        Row(company: true, medical: false, saved: .empty, offices: [.companys],
            note: [emptyOffice, technicalDetails], full: [office], technical: [developer]),
        Row(company: true, medical: false, saved: .empty, offices: noOffice,
            note: [emptyCompany, technicalDetails], full: [], technical: [developer]),
        Row(company: true, medical: false, saved: .mistyped, offices: [.companys],
            note: [mistypedOffice, technicalDetails], full: [office], technical: [developer]),
        Row(company: true, medical: false, saved: .mistyped, offices: noOffice,
            note: [mistypedNobody, technicalDetails], full: [], technical: [developer]),
        Row(company: true, medical: false, saved: .developers, offices: [.companys],
            note: [developersCompany, thoseToOffice, technicalDetails], full: [office], technical: [developer]),
        Row(company: true, medical: false, saved: .developers, offices: noOffice,
            note: [developersCompany, thoseToNobody, technicalDetails], full: [], technical: [developer]),
        Row(company: true, medical: false, saved: .usable, offices: Office.allCases,
            note: [], full: [support], technical: [support, developer]),
    ]

    private static let companyMedical: [Row] = [
        Row(company: true, medical: true, saved: .empty, offices: [.companys],
            note: [emptyOffice, technicalDetails], full: [office], technical: [developer]),
        Row(company: true, medical: true, saved: .empty, offices: noOffice,
            note: [emptyCompany, technicalDetails], full: [], technical: [developer]),
        Row(company: true, medical: true, saved: .mistyped, offices: [.companys],
            note: [mistypedOffice, technicalDetails], full: [office], technical: [developer]),
        Row(company: true, medical: true, saved: .mistyped, offices: noOffice,
            note: [mistypedNobody, technicalDetails], full: [], technical: [developer]),
        Row(company: true, medical: true, saved: .developers, offices: [.companys],
            note: [developersCompany, thoseToOffice, technicalDetails], full: [office], technical: [developer]),
        Row(company: true, medical: true, saved: .developers, offices: noOffice,
            note: [developersCompany, thoseToNobody, technicalDetails], full: [], technical: [developer]),
        Row(company: true, medical: true, saved: .usable, offices: Office.allCases,
            note: [], full: [support], technical: [support, developer]),
    ]

    private static let rows: [Row] = personal + personalMedical + company + companyMedical

    private func expectedRow(_ state: State) throws -> Row {
        let found = Self.rows.filter { row in
            row.company == state.company && row.medical == state.medical && row.saved == state.saved
                && row.offices.contains(state.office)
        }
        XCTAssertEqual(found.count, 1, state.name)
        return try XCTUnwrap(found.first, state.name)
    }

    // MARK: - What the policy says

    /// Every way in to a report with conversations or jobs, other than a crash or a pilot day.
    private static let fullReports: [(entry: ReportEntryPoint, contents: ReportContents)] = [
        (.settings, ReportFixtures.conversation), (.settings, ReportFixtures.day), (.settings, ReportFixtures.job),
        (.failedTurn(threadId: "thread-2", day: ReportFixtures.now), ReportFixtures.conversation),
        (.failedTurn(threadId: nil, day: ReportFixtures.now), ReportFixtures.day),
        (.reply(threadId: "thread-2", messageId: "message-2"), ReportFixtures.reply),
        (.day(ReportFixtures.now), ReportFixtures.day), (.pastJob(sessionId: "job-1"), ReportFixtures.job),
    ]

    private func recipients(_ entry: ReportEntryPoint, _ contents: ReportContents,
                            _ policy: ReportPolicy) throws -> [ReportRecipient] {
        let selection = try XCTUnwrap(policy.changing(try XCTUnwrap(policy.open(entry)), to: contents))
        XCTAssertEqual(selection.recipient, selection.recipients.first)
        XCTAssertEqual(try XCTUnwrap(policy.approve(selection)).addresses, selection.recipient?.addresses ?? [])
        return selection.recipients
    }

    private func fullRecipients(_ policy: ReportPolicy) throws -> [[ReportRecipient]] {
        try Self.fullReports.map { try recipients($0.entry, $0.contents, policy) }
    }

    /// From Settings for both periods, from the Job tab, and after a crash.
    private func technicalRecipients(_ policy: ReportPolicy) throws -> [[ReportRecipient]] {
        [try recipients(.settings, .technical(.lastDay), policy),
         try recipients(.settings, .technical(.allKept), policy),
         try recipients(.day(F.now), .technical(.lastDay), policy),
         try recipients(.crash(day: F.now), .technical(.dayOfCrash(F.now)), policy)]
    }

    // MARK: - The checks

    /// Where `note` isn't exactly what's written out above.
    private func wrongWords(_ note: Note?, _ state: State, _ row: Row) -> [String] {
        var sentences = row.note
        if state.pilot.isOn, !sentences.isEmpty { sentences.append(Self.pilotReports) }
        guard let note else { return sentences.isEmpty ? [] : ["there's no note"] }
        var problems: [String] = []
        if sentences.isEmpty { problems.append("there's a note") }
        if note.text != sentences.joined(separator: " ") { problems.append("it says: \(note.text)") }
        if note.isWarning != (state.saved != .empty) { problems.append("isWarning is \(note.isWarning)") }
        return problems
    }

    /// Where `note` disagrees with the policy. It doesn't use the rows.
    private func disagreements(_ note: Note?, _ state: State) throws -> [String] {
        guard let text = note?.text else { return [] }
        var problems: [String] = []
        for recipients in try fullRecipients(state.policy) {
            let saysNobody = text.contains("can only be shared or saved")
            if saysNobody != recipients.isEmpty { problems.append("shared or saved only, but \(recipients)") }
            if recipients.count > 1 { problems.append("there's a choice: \(recipients)") }
            guard let recipient = recipients.first else { continue }
            if !text.contains(" go to \(recipient.addresses[0])") { problems.append("it doesn't name \(recipient)") }
            // The office only gets these reports. The developer gets technical details too.
            let saysWhich = text.contains("reports with conversations or jobs")
            if saysWhich != (recipient.kind == .office) { problems.append("which reports go to \(recipient)") }
        }
        if text.contains(Self.technicalDetails) {
            let onlyTheDeveloper = [ReportRecipient.developer(F.developer)]
            for recipients in try technicalRecipients(state.policy) where recipients != onlyTheDeveloper {
                problems.append("technical details go to \(recipients)")
            }
            let crash = try XCTUnwrap(state.policy.open(.crash(day: F.now)), state.name)
            if !crash.contents.isTechnical { problems.append("a crash report has the whole day") }
        }
        if text.contains(Self.pilotReports) != state.pilot.isOn { problems.append("the pilot sentence") }
        return problems
    }

    // MARK: - Every combination

    func testEveryNoteIsTheOwnersWordsAndAgreesWithThePolicy() throws {
        XCTAssertEqual(Self.states.count, 2 * 2 * 4 * 3 * 6)
        XCTAssertEqual(Self.rows.reduce(0) { $0 + $1.offices.count }, 2 * 2 * 4 * 3, "each state has one row")
        var notes = 0, withPilot = 0
        for state in Self.states {
            let row = try expectedRow(state)
            let note = state.note
            XCTAssertEqual(wrongWords(note, state, row), [], state.name)
            XCTAssertEqual(try disagreements(note, state), [], state.name)
            for recipients in try fullRecipients(state.policy) { XCTAssertEqual(recipients, row.full, state.name) }
            for recipients in try technicalRecipients(state.policy) { XCTAssertEqual(recipients, row.technical, state.name) }
            if note != nil { notes += 1 }
            if note?.text.hasSuffix(" " + Self.pilotReports) == true { withPilot += 1 }
        }
        // 33 of the 48 phones have a note, each with six pilot settings. Four of those are on.
        XCTAssertEqual(notes, 33 * 6)
        XCTAssertEqual(withPilot, 33 * 4)
        let said = Set(Self.rows.flatMap { $0.note })
        XCTAssertEqual(said.count, 12, "every sentence but the pilot one is in a row")
    }

    /// Pilot reports go to their own contacts, whatever the support email and the office are. That's
    /// why the note says they're different.
    func testPilotReportsFollowOnlyTheirOwnSettings() throws {
        for state in Self.states {
            let opened = state.policy.open(.pilot(day: F.now))
            XCTAssertEqual(opened?.recipients, state.pilot.recipients(medical: state.medical), state.name)
            XCTAssertEqual(opened?.contents, opened == nil ? nil : F.day, state.name)
        }
    }

    /// Making the note changes nothing, and neither do the pilot settings. The rules have no pilot
    /// switch, and who every other report goes to is the same for every pilot setting.
    func testTheNoteAndThePilotSwitchChangeNobodysReports() throws {
        func deliveries(_ rules: ReportAddressRules) -> [ReportAddressRules.Delivery] {
            let routes: [ReportAddressRules.Route] = [.support, .crash, .pilot(contacts: ["lead@northbridge.example",
                                                                                         "g@skunkworks.kiwi"])]
            return routes.flatMap { route in
                [false, true].map { rules.delivery(for: route, technicalOnly: $0) }
            }
        }
        XCTAssertEqual(Set(Mirror(reflecting: ReportAddressRules()).children.compactMap { $0.label }),
                       ["companyPhone", "medicalCompliance", "supportEmail", "officeRecipients"])
        for state in Self.states {
            let rules = state.rules
            let before = deliveries(rules)
            for isOn in [false, true] {
                _ = rules.supportEmailNote(pilotReportsAreOn: isOn)
                XCTAssertEqual(deliveries(rules), before, state.name)
                XCTAssertEqual(rules, state.rules, state.name)
            }
            let off = state.policyWith(.off)
            XCTAssertEqual(try fullRecipients(state.policy), try fullRecipients(off), state.name)
            XCTAssertEqual(try technicalRecipients(state.policy), try technicalRecipients(off), state.name)
        }
    }

    /// What the screen offers for each row: the email only with an address, and sharing and saving
    /// always. A pilot report can't be saved.
    @MainActor
    func testTheScreenOffersWhatTheNoteSays() async throws {
        for row in Self.rows {
            let state = State(company: row.company, medical: row.medical, saved: row.saved,
                              office: try XCTUnwrap(row.offices.first), pilot: .off)
            let harness = ReportScreenHarness(state.policy)
            let model = await harness.opened(.day(F.now))
            XCTAssertEqual(model.canEmail, !row.full.isEmpty, state.name)
            XCTAssertEqual(model.report?.addresses, row.full.first?.addresses ?? [], state.name)
            XCTAssertTrue(model.canSave, state.name)

            model.email()
            if case .mail(let email)? = model.sheet {
                XCTAssertEqual(email.recipients, row.full.first?.addresses ?? [], state.name)
                XCTAssertFalse(row.full.isEmpty, state.name)
                model.mailEnded(email.id, .cancelled)
            } else {
                XCTAssertTrue(row.full.isEmpty, state.name)
            }
            model.share()
            if case .share(let file)? = model.sheet {
                model.fileEnded(file.id, .cancelled)
            } else {
                XCTFail("it can't be shared: \(state.name)")
            }
            model.save()
            if case .save(let file)? = model.sheet {
                model.fileEnded(file.id, .cancelled)
            } else {
                XCTFail("it can't be saved: \(state.name)")
            }
            model.close()
            harness.removeFiles()
        }

        let contacts = ["lead@northbridge.example"]
        let harness = ReportScreenHarness(F.policy(company: true, contacts: contacts))
        let pilot = await harness.opened(.pilot(day: F.now))
        XCTAssertEqual(pilot.report?.addresses, contacts)
        XCTAssertTrue(pilot.canEmail)
        XCTAssertFalse(pilot.canSave)
        pilot.save()
        XCTAssertNil(pilot.sheet)
        pilot.close()
        harness.removeFiles()
    }

    // MARK: - Planted mistakes

    func testAWrongNoteIsFoundInEveryCase() throws {
        var planted = 0
        for state in Self.states {
            let row = try expectedRow(state)
            guard let right = state.note else {
                let extra = Note(text: Self.pilotReports, isWarning: false)
                XCTAssertNotEqual(wrongWords(extra, state, row), [], "a note where there's none: \(state.name)")
                continue
            }
            let text = right.text
            func without(_ words: String) -> String { text.replacingOccurrences(of: words, with: "") }
            let wrong: [String] = [
                without(" " + Self.technicalDetails), without(" " + Self.pilotReports),
                text + " " + Self.pilotReports, Self.pilotReports + " " + text,
                text + " " + Self.technicalDetails, without(" with conversations or jobs"), without(" or saved"),
                text.replacingOccurrences(of: "office@northbridge.example", with: "g@skunkworks.kiwi"),
                text.components(separatedBy: ". ").reversed().joined(separator: ". "),
            ]
            for words in wrong where words != text {
                planted += 1
                XCTAssertNotEqual(wrongWords(Note(text: words, isWarning: right.isWarning), state, row), [],
                                  "\(state.name): \(words)")
            }
            XCTAssertNotEqual(wrongWords(nil, state, row), [], state.name)
            XCTAssertNotEqual(wrongWords(Note(text: text, isWarning: !right.isWarning), state, row), [], state.name)
        }
        XCTAssertGreaterThan(planted, 1_000)
    }

    /// The check against the policy finds mistakes by itself, even if the rows had them too.
    func testANoteThatDisagreesWithThePolicyIsFound() throws {
        func phone(_ company: Bool, medical: Bool = false, _ saved: Saved, _ office: Office, _ pilot: Pilot) -> State {
            State(company: company, medical: medical, saved: saved, office: office, pilot: pilot)
        }
        let mistakes: [(name: String, state: State, words: [String])] = [
            ("an office there isn't", phone(true, .empty, .nobody, .off), [Self.emptyOffice, Self.technicalDetails]),
            ("no address, but there's an office", phone(true, .empty, .companys, .off),
             [Self.emptyCompany, Self.technicalDetails]),
            ("every report to the office", phone(true, .empty, .companys, .off),
             ["Empty: reports go to office@northbridge.example.", Self.technicalDetails]),
            ("only some reports to the developer", phone(false, .empty, .nobody, .off),
             ["Empty: reports with conversations or jobs go to g@skunkworks.kiwi."]),
            ("the developer in Medical Compliance", phone(false, medical: true, .mistyped, .nobody, .off),
             [Self.mistypedDeveloper, Self.technicalDetails]),
            ("technical details, with a support email", phone(true, .usable, .companys, .off),
             ["Reports go to help@northbridge.example.", Self.technicalDetails]),
            ("no pilot sentence", phone(true, .developers, .nobody, .both),
             [Self.developersCompany, Self.thoseToNobody, Self.technicalDetails]),
            ("no pilot sentence, with no contacts", phone(false, .empty, .nobody, .onWithoutContacts),
             [Self.emptyDeveloper]),
            ("a pilot sentence while they're off", phone(true, .empty, .nobody, .offWithContacts),
             [Self.emptyCompany, Self.technicalDetails, Self.pilotReports]),
        ]
        for (name, state, words) in mistakes {
            let note = Note(text: words.joined(separator: " "), isWarning: state.saved != .empty)
            XCTAssertNotEqual(try disagreements(note, state), [], name)
        }
    }

    // MARK: - The live switch

    private static let settings = "App/Views/DiagnosticsSupportView.swift"
    private static let rules = "Services/Diagnostics/ReportAddressRules.swift"

    /// Each line the live switch depends on, once in its file. Settings watches the value the toggle
    /// on the same page saves, so the note changes with it. Offers and reports read the same value.
    private static let wiring: [(file: String, text: String)] = [
        (settings, "@AppStorage(\"pilotReportsEnabled\") private var pilotReportsAreOn = false"),
        (settings, "rules.supportEmailNote(pilotReportsAreOn: pilotReportsAreOn)"),
        (settings, "PilotReportSettings(appState: appState)"),
        ("App/Views/PilotReportViews.swift", "@AppStorage(\"pilotReportsEnabled\") private var enabled = false"),
        ("App/Views/PilotReportViews.swift", "Toggle(\"Pilot reports\", isOn: $enabled)"),
        ("Services/Diagnostics/PilotReports.swift", "static let shared = PilotReportStore(defaults: .standard)"),
        ("Services/Diagnostics/PilotReports.swift", "static let enabledKey = \"pilotReportsEnabled\""),
        ("Services/Diagnostics/PilotReports.swift", "var enabled: Bool { defaults.bool(forKey: Self.enabledKey) }"),
        ("App/SupportReporting.swift", "return store.enabled && store.recipients != nil"),
        ("App/ReportGathering.swift", "pilot: .init(isOn: PilotReportStore.shared.enabled,"),
    ]

    /// How often each file has these. Only Settings makes the note, and the policy can't use it.
    private static let places: [String: [String: Int]] = [
        "supportEmailNote": [rules: 1, settings: 1],
        "pilotReportsAreOn": [rules: 2, settings: 3],
    ]

    private func wiringProblems(in code: [String: String]) -> [String] {
        var problems = Self.wiring.filter { F.count(of: $0.text, in: code[$0.file] ?? "") != 1 }.map { $0.text }
        for (text, places) in Self.places {
            for (path, source) in code where F.count(of: text, in: source) != (places[path] ?? 0) {
                problems.append("\(text) in \(path)")
            }
        }
        return problems
    }

    func testSettingsGivesTheNoteTheLivePilotSwitch() {
        XCTAssertGreaterThan(F.appCode.count, 500, "the guard has lost sight of the sources")
        XCTAssertEqual(wiringProblems(in: F.appCode), [])

        let files = Set(Self.wiring.map { $0.file } + [Self.rules, "Services/Diagnostics/ReportPolicy.swift"])
        let code = F.appCode.filter { files.contains($0.key) }
        XCTAssertEqual(code.count, files.count, "a file has moved")
        for line in Self.wiring {
            var changed = code
            changed[line.file] = changed[line.file]?.replacingOccurrences(of: line.text, with: "nothing()")
            XCTAssertTrue(wiringProblems(in: changed).contains(line.text), line.text)
        }
        let mistakes: [(file: String, text: String, instead: String)] = [
            (Self.settings, "pilotReportsAreOn: pilotReportsAreOn)", "pilotReportsAreOn: false)"),
            (Self.settings, "@AppStorage(\"pilotReportsEnabled\") private var pilotReportsAreOn", "@State private var pilotReportsAreOn"),
            (Self.settings, "@AppStorage(\"pilotReportsEnabled\")", "@AppStorage(\"pilotReports\")"),
        ]
        for (file, text, instead) in mistakes {
            var changed = code
            XCTAssertEqual(F.count(of: text, in: changed[file] ?? ""), 1, text)
            changed[file] = changed[file]?.replacingOccurrences(of: text, with: instead)
            XCTAssertNotEqual(wiringProblems(in: changed), [], instead)
        }
        for file in ["Services/Diagnostics/ReportPolicy.swift", "App/Elsewhere.swift"] {
            var changed = code
            changed[file] = (changed[file] ?? "") + "\nlet note = rules.supportEmailNote(pilotReportsAreOn: true)"
            XCTAssertEqual(Set(wiringProblems(in: changed)), ["supportEmailNote in \(file)", "pilotReportsAreOn in \(file)"])
        }
    }
}
