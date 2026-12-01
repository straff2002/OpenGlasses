import SwiftUI
import UIKit

/// Settings → Advanced & Support: the self-test, the bug-report path, and Handing It Over (Simple
/// Mode and Lock Settings, while Simple Mode is off).
///
/// Deliberately a top-level category rather than a page inside Advanced, because
/// Simple Mode hides Advanced — and the wearers most likely to need diagnostics are
/// exactly the ones who never see the Developer panel. This is the app's only
/// self-test, plus the report screen (Plan NO), where the wearer reads the whole report before any
/// of it leaves the device.
struct DiagnosticsSupportView: View {
    @ObservedObject var appState: AppState
    /// Plan KH P2: this is the hub's Advanced & Support page, so Advanced is one row at the top.
    /// This page is too long to share, and it is the one a wearer needs in a hurry.
    private let showsAdvancedLink: Bool
    @StateObject private var runner: SubsystemTestRunner
    @Environment(\.appAccent) private var accent

    @State private var turnRecordsCleared = false
    /// Where support reports go. `ReportAddressRules` decides whether it's used, and what is when
    /// it's empty.
    @AppStorage("supportReportEmail") private var supportEmail: String = ""

    init(appState: AppState, showsAdvancedLink: Bool = false) {
        self.appState = appState
        self.showsAdvancedLink = showsAdvancedLink
        _runner = StateObject(wrappedValue: SubsystemProbes.makeRunner(appState: appState))
    }

    var body: some View {
        OGScrollPage {
            OGNotice(
                text: "Nothing is ever sent on its own. A report is built only when you ask for one, and you see every line of it before you share it.",
                systemImage: "hand.raised"
            )

            if showsAdvancedLink {
                OGSection {
                    NavigationLink {
                        SettingsCategoryScreen(appState: appState, id: .advanced)
                    } label: {
                        let advanced = SettingsCatalog.category(.advanced)
                        OGRow(advanced.title, icon: advanced.icon, mutedIcon: advanced.mutedIcon,
                              subtitle: advanced.subtitle)
                    }
                    .buttonStyle(.plain)
                }
            }

            // Simple Mode and Lock Settings, while Simple Mode is off. The hub has Leave Simple
            // Mode while it is on (`SimpleModeControlsPlacement`).
            HandOverSection()

            OGSection(
                header: "Reports",
                footer: "Choose what to send, see who it goes to, and read the whole report before you send, share or save it."
            ) {
                Button {
                    appState.openReport(.settings)
                } label: {
                    OGRow(
                        "Send a Report", icon: "paperplane",
                        subtitle: "Technical details, a conversation, a day or a job"
                    )
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("support.sendReport")
                OGDivider()
                supportEmailField
            }

            getHelp

            PilotReportSettings(appState: appState)

            OGSection(
                header: "Self-Test",
                footer: GlassesSupportPolicy.isSupported
                    ? "Each check exercises the real path — the camera takes a photo, the AI answers a tiny query, the lens renders a card."
                    : "Each test exercises the real path — the AI answers a tiny query and speech plays through your selected audio output."
            ) {
                ForEach(Array(runner.tests.enumerated()), id: \.element.id) { index, test in
                    if index > 0 { OGDivider() }
                    Button {
                        Task { await runner.run(test.id) }
                    } label: {
                        OGRow(test.name, icon: test.icon, showsChevron: false) {
                            trailingState(for: test.id)
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(runner.running.contains(test.id))
                }

                if let failure = runner.lastFailure {
                    OGDivider()
                    Label(failure, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(OGTheme.errorLabel)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                }
            }

            Button {
                Task { await runner.runAll() }
            } label: {
                HStack(spacing: 8) {
                    if runner.isRunning {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: "stethoscope")
                            .font(.subheadline.weight(.semibold))
                    }
                    Text(runner.isRunning ? "Running…" : "Run Diagnostics")
                        .font(.body.weight(.semibold))
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 48)
                .background(runner.isRunning ? AnyShapeStyle(Color.secondary.opacity(0.4)) : AnyShapeStyle(accent), in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(runner.isRunning)

            OGSection {
                Button {
                    TurnTraceStore.shared.removeAll()
                    turnRecordsCleared = true
                } label: {
                    OGRow("Delete AI Turn Records", icon: "trash", mutedIcon: true,
                          subtitle: "Kept on this phone for up to 14 days for support reports: models, timings, manual pages, errors, and web search queries, and the text or pages the search returned. Keys and tokens are masked.",
                          showsChevron: false) {
                        OGRowValue(value: turnRecordsCleared ? "Deleted" : nil)
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .navigationTitle(showsAdvancedLink ? String(localized: "Advanced & Support") : String(localized: "Diagnostics & Support"))
        .tint(accent)
        // A report from any way in has what the self-test last came to.
        .onReceive(runner.$outcomes) { outcomes in
            appState.selfTestOutcomes.merge(outcomes) { _, newer in newer }
        }
    }

    /// Neither gets a report attached: the support page can't take one, and Discord is public.
    private var getHelp: some View {
        OGSection(header: "Get Help", footer: "Discord is public. Don't post reports there.") {
            // The support page (Plan FY P0 item 7), not an issue tracker: no account needed.
            Button {
                UIApplication.shared.open(PublicSite.support)
            } label: {
                OGRow(
                    "Open the Support Page", icon: "questionmark.circle",
                    subtitle: "Other ways to reach us, no account needed", showsChevron: false
                ) { leavesTheApp }
            }
            .buttonStyle(.plain)
            OGDivider()
            Button {
                UIApplication.shared.open(Self.discordURL)
            } label: {
                OGRow("Discord", icon: "bubble.left.and.bubble.right", showsChevron: false) { leavesTheApp }
            }
            .buttonStyle(.plain)
        }
    }

    private var leavesTheApp: some View {
        Image(systemName: "arrow.up.forward")
            .font(.caption)
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
    }

    /// The support email, typed once and used by every support report on this phone — unless it's
    /// the developer's on a company phone or in Medical Compliance. Under it: where reports go when
    /// it isn't the address used, and why (`ReportAddressRules.supportEmailNote`).
    private var supportEmailField: some View {
        var rules = appState.reportAddressRules
        rules.supportEmail = supportEmail
        let placeholder = rules.companyPhone ? String(localized: "Your organisation's support address")
            : rules.medicalCompliance ? String(localized: "Your support address")
            : DiagnosticsReportBuilder.supportEmail
        return VStack(alignment: .leading, spacing: 4) {
            Text("Support email")
                .font(.subheadline.weight(.semibold))
            TextField(placeholder, text: $supportEmail)
                .keyboardType(.emailAddress)
                .textContentType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityHint("Where support reports from this phone are emailed.")
            if let note = rules.supportEmailNote {
                Text(verbatim: note.text)
                    .font(.caption)
                    .foregroundStyle(note.isWarning ? AnyShapeStyle(OGTheme.warnLabel) : AnyShapeStyle(Color.secondary))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private func trailingState(for id: String) -> some View {
        if runner.running.contains(id) {
            ProgressView()
        } else if let outcome = runner.outcomes[id] {
            HStack(spacing: 6) {
                if outcome.passed {
                    Text("\(outcome.detail) · \(SubsystemTestRunner.format(outcome.seconds))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Image(systemName: outcome.passed ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .foregroundStyle(outcome.passed ? OGTheme.ok : OGTheme.error)
            }
        } else {
            Image(systemName: "play.circle")
                .foregroundStyle(.tertiary)
        }
    }

    private static let discordURL = URL(string: "https://discord.gg/8W2qaXJzz9")!
}

/// What finding *Send a Report* in Settings search, or pinning it, opens: the report screen, over
/// the page its row is on. Coming back to the page doesn't open it again.
struct SendReportSettingsScreen: View {
    @ObservedObject var appState: AppState
    @State private var hasOpened = false

    var body: some View {
        DiagnosticsSupportView(appState: appState)
            .onAppear {
                guard !hasOpened else { return }
                hasOpened = true
                appState.openReport(.settings)
            }
    }
}

// MARK: - Report sheet

/// The report, in full, before anything leaves the device. **Unused:** the report screen replaced it
/// (Plan NO), and P3 removes it with `DiagnosticsReportBuilder`.
private struct DiagnosticsReportSheet: View {
    let report: DiagnosticsReport
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appAccent) private var accent
    @State private var copied = false
    @State private var showingMail = false
    @State private var shareItem: ShareItem?
    @State private var emailStatus: EmailStatus?

    /// What the sheet says after Email Report was tapped. Nil until then.
    private enum EmailStatus: Equatable {
        /// No Mail account: the report went to the share sheet instead.
        case sharedInstead
        case finished(DiagnosticsEmailOutcome)
    }

    private var draft: DiagnosticsEmailDraft { DiagnosticsEmailDraft(report: report) }

    var body: some View {
        NavigationStack {
            OGScrollPage {
                OGNotice(text: maskingSummary, systemImage: "eye.slash")

                OGSection(header: "Report") {
                    Text(report.body)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                }

                VStack(spacing: 8) {
                    Button {
                        emailReport()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "envelope")
                                .font(.subheadline.weight(.semibold))
                            Text("Email Report")
                                .font(.body.weight(.semibold))
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background(accent, in: Capsule())
                    }
                    .buttonStyle(.plain)

                    Text("Goes to the developer of Avenkin at \(DiagnosticsReportBuilder.supportEmail), not to your company's support. It contains no conversations, jobs, documents or names. No account needed, and you can add to it before you send.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)

                    if let emailStatus {
                        statusLabel(for: emailStatus)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }

                OGSection(footer: "Copy or share the report if you'd rather send it another way.") {
                    // The support page (Plan FY P0 item 7), not an issue tracker: no account needed.
                    // It opens without the report attached — a static page cannot read one, so
                    // sending it in the address would only put it in a server log. Email, copy and
                    // share carry the report.
                    Button {
                        UIApplication.shared.open(PublicSite.support)
                    } label: {
                        OGRow(
                            "Open the Support Page", icon: "arrow.up.forward.square", mutedIcon: true,
                            subtitle: "Other ways to reach us, no account needed", showsChevron: false
                        ) {
                            Image(systemName: "arrow.up.forward")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                    OGDivider()
                    Button {
                        UIPasteboard.general.string = report.body
                        copied = true
                    } label: {
                        OGRow("Copy Report", icon: "doc.on.doc", mutedIcon: true, showsChevron: false) {
                            OGRowValue(value: copied ? "Copied" : nil)
                        }
                    }
                    .buttonStyle(.plain)
                    OGDivider()
                    ShareLink(item: report.body, subject: Text(report.title)) {
                        OGRow("Share Report", icon: "square.and.arrow.up", mutedIcon: true, showsChevron: false) {
                            EmptyView()
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .navigationTitle("Review Report")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(isPresented: $showingMail) {
                DiagnosticsReportMailComposer(draft: draft) { outcome in
                    showingMail = false
                    emailStatus = .finished(outcome)
                }
                .ignoresSafeArea()
            }
            .sheet(item: $shareItem) { item in
                ShareSheet(items: item.items, onComplete: item.onComplete)
            }
        }
        .tint(accent)
    }

    // MARK: - Email

    private func emailReport() {
        switch DiagnosticsReportMailComposer.route {
        case .mailComposer:
            emailStatus = nil
            showingMail = true
        case .shareSheet:
            emailStatus = .sharedInstead
            shareItem = ShareItem(items: [DiagnosticsEmailActivityItem(draft: draft)])
        }
    }

    @ViewBuilder
    private func statusLabel(for status: EmailStatus) -> some View {
        switch status {
        case .sharedInstead:
            OGStatusLabel(
                "This device has no Mail account set up, so the report opened in the share sheet. Send it to \(DiagnosticsReportBuilder.supportEmail).",
                kind: .warn, systemImage: "envelope.badge"
            )
        case .finished(.sent):
            OGStatusLabel("Report sent. Thank you.", kind: .ok)
        case .finished(.saved):
            OGStatusLabel("Saved to your Mail drafts. It hasn't been sent yet.", kind: .warn)
        case .finished(.cancelled):
            OGStatusLabel("Not sent.", kind: .warn, systemImage: "xmark.circle")
        case .finished(.failed):
            OGStatusLabel("Mail couldn't send the report. Copy or share it instead.", kind: .error)
        }
    }

    // `LocalizedStringKey` rather than `String`, so these sentences reach the
    // string catalog with their interpolations as format specifiers.
    private var maskingSummary: LocalizedStringKey {
        report.redactionHits.isEmpty
            ? "Nothing in this report looked like a key or token."
            : "Masked before you saw it: \(report.redactionHits.joined(separator: ", "))."
    }

}
