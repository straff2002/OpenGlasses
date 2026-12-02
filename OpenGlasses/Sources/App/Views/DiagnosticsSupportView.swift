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
    /// The pilot switch lower down this page (`PilotReportStore.enabled`), so the note under the
    /// support email changes with it.
    @AppStorage("pilotReportsEnabled") private var pilotReportsAreOn = false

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
                          subtitle: "Kept on this phone for up to 14 days for support reports: models, timings, manual pages, errors, web search queries and the text or pages the search returned, and what Field Assist lookups and rule chains were asked and what came back. Keys and tokens are masked.",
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
            : DeveloperContact.supportEmail
        return VStack(alignment: .leading, spacing: 4) {
            Text("Support email")
                .font(.subheadline.weight(.semibold))
            TextField(placeholder, text: $supportEmail)
                .keyboardType(.emailAddress)
                .textContentType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityHint("Where support reports from this phone are emailed.")
            if let note = rules.supportEmailNote(pilotReportsAreOn: pilotReportsAreOn) {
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
