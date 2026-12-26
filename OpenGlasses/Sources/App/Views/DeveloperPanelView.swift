import SwiftUI

/// Settings → Advanced & Support → Advanced → Developer (Plan CL P2): developer flags, recogniser
/// comparison, manual languages, turn latency and the live debug-event tail.
///
/// The subsystem self-test used to live here too. It is on the Advanced & Support page only
/// (`DiagnosticsSupportView`), which Simple Mode keeps visible: one self-test, not two.
struct DeveloperPanelView: View {
    @ObservedObject var appState: AppState
    /// Plan GD3 — `Config.fieldToolProfileEnabled`, the same key and default.
    @AppStorage("fieldToolProfileEnabled") private var fieldToolProfileEnabled = true
    /// Plan HZ P1 — `Config.directSentenceStreamingEnabled`, the same key and default (on).
    @AppStorage("directSentenceStreamingEnabled") private var directSentenceStreamingEnabled = true
    /// Plan NA — `Config.blindReplyCheckEnabled`, the same key and default (on). The kill switch.
    @AppStorage("blindReplyCheckEnabled") private var blindReplyCheckEnabled = true
    /// Plan JM P3 — `Config.recognizerComparisonEnabled`, the same key and default (off).
    @AppStorage("recognizerComparisonEnabled") private var recognizerComparisonEnabled = false
    /// Instant Replay P0 — `Config.frameCadenceLoggingEnabled`, the same key and default (off).
    @AppStorage("frameCadenceLoggingEnabled") private var frameCadenceLoggingEnabled = false
    /// Plan NH: count this test build's assistant time as an App Store install would.
    @AppStorage(Config.meterAsStoreBuildKey) private var meterAsStoreBuild = false
    init(appState: AppState) {
        self.appState = appState
    }

    var body: some View {
        OGScrollPage {
            #if DAT_MOCK_DISPLAY
            // Plan KV P4: only in a project generated with AVENKIN_DAT_MOCK_DISPLAY=1 (Simulator only).
            SimulatedDisplaySection(appState: appState)
            #endif

            #if !AVENKIN_PHONE_ONLY
            // Plan MU §0: the lens fit check, also under Display & HUD.
            OGSection(
                header: "Lens Pictures",
                footer: "Shows a ruler and three boxes on the in-lens display to check that pictures fit the lens as drawn. The reading sets how much pictures are shrunk on these glasses."
            ) {
                NavigationLink {
                    LensFitCheckView(session: appState.lensFitCheck)
                } label: {
                    Label("Fit check", systemImage: "ruler")
                }
            }
            #endif

            #if !AVENKIN_PHONE_ONLY
            // Plan MZ: the ring itself lives in Devices & Privacy › Smart Ring; only its packet
            // log, a diagnostic, stays here.
            OGSection(
                header: "Smart Ring",
                footer: "Pair a ring and change its settings in Devices & Privacy › Smart Ring."
            ) {
                NavigationLink {
                    RingPacketLogView(log: appState.ringService.packetLog)
                } label: {
                    OGRow("Ring packets", icon: "list.bullet.rectangle",
                          subtitle: "Unknown packets and the last twenty, on this screen only")
                }
            }
            #endif

            OGSection(
                header: "Daily Allowance",
                footer: "Counts this build's assistant time against the 15 free minutes a day, as an App Store install would, so the limit and the subscription sheet can be tried with a sandbox account. Off: TestFlight and Xcode builds have no daily limit."
            ) {
                OGRow("Meter as a store build", isOn: $meterAsStoreBuild, icon: "timer")
                    .onChange(of: meterAsStoreBuild) { _, _ in AllowanceService.shared.refresh() }
            }

            OGSection(
                header: "Field Assist",
                footer: "During a Field Assist job, only field tools are offered to the model, which cuts cost per request. Turn off to offer every tool."
            ) {
                OGRow("Field-mode tool profile", isOn: $fieldToolProfileEnabled,
                      icon: "wrench.and.screwdriver")
            }

            #if DAT_EXPERIMENTAL
            InputsProbeSection()
            MotionProbeSection()
            #endif

            OGSection(
                header: "Reply Speech",
                footer: "Starts speaking a reply at its first sentence while the rest is still being written, instead of waiting for the whole answer. The words are the same; only the timing changes."
            ) {
                OGRow("Speak as it writes", isOn: $directSentenceStreamingEnabled,
                      icon: "text.bubble")
            }

            OGSection(
                header: "Reply Check",
                footer: "Checks Blind Assistant answers before they are spoken. A sentence that says a way is safe or clear, or a number the phone could not read, is held back and the app says it can't tell. It does not make anything safe. Turn off only to rule it out when something goes wrong."
            ) {
                OGRow("Check Blind Assistant answers", isOn: $blindReplyCheckEnabled,
                      icon: "checkmark.shield")
            }

            // Plan JM P3.
            OGSection(
                header: "Dictation",
                footer: "Keeping the last question holds the audio of your most recent question in memory only, until your next question or until the app leaves the screen. Comparing sends that audio to any cloud recogniser you have configured."
            ) {
                OGRow("Keep the last question for recogniser comparison", isOn: $recognizerComparisonEnabled,
                      icon: "waveform.badge.magnifyingglass")
                OGDivider()
                NavigationLink {
                    RecognizerComparisonView(appState: appState)
                } label: {
                    OGRow(
                        "Compare recognisers", icon: "chart.bar.xaxis",
                        subtitle: "Every recogniser on the last question, scored by word error rate"
                    )
                }
                .buttonStyle(.plain)
            }
            .onChange(of: recognizerComparisonEnabled) { _, keep in
                // Off means forgotten now, not at the next question.
                if !keep { appState.transcriptionService.forgetKeptUtterance() }
            }

            OGSection(
                header: "Frame Cadence",
                footer: "Measures the first minute of each glasses stream: whether frames arrive evenly or in bursts, from their arrival times and the glasses' own timestamps. The reading goes to the camera log and shows here. Start a stream after turning this on."
            ) {
                OGRow("Measure frame cadence", isOn: $frameCadenceLoggingEnabled,
                      icon: "metronome")
                if let report = FrameCadenceRecorder.shared.lastReport {
                    OGDivider()
                    Text(verbatim: FrameCadenceSummary.line(report))
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                }
            }

            // Plan JY P1: documents' languages and their search models — labels and counts only.
            OGSection(
                header: "Manual Languages",
                footer: "Each document's detected language and the model its passages are searched with."
            ) {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(ManualLanguageReport.current(store: appState.documentStore), id: \.self) { line in
                        Text(verbatim: line)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(12)
            }

            // Plan OB P2: absent where the wearer's own agents are.
            if ExperimentalFeaturePolicy.isIncluded {
                AgentRelayDeveloperSection(relay: appState.agentRelay)
            }

            // Plan KQ P0: the search-trained embedding model on this phone. Files copied in by hand.
            OGSection(header: "Search Model") {
                NavigationLink {
                    SearchModelCheckView()
                } label: {
                    OGRow(
                        "Search Model Check", icon: "gauge.with.dots.needle.67percent",
                        subtitle: "Speed, memory and vector parity on this phone"
                    )
                }
                .buttonStyle(.plain)
            }

            GPTLiveCheckSection(appState: appState)
            WatchEngineCheckSection(appState: appState)

            OGSection(header: "Turn Latency") {
                NavigationLink {
                    TurnTimelineDebugView(ledger: appState.turnLedger)
                } label: {
                    OGRow(
                        "Turn Timeline", icon: "waveform.path.ecg",
                        subtitle: "Recorded voice turns, stage breakdown, cohort latency"
                    )
                }
                .buttonStyle(.plain)
            }

            // Plan LM P1: what the shared background wake actually did — the device pass's evidence.
            BackgroundRefreshSection(ledger: BackgroundRefreshCoordinator.shared.ledger)
            NotificationButtonTestSection(log: NotificationButtonTestLog.shared)

            #if !AVENKIN_PHONE_ONLY
            // Plan OC moved the HeyCyan choice to the glasses settings, where a tester looks for it;
            // the check screen stays reachable here too, whichever glasses are chosen. Not in the
            // phone-only build, which has no glasses and no Bluetooth glasses transport.
            OGSection(
                header: "HeyCyan Glasses",
                footer: "Choose HeyCyan glasses, and pair them, in Devices & Privacy › Glasses. The check works whichever glasses are chosen."
            ) {
                NavigationLink {
                    HeyCyanDiagnosticsView()
                } label: {
                    OGRow(
                        "Glasses check", icon: "antenna.radiowaves.left.and.right",
                        subtitle: "Connect, battery, lock, test photo and the frame log"
                    )
                }
                .buttonStyle(.plain)
            }
            #endif

            OGSection(
                header: "Debug Events",
                footer: "The persistent field log lives in Documents/debug-events.log and survives relaunches."
            ) {
                if appState.debugEvents.isEmpty {
                    Text("No events yet.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(appState.debugEvents.suffix(60).reversed(), id: \.self) { event in
                                Text(event)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .padding(12)
                    }
                    .frame(maxHeight: 260)
                    OGDivider()
                    Button {
                        UIPasteboard.general.string = appState.debugEvents.joined(separator: "\n")
                    } label: {
                        OGRow("Copy Log", icon: "doc.on.doc", mutedIcon: true, showsChevron: false) {
                            OGRowValue(value: "\(appState.debugEvents.count) events")
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .navigationTitle("Developer")
    }
}

/// Plan OQ P0: opens a GPT-Live session with the saved OpenAI key and shows what came back.
private struct GPTLiveCheckSection: View {
    @StateObject private var check: GPTLiveConnectionCheck
    @ObservedObject private var figures = GPTLiveSessionFigures.shared

    @MainActor init(appState: AppState) {
        _check = StateObject(wrappedValue: GPTLiveConnectionCheck(isBusy: { [weak appState] in
            ExpertCallAudioCoordinator.shared.isCallActive
                || (appState?.geminiLiveSession.isActive ?? false)
                || (appState?.openAIRealtimeSession.isActive ?? false)
        }))
    }

    var body: some View {
        OGSection(header: "GPT-Live", footer: LocalizedStringKey(GPTLiveCost.connectionCheckLine)) {
            if let result = check.result { rows(result.rows) }
            if let last = figures.last { rows(last.rows) }
            Button {
                Task { await check.run() }
            } label: {
                OGRow("Check the GPT-Live connection", icon: "network", mutedIcon: true, showsChevron: false)
            }
            .buttonStyle(.plain)
            .disabled(check.isRunning)
        }
    }

    private func rows(_ rows: [GPTLiveCheckResult.Row]) -> some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    Text(verbatim: row.text)
                }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            OGDivider()
        }
    }
}

/// Plan OR P2: runs each engine's way to an unasked line against its live service, on the saved key.
private struct WatchEngineCheckSection: View {
    @StateObject private var check: WatchEngineCheck

    @MainActor init(appState: AppState) {
        _check = StateObject(wrappedValue: WatchEngineCheck(isBusy: { [weak appState] in
            ExpertCallAudioCoordinator.shared.isCallActive
                || (appState?.geminiLiveSession.isActive ?? false)
                || (appState?.openAIRealtimeSession.isActive ?? false)
        }))
    }

    var body: some View {
        OGSection(
            header: "Unasked Descriptions",
            footer: "Each check opens a short live session on your own key and closes it, with no microphone or camera. The OpenAI check shows the model one drawn picture, asks it two questions without sound and has one line spoken. The Gemini check opens a session that asks for proactive video."
        ) {
            row(.openAIRealtimeAsk, title: "Check OpenAI Realtime")
            OGDivider()
            row(.geminiProactiveVideo, title: "Check Gemini Live")
        }
    }

    @ViewBuilder
    private func row(_ route: WatchEngineRoute, title: LocalizedStringKey) -> some View {
        if let result = check.results[route] {
            VStack(alignment: .leading, spacing: 3) {
                ForEach(Array(result.allRows.enumerated()), id: \.offset) { _, row in
                    Text(verbatim: row.text)
                }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            OGDivider()
        }
        Button {
            Task { await check.run(route) }
        } label: {
            OGRow(title, icon: "eye", mutedIcon: true, showsChevron: false)
        }
        .buttonStyle(.plain)
        .disabled(check.running != nil)
    }
}

/// Plan LM P4 — a test notification with the Done / Stop for today buttons, and what each press
/// recorded. Kill the app after posting it to test a press that has to launch the app.
private struct NotificationButtonTestSection: View {
    @ObservedObject var log: NotificationButtonTestLog
    @State private var status: String?

    var body: some View {
        OGSection(
            header: "Notification Buttons",
            footer: "Posts a notification with Done and Stop for today in 20 seconds. Kill the app first to test a cold launch: a press that arrives \"background\" a few seconds after launch woke the app for it."
        ) {
            VStack(alignment: .leading, spacing: 3) {
                if let status { Text(verbatim: status) }
                if log.presses.isEmpty {
                    Text(verbatim: "No presses recorded yet.")
                } else {
                    ForEach(Array(log.presses.reversed().enumerated()), id: \.offset) { _, press in
                        Text(verbatim: press.line())
                    }
                }
            }
            .font(.caption2.monospaced())
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            OGDivider()
            Button {
                Task { @MainActor in
                    let posted = await NotificationButtonTest.post()
                    status = posted ? "Test notification in 20 s." : "Notifications are not allowed."
                }
            } label: {
                OGRow("Post a test notification with buttons", icon: "bell.badge", mutedIcon: true, showsChevron: false)
            }
            .buttonStyle(.plain)
        }
    }
}

/// Plan LM P1 — the last background wakes and the last request made of iOS, with Run now (the same
/// pass in the foreground, the only way to exercise it on the Simulator).
private struct BackgroundRefreshSection: View {
    @ObservedObject var ledger: BackgroundRunLedger
    @State private var running = false

    var body: some View {
        OGSection(
            header: "Background Refresh",
            footer: "When iOS woke the app, how late against what was asked, and what each participant did. iOS decides when; this records what really happened."
        ) {
            VStack(alignment: .leading, spacing: 3) {
                if let request = ledger.lastRequest {
                    Text(verbatim: BackgroundRunSummary.line(request))
                }
                if ledger.records.isEmpty {
                    Text(verbatim: "No wakes recorded yet.")
                } else {
                    ForEach(Array(ledger.records.suffix(20).reversed().enumerated()), id: \.offset) { _, record in
                        Text(verbatim: BackgroundRunSummary.line(record))
                    }
                }
            }
            .font(.caption2.monospaced())
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            OGDivider()
            Button {
                running = true
                Task { @MainActor in
                    await BackgroundRefreshCoordinator.shared.runNow()
                    running = false
                }
            } label: {
                OGRow("Run a background pass now", icon: "arrow.clockwise", mutedIcon: true, showsChevron: false)
            }
            .buttonStyle(.plain)
            .disabled(running)
        }
    }
}
