import XCTest
@testable import OpenGlasses

final class AppHelpTests: XCTestCase {
    func testEverydayHelpQuestionsResolveToTheIntendedTopic() {
        let questions = [
            "How do I set up Avenkin?": "set-up",
            "How do I know which settings to turn on?": "set-up",
            "How do I start a job?": "job-start",
            "How do I finish this job?": "job-finish",
            "How do I send the job report?": "job-report",
            "Why isn't my report sending?": "report-status",
            "Did the report send?": "report-status",
            "How do I switch vaults?": "vault",
            "How do I change your voice?": "voice",
            "How do I stop you listening at home?": "sleep",
            "How do I make you go to sleep?": "sleep",
            "How do I wake you up?": "sleep",
            "How do I change the listening sound?": "sounds",
            "How do I turn off the thinking sound?": "sounds",
            "How do I use my own sound?": "sounds",
            "Can you show me how to select a different AI model?": "models",
            "Where do I find a transcript?": "meeting",
            "How do I use My Manuals?": "manual-add",
            "How do I retry indexing?": "manual-index",
            "How do I read gauges?": "field-hvac",
            "How do I find electrical references?": "field-electrical",
            "How do I use a scheduled job?": "job-site",
            "How do I scan a carton?": "clinic-stock",
            "How do I check against the EMR?": "clinic-reconciliation",
            "Where are the AI Service Permissions?": "privacy",
        ]

        for (question, topic) in questions {
            XCTAssertEqual(AppHelp.request(question), .topic(topic), question)
        }
    }

    func testHelpDoesNotClaimCommandsOrEquipmentQuestions() {
        for utterance in [
            "Start job 1005", "Finish this job", "Send the job report", "Change vault",
            "Show me the page", "Yes", "Job number 1005", "How do I wire this unit?",
            "How do I start the motor?", "How do I set it up?", "Can you send the job report?",
            "How do I change the voice on my Amazon Echo?",
        ] {
            XCTAssertNil(AppHelp.request(utterance), utterance)
        }

        XCTAssertEqual(AppHelp.request("Help using the app"), .browse)
        XCTAssertEqual(AppHelp.request("How do I perform magic in Avenkin?"), .unknown)
        XCTAssertEqual(AppHelp.request("How do I finish this job and send the report?"), .ambiguous)
    }

    func testSearchAcceptsShortQueriesAndCoversAllSections() {
        XCTAssertEqual(AppHelp.search("").count, AppHelp.topics.count)
        XCTAssertEqual(Set(AppHelp.search("").map(\.section)), Set(AppHelpSection.allCases))
        XCTAssertEqual(AppHelp.search("vault").first?.id, "vault")
        XCTAssertEqual(AppHelp.search("wake word").first?.id, "wake-phrase")
        XCTAssertEqual(AppHelp.search("report queued").first?.id, "report-status")
        XCTAssertEqual(AppHelp.lookup("help me set up"), .topic("set-up"))
        XCTAssertEqual(AppHelp.lookup("changing the voice"), .topic("voice"))
        XCTAssertEqual(AppHelp.lookup("speaking voice"), .topic("voice"))
        XCTAssertEqual(Set(AppHelp.topics.map(\.id)).count, AppHelp.topics.count)
    }

    func testJobStateAndUnavailableFeaturesChangeTheGuidance() {
        var context = AppHelpContext()
        let vault = AppHelp.Request.topic("vault")

        XCTAssertFalse(AppHelp.answer(vault, context: context, settingsPath: { _ in nil })
            .contains("Your open job"))
        context.jobOpen = true
        XCTAssertTrue(AppHelp.answer(vault, context: context, settingsPath: { _ in "Field Assist › Default Vault" })
            .contains("Your open job keeps the vault it started with."))

        XCTAssertTrue(AppHelp.answer(.topic("job-start"), context: context, settingsPath: { _ in nil })
            .contains("A job is already open."))
        context.jobOpen = false
        XCTAssertTrue(AppHelp.answer(.topic("job-finish"), context: context, settingsPath: { _ in nil })
            .contains("no job open"))

        context.fieldAccess = .off
        XCTAssertTrue(AppHelp.answer(vault, context: context, settingsPath: { _ in "Field Assist › Enable Field Assist" })
            .contains("Field Assist is off."))
        context.fieldAccess = .ready
        XCTAssertTrue(AppHelp.answer(.topic("clinic-reconciliation"), context: context, settingsPath: { _ in nil })
            .contains("require Medical Compliance"))
        context.medicalMode = true
        XCTAssertTrue(AppHelp.answer(.topic("manual-add"), context: context, settingsPath: { _ in nil })
            .contains("unavailable while Medical Compliance is on"))
    }

    func testReportAndModelGuidanceReflectsAvailableState() {
        var context = AppHelpContext()
        context.reportStatus = .needsSend
        XCTAssertTrue(AppHelp.answer(.topic("report-status"), context: context, settingsPath: { _ in nil })
            .contains("still needs Send"))
        context.reportStatus = .sent
        XCTAssertTrue(AppHelp.answer(.topic("report-status"), context: context, settingsPath: { _ in nil })
            .contains("marks the open job’s report as sent"))
        context.modelSelected = false
        XCTAssertTrue(AppHelp.answer(.topic("model-trouble"), context: context, settingsPath: { _ in nil })
            .contains("no AI model selected"))
    }

    func testHiddenSettingsDoNotProduceNavigationInstructions() {
        var context = AppHelpContext()
        context.managed = true
        let answer = AppHelp.answer(.topic("voice"), context: context, settingsPath: { _ in nil })
        XCTAssertTrue(answer.contains("Your organisation manages access"))
        XCTAssertFalse(answer.contains("download the on-device voice"))
    }

    func testHelpSettingIDsAreCurrent() {
        let ids = AppHelp.topics.compactMap(\.settingsID) + ["enable-field-assist"]
        for id in ids {
            XCTAssertNotNil(SettingsIndex.entry(id), id)
        }
    }
}
