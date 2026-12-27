import Foundation
import MessageUI
import SwiftUI
import UIKit

/// What this phone gives the report screen (Plan NO): the rules, the facts and the stores, and the
/// live side of everything `ReportScreenModel` needs.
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
        counts.manualLookups = ManualLookupRecorder.tally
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
        glasses.lockedCamera = LockedSessionLedger.shared.record
        glasses.voiceInvocations = VoiceInvocationLedger.shared.entriesByDevice
        glasses.inputsProbe = InputsProbeLedger.shared.record
        glasses.motionProbe = MotionProbeLedger.shared.record
        glasses.captureButton = CaptureButtonLedger.shared.snapshot()
        // Plan OC: the HeyCyan section, only while that family is chosen.
        if GlassesFamily.chosen == .heyCyan {
            glasses.heyCyan = HeyCyanGlassesSession.shared.reportRecord(
                cameraIsTheseGlasses: GlassesFamily.cameraBuiltFor == .heyCyan)
        }
        if GlassesFamily.chosen == .eyevue {
            glasses.eyevue = EyevueGlassesSession.shared.reportRecord(
                cameraIsTheseGlasses: GlassesFamily.cameraBuiltFor == .eyevue)
        }
        // Even G2 glasses can be the chosen ones, or only the display beside another pair.
        if GlassesFamily.chosen == .even || Config.glassesDisplayChoice == .evenG2 {
            glasses.even = EvenSession.shared.reportRecord
        }
        glasses.audioGlasses = AudioGlassesReportRecord(
            ports: BluetoothAudioPortMonitor.shared.ports, chosenName: Config.chosenGlassesPortName,
            // EYEVUE glasses are heard through the same kind of headset, and the line says whether one is there.
            familyChosen: [.voiceOnly, .eyevue].contains(GlassesFamily.chosen), metaLinkConnected: isConnected)
        return glasses
        #endif
    }

    /// Every phone line a full report has, in full, one group for each kind.
    func fullReportPhoneGroups(storefront: String?) -> [[String]] {
        let app = AppBuildIdentity.current
        return SupportPhoneLine.allCases.map { line in
            phoneLines(for: line, app: app, storefront: storefront)
        }
    }

    // MARK: - The report screen

    /// What the approved report is made from, read in one go. Technical details read no
    /// conversation, job or record. Anything else is read exactly as before
    /// (`JobTranscriptExporter.gather`), so a locked store or a record an organisation has withheld
    /// is treated the same way.
    func reportParts(for approval: ReportApproval, storefront: String?)
        -> Result<ReportScreenModel.Parts, ReportScreenModel.Problem> {
        let now = Date()
        let calendar = Calendar.current
        var parts = ReportScreenModel.Parts(
            technical: technicalReport(storefront: storefront, selfTest: selfTestOutcomes),
            secrets: Config.knownSecretValues, now: now, calendar: calendar)
        guard let scope = approval.contents.scope else { return .success(parts) }

        let gathered = JobTranscriptExporter.gather(
            scope, options: approval.contents.options, sessions: FieldSessionService.shared,
            store: conversationStore, environment: supportEnvironment(),
            now: now, calendar: calendar)
        switch gathered {
        case .success(let gathered):
            parts.full = ReportFileBuilder.FullReport(
                gathered: gathered, phoneGroups: fullReportPhoneGroups(storefront: storefront),
                app: AppBuildIdentity.current.summary)
            return .success(parts)
        case .failure(.conversationsLocked):
            return .failure(.locked)
        case .failure(.nothingToExport), .failure(.writeFailed):
            return .failure(.nothing)
        }
    }

    /// Finished jobs, newest first, with the words the Jobs list uses for them.
    var reportJobChoices: [ReportJobChoice] {
        JobTabModel(host: FieldSessionService.shared, flow: guidedJobFlow).pastJobs.map { row in
            ReportJobChoice(id: row.id, title: row.jobNumber,
                            detail: [row.dateLine, row.vaultName].joined(separator: " · "),
                            searchKey: row.searchKey)
        }
    }

    /// The live side of the report screen.
    func reportSeams(for request: ReportScreenRequest) -> ReportScreenModel.Seams {
        let store = conversationStore
        return ReportScreenModel.Seams(
            policy: { self.reportPolicy },
            keptTurns: { Set(TurnTraceStore.shared.all.map(\.id)) },
            isLocked: { store.isLocked },
            unlock: { await store.unlock() },
            lastConversation: { JobTranscriptExport.lastConversation(in: store.threads)?.id },
            days: { self.reportActivityDays },
            jobs: { self.reportJobChoices },
            prepare: {
                let storefront = await StoreKitStorefrontReader().countryCode()
                // The glasses video link is read thirty seconds into a stream; look again now, so a
                // report sent later in the same stream says if the link changed since, and one sent
                // after a stream too short to have been read still has an answer. Local, off the
                // main thread, and nothing is read when there has been no video. Bounded, because
                // how long it takes on a long-running phone isn't known.
                await GlassesTransportProbe.shared.read(waitingAtMost: 3)
                return storefront
            },
            gather: { approval, storefront in self.reportParts(for: approval, storefront: storefront) },
            canSendMail: { MFMailComposeViewController.canSendMail() },
            copy: { item in UIPasteboard.general.setItems(item.items, options: item.options) },
            record: { audit in self.hipaaService.record(audit) },
            pilotSent: { day in self.pilotReportWasSent(day, enrolment: request.pilotEnrolment) },
            announce: { words in AccessibilityNotification.Announcement(words).post() })
    }

    /// An organisation is being left. Every open report closes, and its short-lived file goes, even
    /// one being shared: either may hold that organisation's conversations and jobs.
    func closeReports() {
        reportRequest = nil
        NotificationCenter.default.post(name: .reportsMustClose, object: nil)
        StagedExportCoordinator.report.revokeAll()
    }
}

extension Notification.Name {
    /// Every open report screen closes, whichever screen it's over.
    static let reportsMustClose = Notification.Name("reportsMustClose")
}
