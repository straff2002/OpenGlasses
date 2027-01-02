// The Even G2 screens (Plan OP). Glasses-only: the phone-only build has no glasses at all, so none of
// this is compiled there.
#if !AVENKIN_PHONE_ONLY
import SwiftUI

// MARK: - Even G2 on the glasses screen

/// The Even G2 part of Devices & Privacy › Glasses: where the link stands and the one thing to press,
/// then pairing, the Glasses check, What to try and Forget.
struct EvenGlassesSection: View {
    @ObservedObject var appState: AppState

    var body: some View {
        Section {
            EvenConnectionRows()
            EvenTextBrightnessRow()
            NavigationLink {
                EvenDiagnosticsView()
            } label: {
                Label("Glasses check", systemImage: "stethoscope")
            }
            NavigationLink {
                EvenTryListView(appState: appState)
            } label: {
                Label("What to try", systemImage: "checklist")
            }
        } header: {
            Text("Your glasses")
        } footer: {
            Text(GlassesFamily.even.descriptor.abilityLines.joined(separator: " "))
        }
    }
}

/// The pair's status, its one button, pairing and Forget. Shared with the display settings, where Even
/// G2 glasses can be the display beside another pair.
struct EvenConnectionRows: View {
    @ObservedObject private var session = EvenSession.shared

    private var row: GlassesFamilyStatus.Row { GlassesFamilyStatus.evenRow(session.reading) }

    var body: some View {
        LabeledContent(GlassesFamily.even.displayName) {
            Text(row.status)
                .foregroundStyle(row.tone == .warn ? OGTheme.warnLabel : Color.secondary)
        }
        .accessibilityElement(children: .combine)
        if let tail = session.remembered?.serialTail {
            LabeledContent("Serial number ends in") { Text(verbatim: tail) }
        }
        if let detail = row.detail {
            Text(detail)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        if let problem = EvenWords.bluetoothProblem(session.bluetooth) {
            Text(problem)
                .font(.footnote)
                .foregroundStyle(OGTheme.warnLabel)
                .fixedSize(horizontal: false, vertical: true)
        }
        switch row.action {
        case .connect?:
            Button("Connect") {
                session.connectRemembered()
                SessionAnnouncer.say(String(localized: "Connecting to the glasses."))
            }
        case .disconnect?:
            Button("Disconnect", role: .destructive) { session.disconnect() }
        case .checkAgain?, .pair?, nil:
            EmptyView()
        }
        NavigationLink {
            EvenPairingView()
        } label: {
            if session.remembered == nil {
                Label("Pair glasses", systemImage: "antenna.radiowaves.left.and.right")
            } else {
                Label("Pair other glasses", systemImage: "antenna.radiowaves.left.and.right")
            }
        }
        if session.remembered != nil {
            Button("Forget glasses", role: .destructive) {
                session.forget()
                SessionAnnouncer.say(String(localized: "Glasses forgotten."))
            }
        }
    }
}

/// How bright the text on the lens is, where the lens can be seen changing with it. Shared with the
/// display settings.
struct EvenTextBrightnessRow: View {
    @State private var level = Double(Config.evenTextBrightness)

    private static let levels = EvenTextBrightness.levels
    private var spoken: String { String(localized: "\(Int(level) + 1) of \(Self.levels.count)") }

    var body: some View {
        VStack(alignment: .leading) {
            HStack {
                Text("Text brightness", comment: "How bright the text on the glasses' lens is. The name of a slider.")
                Spacer()
                Text(spoken).foregroundStyle(.secondary)
            }
            .accessibilityHidden(true)
            Slider(value: $level, in: Double(Self.levels.lowerBound)...Double(Self.levels.upperBound), step: 1) {
                Text("Text brightness")
            } minimumValueLabel: {
                Image(systemName: "sun.min").accessibilityHidden(true)
            } maximumValueLabel: {
                Image(systemName: "sun.max").accessibilityHidden(true)
            }
            .accessibilityValue(spoken)
            .onChange(of: level) { _, level in
                Config.evenTextBrightness = Int(level)
                EvenSession.shared.setTextBrightness(Int(level))
            }
        }
    }
}

// MARK: - Pairing

/// The wearer's pairing flow for Even G2 glasses: the notes, scan and pick, both temples in, a test
/// card on the lens, and a tap. `EvenPairingFlow` decides; this screen shows and does.
struct EvenPairingView: View {
    @ObservedObject private var session: EvenSession
    @State private var flow: EvenPairingFlow
    /// Ends a scan that has gone on long enough.
    @State private var scanLimit: Task<Void, Never>?

    /// How long one press of Look looks for.
    private static let scanSeconds: UInt64 = 20

    private struct Note: Identifiable {
        let id: Int
        let text: String
    }

    @MainActor
    init(session: EvenSession? = nil) {
        let session = session ?? .shared
        self.session = session
        _flow = State(initialValue: EvenPairingFlow(remembered: session.remembered != nil))
    }

    private var notes: [Note] {
        EvenPairingFlow.beforeYouStartNotes.enumerated().map { Note(id: $0.offset, text: $0.element) }
    }

    var body: some View {
        Form {
            switch flow.stage {
            case .beforeYouStart:
                beforeYouStart
            case .scanning:
                scanning
            case .connecting:
                Section {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text(EvenWords.phase(session.reading.phase))
                    }
                    .accessibilityElement(children: .combine)
                } footer: {
                    Text("This can take about fifteen seconds. The first time, the iPhone may ask to pair with each temple: accept both.")
                }
            case .signedIn, .showingTestCard, .testCardShown, .done, .failed(.testCardNotShown):
                linked
            case .failed(let problem):
                failed(problem)
            }
        }
        .ogFormStyle()
        .navigationTitle("Pair glasses")
        .onReceive(session.$pairs) { pairs in run(.found(pairs)) }
        .onReceive(session.$reading) { reading in run(.link(reading.phase, failure: session.failure)) }
        .onReceive(session.inputs) { input in run(.templeInput(input)) }
        .onChange(of: flow.stage) { _, stage in announce(stage) }
        .onDisappear {
            scanLimit?.cancel()
            session.stopScan()
            if flow.stage == .showingTestCard || flow.stage == .testCardShown { clearLens() }
        }
    }

    private var beforeYouStart: some View {
        Section {
            ForEach(notes) { note in
                Label {
                    Text(note.text).fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "\(note.id + 1).circle")
                }
            }
            Button("Continue") { run(.begin) }
        } header: {
            Text("Before you start")
        }
    }

    private var scanning: some View {
        Section {
            HStack {
                if session.isScanning {
                    Text("Looking for glasses…")
                    Spacer()
                    ProgressView()
                } else {
                    Text("Not looking")
                }
            }
            .accessibilityElement(children: .combine)
            if let problem = EvenWords.bluetoothProblem(session.bluetooth) {
                Text(problem)
                    .foregroundStyle(OGTheme.warnLabel)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(flow.choices) { pair in
                Button {
                    run(.pick(pair.id))
                } label: {
                    Text(EvenPairingFlow.name(of: pair))
                }
            }
            if !session.isScanning {
                Button("Look again") { run(.scanAgain) }
            }
        } header: {
            Text("Pick your glasses")
        } footer: {
            Text("A pair appears here once both of its temples have been seen. The last four characters of its serial number tell it from another pair.")
        }
    }

    @ViewBuilder
    private var linked: some View {
        Section {
            LabeledContent("Link") { Text(EvenWords.phase(session.reading.phase)) }
            if let tail = session.remembered?.serialTail {
                LabeledContent("Serial number ends in") { Text(verbatim: tail) }
            }
            if flow.stage != .done {
                Button("Pick other glasses") { run(.forget) }
            }
        } header: {
            Text("Your glasses")
        }

        Section {
            if flow.stage != .done {
                Button("Show the test card") { run(.showTestCard) }
                    .disabled(!flow.canShowTestCard)
            }
            switch flow.stage {
            case .showingTestCard:
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Sending the test card.")
                }
                .accessibilityElement(children: .combine)
            case .testCardShown:
                Text("The glasses say the test card is up. Tap a temple once.")
                    .fixedSize(horizontal: false, vertical: true)
                Button("Skip the tap") { run(.skipTap) }
            case .failed(.testCardNotShown):
                Text(EvenPairingFlow.message(for: .testCardNotShown))
                    .foregroundStyle(OGTheme.warnLabel)
                    .fixedSize(horizontal: false, vertical: true)
            case .done:
                Label {
                    Text(Self.doneLine(tapArrived: flow.tapArrived == true))
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(OGTheme.okLabel)
                }
            default:
                EmptyView()
            }
        } header: {
            Text("Test card")
        } footer: {
            Text("It should be readable in both lenses, with nothing cut off.")
        }
    }

    private func failed(_ problem: EvenPairingFlow.Problem) -> some View {
        Section {
            Label {
                Text(message(for: problem)).fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "exclamationmark.triangle")
            }
            .foregroundStyle(OGTheme.warnLabel)
            if flow.canReconnect {
                Button("Connect again") { run(.reconnect) }
                Button("Pick other glasses") { run(.forget) }
            } else {
                Button("Look again") { run(.scanAgain) }
            }
        } header: {
            Text("Your glasses")
        }
    }

    // MARK: - Words

    /// With Bluetooth off nothing can be found or connected, so that is what is said.
    private func message(for problem: EvenPairingFlow.Problem) -> String {
        EvenWords.bluetoothProblem(session.bluetooth) ?? EvenPairingFlow.message(for: problem)
    }

    private static func doneLine(tapArrived: Bool) -> String {
        tapArrived
            ? String(localized: "The tap arrived. Your glasses are ready.")
            : String(localized: "Your glasses are ready.")
    }

    private func announce(_ stage: EvenPairingFlow.Stage) {
        switch stage {
        case .signedIn: SessionAnnouncer.say(String(localized: "Both temples are connected."))
        case .testCardShown: SessionAnnouncer.say(String(localized: "The glasses say the test card is up. Tap a temple once."))
        case .done: SessionAnnouncer.say(Self.doneLine(tapArrived: flow.tapArrived == true))
        case .failed(let problem): SessionAnnouncer.say(message(for: problem))
        case .beforeYouStart, .scanning, .connecting, .showingTestCard: break
        }
    }

    // MARK: - Effects

    private func run(_ input: EvenPairingFlow.Input) {
        for effect in flow.handle(input) {
            perform(effect)
        }
    }

    private func perform(_ effect: EvenPairingFlow.Effect) {
        switch effect {
        case .startScan:
            session.startScan()
            scanLimit?.cancel()
            scanLimit = Task { @MainActor in
                try? await Task.sleep(nanoseconds: Self.scanSeconds * 1_000_000_000)
                guard !Task.isCancelled else { return }
                run(.scanEnded)
            }
        case .stopScan:
            scanLimit?.cancel()
            session.stopScan()
        case .remember(let left, let right):
            if let pair = session.pairs.first(where: { $0.left == left && $0.right == right }) {
                session.remember(pair)
            }
        case .connect:
            // The session knows whether the pair is new to this phone, and takes its temples in turn.
            session.connectRemembered()
            // A pair that is already connected changes no phase, so the flow is told where the link
            // stands now rather than left waiting for a change.
            run(.link(session.phase, failure: session.failure))
        case .disconnect:
            session.disconnect()
        case .forget:
            session.forget()
        case .showTestCard:
            Task { @MainActor in
                do {
                    try await session.show(EvenPairingFlow.testCardText)
                    run(.testCardShown)
                } catch {
                    run(.testCardNotShown)
                }
            }
        case .clearTestCard:
            clearLens()
        }
    }

    private func clearLens() {
        Task { @MainActor in try? await session.show(nil) }
    }
}

// MARK: - Glasses check

/// The Even G2 "Glasses check": how each temple's link stands, the test card, and, behind a
/// disclosure, the frames going by. The checklist that goes with it is
/// `docs/even-g2-hardware-validation.md`.
struct EvenDiagnosticsView: View {
    @ObservedObject private var session: EvenSession
    @State private var cardLine: String?
    @State private var isSendingCard = false
    @State private var showsFrameLog = false

    @MainActor
    init(session: EvenSession? = nil) {
        self.session = session ?? .shared
    }

    private var phase: EvenLinkPhase { session.reading.phase }

    var body: some View {
        Form {
            linkSection
            templeSection(.left)
            templeSection(.right)
            lensSection
            logSection
        }
        .ogFormStyle()
        .navigationTitle("Glasses check")
    }

    private var linkSection: some View {
        Section {
            LabeledContent("Link") { Text(EvenWords.phase(phase)) }
            if let problem = EvenWords.bluetoothProblem(session.bluetooth) {
                Text(problem)
                    .foregroundStyle(OGTheme.warnLabel)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let failure = session.failure {
                LabeledContent("Last failure") {
                    Text(verbatim: "\(failure.reason.rawValue), \(failure.side.rawValue)")
                }
                Text(EvenPairingFlow.message(for: failure.reason))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if session.remembered == nil {
                Text("Pair your glasses first.")
            } else if phase == .connecting || phase.isConnected {
                Button("Disconnect", role: .destructive) { session.disconnect() }
            } else {
                Button("Connect") { session.connectRemembered() }
            }
        } header: {
            Text("Connection")
        } footer: {
            Text("The glasses talk to one app at a time, so close the Even app fully first.")
        }
    }

    private func templeSection(_ side: EvenSide) -> some View {
        let temple = session.temple(side)
        return Section {
            LabeledContent("Link") { Text(EvenWords.temple(temple.phase)) }
            LabeledContent("Sign-in") { Text(EvenWords.signIn(temple.signIn)) }
            if let length = temple.maximumWriteLength {
                LabeledContent("Write size") {
                    Text(verbatim: "\(length) bytes" + (session.writeTypes[side].map { ", \($0.rawValue)" } ?? ""))
                }
            }
        } header: {
            if side == .left { Text("Left temple") } else { Text("Right temple") }
        }
    }

    private var lensSection: some View {
        Section {
            Button("Show the test card") { showCard() }
                .disabled(phase != .ready || isSendingCard)
            Button("Clear the lens") {
                cardLine = nil
                Task { @MainActor in try? await session.show(nil) }
            }
            .disabled(phase != .ready)
            if let cardLine {
                Text(cardLine).fixedSize(horizontal: false, vertical: true)
            }
            if let input = session.lastInput {
                LabeledContent("Last temple input") { Text(EvenWords.input(input)) }
            }
        } header: {
            Text("Lens")
        } footer: {
            Text("With the test card up, tap or swipe a temple: what arrives is shown here.")
        }
    }

    private func showCard() {
        cardLine = nil
        isSendingCard = true
        Task { @MainActor in
            defer { isSendingCard = false }
            do {
                try await session.show(EvenPairingFlow.testCardText)
                cardLine = String(localized: "The glasses say the test card is up.")
            } catch {
                cardLine = EvenPairingFlow.message(for: .testCardNotShown)
            }
            if let cardLine { SessionAnnouncer.say(cardLine) }
        }
    }

    /// Behind a disclosure: the hex is for whoever reads a report, not for the wearer.
    private var logSection: some View {
        Section {
            DisclosureGroup("Frame log", isExpanded: $showsFrameLog) {
                Button("Clear log") { session.clearLog() }
                ForEach(session.log.entries.reversed()) { entry in
                    Text(verbatim: String(format: "%.2f ", entry.at) + entry.direction.rawValue + " " + entry.text)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                }
            }
        } footer: {
            Text("The last 300 frames, newest first. What the lens shows is left out. A support report carries the last 80.")
        }
    }
}

// MARK: - What to try

/// The tester's list: things to try with Even G2 glasses, each tickable on this phone, ending in Send
/// report. The ticks are notes to oneself and are never put in a report.
struct EvenTryListView: View {
    @ObservedObject var appState: AppState
    @State private var ticked = EvenTryList.ticked(
        from: UserDefaults.standard.stringArray(forKey: EvenTryList.storageKey))

    var body: some View {
        Form {
            Section {
                ForEach(EvenTryList.items) { item in
                    Button {
                        let next = EvenTryList.toggled(item.id, in: ticked)
                        UserDefaults.standard.set(next, forKey: EvenTryList.storageKey)
                        ticked = Set(next)
                    } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Image(systemName: ticked.contains(item.id) ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(ticked.contains(item.id) ? OGTheme.okLabel : Color.secondary)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title).foregroundStyle(.primary)
                                Text(item.detail)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(ticked.contains(item.id) ? [.isSelected] : [])
                    .accessibilityHint("Double-tap to tick or untick.")
                }
            } footer: {
                Text("Ticks stay on this phone as your own notes. The report carries what the glasses actually did.")
            }
            Section {
                Button {
                    appState.openReport(.settings)
                } label: {
                    Label("Send report", systemImage: "paperplane")
                }
            } footer: {
                Text("You see the whole report before anything is sent. It carries how each temple connected, the last commands and the frame log, with no text from the lens, serial numbers or Bluetooth addresses.")
            }
        }
        .ogFormStyle()
        .navigationTitle("What to try")
    }
}

// MARK: - Words

/// The link in words, for the screens above.
enum EvenWords {

    /// What stops Bluetooth from working, or nil while nothing does.
    static func bluetoothProblem(_ state: EvenBluetoothState) -> String? {
        switch state {
        case .notAsked, .ready:
            return nil
        case .off:
            return String(localized: "Bluetooth is off. Turn it on in the iPhone's Settings, then try again.")
        case .notAllowed:
            return String(localized: "This app isn't allowed to use Bluetooth. Allow it in the iPhone's Settings › Privacy & Security › Bluetooth, then try again.")
        case .unsupported:
            return String(localized: "This device can't connect to glasses over Bluetooth.")
        }
    }

    static func phase(_ phase: EvenLinkPhase) -> String {
        switch phase {
        case .idle, .disconnected: return String(localized: "Not connected")
        case .connecting: return String(localized: "Connecting…")
        case .preparing: return String(localized: "Getting the lens ready…")
        case .ready: return String(localized: "Connected")
        case .oneSideConnected: return String(localized: "One side connected")
        }
    }

    static func temple(_ phase: EvenTemplePhase) -> String {
        switch phase {
        case .idle: return String(localized: "Not connected")
        case .waiting: return String(localized: "Waiting for the other temple")
        case .connecting: return String(localized: "Connecting…")
        case .discovering: return String(localized: "Finding the glasses' services…")
        case .subscribing: return String(localized: "Opening the channel…")
        case .signingIn: return String(localized: "Signing in…")
        case .signedIn: return String(localized: "Signed in")
        case .disconnected: return String(localized: "Disconnected")
        }
    }

    static func signIn(_ outcome: EvenSignInOutcome) -> String {
        switch outcome {
        case .notTried: return String(localized: "Not tried")
        case .inProgress: return String(localized: "Waiting for an answer")
        case .signedIn: return String(localized: "Signed in")
        case .noAnswer: return String(localized: "No answer")
        case .acknowledgedOnly: return String(localized: "Received, never finished")
        case .pushedOnly: return String(localized: "Finished, never received")
        case .refused: return String(localized: "Refused")
        case .writeFailed: return String(localized: "Couldn't be sent")
        case .dropped: return String(localized: "The link dropped")
        }
    }

    static func input(_ input: EvenInput) -> String {
        switch input {
        case .click: return String(localized: "Tap")
        case .doubleClick: return String(localized: "Double tap")
        case .scrollUp: return String(localized: "Swipe up")
        case .scrollDown: return String(localized: "Swipe down")
        }
    }
}
#endif
