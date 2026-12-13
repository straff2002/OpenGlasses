import XCTest
@testable import OpenGlasses

/// Plan NO privacy check 10 — the report screen's words are the plan's, and each sentence that says
/// something isn't in a report is paired with the test that proves it.
final class ReportWordingTests: XCTestCase {

    private typealias F = ReportFixtures

    // MARK: - Every sentence

    private func replace(_ pattern: String, in text: String, with template: String) -> String {
        text.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
    }

    /// The words in `ReportWording.swift`, in both builds, with each value as the plan writes it.
    private func screenTexts() throws -> [String] {
        let source = try F.source("Services/Diagnostics/ReportWording.swift")
        let literal = try NSRegularExpression(pattern: #"String\(localized: "((?:[^"\\]|\\.)*)"\)"#)
        let texts = literal.matches(in: source, range: NSRange(source.startIndex..., in: source)).compactMap { match in
            Range(match.range(at: 1), in: source).map { String(source[$0]) }
        }
        XCTAssertEqual(texts.count, source.components(separatedBy: "String(localized:").count - 1)
        XCTAssertGreaterThan(texts.count, 35, "the words weren't read")
        return texts.map { text in
            let named = text.replacingOccurrences(of: #"\(hits)"#, with: "…")
            return replace(#"\\\(([a-z]+)\)"#, in: named, with: "$1").replacingOccurrences(of: #"\""#, with: "")
        }
    }

    /// What each file says about itself.
    private let fileTexts: [String] = [
        ReportFileBuilder.technicalOpening, "Leaves out: " + ReportFileBuilder.outsideJobsLeftOut,
        JobTranscriptExport.preamble, JobTranscriptExport.troubleshootingPreamble,
        JobTranscriptExport.conversationPreamble, JobTranscriptExport.conversationTroubleshootingPreamble,
        JobTranscriptExport.replyPreamble, JobTranscriptExport.replyTroubleshootingPreamble,
    ]

    private func sentences(_ texts: [String]) -> Set<String> {
        var found = Set<String>()
        for text in texts {
            for sentence in text.replacingOccurrences(of: "\"", with: "").components(separatedBy: ". ") {
                found.insert(sentence.trimmingCharacters(in: CharacterSet(charactersIn: ". \n")))
            }
        }
        found.remove("")
        return found
    }

    /// Two sentences the plan gives only as a change to another.
    private static let composed: Set<String> = [
        "Email, share, save and copy all use this file",
        "This report can't go to the developer, so it can't be emailed",
    ]

    /// The screen's words are the plan's, read from the plan itself.
    func testEverySentenceIsThePlans() throws {
        let url = F.sources.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("docs/plans/NO-one-report-screen.md")
        var plan = try String(contentsOf: url, encoding: .utf8)
        let end = try XCTUnwrap(plan.range(of: "## Privacy checks"))
        plan = String(plan[..<end.lowerBound])
        for mark in ["*", "\""] { plan = plan.replacingOccurrences(of: mark, with: "") }
        plan = replace(#"\s+"#, in: plan, with: " ")
        let glasses = replace(#"\(Glasses: ([^)]*)\)"#, in: plan, with: "$1")
        let phoneOnly = replace(" ,", in: replace(#" ?\(Glasses: [^)]*\)"#, in: plan, with: ""), with: ",")

        let said = sentences(try screenTexts())
        for sentence in said where !Self.composed.contains(sentence) {
            XCTAssertTrue(glasses.contains(sentence) || phoneOnly.contains(sentence), "not in the plan: \(sentence)")
        }
        XCTAssertTrue(Self.composed.isSubset(of: said))
    }

    func testNothingSaysMoreThanItCanProve() throws {
        let texts = try screenTexts() + fileTexts
        for text in texts.map({ $0.lowercased() }) {
            for words in ["private data", "personal identifier", "nothing else is", "beta", "this session", "plan "] {
                XCTAssertFalse(text.contains(words), "\(words): \(text)")
            }
        }
        // Live hints says it about a voice, and it's true there.
        let elsewhere = ["App/Views/LiveHints/LiveHintsSheet.swift", "Services/LiveHints/LiveHintsService.swift"]
        var checked = 0
        for path in try FileManager.default.subpathsOfDirectory(atPath: F.sources.path) where path.hasSuffix(".swift") {
            let source = try F.source(path).lowercased()
            XCTAssertFalse(source.contains("no conversations or private data"), path)
            XCTAssertEqual(source.contains("this session only"), elsewhere.contains(path), path)
            checked += 1
        }
        XCTAssertGreaterThan(checked, 500)
    }

    // MARK: - What isn't included

    /// Each sentence that says something isn't in a report, and the tests that plant it.
    private static let proofs: [String: [String]] = [
        "No conversations, jobs, documents, photos or names": [
            "ReportPlantedContentTests.testNothingPlantedReachesTechnicalDetails",
            "ReportPlantedContentTests.testTechnicalDetailsRefuseAFullReportsParts",
            "TechnicalReportGuardTests.testTechnicalReportTakesOnlyItsListOfFacts",
        ],
        "It has no conversations, jobs, documents, photos or names": [
            "ReportPlantedContentTests.testNothingPlantedReachesTechnicalDetails",
            "ReportPlantedContentTests.testTechnicalDetailsRefuseAFullReportsParts",
            "TechnicalReportGuardTests.testTechnicalReportTakesOnlyItsListOfFacts",
        ],
        "It includes your language, region, App Store country and time zone, but not your location": [
            "ReportPlantedContentTests.testNothingPlantedReachesTechnicalDetails",
            "TechnicalReportGuardTests.testTechnicalReportTakesOnlyItsListOfFacts",
        ],
        "It includes the phone's language and region, App Store country and time zone, but not its location": [
            "ReportPlantedContentTests.testNothingPlantedReachesTechnicalDetails",
            "TechnicalReportGuardTests.testTechnicalReportTakesOnlyItsListOfFacts",
        ],
        "Turn off to leave out conversations that weren't part of a job": [
            "ReportPlantedContentTests.testADayWithoutOtherConversationsHasNoneOfThem",
        ],
        "Leaves out: conversations that weren't part of a job": [
            "ReportPlantedContentTests.testADayWithoutOtherConversationsHasNoneOfThem",
        ],
        "Text from your manuals' tables and pages is left out of lookup results, but answers and rule chains can still quote it": [
            "FieldToolReportTests.testATableLookupShowsItsArgumentsAndWhereItFoundTheCellButNotTheCell",
            "FieldToolReportTests.testAManualPassageKeepsItsCitationAndLosesItsWords",
            "ReportFileTests.testTheFileStillSaysABooksTextWasLeftOut",
        ],
        JobTranscriptExport.fieldToolsSentence.trimmingCharacters(in: CharacterSet(charactersIn: ".")): [
            "FieldToolReportTests.testATableLookupShowsItsArgumentsAndWhereItFoundTheCellButNotTheCell",
            "FieldToolReportTests.testAManualPassageKeepsItsCitationAndLosesItsWords",
            "ReportFileTests.testTheFileStillSaysABooksTextWasLeftOut",
        ],
        "Nothing else said that day is in this file": [
            "ReportPlantedContentTests.testAReplyAndAConversationHaveNothingFromAJob",
            "ReportPlantedContentTests.testAFullReportRefusesAnythingElsesContents",
        ],
        "Nothing else said in the conversation, or that day, is in this file": [
            "ReportedReplyScopeTests.testTheReportCarriesTheTurnAndNothingElseByDefault",
            "ReportPlantedContentTests.testAReplyAndAConversationHaveNothingFromAJob",
            "ReportPlantedContentTests.testAFullReportRefusesAnythingElsesContents",
        ],
        "Keys and tokens are masked": ["ReportFileTests.testTheWholeFileIsMaskedAndWhatWasMaskedIsRecorded"],
        // Who a report can't go to.
        "On a company phone, you can't choose the developer for reports with conversations or jobs": [
            "ReportPolicyMatrixTests.testNoCompanyOrMedicalPhoneAddressesConversationsOrJobsToTheDeveloper",
        ],
        "While Medical Compliance is on, reports with conversations can't be emailed to the developer from here": [
            "ReportPolicyMatrixTests.testNoCompanyOrMedicalPhoneAddressesConversationsOrJobsToTheDeveloper",
        ],
        "While Medical Compliance is on, pilot reports can't be emailed to the developer from here, and there are no other pilot contacts": [
            "ReportPolicyMatrixTests.testNoCompanyOrMedicalPhoneAddressesConversationsOrJobsToTheDeveloper",
            "ReportPolicyMatrixTests.testMedicalComplianceCanLeaveAPilotReportWithNobody",
        ],
        "This report can't go to the developer, so it now goes to address": [
            "ReportPolicyChangeTests.testEveryPairOfChoicesInBothOrders",
        ],
        "This report can't go to the developer, so it can't be emailed": [
            "ReportPolicyChangeTests.testEveryPairOfChoicesInBothOrders",
        ],
        "Nothing in this report looked like a key or token": [
            "ReportFileTests.testTheWholeFileIsMaskedAndWhatWasMaskedIsRecorded",
        ],
    ]

    /// What the screen says every full report has, and the tests that plant each kind of record.
    private static let whatCameBack =
        "For web searches, Field Assist lookups and rule chains, what was asked and what came back"
    private static let whatCameBackProofs: [String] = [
        // Every kind of full report, with a search, a rule chain and a lookup in each.
        "ReportPlantedContentTests.testEveryFullReportHasWhatWasAskedAndWhatCameBack",
        "ReportFileTests.testWhatWasAskedForIsExactlyThat",
        "ReportFileTests.testTheCheckFindsADroppedLine",
        // What's kept when the tools run.
        "JobTranscriptExportTests.testSearchEvidenceAppearsOnlyInReportsWithOutcomeAndSources",
        "FieldToolReportTests.testARefusedChainStartShowsItsArgumentsAndTheRefusalInTheReport",
        "FieldToolReportTests.testATableLookupShowsItsArgumentsAndWhereItFoundTheCellButNotTheCell",
        "FieldToolReportTests.testAManualPassageKeepsItsCitationAndLosesItsWords",
    ]

    /// What technical details say they have besides what they always said, and the tests that find
    /// each one in the file. A change to one of these values changes the file too.
    private static let technicalProofs: [(claim: String, tests: [String])] = [
        ("your glasses' connection, battery and feature results", [
            "TechnicalDetailsTests.testEachFactTheScreenNamesIsInTheFile",
            "TechnicalDetailsTests.testGlassesThatArentConnectedSaySo",
        ]),
        ("some settings (such as your AI provider)", [
            "TechnicalDetailsTests.testEachFactTheScreenNamesIsInTheFile",
            "TechnicalDetailsTests.testTheAIModelLineIsOnlyTheProvider",
        ]),
        ("counts (such as how many documents you have)", [
            "TechnicalDetailsTests.testEachFactTheScreenNamesIsInTheFile",
            "TechnicalDetailsTests.testTheDocumentCountIsTheLibrarysAndNothingInsideIsPrinted",
            "ReportPlantedContentTests.testNothingPlantedReachesTechnicalDetails",
            "TechnicalReportGuardTests.testWhatTheAppGathersIsFactsAndCounts",
        ]),
    ]

    /// Sentences that say no to something other than what's in a report or who it can go to.
    private static let aboutSomethingElse: Set<String> = [
        "Your company hasn't added a support address",
        "Nothing is sent until you tap Send, and you can add to the email first",
        "It hasn't been sent yet", "Not sent", "Mail couldn't send the report",
        "This phone has no Mail account, so the share sheet opened",
        "Nothing was opened, because the audit record couldn't be saved",
        "The file could not be written on this phone", "There's no conversation on this phone yet",
        "There are no saved jobs on this phone", "There's nothing on this phone for that",
    ]

    private static let denial = #"(?i)\b(no|not|never|nothing|none|without|excluded|masked)\b|\b(leave|leaves|left) out\b|n't\b"#

    private func unpaired(_ sentences: Set<String>) -> [String] {
        sentences.filter { sentence in
            sentence.range(of: Self.denial, options: .regularExpression) != nil
                && Self.proofs[sentence] == nil && !Self.aboutSomethingElse.contains(sentence)
        }
        .filter { !$0.hasPrefix("Masked before you saw it") }
        .sorted()
    }

    func testEverySentenceThatLeavesSomethingOutHasATestThatProvesIt() throws {
        let all = sentences(try screenTexts() + fileTexts)
        XCTAssertEqual(unpaired(all), [], "name the test that plants it and looks for it")
        XCTAssertEqual(Set(Self.proofs.keys).subtracting(all).sorted(), [], "no longer said")
        XCTAssertEqual(Self.aboutSomethingElse.subtracting(all).sorted(), [], "no longer said")
        try assertTheseAreTests(Set(Self.proofs.values.flatMap { $0 }))
    }

    private func assertTheseAreTests(_ names: Set<String>) throws {
        let tests = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        var sources: [String: String] = [:]
        for name in names {
            let parts = name.components(separatedBy: ".")
            // The two policy classes share a file.
            let file = parts[0] == "ReportPolicyChangeTests" ? "ReportPolicyMatrixTests" : parts[0]
            if sources[file] == nil {
                sources[file] = try String(contentsOf: tests.appendingPathComponent(file + ".swift"), encoding: .utf8)
            }
            let source = sources[file] ?? ""
            XCTAssertTrue(source.contains("final class \(parts[0]): XCTestCase"), name)
            XCTAssertTrue(source.contains("func \(parts[1])("), "there's no \(name)")
        }
    }

    /// Every full report's description says it, technical details' doesn't, and it's proven.
    func testEveryFullReportSaysItHasWhatWasAskedAndWhatCameBack() throws {
        for kind in ReportContents.Kind.allCases {
            let words = ReportWording.includes(kind)
            XCTAssertEqual(words.hasSuffix(" " + Self.whatCameBack + "."), kind != .technical, "\(kind)")
            XCTAssertEqual(words.components(separatedBy: Self.whatCameBack).count, kind == .technical ? 1 : 2, "\(kind)")
        }
        // The owner's words, exactly.
        XCTAssertEqual(ReportWording.includes(.day),
                       "That day's conversations, jobs and job logs, how the AI answered, the activity trail, the app's events and recent debug messages. For web searches, Field Assist lookups and rule chains, what was asked and what came back.")
        XCTAssertEqual(ReportWording.includes(.job),
                       "Everything said on the job, its job log, how the AI answered, the app's events from five minutes before it started to five minutes after it ended, and recent debug messages. For web searches, Field Assist lookups and rule chains, what was asked and what came back.")
        try assertTheseAreTests(Set(Self.whatCameBackProofs))
    }

    /// The owner's words, exactly, in both builds, and each new claim is proven.
    func testTechnicalDetailsSayWhatTheyHave() throws {
        let start = "The app version, this phone, "
        let glasses = "your glasses' connection, battery and feature results, "
        let rest = "the app's events, self-test results, crash notes, some settings (such as your AI provider) and counts (such as how many documents you have). No conversations, jobs, documents, photos or names. It includes your language, region, App Store country and time zone, but not your location."
        let before = GlassesSupportPolicy.overrideForTesting
        defer { GlassesSupportPolicy.overrideForTesting = before }
        GlassesSupportPolicy.overrideForTesting = .notInThisVersion
        XCTAssertEqual(ReportWording.includes(.technical), start + rest)
        GlassesSupportPolicy.overrideForTesting = .supported
        #if AVENKIN_PHONE_ONLY
        XCTAssertEqual(ReportWording.includes(.technical), start + rest)
        #else
        XCTAssertEqual(ReportWording.includes(.technical), start + glasses + rest)
        #endif
        for proof in Self.technicalProofs {
            XCTAssertTrue((start + glasses + rest).contains(proof.claim), proof.claim)
            try assertTheseAreTests(Set(proof.tests))
        }
    }

    /// A promise added without a test is found.
    func testAnUnprovenPromiseIsFound() throws {
        let all = sentences(try screenTexts() + fileTexts)
        for promise in ["It has no phone numbers", "Addresses are never included", "Photos are left out",
                        "It doesn't include your name", "Without serial numbers"] {
            XCTAssertEqual(unpaired(all.union([promise])), [promise])
        }
    }

    // MARK: - Which words, when

    func testEachRecipientIsDescribedAsThePlanSays() {
        let company = F.policy(company: true), personal = F.policy()
        let developer = ReportRecipient.developer("g@skunkworks.kiwi")
        func words(_ recipient: ReportRecipient, _ kind: ReportContents.Kind, _ policy: ReportPolicy) -> String {
            ReportWording.recipient(recipient, contents: kind, policy: policy)
        }
        XCTAssertEqual(words(developer, .technical, personal), "Avenkin's developer, at g@skunkworks.kiwi.")
        XCTAssertEqual(words(developer, .technical, company), "Avenkin's developer, at g@skunkworks.kiwi. On a company phone, you can't choose the developer for reports with conversations or jobs.")
        XCTAssertEqual(words(developer, .day, personal),
                       "Avenkin's developer, at g@skunkworks.kiwi. This report includes what was said.")
        XCTAssertEqual(words(.supportEmail(F.support), .day, company),
                       "Your company's support address, help@northbridge.example.")
        XCTAssertEqual(words(.supportEmail(F.support), .day, personal),
                       "Your support address, help@northbridge.example. Change it in Settings › Advanced & Support.")
        XCTAssertEqual(words(.office(F.office), .job, company),
                       "The office that receives your job reports, at office@northbridge.example.")

        let with = ReportRecipient.pilotContacts(["a@northbridge.example", "G@skunkworks.kiwi"])
        let contacts = "Your pilot contacts: a@northbridge.example, G@skunkworks.kiwi. Change them in Settings › Advanced & Support."
        let note = " This includes Avenkin's developer, who will receive that day's conversations and jobs."
        XCTAssertEqual(words(with, .day, company), contacts + note)
        XCTAssertEqual(words(with, .day, personal), contacts)
        XCTAssertFalse(words(.pilotContacts([F.office]), .day, company).contains("developer"))
    }

    func testNoAddressSaysWhyAndWhatToDo() {
        XCTAssertTrue(ReportWording.withoutAddress(.companyPhone).contains("Ask your manager"))
        XCTAssertTrue(ReportWording.withoutAddress(.medicalCompliance).contains("Add a support address"))
        // The owner's words, exactly.
        XCTAssertEqual(ReportWording.withoutAddress(.pilotContacts),
                       "While Medical Compliance is on, pilot reports can't be emailed to the developer from here, and there are no other pilot contacts. Add one in Settings → Advanced & Support, or share the file.")
    }

    func testTheScreenSaysWhenTheDeveloperIsTakenOff() throws {
        let day = ReportContents.day(F.now, otherConversations: true)
        let cases: [(policy: ReportPolicy, words: String)] = [
            (F.policy(company: true), "This report can't go to the developer, so it can't be emailed."),
            (F.policy(company: true, office: [F.office]),
             "This report can't go to the developer, so it now goes to office@northbridge.example."),
            (F.policy(company: true, email: F.support),
             "This report can't go to the developer, so it now goes to help@northbridge.example."),
            (F.policy(medical: true), "This report can't go to the developer, so it can't be emailed."),
        ]
        for (policy, words) in cases {
            let opened = try XCTUnwrap(policy.open(.settings))
            let toDeveloper = try XCTUnwrap(policy.choosing(.developer(F.developer), for: opened))
            let changed = try XCTUnwrap(policy.changing(toDeveloper, to: day))
            XCTAssertEqual(ReportWording.developerRemoved(from: toDeveloper, to: changed), words)
            XCTAssertNil(ReportWording.developerRemoved(from: opened, to: opened))
            let back = try XCTUnwrap(policy.changing(changed, to: .technical(.lastDay)))
            XCTAssertNil(ReportWording.developerRemoved(from: changed, to: back))
        }
        // A personal phone with no support email still sends a day to the developer.
        let personal = F.policy()
        let opened = try XCTUnwrap(personal.open(.settings))
        let changed = try XCTUnwrap(personal.changing(opened, to: day))
        XCTAssertNil(ReportWording.developerRemoved(from: opened, to: changed))
    }

    func testTheButtonsAndMessages() {
        XCTAssertTrue(ReportWording.preview(.technical).contains("save and copy all use"))
        XCTAssertFalse(ReportWording.preview(.day).contains("copy"))
        XCTAssertEqual(ReportWording.masking(["email", "jwt"]), "Masked before you saw it: email, jwt.")
        XCTAssertEqual(ReportWording.masking([]), "Nothing in this report looked like a key or token.")
        XCTAssertEqual(ReportWording.afterMail(.cancelled), "Not sent.")
        XCTAssertTrue(ReportWording.emailNote(addresses: [F.support]).hasPrefix("Opens an email to \(F.support) with"))
        XCTAssertTrue(ReportWording.noMailAccount(addresses: [F.support], policy: F.policy())
            .hasSuffix("Send the file to \(F.support)."))
        XCTAssertTrue(ReportWording.noMailAccount(addresses: [], policy: F.policy(company: true))
            .hasSuffix("someone at your company."))
        XCTAssertTrue(ReportWording.noMailAccount(addresses: [], policy: F.policy())
            .hasSuffix("someone who should see it."))
        XCTAssertEqual(ReportWording.name(of: .conversation, from: .settings), "Last conversation")
        XCTAssertEqual(ReportWording.name(of: .conversation, from: .reply), "This conversation")
    }

    /// Everything a phone-only build can show, with no mention of glasses.
    func testOnlyAGlassesBuildMentionsGlasses() {
        func shown() -> String {
            (ReportContents.Kind.allCases.map(ReportWording.includes) + [ReportWording.fullReport])
                .joined(separator: " ").lowercased()
        }
        let before = GlassesSupportPolicy.overrideForTesting
        defer { GlassesSupportPolicy.overrideForTesting = before }
        GlassesSupportPolicy.overrideForTesting = .notInThisVersion
        XCTAssertFalse(shown().contains("glasses"))
        GlassesSupportPolicy.overrideForTesting = .supported
        #if AVENKIN_PHONE_ONLY
        XCTAssertFalse(shown().contains("glasses"))
        #else
        XCTAssertTrue(shown().contains("your glasses' connection, battery and feature results"))
        XCTAssertTrue(shown().contains("this phone and your glasses"))
        #endif
    }
}
