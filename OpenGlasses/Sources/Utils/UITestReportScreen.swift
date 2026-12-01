#if DEBUG
import SwiftUI

/// Plan NO P2 — the report screen on made-up reports, for the UI tests.
///
/// **This whole file is behind `#if DEBUG`, so a Release binary contains none of it.** The screen,
/// its model, the policy and the file builder are the shipping ones. Only what they're given is
/// made up: a company phone with a support email, a few hundred app events, one conversation and
/// two jobs. No store is read, nothing can be sent, the copy goes nowhere, and any file is in a
/// throwaway folder. Every name, number and address is invented.
struct UITestReportScreen: View {

    private struct Opened: Identifiable {
        let id = UUID()
        let model: ReportScreenModel
    }

    @State private var opened: Opened?

    var body: some View {
        VStack {
            Button("Open the report") { opened = Opened(model: Self.makeModel()) }
                .buttonStyle(.ogProminent)
                .accessibilityIdentifier("reportFixture.open")
                .padding()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(OGTheme.canvas.ignoresSafeArea())
        .sheet(item: $opened) { opened in ReportScreen(fixture: opened.model) }
    }

    @MainActor
    private static func makeModel() -> ReportScreenModel {
        let now = Date()
        let policy = ReportPolicy(phone: ReportPhone(hasStoredEnrolment: true), medicalCompliance: false,
                                  supportEmail: "help@northbridge.example", officeRecipients: [])
        let jobs: [ReportJobChoice] = ["4108", "4107"].map { number in
            ReportJobChoice(id: "fixture-" + number, title: "Job " + number, detail: "Northbridge manuals",
                            searchKey: number)
        }
        let seams = ReportScreenModel.Seams(
            policy: { policy },
            keptTurns: { [] },
            isLocked: { false },
            unlock: { true },
            lastConversation: { thread },
            jobs: { jobs },
            gather: { approval, _ in .success(parts(for: approval, now: now)) },
            canSendMail: { false },
            copy: { _ in },
            record: { _ in true },
            pilotSent: { _ in },
            announce: { words in AccessibilityNotification.Announcement(words).post() })
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("UITestReportScreen", isDirectory: true)
        let files = StagedExportCoordinator(
            channel: .reportExport, rootDirectoryName: "unused",
            store: ProtectedExportFileStore(rootDirectoryName: "unused", root: folder))
        let request = ReportScreenRequest(entry: .settings, reason: "The made-up reason this was opened.")
        return ReportScreenModel(request: request, seams: seams, files: files)
    }

    // MARK: - What the reports are made from

    private static let thread = "fixture-thread"

    private static func parts(for approval: ReportApproval, now: Date) -> ReportScreenModel.Parts {
        let calendar = Calendar.current
        var parts = ReportScreenModel.Parts(technical: technical(now: now), now: now, calendar: calendar)
        guard let scope = approval.contents.scope else { return parts }

        var gathered = JobTranscriptExporter.Gathered(
            scope: scope, options: approval.contents.options,
            window: (now.addingTimeInterval(-7_200), now))
        switch approval.contents {
        case .technical:
            break
        case .reply, .conversation:
            gathered.conversations = [conversation(now: now)]
        case .day(let day, let otherConversations):
            gathered.window = JobTranscriptExport.window(of: day, calendar: calendar)
            gathered.jobs = [job("fixture-4108", now: now)]
            if otherConversations { gathered.conversations = [conversation(now: now)] }
        case .job(let sessionId):
            gathered.jobs = [job(sessionId, now: now)]
        }
        gathered.details = JobTranscriptExport.Details()
        parts.full = ReportFileBuilder.FullReport(gathered: gathered)
        return parts
    }

    private static func line(_ text: String, _ speaker: JobTranscriptExport.Speaker,
                             at date: Date) -> JobTranscriptExport.Line {
        JobTranscriptExport.Line(timestamp: date, speaker: speaker, text: text, imageAttached: false)
    }

    private static func conversation(now: Date) -> JobTranscriptExport.Conversation {
        JobTranscriptExport.Conversation(
            threadId: thread, title: "Fixture conversation",
            lines: [line("Which filter does the fixture unit take?", .technician, at: now.addingTimeInterval(-600)),
                    line("A size 4.", .assistant, at: now.addingTimeInterval(-590))])
    }

    private static func job(_ id: String, now: Date) -> JobTranscriptExport.Job {
        let number = id.replacingOccurrences(of: "fixture-", with: "Job ")
        return JobTranscriptExport.Job(
            sessionId: id, jobNumber: number, vaultName: "Northbridge manuals", equipment: nil,
            outcome: "Resolved", startedAt: now.addingTimeInterval(-3_600),
            endedAt: now.addingTimeInterval(-1_800), threadId: nil, source: .nothing, lines: [])
    }

    private static func technical(now: Date) -> TechnicalReport {
        let identity = AppBuildIdentity(version: "2026.12", build: "1", commit: nil, channel: .development,
                                        bundleID: RegistrationFlow.publishedBundleID)
        let phone = TechnicalReport.Phone(
            build: TechnicalBuild(identity), systemName: TechnicalSystemName("iOS"),
            systemVersion: TechnicalVersion("26.0"), hardware: TechnicalHardware("iPhone17,5"),
            language: TechnicalLocale("en_NZ"), phoneLanguages: [TechnicalLocale("en-NZ")],
            storefront: TechnicalCountry("NZ"), mode: .direct, provider: nil, transcription: .auto)
        var report = TechnicalReport(phone: phone)
        report.selfTest = TechnicalReport.SelfTest.Test.offered.map { test in
            TechnicalReport.SelfTest(test: test, result: .notRun)
        }
        let token = PrivacyEvent.Field(.event, .token(PrivacyToken("tabSelected")))
        let event = PrivacyEventEncoder.encode(PrivacyEvent(.lifecycle, .app, [token]))
        report.events.current = (0..<400).map { index in
            DiagnosticRing.Entry(timestamp: now.addingTimeInterval(TimeInterval(index - 500)),
                                 category: .lifecycle, name: .app, line: event, run: "fixture")
        }
        report.events.runID = "fixture"
        return report
    }
}
#endif
