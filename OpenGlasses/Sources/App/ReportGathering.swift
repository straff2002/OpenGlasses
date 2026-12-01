import Foundation
import UIKit

/// What this phone gives the report screen (Plan NO). Nothing uses it yet: every live report still
/// comes from `SupportReporting.swift`.
extension AppState {

    /// This phone's rules, read now.
    var reportPolicy: ReportPolicy {
        ReportPolicy(phone: .current, medicalCompliance: Config.hipaaMode,
                     supportEmail: Config.supportReportEmail,
                     officeRecipients: Config.organizationReportRecipients,
                     pilot: .init(isOn: PilotReportStore.shared.enabled,
                                  enrolment: OrgProfileManager.shared.record?.enrolmentId,
                                  contacts: PilotReportStore.shared.recipients))
    }

    /// The technical section's facts. `storefront` is the App Store country, and `selfTest` the
    /// self-test's outcomes by test id.
    func technicalReport(storefront: String?,
                         selfTest: [String: SubsystemTestRunner.Outcome]) -> TechnicalReport {
        let phone = TechnicalReport.Phone(
            build: TechnicalBuild(AppBuildIdentity.current),
            systemName: TechnicalSystemName(UIDevice.current.systemName),
            systemVersion: TechnicalVersion(UIDevice.current.systemVersion),
            hardware: TechnicalHardware(Self.hardwareIdentifier),
            language: TechnicalLocale(Locale.current.identifier),
            phoneLanguages: Locale.preferredLanguages.map { TechnicalLocale($0) },
            storefront: TechnicalCountry(storefront),
            mode: currentMode,
            provider: Config.activeModel?.llmProvider,
            transcription: Config.asrEnginePreference)

        var counts = TechnicalReport.Counts()
        counts.replyCheck = BlindReplyCheckRecorder.tally
        counts.documents = ManualLanguageReport.currentCounts(store: documentStore)
        counts.goals = GoalActivityReportLine.counts(goals: GoalStore.shared.goals,
                                                     entries: ActivityStore.shared.entries, now: Date())
        let kindsOff = PreparedCardKind.allCases.filter { !Config.preparedCardKindEnabled($0) && !$0.isOptIn }
        counts.cards = TechnicalReport.Cards(isOn: Config.preparedCardsEnabled, kindsOff: Set(kindsOff),
                                             customerTextsAllowed: Config.preparedCardCustomerTexts,
                                             shownNow: myDayService.todayFeed.cards.count,
                                             metrics: PreparedCardMetricsStore.shared.snapshot())
        counts.scenarios = ScenarioReportLine.counts(progress: ScenarioProgressStore.shared.progress,
                                                     catalogIDs: ScenarioCatalog.all.map(\.id))

        var report = TechnicalReport(phone: phone)
        report.glasses = technicalGlasses
        report.counts = counts
        report.selfTest = TechnicalReport.SelfTest.Test.allCases.map { test in
            TechnicalReport.SelfTest(test: test, outcome: selfTest[test.rawValue])
        }
        report.events = DiagnosticRing.shared.snapshot
        report.crashNotes = CrashNoteStore.shared.notes
        report.lastScreens = LastScreensStore.shared.all
        return report
    }

    private var technicalGlasses: TechnicalReport.Glasses? {
        #if AVENKIN_PHONE_ONLY
        return nil
        #else
        let link: TechnicalReport.Glasses.Link = isConnected
            ? .connected(battery: glassesService.batteryLevel, hasDisplay: glassesDisplay.hasDisplayCapability)
            : .notConnected(glassesService.reachability)
        var glasses = TechnicalReport.Glasses(link: link)
        for feature in DATExperimentalPolicy.Feature.allCases {
            glasses.experimentalSwitches[feature] = DATExperimentalPolicy.isSwitchOn(feature)
        }
        glasses.display = glassesDisplay.reportRecord
        glasses.bandCheck = bandPractice.lastResult
        glasses.lensPage = lensPage.stats
        let model = lensFitCheck.model()
        glasses.fitModel = TechnicalGlassesModel(model)
        glasses.fitReading = LensPictureScale.reading(for: model)
        glasses.answers = TechnicalReport.Answers(stats: hudAnswerCard.readingStats,
                                                  held: hudAnswerCard.log.count,
                                                  style: hudAnswerCard.usesReadingView() ? .scroll : .pages)
        glasses.videoLink = GlassesTransportProbe.shared.snapshot
        glasses.voiceInvocations = VoiceInvocationLedger.shared.entriesByDevice
        glasses.inputsProbe = InputsProbeLedger.shared.record
        glasses.motionProbe = MotionProbeLedger.shared.record
        return glasses
        #endif
    }

    /// Every phone line a full report has, in full, one group for each kind.
    func fullReportPhoneGroups(storefront: String?) -> [[String]] {
        let app = AppBuildIdentity.current
        return SupportPhoneLine.allCases.map { line in
            phoneLines(for: line, app: app, storefront: storefront, technicalOnly: false)
        }
    }
}
