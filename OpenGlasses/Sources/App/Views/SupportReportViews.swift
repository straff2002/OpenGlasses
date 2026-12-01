import MessageUI
import SwiftUI
import UIKit

/// The offer after a failed AI turn or a crash: one line, *Send a Report* or dismiss. Drawn over the top of every tab, so
/// the person does not have to go looking for a report page when something has just gone wrong.
struct SupportPromptBanner: View {
    let prompt: SupportPrompt
    let onSend: () -> Void
    let onDismiss: () -> Void
    @Environment(\.appAccent) private var accent

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "exclamationmark.bubble")
                .font(.body.weight(.semibold))
                .foregroundStyle(OGTheme.warnLabel)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                if prompt.crashNoteID != nil {
                    // After a crash (Plan MB): the reason is the whole offer, already worded.
                    Text(verbatim: prompt.reason)
                        .font(.subheadline.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("That didn't work")
                        .font(.subheadline.weight(.semibold))
                    Text(verbatim: "\(prompt.at.formatted(date: .omitted, time: .shortened)) — \(prompt.reason).")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 4)
            Button(action: onSend) {
                Text(verbatim: ReportWording.bannerButton)
                    .frame(minHeight: 30)
            }
                .font(.footnote.weight(.semibold))
                .buttonStyle(.borderedProminent)
                .tint(accent)
                .accessibilityHint("Shows everything the report would contain. Nothing is sent until you send it.")
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.footnote.weight(.semibold))
                    .frame(width: OGMetrics.minTouchTarget, height: OGMetrics.minTouchTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .shadow(color: .black.opacity(0.12), radius: 8, y: 2)
        .padding(.horizontal, 12)
        .accessibilityElement(children: .contain)
    }
}

/// The support report, in full, before anything leaves the phone. **Unused:** every way in opens
/// `ReportScreen` (Plan NO). P3 removes this and `SupportReportMailComposer`.
///
/// The same rule as the problem report in Diagnostics & Support: the person reads the actual file,
/// sees what was masked, and sends it themselves — by Mail, addressed to support with the file
/// attached, or anywhere else through the share sheet.
struct SupportReportSheet: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appAccent) private var accent

    @State var request: SupportReportRequest
    @State private var build = CurrentReportBuild<SupportReportBuildKey, BuildResult>()
    /// How many times the report has been made again because the phone's settings changed.
    @State private var attempt = 0
    /// The build that replaced a report made under settings that have since changed.
    @State private var madeAgain: SupportReportBuildKey?
    @State private var mail: MailItem?
    @State private var shareItem: ShareItem?
    @State private var lease: StagedExportLease?
    @State private var status: Status?
    /// The conversation the sheet opened on, kept so the person can come back to it after
    /// looking at the whole day.
    @State private var openedOn: JobTranscriptExport.Scope?

    private typealias BuildResult = Result<BuiltSupportReport, JobTranscriptExporter.Failure>

    private enum Status: Equatable {
        /// No Mail account, so the share sheet opened with the file, for this report's recipients.
        case sharedInstead(recipients: [String])
        case finished(DiagnosticsEmailOutcome)
        case fileNotWritten
    }

    /// One presentation of Mail, with the report it sends.
    private struct MailItem: Identifiable {
        let id = UUID()
        let report: BuiltSupportReport
    }

    private var isDay: Bool {
        if case .day = request.scope { return true }
        return false
    }

    private var isConversation: Bool {
        if case .conversation = request.scope { return true }
        return false
    }

    private var isReply: Bool {
        if case .reply = request.scope { return true }
        return false
    }

    /// What the file is made for now. Any change to it makes the file again.
    private var buildKey: SupportReportBuildKey {
        SupportReportBuildKey(scope: request.scope, options: request.options, attempt: attempt)
    }

    /// After a failed turn the sheet opens on that turn's conversation; this is the way to the
    /// whole day, which is what the banner sent before a conversation could be sent alone.
    @ViewBuilder
    private func coverage(widerDay: Date) -> some View {
        OGSection(
            header: "What to send",
            footer: "This conversation is the one the failed turn was part of, with the app's events around it. The whole day adds every other conversation and job from that day."
        ) {
            Picker("What to send", selection: Binding(
                get: { isDay },
                set: { wholeDay in
                    if openedOn == nil { openedOn = request.scope }
                    request.scope = wholeDay ? .day(widerDay) : (openedOn ?? request.scope)
                }
            )) {
                Text("This conversation").tag(false)
                Text("The whole day").tag(true)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
    }

    /// A reported reply opens on that one turn; this is the way to the whole conversation, which
    /// the wearer chooses here and nowhere else (Plan MH P1).
    @ViewBuilder
    private func replyCoverage(threadId: String) -> some View {
        OGSection(
            header: "What to send",
            footer: "This reply sends the question and the answer you're reporting, and nothing else from the conversation. The whole conversation adds everything else said in it."
        ) {
            Picker("What to send", selection: Binding(
                get: { isConversation },
                set: { wholeConversation in
                    if openedOn == nil { openedOn = request.scope }
                    request.scope = wholeConversation ? .conversation(threadId: threadId) : (openedOn ?? request.scope)
                }
            )) {
                Text("This reply").tag(false)
                Text("The whole conversation").tag(true)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
    }

    var body: some View {
        NavigationStack {
            // Not `OGScrollPage`: its stack is eager, and the file is drawn a line at a time. Same
            // canvas, gutters and spacing.
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 22) {
                        choices
                        switch build.value(for: buildKey) {
                        case .success(let report)?:
                            if madeAgain == buildKey {
                                OGStatusLabel("Your report settings changed, so the report was made again. Check it, then send it.",
                                              kind: .warn, systemImage: "arrow.clockwise")
                            }
                            content(report)
                        case .failure(let failure)?:
                            OGStatusLabel(failure.message, kind: .error)
                        case nil:
                            ProgressView()
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 24)
                        }
                    }
                    if case .success(let report)? = build.value(for: buildKey) {
                        previewCap(top: true)
                        ForEach(report.lines.indices, id: \.self) { index in
                            Text(verbatim: report.lines[index].isEmpty ? " " : report.lines[index])
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 14)
                                .background(OGTheme.card)
                        }
                        previewCap(top: false)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 44)
            }
            .background(OGTheme.canvas.ignoresSafeArea())
            .navigationTitle("Send to Support")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(item: $mail) { item in
                SupportReportMailComposer(document: item.report.document, reason: item.report.request.reason,
                                          recipients: item.report.delivery.recipients) { outcome in
                    mail = nil
                    status = .finished(outcome)
                    appState.finishPilotReport(item.report.request, completed: outcome == .sent)
                }
                .ignoresSafeArea()
            }
            .sheet(item: $shareItem) { item in
                ShareSheet(items: item.items, onComplete: item.onComplete)
            }
        }
        .tint(accent)
        .task(id: buildKey) { [key = buildKey] in await make(for: key) }
        .onDisappear { releaseLease() }
    }

    @ViewBuilder
    private var choices: some View {
        if let reason = request.reason {
            OGNotice(text: reason, systemImage: isReply ? "exclamationmark.bubble" : "exclamationmark.triangle")
        }

        if let widerDay = request.widerDay {
            coverage(widerDay: widerDay)
        }

        if let threadId = request.widerThreadId {
            replyCoverage(threadId: threadId)
        }

        if isDay && !request.options.technicalOnly {
            OGSection(footer: "Chats and questions from this day that weren't part of a job. Turn off to send jobs only.") {
                Toggle("Include conversations outside jobs", isOn: $request.options.otherConversations)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
            }
        }
    }

    @ViewBuilder
    private func content(_ report: BuiltSupportReport) -> some View {
        let recipients = report.delivery.recipients
        let rules = appState.reportAddressRules
        OGNotice(text: maskingSummary(report.document), systemImage: "eye.slash")

        if report.request.options.technicalOnly {
            OGNotice(text: technicalSummary, systemImage: "wrench.and.screwdriver")
        } else {
            OGNotice(text: "Includes company, technician name and ID, licence details and enrolment when configured.", systemImage: "person.text.rectangle")
        }
        if let note = rules.pilotDeveloperNote(for: report.request.route, recipients: recipients) {
            OGNotice(text: note, systemImage: "person.crop.circle.badge.exclamationmark")
        }
        OGSection(header: "What's in it") {
            Text(verbatim: summary(report))
                .font(.callout)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
        }

        if recipients.isEmpty {
            // Never the developer instead (`ReportAddressRules`). Share still works, so the report
            // isn't stuck.
            OGStatusLabel(rules.noAddressNote(for: report.request.route),
                          kind: .warn, systemImage: "envelope.badge")
            if let status { statusLabel(status) }
        } else {
            emailSection(to: recipients.joined(separator: ", "))
        }

        OGSection {
            Button {
                shareReport()
            } label: {
                OGRow("Share the File…", icon: "square.and.arrow.up", mutedIcon: true,
                      subtitle: "Send it another way — Messages, Files, AirDrop")
            }
            .buttonStyle(.plain)
        }

        VStack(alignment: .leading, spacing: 6) {
            Text("The file")
                .textCase(.uppercase)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 20)
                .accessibilityAddTraits(.isHeader)
            Text("This is the whole file. Email and share both send exactly this.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 20)
        }
        .padding(.bottom, 6)
    }

    /// The rounded top or bottom of the preview card, which is drawn a line at a time.
    private func previewCap(top: Bool) -> some View {
        UnevenRoundedRectangle(
            topLeadingRadius: top ? 22 : 0, bottomLeadingRadius: top ? 0 : 22,
            bottomTrailingRadius: top ? 0 : 22, topTrailingRadius: top ? 22 : 0,
            style: .continuous
        )
        .fill(OGTheme.card)
        .frame(height: 14)
        .accessibilityHidden(true)
    }

    private func emailSection(to recipient: String) -> some View {
        VStack(spacing: 8) {
            Button {
                email()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "envelope")
                        .font(.subheadline.weight(.semibold))
                    Text("Email to Support")
                        .font(.body.weight(.semibold))
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 48)
                .background(accent, in: Capsule())
            }
            .buttonStyle(.plain)

            Text("Goes to \(recipient) with the file attached. You can add to the email before you send it. Change the address in Settings → Advanced & Support.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)

            if let status {
                statusLabel(status)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    // MARK: - Building

    private func make(for key: SupportReportBuildKey) async {
        releaseLease()
        build.start()
        status = nil
        let result = await appState.buildSupportReport(request)
        let cancelled = Task.isCancelled
        if !cancelled, key == buildKey, case .success(let report) = result,
           report.request.options != request.options {
            // The phone's rules changed while this was being made, and it may carry less now. The
            // new choices make it again.
            request = report.request
            return
        }
        if build.finish(result, for: key, current: buildKey, cancelled: cancelled),
           case .success(let report) = result {
            // Contacts taken out while it was being made stay out of the next one too.
            request.recipients = report.request.recipients
        }
    }

    // MARK: - Sending

    /// The report on screen, if it's the one for what's chosen and this phone may still send it
    /// this way. If the phone's settings have changed since, the report is made again instead, to
    /// be checked before it's sent.
    private func reportToSend() -> BuiltSupportReport? {
        guard case .success(let report)? = build.value(for: buildKey) else { return nil }
        guard appState.maySend(report) else {
            request = request.under(appState.reportAddressRules)
            attempt += 1
            madeAgain = buildKey
            return nil
        }
        return report
    }

    private func email() {
        guard let report = reportToSend() else { return }
        if MFMailComposeViewController.canSendMail() {
            status = nil
            mail = MailItem(report: report)
        } else {
            status = .sharedInstead(recipients: report.delivery.recipients)
            share(report)
        }
    }

    private func shareReport() {
        guard let report = reportToSend() else { return }
        status = nil
        share(report)
    }

    private func share(_ report: BuiltSupportReport) {
        releaseLease()
        let coordinator = StagedExportCoordinator.fieldSession
        guard let made = try? JobTranscriptExporter.lease(for: report.document, coordinator: coordinator) else {
            status = .fileNotWritten
            return
        }
        lease = made
        coordinator.beginShare(made)
        shareItem = ShareItem(
            items: [ProtectedExportActivityItem(fileURL: made.fileURL, displayName: made.displayName)]
        ) { completed in
            appState.finishPilotReport(report.request, completed: completed)
            coordinator.finishShare(made, outcome: completed ? .completed : .cancelled)
            lease = nil
        }
    }

    /// A file written for a share that never started must not outlive the sheet.
    private func releaseLease() {
        if let lease {
            StagedExportCoordinator.fieldSession.release(lease)
            self.lease = nil
        }
    }

    // MARK: - Words

    private func summary(_ report: BuiltSupportReport) -> String {
        if report.request.options.technicalOnly { return technicalContents }
        let document = report.document
        var parts: [String] = []
        // One conversation is not a job, and "0 jobs" would read as something missing.
        let jobs = document.jobCount
        if isReply {
            parts.append(String(localized: "1 reported reply"))
        } else if isConversation {
            parts.append(String(localized: "1 conversation"))
        } else {
            parts.append(jobs == 1 ? String(localized: "1 job") : String(localized: "\(jobs) jobs"))
        }
        let lines = document.lineCount
        parts.append(lines == 1
                     ? String(localized: "1 line of conversation")
                     : String(localized: "\(lines) lines of conversation"))
        let turnCount = document.turnCount
        var turns = turnCount == 1 ? String(localized: "1 AI turn") : String(localized: "\(turnCount) AI turns")
        let failed = document.failedTurnCount
        if failed > 0 { turns += " " + String(localized: "(\(failed) failed)") }
        parts.append(turns)
        return parts.joined(separator: " · ")
            + "\n" + deviceSummary
    }

    private var technicalContents: String {
        #if AVENKIN_PHONE_ONLY
        return String(localized: "Crash notes, the screens last open, the app's events and details about this phone.")
        #else
        return String(localized: "Crash notes, the screens last open, the app's events and details about this phone and any connected glasses.")
        #endif
    }

    private var technicalSummary: LocalizedStringKey {
        "Technical details only. No conversations, jobs, documents or names. Tools and models you named yourself show as “custom”. It includes your language and region, App Store country and time zone, but not your location."
    }

    private var deviceSummary: String {
        #if AVENKIN_PHONE_ONLY
        return String(localized: "Plus this phone and the app's own event log.")
        #else
        return String(localized: "Plus this phone, any connected glasses, and the app's own event log.")
        #endif
    }

    private func maskingSummary(_ document: JobTranscriptExport.Document) -> String {
        let hits = document.redactionHits.joined(separator: ", ")
        return document.redactionHits.isEmpty
            ? String(localized: "Nothing in this report looked like a key or token.")
            : String(localized: "Masked before you saw it: \(hits).")
    }

    @ViewBuilder
    private func statusLabel(_ status: Status) -> some View {
        switch status {
        case .sharedInstead(let recipients) where recipients.isEmpty:
            OGStatusLabel("This phone has no Mail account set up, so the file opened in the share sheet. Only share it with someone who should see it.",
                          kind: .warn, systemImage: "envelope.badge")
        case .sharedInstead(let recipients):
            OGStatusLabel("This phone has no Mail account set up, so the file opened in the share sheet. Send it to \(recipients.joined(separator: ", ")).",
                          kind: .warn, systemImage: "envelope.badge")
        case .fileNotWritten:
            OGStatusLabel(JobTranscriptExporter.Failure.writeFailed.message, kind: .error)
        case .finished(.sent):
            OGStatusLabel("Report sent. Thank you.", kind: .ok)
        case .finished(.saved):
            OGStatusLabel("Saved to your Mail drafts. It hasn't been sent yet.", kind: .warn)
        case .finished(.cancelled):
            OGStatusLabel("Not sent.", kind: .warn, systemImage: "xmark.circle")
        case .finished(.failed):
            OGStatusLabel("Mail couldn't send the report. Share the file instead.", kind: .error)
        }
    }
}

/// Where "Report this reply" opens the report screen (Plan MH P1, Plan NO): on the view that showed
/// the reply, so it comes up over a conversation that is itself in a sheet or pushed page.
struct ReplyReportSheetHost: ViewModifier {
    @Binding var request: ReportScreenRequest?
    @EnvironmentObject private var appState: AppState

    func body(content: Content) -> some View {
        content.sheet(item: $request) { request in
            ReportScreen(request: request, appState: appState)
        }
    }
}

extension View {
    /// Present the report screen on one reply, from this view.
    func replyReportSheet(_ request: Binding<ReportScreenRequest?>) -> some View {
        modifier(ReplyReportSheetHost(request: request))
    }
}

/// Mail, addressed to support, with the report attached as a text file and a short body saying
/// what it is. The attachment is handed over as data, so no file is written for this route.
struct SupportReportMailComposer: UIViewControllerRepresentable {
    let document: JobTranscriptExport.Document
    let reason: String?
    let recipients: [String]
    let onFinish: (DiagnosticsEmailOutcome) -> Void

    func makeUIViewController(context: Context) -> MFMailComposeViewController {
        let controller = MFMailComposeViewController()
        controller.mailComposeDelegate = context.coordinator
        controller.setToRecipients(recipients)
        controller.setSubject(document.title)
        var body = [String]()
        if let reason { body.append(reason) }
        body.append("The support report is attached (\(document.displayName)).")
        body.append("Anything else you noticed:")
        body.append("")
        controller.setMessageBody(body.joined(separator: "\n\n"), isHTML: false)
        controller.addAttachmentData(Data(document.body.utf8), mimeType: "text/plain",
                                     fileName: document.displayName)
        PrivacyLog.transfer(.fieldSessionExport, .shareStarted)
        return controller
    }

    func updateUIViewController(_ controller: MFMailComposeViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    final class Coordinator: NSObject, MFMailComposeViewControllerDelegate {
        private let onFinish: (DiagnosticsEmailOutcome) -> Void

        init(onFinish: @escaping (DiagnosticsEmailOutcome) -> Void) {
            self.onFinish = onFinish
        }

        func mailComposeController(_ controller: MFMailComposeViewController,
                                   didFinishWith result: MFMailComposeResult,
                                   error: Error?) {
            onFinish(DiagnosticsEmailOutcome.mail(result: result.rawValue, error: error))
        }
    }
}
